class_name AiHeroes
extends RefCounted
## P14: ИИ-герои-союзники (спутники-герои, офлайн; данные — database/ai_heroes.json).
##
## Чистый модуль без зависимости от сцены и рендера, в стиле expeditions.gd:
## все функции статические, принимают простые данные (словари из JSON,
## позиции Vector2, hp) и возвращают словари-решения. Интеграция (спавн
## спрайтов class_<class_id>_0..4.png, урон/лечение, UI, сохранения) —
## на стороне координатора в main.gd / game_state.gd:
##   var db := AiHeroes.parse_database(FileAccess.get_file_as_string(
##       "res://database/ai_heroes.json"))
##   var state := AiHeroes.default_state()  # хранить в сейве как есть
##   var res := AiHeroes.hire(db, state, "ai_rein", player_level, gold, crystals)
##   if res["ok"]: state = res["state"]; gold -= res["gold_spent"]
##   # каждый кадр/тик для активного союзника:
##   var decision := AiHeroes.decide(hero_def, level, runtime, ally_pos,
##       hero_pos, allies, enemies)  # allies/enemies: [{pos, hp, max_hp, boss, dead}]
##
## Формулы производных статов и боевой мощи повторяют gameplay/combat.gd
## (derive_stats / battle_power), чтобы союзники были в том же балансе,
## что и главный герой; ALLY_STAT_SCALE слегка ослабляет их, чтобы герой
## оставался главным. При правке combat.gd синхронизировать и здесь.

const MAX_ACTIVE := 2
const MAX_LEVEL := 300
## Уровень союзника не выше уровня игрока + этот запас (менеджер героя:
## качать спутников впрок нельзя).
const LEVEL_CAP_ABOVE_PLAYER := 5
const ALLY_STAT_SCALE := 0.70
const LEASH_RANGE := 720.0  # дальше от героя союзник возвращается в строй
const FORMATION_TOLERANCE := 48.0
const PRIMARY_STATS := ["strength", "agility", "intellect", "endurance", "spirit", "luck"]
const RARITY_UPGRADE_MULT := {
	"common": 1.0, "uncommon": 1.3, "rare": 1.7, "epic": 2.4,
	"legendary": 3.5, "mythic": 5.0,
}


# ---------------------------------------------------------------------------
# Доступ к данным базы
# ---------------------------------------------------------------------------

## Разобрать текст ai_heroes.json, вернуть список героев (data) или [].
static func parse_database(json_text: String) -> Array:
	var parsed: Variant = JSON.parse_string(json_text)
	if parsed is Dictionary:
		var data: Variant = (parsed as Dictionary).get("data", [])
		if data is Array:
			return data
	return []


## Найти героя по id; {} если не найден.
static func find_hero(db: Array, hero_id: String) -> Dictionary:
	for raw: Variant in db:
		if raw is Dictionary and str((raw as Dictionary).get("id", "")) == hero_id:
			return raw
	return {}


## Герои заданной роли (tank/damage/heal/control).
static func heroes_by_role(db: Array, role: String) -> Array:
	var out: Array = []
	for raw: Variant in db:
		if raw is Dictionary and str((raw as Dictionary).get("role", "")) == role:
			out.append(raw)
	return out


## Путь спрайта кадра 0..4 (0 idle, 1-2 ходьба, 3-4 атака — как у героя).
static func sprite_path(hero: Dictionary, frame: int) -> String:
	return "res://assets/class_%s_%d.png" % [
		str(hero.get("class_id", "")), clampi(frame, 0, 4)]


# ---------------------------------------------------------------------------
# Состояние игрока: {owned: {hero_id: {level}}, active: [hero_id, ...]}
# ---------------------------------------------------------------------------

static func default_state() -> Dictionary:
	return {"owned": {}, "active": []}


static func is_owned(state: Dictionary, hero_id: String) -> bool:
	return _get_dict(state, "owned").has(hero_id)


