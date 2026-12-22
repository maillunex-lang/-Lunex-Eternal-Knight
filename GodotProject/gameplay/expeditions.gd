class_name Expeditions
extends RefCounted
## P13: логика подземелий и Башни Вечности (данные — database/dungeons.json).
##
## Чистый модуль без зависимости от сцены и рендера: все функции статические,
## на вход принимают словари из JSON-баз (dungeons/monsters), на выход дают
## словари/числа. Интеграция (UI, бой, сохранения) — на стороне координатора:
##   var data := Expeditions.parse_database(FileAccess.get_file_as_string(
##       "res://database/dungeons.json"))
##   var dungeon := Expeditions.find_dungeon(data, "dungeon_01_catacombs_first_knight")
##   if Expeditions.can_enter_dungeon(dungeon, player_level): ...

## Открытие подземелий и башни по progression.json (unlocks).
const DUNGEON_UNLOCK_LEVEL := 25
const TOWER_UNLOCK_LEVEL := 70
const TOWER_MAX_FLOOR := 100
const TOWER_BOSS_EVERY := 10


# ---------------------------------------------------------------------------
# Доступ к данным базы
# ---------------------------------------------------------------------------

## Разобрать текст dungeons.json, вернуть словарь data {dungeons, tower}
## или пустой словарь при ошибке формата.
static func parse_database(json_text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(json_text)
	if parsed is Dictionary:
		var data: Variant = (parsed as Dictionary).get("data", {})
		if data is Dictionary:
			return data
	return {}


## Найти данж по id в data из parse_database; {} если не найден.
static func find_dungeon(data: Dictionary, dungeon_id: String) -> Dictionary:
	for raw: Variant in _get_array(data, "dungeons"):
		if raw is Dictionary and str((raw as Dictionary).get("id", "")) == dungeon_id:
			return raw
	return {}


## Словарь башни из data; {} если отсутствует.
static func tower_data(data: Dictionary) -> Dictionary:
	return _get_dict(data, "tower")


## Данжи, доступные игроку данного уровня (level_req <= player_level).
static func available_dungeons(data: Dictionary, player_level: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for raw: Variant in _get_array(data, "dungeons"):
		if raw is Dictionary and can_enter_dungeon(raw, player_level):
			out.append(raw)
	return out


## Данные этажа башни (1..100) из словаря tower; {} если этажа нет.
static func tower_floor_data(tower: Dictionary, floor: int) -> Dictionary:
	for raw: Variant in _get_array(tower, "floors"):
		if raw is Dictionary and _get_int(raw, "floor", 0) == floor:
			return raw
	return {}


## ID монстров волны данжа по floor_plan; [] если волна не найдена.
static func wave_monster_ids(dungeon: Dictionary, floor: int, wave: int) -> Array[String]:
	var out: Array[String] = []
	for raw_floor: Variant in _get_array(dungeon, "floor_plan"):
		if not (raw_floor is Dictionary):
			continue
		if _get_int(raw_floor, "floor", 0) != floor:
			continue
		for raw_wave: Variant in _get_array(raw_floor, "waves"):
			if raw_wave is Dictionary and _get_int(raw_wave, "wave", 0) == wave:
				for mid: Variant in _get_array(raw_wave, "monster_ids"):
					out.append(str(mid))
				return out
	return out


# ---------------------------------------------------------------------------
# Проверка доступа по уровню
# ---------------------------------------------------------------------------

## Доступ в данж: {allowed, level_req, recommended_level, levels_missing, reason_ru}.
static func dungeon_access(dungeon: Dictionary, player_level: int) -> Dictionary:
	var level_req := _get_int(dungeon, "level_req", DUNGEON_UNLOCK_LEVEL)
	var allowed := not dungeon.is_empty() and player_level >= level_req
	var reason := ""
	if dungeon.is_empty():
		reason = "Подземелье не найдено"
	elif not allowed:
		reason = "Требуется уровень %d" % level_req
	return {
		"allowed": allowed,
		"level_req": level_req,
		"recommended_level": _get_int(dungeon, "recommended_level", level_req),
		"levels_missing": maxi(0, level_req - player_level),
		"reason_ru": reason,
	}


static func can_enter_dungeon(dungeon: Dictionary, player_level: int) -> bool:
	return bool(dungeon_access(dungeon, player_level)["allowed"])


## Боссовый ли этаж башни (каждый boss_every-й, по умолчанию каждый 10-й).
static func is_tower_boss_floor(floor: int, boss_every: int = TOWER_BOSS_EVERY) -> bool:
	return floor > 0 and boss_every > 0 and floor % boss_every == 0


## Доступ на этаж башни: уровень >= level_req башни и этаж не выше
## highest_cleared_floor + 1 (этажи нельзя пропускать).
## Возвращает {allowed, level_req, floor, highest_cleared_floor, reason_ru}.
static func tower_access(tower: Dictionary, player_level: int, floor: int,
		highest_cleared_floor: int) -> Dictionary:
	var level_req := _get_int(tower, "level_req", TOWER_UNLOCK_LEVEL)
	var floors_total := _get_int(tower, "floors_total", TOWER_MAX_FLOOR)
	var reason := ""
	if floor < 1 or floor > floors_total:
		reason = "Этаж вне диапазона 1..%d" % floors_total
	elif player_level < level_req:
		reason = "Башня Вечности открывается на уровне %d" % level_req
	elif floor > highest_cleared_floor + 1:
		reason = "Сначала пройдите этаж %d" % (highest_cleared_floor + 1)
	return {
		"allowed": reason.is_empty(),
		"level_req": level_req,
		"floor": floor,
		"highest_cleared_floor": highest_cleared_floor,
		"reason_ru": reason,
	}


static func can_enter_tower(tower: Dictionary, player_level: int, floor: int,
		highest_cleared_floor: int) -> bool:
	return bool(tower_access(tower, player_level, floor, highest_cleared_floor)["allowed"])


# ---------------------------------------------------------------------------
# Масштаб монстров
# ---------------------------------------------------------------------------

## Масштаб монстров волны данжа от уровня игрока.
## Обычные монстры подтягиваются к уровню игрока, но не выше recommended_level
## данжа (фарм слабого данжа остаётся лёгким); босс всегда на recommended_level.
## Возвращает {level, hp_mult, atk_mult, def_mult, xp_mult, gold_mult,
##             floor, wave, is_boss}.
static func monster_scale_for_dungeon(dungeon: Dictionary, player_level: int,
		floor: int = 1, wave: int = 1, is_boss: bool = false) -> Dictionary:
	var floors := maxi(1, _get_int(dungeon, "floors", 1))
	var waves_per_floor := maxi(1, _get_int(dungeon, "waves_per_floor", 1))
	var level_req := _get_int(dungeon, "level_req", DUNGEON_UNLOCK_LEVEL)
	var recommended := _get_int(dungeon, "recommended_level", level_req)
	var scaling := _get_dict(dungeon, "scaling")
	floor = clampi(floor, 1, floors)
	wave = clampi(wave, 1, waves_per_floor)
	var global_wave := (floor - 1) * waves_per_floor + wave

	var level := recommended
	var hp_mult := 1.0 + _get_float(scaling, "hp_mult_per_floor", 0.12) * float(floor - 1) \
		+ _get_float(scaling, "hp_mult_per_wave", 0.03) * float(global_wave - 1)
	var atk_mult := 1.0 + _get_float(scaling, "atk_mult_per_floor", 0.08) * float(floor - 1) \
		+ 0.01 * float(global_wave - 1)
	var def_mult := 1.0 + _get_float(scaling, "def_mult_per_floor", 0.06) * float(floor - 1)
	if is_boss:
		# Босс — финальная волна: уровень recommended, бонус к статам из scaling.
		hp_mult = (1.0 + _get_float(scaling, "hp_mult_per_floor", 0.12) * float(floors - 1)) \
			* _get_float(scaling, "boss_hp_mult", 1.25)
		atk_mult = (1.0 + _get_float(scaling, "atk_mult_per_floor", 0.08) * float(floors - 1)) \
			* _get_float(scaling, "boss_atk_mult", 1.10)
	else:
		level = clampi(player_level + (floor - 1) * 2, level_req, recommended)
	return {
		"level": level,
		"hp_mult": hp_mult,
		"atk_mult": atk_mult,
		"def_mult": def_mult,
		"xp_mult": sqrt(hp_mult),
		"gold_mult": sqrt(hp_mult),
		"floor": floor,
		"wave": wave,
		"is_boss": is_boss,
	}


## Масштаб монстров этажа башни: уровень и множители берутся из данных этажа
## (рост сложности заложен в dungeons.json), боссовый этаж получает бонус
## boss_hp_mult/boss_atk_mult из tower.scaling. Уровень игрока не снижает
## сложность башни, а возвращается как level_delta для UI-подсказок.
## Возвращает тот же словарь, что monster_scale_for_dungeon, плюс
## {recommended_level, level_delta, difficulty_mult}; {} если этажа нет.
static func monster_scale_for_tower_floor(tower: Dictionary, floor: int,
		player_level: int) -> Dictionary:
	var floor_data := tower_floor_data(tower, floor)
	if floor_data.is_empty():
		return {}
	var scaling := _get_dict(tower, "scaling")
	var boss := bool(floor_data.get("is_boss_floor", is_tower_boss_floor(floor)))
	var hp_mult := _get_float(floor_data, "hp_mult", 1.0)
	var atk_mult := _get_float(floor_data, "atk_mult", 1.0)
	if boss:
		hp_mult *= _get_float(scaling, "boss_hp_mult", 1.5)
		atk_mult *= _get_float(scaling, "boss_atk_mult", 1.15)
	var recommended := _get_int(floor_data, "recommended_level", TOWER_UNLOCK_LEVEL)
	return {
		"level": _get_int(floor_data, "monster_level", recommended),
		"hp_mult": hp_mult,
		"atk_mult": atk_mult,
		"def_mult": _get_float(floor_data, "def_mult", 1.0),
		"xp_mult": sqrt(hp_mult),
		"gold_mult": sqrt(hp_mult),
		"floor": floor,
		"wave": 1,
		"is_boss": boss,
		"recommended_level": recommended,
		"level_delta": player_level - recommended,
		"difficulty_mult": _get_float(floor_data, "difficulty_mult", 1.0),
	}


## Применить масштаб к записи монстра из monsters.json.
## Базовые hp/atk/def монстра заданы для середины его level_range, поэтому
## сначала сдвигаем по *_per_level к уровню масштаба, затем умножаем.
## Возвращает {id, name_ru, category, element, element_ru, level,
##             hp, atk, def, xp, gold, is_boss}.
static func scaled_monster_stats(monster: Dictionary, scale: Dictionary) -> Dictionary:
	var level_range := _get_array(monster, "level_range")
	var mid_level := 1.0
	if level_range.size() >= 2:
		mid_level = (float(level_range[0]) + float(level_range[1])) * 0.5
	var level := _get_int(scale, "level", int(mid_level))
	var delta := float(level) - mid_level
	var hp := maxf(1.0, float(monster.get("hp", 1))
		+ float(monster.get("hp_per_level", 0.0)) * delta) \
		* _get_float(scale, "hp_mult", 1.0)
	var atk := maxf(1.0, float(monster.get("atk", 1))
		+ float(monster.get("atk_per_level", 0.0)) * delta) \
		* _get_float(scale, "atk_mult", 1.0)
	var def_value := maxf(0.0, float(monster.get("def", 0))
		+ float(monster.get("def_per_level", 0.0)) * delta) \
		* _get_float(scale, "def_mult", 1.0)
	return {
		"id": str(monster.get("id", "")),
		"name_ru": str(monster.get("name_ru", "")),
		"category": str(monster.get("category", "")),
		"element": str(monster.get("element", "")),
		"element_ru": str(monster.get("element_ru", "")),
		"level": level,
		"hp": maxi(1, int(round(hp))),
		"atk": maxi(1, int(round(atk))),
		"def": maxi(0, int(round(def_value))),
		"xp": maxi(0, int(round(float(monster.get("xp", 0))
			* _get_float(scale, "xp_mult", 1.0)))),
		"gold": maxi(0, int(round(float(monster.get("gold", 0))
			* _get_float(scale, "gold_mult", 1.0)))),
		"is_boss": bool(scale.get("is_boss", false)),
	}


# ---------------------------------------------------------------------------
# Награды
# ---------------------------------------------------------------------------

## Награды за данж. cleared_floors < 0 — полное прохождение; иначе награда
## пропорциональна пройденным этажам. Перекач (игрок сильно выше
## recommended_level) режет золото/опыт, но не ниже 50%; кристаллы не режутся.
## Первое полное прохождение добавляет first_clear_crystals.
## Возвращает {gold, crystals, xp, item_chance_pct, item_rarity_min,
##             completion_fraction, first_clear}.
static func dungeon_rewards(dungeon: Dictionary, player_level: int,
		first_clear: bool = false, cleared_floors: int = -1) -> Dictionary:
	var rewards := _get_dict(dungeon, "rewards")
	var floors := maxi(1, _get_int(dungeon, "floors", 1))
	var fraction := 1.0
	if cleared_floors >= 0:
		fraction = clampf(float(cleared_floors) / float(floors), 0.0, 1.0)
	var recommended := _get_int(dungeon, "recommended_level",
		_get_int(dungeon, "level_req", DUNGEON_UNLOCK_LEVEL))
	var overlevel_factor := 1.0
	if player_level > recommended + 20:
		overlevel_factor = maxf(0.5, 1.0 - float(player_level - recommended - 20) * 0.01)
	var crystals := int(round(float(_get_int(rewards, "crystals", 0)) * fraction))
	if first_clear and fraction >= 1.0:
		crystals += _get_int(rewards, "first_clear_crystals", 0)
	return {
		"gold": int(round(float(_get_int(rewards, "gold", 0)) * fraction * overlevel_factor)),
		"crystals": crystals,
		"xp": int(round(float(_get_int(rewards, "xp", 0)) * fraction * overlevel_factor)),
		"item_chance_pct": _get_float(rewards, "item_chance_pct", 0.0) * fraction,
		"item_rarity_min": str(rewards.get("item_rarity_min", "")),
		"completion_fraction": fraction,
		"first_clear": first_clear and fraction >= 1.0,
	}


## Награды за этаж башни из данных этажа; повторное прохождение даёт
## repeat_rewards_mult (по умолчанию 0.3) золота/опыта/кристаллов и
## половинный шанс предмета. {} если этажа нет.
static func tower_floor_rewards(tower: Dictionary, floor: int,
		first_clear: bool = true) -> Dictionary:
	var floor_data := tower_floor_data(tower, floor)
	if floor_data.is_empty():
		return {}
	var rewards := _get_dict(floor_data, "rewards")
	var mult := 1.0
	if not first_clear:
		mult = _get_float(_get_dict(tower, "scaling"), "repeat_rewards_mult", 0.3)
	return {
		"gold": int(round(float(_get_int(rewards, "gold", 0)) * mult)),
		"crystals": int(round(float(_get_int(rewards, "crystals", 0)) * mult)),
		"xp": int(round(float(_get_int(rewards, "xp", 0)) * mult)),
		"item_chance_pct": _get_float(rewards, "item_chance_pct", 0.0)
			* (1.0 if first_clear else 0.5),
		"item_rarity_min": str(rewards.get("item_rarity_min", "")),
		"floor": floor,
		"is_boss_floor": bool(floor_data.get("is_boss_floor", false)),
		"first_clear": first_clear,
	}


## Бросок шанса выпадения предмета (шанс в процентах 0..100).
static func roll_item_drop(item_chance_pct: float,
		rng: RandomNumberGenerator = null) -> bool:
	var roll := rng.randf() if rng != null else randf()
	return roll * 100.0 < clampf(item_chance_pct, 0.0, 100.0)


# ---------------------------------------------------------------------------
# Прогресс
# ---------------------------------------------------------------------------

## Прогресс прохождения данжа по числу пройденных волн.
## Возвращает {total_waves, cleared_waves, floors, waves_per_floor,
##             current_floor, next_wave, is_completed, completed_pct};
## next_wave == 0 при полном прохождении.
static func dungeon_progress(dungeon: Dictionary, cleared_waves: int) -> Dictionary:
	var floors := maxi(1, _get_int(dungeon, "floors", 1))
	var waves_per_floor := maxi(1, _get_int(dungeon, "waves_per_floor", 1))
	var total_waves := _get_int(dungeon, "total_waves", floors * waves_per_floor)
	var cleared := clampi(cleared_waves, 0, total_waves)
	var completed := cleared >= total_waves
	return {
		"total_waves": total_waves,
		"cleared_waves": cleared,
		"floors": floors,
		"waves_per_floor": waves_per_floor,
		"current_floor": floors if completed else cleared / waves_per_floor + 1,
		"next_wave": 0 if completed else cleared % waves_per_floor + 1,
		"is_completed": completed,
		"completed_pct": 100.0 * float(cleared) / float(maxi(1, total_waves)),
	}


## Прогресс башни по высшему пройденному этажу (0 — ещё не заходили).
## Возвращает {highest_cleared_floor, next_floor, floors_total,
##             boss_floors_cleared, is_completed, completed_pct};
## next_floor == 0 при пройденной башне.
static func tower_progress(highest_cleared_floor: int,
		floors_total: int = TOWER_MAX_FLOOR) -> Dictionary:
	var highest := clampi(highest_cleared_floor, 0, floors_total)
	return {
		"highest_cleared_floor": highest,
		"next_floor": 0 if highest >= floors_total else highest + 1,
		"floors_total": floors_total,
		"boss_floors_cleared": highest / TOWER_BOSS_EVERY,
		"is_completed": highest >= floors_total,
		"completed_pct": 100.0 * float(highest) / float(maxi(1, floors_total)),
	}


## Новый highest_cleared_floor после прохождения этажа cleared_floor.
## Повторное прохождение прогресс не двигает, пропуск этажа не засчитывается
## дальше highest + 1.
static func advance_tower_progress(highest_cleared_floor: int, cleared_floor: int,
		floors_total: int = TOWER_MAX_FLOOR) -> int:
	var highest := clampi(highest_cleared_floor, 0, floors_total)
	if cleared_floor == highest + 1:
		return mini(highest + 1, floors_total)
	return highest


# ---------------------------------------------------------------------------
# Внутренние помощники (JSON-числа в Godot приходят как float)
# ---------------------------------------------------------------------------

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