static func hero_level(state: Dictionary, hero_id: String) -> int:
	var owned := _get_dict(state, "owned")
	if not owned.has(hero_id):
		return 0
	var entry: Variant = owned[hero_id]
	if entry is Dictionary:
		return clampi(_get_int(entry, "level", 1), 1, MAX_LEVEL)
	return 1


static func active_ids(state: Dictionary) -> Array:
	var out: Array = []
	for raw: Variant in _get_array(state, "active"):
		var hero_id := str(raw)
		if is_owned(state, hero_id) and not out.has(hero_id) and out.size() < MAX_ACTIVE:
			out.append(hero_id)
	return out


## Проверка найма: {allowed, reason_ru, cost_gold, cost_crystals, unlock_level}.
static func hire_check(hero: Dictionary, state: Dictionary, player_level: int,
		gold: int, crystals: int) -> Dictionary:
	var cost_gold := _get_int(hero, "hire_cost_gold", 0)
	var cost_crystals := _get_int(hero, "hire_cost_crystals", 0)
	var unlock_level := _get_int(hero, "unlock_level", 1)
	var reason := ""
	if hero.is_empty():
		reason = "Герой не найден"
	elif is_owned(state, str(hero.get("id", ""))):
		reason = "Герой уже нанят"
	elif player_level < unlock_level:
		reason = "Требуется уровень %d" % unlock_level
	elif gold < cost_gold:
		reason = "Не хватает золота: нужно %d" % cost_gold
	elif crystals < cost_crystals:
		reason = "Не хватает кристаллов: нужно %d" % cost_crystals
	return {
		"allowed": reason.is_empty(),
		"reason_ru": reason,
		"cost_gold": cost_gold,
		"cost_crystals": cost_crystals,
		"unlock_level": unlock_level,
	}


## Нанять героя. Входное состояние не мутирует.
## Возвращает {ok, state, gold_spent, crystals_spent, reason_ru};
## при отказе state — неизменённая копия, траты 0.
## Стартовый уровень союзника подтягивается к игроку (не выше unlock+10),
## чтобы поздний найм не был бесполезным.
static func hire(db: Array, state: Dictionary, hero_id: String,
		player_level: int, gold: int, crystals: int) -> Dictionary:
	var hero := find_hero(db, hero_id)
	var check := hire_check(hero, state, player_level, gold, crystals)
	var new_state := state.duplicate(true)
	if not bool(check["allowed"]):
		return {"ok": false, "state": new_state, "gold_spent": 0,
			"crystals_spent": 0, "reason_ru": str(check["reason_ru"])}
	var owned := _get_dict(new_state, "owned")
	var start_level := clampi(player_level, 1,
		_get_int(hero, "unlock_level", 1) + 10)
	owned[hero_id] = {"level": start_level}
	new_state["owned"] = owned
	# Если есть свободный слот — сразу в строй.
	var active := active_ids(new_state)
	if active.size() < MAX_ACTIVE and not active.has(hero_id):
		active.append(hero_id)
	new_state["active"] = active
	return {"ok": true, "state": new_state,
		"gold_spent": int(check["cost_gold"]),
		"crystals_spent": int(check["cost_crystals"]), "reason_ru": ""}


## Поставить героя в слот 0..MAX_ACTIVE-1 (заменяет прежнего в слоте,
## герой из другого слота перемещается). Возвращает {ok, state, reason_ru}.
static func set_active(state: Dictionary, hero_id: String, slot: int) -> Dictionary:
	var new_state := state.duplicate(true)
	if not is_owned(state, hero_id):
		return {"ok": false, "state": new_state, "reason_ru": "Герой не нанят"}
	var active := active_ids(new_state)
	active.erase(hero_id)
	slot = clampi(slot, 0, MAX_ACTIVE - 1)
	if slot < active.size():
		active[slot] = hero_id
	else:
		active.append(hero_id)
	new_state["active"] = active
	return {"ok": true, "state": new_state, "reason_ru": ""}


## Убрать героя из строя. Возвращает {ok, state, reason_ru}.
static func remove_active(state: Dictionary, hero_id: String) -> Dictionary:
	var new_state := state.duplicate(true)
	var active := active_ids(new_state)
	active.erase(hero_id)
	new_state["active"] = active
	return {"ok": true, "state": new_state, "reason_ru": ""}


# ---------------------------------------------------------------------------
# Прокачка за золото
# ---------------------------------------------------------------------------

## Цена повышения с level на level+1 в золоте (растёт квадратично,
## как заточка в game_state: 50*(n+1)^2, здесь база мягче и зависит
## от редкости и цены найма).
static func upgrade_cost(hero: Dictionary, level: int) -> int:
	var mult := float(RARITY_UPGRADE_MULT.get(str(hero.get("rarity", "common")), 1.0))
	var base := 40.0 + float(_get_int(hero, "hire_cost_gold", 0)) * 0.005
	return int(round(base * mult * pow(float(maxi(1, level)), 1.35)))


## Проверка прокачки: {allowed, reason_ru, cost_gold, level, next_level, level_cap}.
static func upgrade_check(hero: Dictionary, state: Dictionary,
		player_level: int, gold: int) -> Dictionary:
	var hero_id := str(hero.get("id", ""))
	var level := hero_level(state, hero_id)
	var cap := mini(MAX_LEVEL, player_level + LEVEL_CAP_ABOVE_PLAYER)
	var cost := upgrade_cost(hero, level) if level > 0 else 0
	var reason := ""
	if hero.is_empty() or level <= 0:
		reason = "Герой не нанят"
	elif level >= cap:
		reason = "Уровень союзника не выше %d (уровень героя +%d)" % [
			cap, LEVEL_CAP_ABOVE_PLAYER]
	elif gold < cost:
		reason = "Не хватает золота: нужно %d" % cost
	return {"allowed": reason.is_empty(), "reason_ru": reason,
		"cost_gold": cost, "level": level, "next_level": level + 1,
		"level_cap": cap}


## Повысить уровень на 1 за золото. Входное состояние не мутирует.
## Возвращает {ok, state, gold_spent, level, reason_ru}.
static func upgrade(db: Array, state: Dictionary, hero_id: String,
		player_level: int, gold: int) -> Dictionary:
	var hero := find_hero(db, hero_id)
	var check := upgrade_check(hero, state, player_level, gold)
	var new_state := state.duplicate(true)
	if not bool(check["allowed"]):
		return {"ok": false, "state": new_state, "gold_spent": 0,
			"level": hero_level(state, hero_id),
			"reason_ru": str(check["reason_ru"])}
	var owned := _get_dict(new_state, "owned")
	var entry: Dictionary = owned.get(hero_id, {"level": 1})
	entry["level"] = int(check["next_level"])
	owned[hero_id] = entry
	new_state["owned"] = owned
	return {"ok": true, "state": new_state,
		"gold_spent": int(check["cost_gold"]),
		"level": int(check["next_level"]), "reason_ru": ""}


# ---------------------------------------------------------------------------
# Статы и вклад в мощь
# ---------------------------------------------------------------------------

## Первичные статы на уровне: base + growth * (level - 1).
static func primary_stats(hero: Dictionary, level: int) -> Dictionary:
	var base := _get_dict(hero, "base_stats")
	var growth := _get_dict(hero, "growth_per_level")
	var out := {}
	for key: String in PRIMARY_STATS:
		out[key] = float(base.get(key, 10)) \
			+ float(growth.get(key, 0.0)) * float(maxi(1, level) - 1)
	return out


## Производные статы в формате combat.gd derive_stats (ключи совпадают,
## словарь можно напрямую отдавать в Combat.strike / battle_power),
## плюс healing_power, attack_range, atk_interval для координатора.
static func derived_stats(hero: Dictionary, level: int) -> Dictionary:
	var p := primary_stats(hero, level)
	var str_v := float(p["strength"])
	var agi := float(p["agility"])
	var int_v := float(p["intellect"])
	var end_v := float(p["endurance"])
	var spi := float(p["spirit"])
	var luk := float(p["luck"])
	var lv := float(maxi(1, level))
	var s := {}
	s["phys_atk"] = (12.0 + str_v * 2.2 + lv * 3.0) * ALLY_STAT_SCALE
	s["mag_atk"] = (12.0 + int_v * 2.2 + lv * 3.0) * ALLY_STAT_SCALE
	s["phys_def"] = (4.0 + end_v * 0.9 + lv * 1.2) * ALLY_STAT_SCALE
	s["mag_def"] = (4.0 + spi * 0.9 + lv * 1.2) * ALLY_STAT_SCALE
	s["hp"] = (220.0 + end_v * 26.0 + lv * 55.0) * ALLY_STAT_SCALE
	s["mp"] = 90.0 + spi * 9.0 + lv * 12.0
	s["crit_chance"] = clampf(0.05 + agi * 0.0012 + luk * 0.0018, 0.0, 0.75)
	s["crit_damage"] = 1.6 + luk * 0.008
	s["atk_speed"] = 1.0 + agi * 0.004
	s["move_speed"] = 300.0 + agi * 1.5
	s["accuracy"] = 0.92 + agi * 0.001
	s["evasion"] = clampf(agi * 0.0012, 0.0, 0.4)
	s["block_chance"] = clampf(end_v * 0.0015, 0.0, 0.5)
	s["block_power"] = 0.4
	s["lifesteal"] = 0.0
	s["hp_regen"] = 1.5 + end_v * 0.12
	s["mp_regen"] = 2.0 + spi * 0.2
	s["healing_power"] = (float(s["mag_atk"]) * 0.7 + spi * 2.0) \
		* (1.5 if str(hero.get("role", "")) == "heal" else 1.0)
	s["attack_range"] = _get_float(hero, "attack_range", 190.0)
	s["atk_interval"] = 0.95 / float(s["atk_speed"])
	s["level"] = maxi(1, level)
	return s


## Вклад одного союзника в боевую мощь (формула Combat.battle_power).
static func power_contribution(hero: Dictionary, level: int) -> int:
	var s := derived_stats(hero, level)
	return int(float(s["phys_atk"]) * 4.0 + float(s["mag_atk"]) * 4.0
		+ float(s["hp"]) * 0.6 + float(s["phys_def"]) * 8.0
		+ float(s["crit_chance"]) * 4000.0)


## Суммарный вклад активных союзников в мощь отряда.
static func party_power(db: Array, state: Dictionary) -> int:
	var total := 0
	for hero_id: Variant in active_ids(state):
		var hero := find_hero(db, str(hero_id))
		if not hero.is_empty():
			total += power_contribution(hero, hero_level(state, str(hero_id)))
	return total


# ---------------------------------------------------------------------------
# ИИ: выбор цели, каст умения, решение на тик
# ---------------------------------------------------------------------------

## Смещение слота строя относительно героя (питомец в main.gd стоит на
## (-210, 60); союзники фланкируют шире и чуть позади).
static func formation_offset(slot: int, facing: float = 1.0) -> Vector2:
	var side := -1.0 if slot <= 0 else 1.0
	return Vector2(side * 300.0 * signf(facing if facing != 0.0 else 1.0), 90.0)


## Индекс цели во врагах по стратегии героя; -1 если живых врагов нет.
## enemies: [{pos: Vector2, hp, max_hp, boss: bool, dead: bool}, ...]
## (ключ позиции может называться pos или position).
static func choose_target(hero: Dictionary, self_pos: Vector2,
		enemies: Array) -> int:
	var strategy := str(hero.get("targeting", "nearest"))
	var best := -1
	var best_score := 1e18
	for i: int in enemies.size():
		var e: Variant = enemies[i]
		if not (e is Dictionary) or bool(e.get("dead", false)) \
				or float(e.get("hp", 1.0)) <= 0.0:
			continue
		var dist := self_pos.distance_to(_entry_pos(e, self_pos))
		var score := dist
		match strategy:
			"weakest":
				# Добивание: главный критерий — доля HP, дистанция вторична.
				score = _hp_pct(e) * 10000.0 + dist
			"boss_first":
				score = dist - (100000.0 if bool(e.get("boss", false)) else 0.0)
		if score < best_score:
			best_score = score
			best = i
	return best


## Индекс самого раненого союзника ниже порога; -1 если лечить некого.
## allies включает самого героя-игрока и союзников: [{pos, hp, max_hp, dead}].
static func choose_heal_target(allies: Array, hp_below_pct: float = 0.65) -> int:
	var best := -1
	var best_pct := hp_below_pct
	for i: int in allies.size():
		var a: Variant = allies[i]
		if not (a is Dictionary) or bool(a.get("dead", false)) \
				or float(a.get("hp", 0.0)) <= 0.0:
			continue
		var pct := _hp_pct(a)
		if pct < best_pct:
			best_pct = pct
			best = i
	return best


## Пора ли кастовать умение. runtime: {ability_cd: float};
## context: {self_hp_pct, ally_lowest_hp_pct, enemies_in_radius,
##           target_hp_pct, target_is_boss, has_target}.
## Условия берутся из ability.cast_when в JSON; отсутствующее условие
## не проверяется. Лечение без раненых и урон без цели не кастуются.
static func should_cast(hero: Dictionary, runtime: Dictionary,
		context: Dictionary) -> bool:
	if float(runtime.get("ability_cd", 0.0)) > 0.0:
		return false
	var ability := _get_dict(hero, "ability")
	if ability.is_empty():
		return false
	var kind := str(ability.get("kind", "damage"))
	if kind == "heal":
		var threshold := _cast_when_float(ability, "ally_hp_below_pct", 0.65)
		return float(context.get("ally_lowest_hp_pct", 1.0)) < threshold
	if not bool(context.get("has_target", false)):
		return false
	var cast_when := _get_dict(ability, "cast_when")
	if cast_when.has("enemies_in_radius_min"):
		if int(context.get("enemies_in_radius", 0)) \
				< int(cast_when["enemies_in_radius_min"]):
			# Исключение: босс — кастуем и по одиночной цели.
			if not bool(context.get("target_is_boss", false)):
				return false
	if cast_when.has("target_hp_below_pct"):
		if float(context.get("target_hp_pct", 1.0)) \
				> float(cast_when["target_hp_below_pct"]) \
				and not bool(context.get("target_is_boss", false)):
			return false
	if cast_when.has("self_hp_below_pct"):
		if float(context.get("self_hp_pct", 1.0)) \
				> float(cast_when["self_hp_below_pct"]):
			return false
	return true


## Величина эффекта умения на уровне: урон/лечение в абсолютных числах
## (mult * стат из mult_of), для execute — с бонусом по раненой цели.
## Возвращает {kind, amount, radius, duration_sec, effect_type, effect_value}.
static func ability_amount(hero: Dictionary, level: int,
		target_hp_pct: float = 1.0) -> Dictionary:
	var ability := _get_dict(hero, "ability")
	var stats := derived_stats(hero, level)
	var mult := _get_float(ability, "mult", 0.0)
	var stat_value := float(stats.get(str(ability.get("mult_of", "phys_atk")), 0.0))
	var amount := mult * stat_value
	var effect := _get_dict(ability, "effect")
	if str(effect.get("type", "")) == "execute" \
			and target_hp_pct <= _get_float(effect, "execute_hp_pct", 0.35):
		amount *= 1.0 + _get_float(effect, "value", 0.0)
	return {
		"kind": str(ability.get("kind", "damage")),
		"amount": maxi(0, int(round(amount))),
		"radius": _get_float(ability, "radius", 0.0),
		"duration_sec": _get_float(ability, "duration_sec", 0.0),
		"effect_type": str(effect.get("type", "")),
		"effect_value": _get_float(effect, "value", 0.0),
	}


## Новое runtime-состояние союзника в бою (кулдауны, HP).
## Координатор хранит по одному словарю на активного союзника.
static func make_runtime(hero: Dictionary, level: int) -> Dictionary:
	var stats := derived_stats(hero, level)
	return {
		"hero_id": str(hero.get("id", "")),
		"level": maxi(1, level),
		"hp": float(stats["hp"]),
		"max_hp": float(stats["hp"]),
		"ability_cd": 0.0,
		"atk_cd": 0.0,
		"dead": false,
		"respawn_timer": 0.0,
	}


## Тик кулдаунов/регена/воскрешения. Мутирует и возвращает runtime.
## Погибший союзник воскресает через respawn_sec с полным HP
## (координатор в этот момент телепортирует спрайт к герою).
static func tick_runtime(hero: Dictionary, runtime: Dictionary,
		delta: float, respawn_sec: float = 8.0) -> Dictionary:
	runtime["ability_cd"] = maxf(0.0, float(runtime.get("ability_cd", 0.0)) - delta)
	runtime["atk_cd"] = maxf(0.0, float(runtime.get("atk_cd", 0.0)) - delta)
	if bool(runtime.get("dead", false)):
		runtime["respawn_timer"] = float(runtime.get("respawn_timer", respawn_sec)) - delta
		if float(runtime["respawn_timer"]) <= 0.0:
			runtime["dead"] = false
			runtime["hp"] = float(runtime.get("max_hp", 1.0))
			runtime["ability_cd"] = 0.0
	elif float(runtime.get("hp", 0.0)) > 0.0:
		var stats := derived_stats(hero, int(runtime.get("level", 1)))
		runtime["hp"] = minf(float(runtime.get("max_hp", 1.0)),
			float(runtime["hp"]) + float(stats["hp_regen"]) * delta)
	return runtime


## Главное решение ИИ на тик. Ничего не мутирует.
##   hero    — запись из ai_heroes.json; level — уровень союзника;
##   runtime — из make_runtime (hp, кулдауны);
##   self_pos — позиция союзника; hero_pos — позиция героя-игрока;
##   allies  — [{pos, hp, max_hp, dead}]: индекс 0 — герой-игрок, далее
##             активные союзники, включая самого этого союзника;
##   enemies — [{pos, hp, max_hp, boss, dead}];
##   slot/facing — слот строя и направление героя (для formation_offset).
## Возвращает {action, target_index, heal_target_index, move_to,
##   desired_range, ability_amount, reason_ru}, где action:
##   "idle" | "follow" | "move_to" | "attack" | "cast_ability" |
##   "heal" | "retreat" | "dead".
## Координатор: move_to — куда идти (скорость из derived_stats.move_speed);
## attack — обычная атака по enemies[target_index], если atk_cd <= 0
## (после удара выставить atk_cd = derived_stats.atk_interval);
## cast_ability/heal — применить ability_amount и выставить
## ability_cd = ability.cooldown_sec.
static func decide(hero: Dictionary, level: int, runtime: Dictionary,
		self_pos: Vector2, hero_pos: Vector2, allies: Array, enemies: Array,
		slot: int = 0, facing: float = 1.0) -> Dictionary:
	var decision := {
		"action": "idle", "target_index": -1, "heal_target_index": -1,
		"move_to": self_pos, "desired_range": _get_float(hero, "preferred_range", 190.0),
		"ability_amount": {}, "reason_ru": "",
	}
	if bool(runtime.get("dead", false)) or float(runtime.get("hp", 0.0)) <= 0.0:
		decision["action"] = "dead"
		decision["reason_ru"] = "Союзник пал, ждёт воскрешения"
		return decision
	var role := str(hero.get("role", "damage"))
	var self_hp_pct := clampf(float(runtime.get("hp", 1.0))
		/ maxf(1.0, float(runtime.get("max_hp", 1.0))), 0.0, 1.0)
	var target_index := choose_target(hero, self_pos, enemies)
	decision["target_index"] = target_index
	var formation_pos := hero_pos + formation_offset(slot, facing)

	# 1) Отступление: лекарь (и хрупкие роли) при низком HP уходит
	#    за спину героя, если рядом есть враг. Танки почти не отступают
	#    (низкий retreat_hp_pct в JSON).
	var retreat_pct := _get_float(hero, "retreat_hp_pct", 0.25)
	if self_hp_pct < retreat_pct and target_index >= 0:
		var nearest_enemy_pos := _entry_pos(enemies[target_index], self_pos)
		if self_pos.distance_to(nearest_enemy_pos) < 420.0:
			var away := (hero_pos - nearest_enemy_pos)
			away = away.normalized() if away.length() > 1.0 else Vector2(-facing, 0.0)
			decision["action"] = "retreat"
			decision["move_to"] = hero_pos + away * 260.0 + Vector2(0.0, 60.0)
			decision["reason_ru"] = "Низкое HP — отступление за спину героя"
			return decision

	# 2) Лечение: приоритет выше атаки.
	var ability := _get_dict(hero, "ability")
	if str(ability.get("kind", "")) == "heal":
		var threshold := _cast_when_float(ability, "ally_hp_below_pct", 0.65)
		var heal_index := choose_heal_target(allies, threshold)
		var lowest_pct := 1.0
		if heal_index >= 0:
			lowest_pct = _hp_pct(allies[heal_index])
		if heal_index >= 0 and should_cast(hero, runtime,
				{"ally_lowest_hp_pct": lowest_pct}):
			decision["action"] = "heal"
			decision["heal_target_index"] = heal_index
			decision["ability_amount"] = ability_amount(hero, level)
			decision["reason_ru"] = "Лечение самого раненого союзника"
			return decision

	# 3) Нет врагов — строй рядом с героем.
	if target_index < 0:
		if self_pos.distance_to(formation_pos) > FORMATION_TOLERANCE:
			decision["action"] = "follow"
			decision["move_to"] = formation_pos
			decision["reason_ru"] = "Возврат в строй"
		else:
			decision["reason_ru"] = "В строю, врагов нет"
		return decision

	var target: Dictionary = enemies[target_index]
	var target_pos := _entry_pos(target, self_pos)
	var dist_to_target := self_pos.distance_to(target_pos)
	var attack_range := _get_float(hero, "attack_range", 190.0)
	var kite_range := _get_float(hero, "kite_range", 0.0)

	# 4) Каст умения по условиям из JSON.
	var radius := _get_float(ability, "radius", 0.0)
	var enemies_in_radius := 0
	for raw: Variant in enemies:
		if raw is Dictionary and not bool(raw.get("dead", false)) \
				and float(raw.get("hp", 0.0)) > 0.0 \
				and target_pos.distance_to(_entry_pos(raw, target_pos)) \
					<= maxf(radius, 1.0):
			enemies_in_radius += 1
	var context := {
		"has_target": true,
		"self_hp_pct": self_hp_pct,
		"enemies_in_radius": enemies_in_radius,
		"target_hp_pct": _hp_pct(target),
		"target_is_boss": bool(target.get("boss", false)),
	}
	# Урон/контроль — только с дистанции атаки; провокация танка
	# срабатывает и чуть дальше (радиус вокруг самого союзника).
	var cast_range := attack_range
	if str(ability.get("kind", "")) == "taunt":
		cast_range = attack_range + radius
	if dist_to_target <= cast_range and should_cast(hero, runtime, context):
		decision["action"] = "cast_ability"
		decision["ability_amount"] = ability_amount(hero, level, _hp_pct(target))
		decision["reason_ru"] = "Умение по условиям cast_when"
		return decision

	# 5) Кайтинг дальнобойных: враг слишком близко — шаг назад,
	#    но не дальше поводка от героя.
	if kite_range > 0.0 and dist_to_target < kite_range \
			and self_pos.distance_to(hero_pos) < LEASH_RANGE:
		var back := (self_pos - target_pos)
		back = back.normalized() if back.length() > 1.0 else Vector2(-facing, 0.0)
		decision["action"] = "move_to"
		decision["move_to"] = self_pos + back * (kite_range - dist_to_target + 40.0)
		decision["reason_ru"] = "Держит дистанцию"
		return decision

	# 6) Поводок: слишком далеко от героя — сначала к нему.
	if self_pos.distance_to(hero_pos) > LEASH_RANGE:
		decision["action"] = "follow"
		decision["move_to"] = formation_pos
		decision["reason_ru"] = "Слишком далеко от героя"
		return decision

	# 7) Атака или подход на дистанцию атаки.
	if dist_to_target <= attack_range:
		decision["action"] = "attack"
		decision["reason_ru"] = "Обычная атака по цели (%s)" % str(
			hero.get("targeting", "nearest"))
	else:
		var dir := (target_pos - self_pos)
		dir = dir.normalized() if dir.length() > 1.0 else Vector2(facing, 0.0)
		decision["action"] = "move_to"
		decision["move_to"] = target_pos - dir * _get_float(
			hero, "preferred_range", attack_range)
		decision["reason_ru"] = "Подход к цели"
	return decision


## Случайная реплика события (hire/battle_start/ability/low_hp/victory/idle).
static func random_replica(hero: Dictionary, event: String,
		rng: RandomNumberGenerator = null) -> String:
	var lines := _get_array(_get_dict(hero, "replicas"), event)
	if lines.is_empty():
		return ""
	var idx := rng.randi_range(0, lines.size() - 1) if rng != null \
		else randi_range(0, lines.size() - 1)
	return str(lines[idx])


# ---------------------------------------------------------------------------
# Сериализация состояния (для сейва game_state: ключ "ai_heroes")
# ---------------------------------------------------------------------------

## JSON-безопасная копия состояния.
static func serialize_state(state: Dictionary) -> Dictionary:
	var owned_out := {}
	for hero_id: Variant in _get_dict(state, "owned"):
		owned_out[str(hero_id)] = {"level": hero_level(state, str(hero_id))}
	return {"owned": owned_out, "active": active_ids(state)}


## Восстановить состояние из сейва: неизвестные id отбрасываются,
## уровни клампятся, активных не больше MAX_ACTIVE и только нанятые.
static func deserialize_state(db: Array, data: Variant) -> Dictionary:
	var state := default_state()
	if not (data is Dictionary):
		return state
	var owned := {}
	for hero_id: Variant in _get_dict(data, "owned"):
		if find_hero(db, str(hero_id)).is_empty():
			continue
		var entry: Variant = _get_dict(data, "owned")[hero_id]
		var level := 1
		if entry is Dictionary:
			level = _get_int(entry, "level", 1)
		owned[str(hero_id)] = {"level": clampi(level, 1, MAX_LEVEL)}
	state["owned"] = owned
	var active: Array = []
	for raw: Variant in _get_array(data, "active"):
		var hero_id := str(raw)
		if owned.has(hero_id) and not active.has(hero_id) \
				and active.size() < MAX_ACTIVE:
			active.append(hero_id)
	state["active"] = active
	return state


# ---------------------------------------------------------------------------
# Внутренние помощники (JSON-числа в Godot приходят как float)
# ---------------------------------------------------------------------------

static func _hp_pct(entry: Dictionary) -> float:
	return clampf(float(entry.get("hp", 0.0))
		/ maxf(1.0, float(entry.get("max_hp", 1.0))), 0.0, 1.0)


static func _entry_pos(entry: Dictionary, fallback: Vector2) -> Vector2:
	var pos: Variant = entry.get("pos", entry.get("position", fallback))
	return pos if pos is Vector2 else fallback


static func _cast_when_float(ability: Dictionary, key: String,
		default_value: float) -> float:
	var cast_when := _get_dict(ability, "cast_when")
	return float(cast_when.get(key, default_value))


static func _get_int(dict: Dictionary, key: String, default_value: int) -> int:
	return int(dict.get(key, default_value))


static func _get_float(dict: Dictionary, key: String, default_value: float) -> float:
	return float(dict.get(key, default_value))


static func _get_dict(dict: Dictionary, key: String) -> Dictionary:
	var value: Variant = dict.get(key, {})
	return value if value is Dictionary else {}


static func _get_array(dict: Dictionary, key: String) -> Array:
	var value: Variant = dict.get(key, [])
	return value if value is Array else []
