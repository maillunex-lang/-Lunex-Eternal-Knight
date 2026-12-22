class_name Talents
extends RefCounted
## P18/P19: таланты, руны, артефакты и коллекции
## (данные — database/talents.json, runes.json, artifacts.json, collections.json).
##
## Чистый модуль без зависимости от сцены и рендера, в стиле expeditions.gd:
## все функции статические, состояние игрока — обычный Dictionary (см.
## default_state), который координатор хранит в сейве как есть.
## Модуль НЕ трогает золото/кристаллы/осколки: цены и награды он только
## считает и возвращает, начисление/списание — на стороне координатора.
##
## Все бонусы в базах — в процентных пунктах (2.0 = +2%), как bonuses в
## companions.json и affixes.json. Ключи бонусов — BONUS_KEYS.
##
## Интеграция:
##   var db := Talents.parse_databases(
##       FileAccess.get_file_as_string("res://database/talents.json"),
##       FileAccess.get_file_as_string("res://database/runes.json"),
##       FileAccess.get_file_as_string("res://database/artifacts.json"),
##       FileAccess.get_file_as_string("res://database/collections.json"))
##   var state := Talents.from_save_dict(save.get("talents_state", {}), db)
##   var total := Talents.total_bonuses(db, state)
##   hero_stats = Talents.apply_bonuses_to_stats(hero_stats, total)
##   # мощь: Combat.battle_power(hero_stats) уже учитывает бонусы.

const STATE_VERSION := 1
const TALENT_UNLOCK_LEVEL := 20
const RUNE_UNLOCK_LEVEL := 50
const ARTIFACT_UNLOCK_LEVEL := 80
const ARTIFACT_MAX_LEVEL := 10

## Единственный допустимый словарь ключей бонусов (процентные пункты).
const BONUS_KEYS: Array[String] = [
	"atk_pct", "hp_pct", "def_pct", "mp_pct",
	"crit_chance", "crit_damage", "attack_speed", "move_speed",
	"xp_gain", "gold_gain", "drop_rate",
	"lifesteal", "cooldown_reduction", "boss_damage", "damage_reduction",
	"hp_regen_pct", "healing_power",
]


# ---------------------------------------------------------------------------
# Доступ к данным баз
# ---------------------------------------------------------------------------

## Разобрать текст одной JSON-базы, вернуть весь документ или {} при ошибке.
static func parse_database(json_text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(json_text)
	return parsed if parsed is Dictionary else {}


## Собрать контейнер баз из текстов четырёх файлов:
## {talents, runes, artifacts, collections} — полные документы JSON.
static func parse_databases(talents_text: String, runes_text: String,
		artifacts_text: String, collections_text: String) -> Dictionary:
	return {
		"talents": parse_database(talents_text),
		"runes": parse_database(runes_text),
		"artifacts": parse_database(artifacts_text),
		"collections": parse_database(collections_text),
	}


static func talent_list(databases: Dictionary) -> Array:
	return _data_array(databases, "talents")


static func rune_list(databases: Dictionary) -> Array:
	return _data_array(databases, "runes")


static func artifact_list(databases: Dictionary) -> Array:
	return _data_array(databases, "artifacts")


static func collection_list(databases: Dictionary) -> Array:
	return _data_array(databases, "collections")


static func find_talent(databases: Dictionary, talent_id: String) -> Dictionary:
	return _find_by_id(talent_list(databases), talent_id)


static func find_rune(databases: Dictionary, rune_id: String) -> Dictionary:
	return _find_by_id(rune_list(databases), rune_id)


static func find_artifact(databases: Dictionary, artifact_id: String) -> Dictionary:
	return _find_by_id(artifact_list(databases), artifact_id)


static func find_collection(databases: Dictionary, collection_id: String) -> Dictionary:
	return _find_by_id(collection_list(databases), collection_id)


## Слоты рун из runes.json: [{id, name_ru, unlock_level}].
static func rune_slots(databases: Dictionary) -> Array:
	return _get_array(_get_dict(databases, "runes"), "slots")


# ---------------------------------------------------------------------------
# Состояние игрока и сериализация
# ---------------------------------------------------------------------------

## Пустое состояние для нового героя. Этот же словарь кладётся в сейв
## (например, под ключом "talents_state") без изменений.
static func default_state() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"talent_ranks": {},        # talent_id -> ранг
		"owned_runes": {},         # rune_id -> количество копий
		"equipped_runes": {},      # slot_id -> rune_id
		"owned_artifacts": [],     # [artifact_id]
		"equipped_artifact": "",   # artifact_id или ""
		"artifact_levels": {},     # artifact_id -> уровень 1..10
		"counters": {},            # counter_key -> значение (сумма или максимум)
		"entry_counts": {},        # target_id -> счётчик для entries-коллекций
		"claimed_rewards": [],     # [reward_id] уже выданных наград коллекций
	}


## Привести сырой словарь из сейва к валидному состоянию: недостающие ключи
## дополняются, ранги/уровни зажимаются в диапазоны, при переданных базах
## отбрасываются неизвестные id и руны сверх owned-копий.
static func normalize_state(raw: Dictionary, databases: Dictionary = {}) -> Dictionary:
	var state := default_state()
	if raw.is_empty():
		return state
	var has_db := not databases.is_empty()

	var ranks: Dictionary = {}
	for talent_id: Variant in _get_dict(raw, "talent_ranks"):
		var rank := maxi(0, int(_get_dict(raw, "talent_ranks")[talent_id]))
		if has_db:
			var talent := find_talent(databases, str(talent_id))
			if talent.is_empty():
				continue
			rank = mini(rank, _get_int(talent, "max_rank", 0))
		if rank > 0:
			ranks[str(talent_id)] = rank
	state["talent_ranks"] = ranks

	var owned_runes: Dictionary = {}
	for rune_id: Variant in _get_dict(raw, "owned_runes"):
		var count := maxi(0, int(_get_dict(raw, "owned_runes")[rune_id]))
		if count > 0 and (not has_db or not find_rune(databases, str(rune_id)).is_empty()):
			owned_runes[str(rune_id)] = count
	state["owned_runes"] = owned_runes

	var equipped_runes: Dictionary = {}
	var used_copies: Dictionary = {}
	for slot_id: Variant in _get_dict(raw, "equipped_runes"):
		var rune_id := str(_get_dict(raw, "equipped_runes")[slot_id])
		if rune_id.is_empty():
			continue
		if has_db and find_rune(databases, rune_id).is_empty():
			continue
		if int(used_copies.get(rune_id, 0)) >= int(owned_runes.get(rune_id, 0)):
			continue
		used_copies[rune_id] = int(used_copies.get(rune_id, 0)) + 1
		equipped_runes[str(slot_id)] = rune_id
	state["equipped_runes"] = equipped_runes

	var owned_artifacts: Array = []
	for artifact_id: Variant in _get_array(raw, "owned_artifacts"):
		var aid := str(artifact_id)
		if aid.is_empty() or owned_artifacts.has(aid):
			continue
		if has_db and find_artifact(databases, aid).is_empty():
			continue
		owned_artifacts.append(aid)
	state["owned_artifacts"] = owned_artifacts

	var equipped_artifact := str(raw.get("equipped_artifact", ""))
	state["equipped_artifact"] = equipped_artifact if owned_artifacts.has(equipped_artifact) else ""

	var artifact_levels: Dictionary = {}
	for artifact_id: Variant in _get_dict(raw, "artifact_levels"):
		var aid := str(artifact_id)
		if owned_artifacts.has(aid):
			artifact_levels[aid] = clampi(
				int(_get_dict(raw, "artifact_levels")[artifact_id]), 1, ARTIFACT_MAX_LEVEL)
	state["artifact_levels"] = artifact_levels

	state["counters"] = _clean_counter_dict(_get_dict(raw, "counters"))
	state["entry_counts"] = _clean_counter_dict(_get_dict(raw, "entry_counts"))

	var claimed: Array = []
	for reward_id: Variant in _get_array(raw, "claimed_rewards"):
		if not str(reward_id).is_empty() and not claimed.has(str(reward_id)):
			claimed.append(str(reward_id))
	state["claimed_rewards"] = claimed
	return state


## Словарь для записи в сейв (глубокая копия нормализованного состояния).
static func to_save_dict(state: Dictionary) -> Dictionary:
	return normalize_state(state).duplicate(true)


## Восстановить состояние из сейва; databases нужны для отбрасывания
## неизвестных id, без них состояние только нормализуется.
static func from_save_dict(raw: Dictionary, databases: Dictionary = {}) -> Dictionary:
	return normalize_state(raw, databases)


# ---------------------------------------------------------------------------
# Таланты
# ---------------------------------------------------------------------------

## Очки талантов за уровень героя: 1 очко на уровне 20, далее каждые
## 2 уровня (правило дублируется в talents.json: points_rule).
static func talent_points_for_level(hero_level: int) -> int:
	if hero_level < TALENT_UNLOCK_LEVEL:
		return 0
	return (hero_level - TALENT_UNLOCK_LEVEL + 2) / 2


## Вложено очков суммарно по всем талантам.
static func spent_talent_points(state: Dictionary) -> int:
	var total := 0
	for talent_id: Variant in _get_dict(state, "talent_ranks"):
		total += maxi(0, int(_get_dict(state, "talent_ranks")[talent_id]))
	return total


static func available_talent_points(state: Dictionary, hero_level: int) -> int:
	return maxi(0, talent_points_for_level(hero_level) - spent_talent_points(state))


static func talent_rank(state: Dictionary, talent_id: String) -> int:
	return maxi(0, int(_get_dict(state, "talent_ranks").get(talent_id, 0)))


## Можно ли вложить очко: {ok, reason_ru, rank, max_rank, available_points}.
static func can_invest_talent(databases: Dictionary, state: Dictionary,
		talent_id: String, hero_level: int) -> Dictionary:
	var talent := find_talent(databases, talent_id)
	var rank := talent_rank(state, talent_id)
	var max_rank := _get_int(talent, "max_rank", 0)
	var available := available_talent_points(state, hero_level)
	var reason := ""
	if talent.is_empty():
		reason = "Талант не найден"
	elif hero_level < _get_int(talent, "level_req", TALENT_UNLOCK_LEVEL):
		reason = "Требуется уровень %d" % _get_int(talent, "level_req", TALENT_UNLOCK_LEVEL)
	elif rank >= max_rank:
		reason = "Максимальный ранг"
	elif available <= 0:
		reason = "Нет свободных очков талантов"
	else:
		var requires := _get_dict(talent, "requires")
		if not requires.is_empty():
			var req_id := str(requires.get("talent_id", ""))
			var req_rank := _get_int(requires, "rank", 1)
			if talent_rank(state, req_id) < req_rank:
				var req_talent := find_talent(databases, req_id)
				reason = "Требуется талант «%s» ранга %d" % [
					str(req_talent.get("name_ru", req_id)), req_rank]
	return {
		"ok": reason.is_empty(),
		"reason_ru": reason,
		"rank": rank,
		"max_rank": max_rank,
		"available_points": available,
	}


## Вложить очко в талант (мутирует state). Возвращает результат
## can_invest_talent с обновлёнными rank/available_points.
static func invest_talent(databases: Dictionary, state: Dictionary,
		talent_id: String, hero_level: int) -> Dictionary:
	var result := can_invest_talent(databases, state, talent_id, hero_level)
	if not bool(result["ok"]):
		return result
	var ranks := _get_dict(state, "talent_ranks")
	ranks[talent_id] = talent_rank(state, talent_id) + 1
	state["talent_ranks"] = ranks
	result["rank"] = ranks[talent_id]
	result["available_points"] = available_talent_points(state, hero_level)
	return result


## Цена сброса всех талантов в золоте (списывает координатор).
static func respec_cost_gold(databases: Dictionary, state: Dictionary) -> int:
	var respec := _get_dict(_get_dict(databases, "talents"), "respec")
	var spent := spent_talent_points(state)
	if spent <= 0:
		return 0
	return _get_int(respec, "base_cost_gold", 1000) \
		+ _get_int(respec, "cost_gold_per_spent_point", 100) * spent


## Сбросить все таланты (мутирует state), вернуть число возвращённых очков.
## Золото по respec_cost_gold списывает координатор до вызова.
static func reset_talents(state: Dictionary) -> int:
	var refunded := spent_talent_points(state)
	state["talent_ranks"] = {}
	return refunded


## Суммарные бонусы вложенных талантов, процентные пункты по BONUS_KEYS.
static func talent_bonuses(databases: Dictionary, state: Dictionary) -> Dictionary:
	var out := _empty_pct()
	for talent_id: Variant in _get_dict(state, "talent_ranks"):
		var talent := find_talent(databases, str(talent_id))
		if talent.is_empty():
			continue
		var rank := mini(talent_rank(state, str(talent_id)),
			_get_int(talent, "max_rank", 0))
		_add_pct(out, _get_dict(talent, "bonus_per_rank"), float(rank))
	return out


# ---------------------------------------------------------------------------
# Руны
# ---------------------------------------------------------------------------

## Выдать руну в коллекцию игрока (мутирует state).
static func grant_rune(state: Dictionary, rune_id: String, count: int = 1) -> int:
	var owned := _get_dict(state, "owned_runes")
	owned[rune_id] = maxi(0, int(owned.get(rune_id, 0)) + count)
	if int(owned[rune_id]) <= 0:
		owned.erase(rune_id)
	state["owned_runes"] = owned
	return int(owned.get(rune_id, 0))


## Сколько копий руны уже стоит в слотах (кроме except_slot).
static func equipped_rune_copies(state: Dictionary, rune_id: String,
		except_slot: String = "") -> int:
	var total := 0
	for slot_id: Variant in _get_dict(state, "equipped_runes"):
		if str(slot_id) != except_slot \
				and str(_get_dict(state, "equipped_runes")[slot_id]) == rune_id:
			total += 1
	return total


## Надеть руну в слот (мутирует state).
## Возвращает {ok, reason_ru, slot_id, rune_id, replaced_rune_id}.
static func equip_rune(databases: Dictionary, state: Dictionary,
		slot_id: String, rune_id: String, hero_level: int) -> Dictionary:
	var rune := find_rune(databases, rune_id)
	var slot: Dictionary = {}
	for raw: Variant in rune_slots(databases):
		if raw is Dictionary and str((raw as Dictionary).get("id", "")) == slot_id:
			slot = raw
	var reason := ""
	if slot.is_empty():
		reason = "Слот руны не найден"
	elif rune.is_empty():
		reason = "Руна не найдена"
	elif hero_level < _get_int(slot, "unlock_level", RUNE_UNLOCK_LEVEL):
		reason = "Слот открывается на уровне %d" % _get_int(slot, "unlock_level", RUNE_UNLOCK_LEVEL)
	elif hero_level < _get_int(rune, "level_req", RUNE_UNLOCK_LEVEL):
		reason = "Требуется уровень %d" % _get_int(rune, "level_req", RUNE_UNLOCK_LEVEL)
	elif int(_get_dict(state, "owned_runes").get(rune_id, 0)) \
			<= equipped_rune_copies(state, rune_id, slot_id):
		reason = "Нет свободной копии руны"
	var replaced := str(_get_dict(state, "equipped_runes").get(slot_id, ""))
	if reason.is_empty():
		var equipped := _get_dict(state, "equipped_runes")
		equipped[slot_id] = rune_id
		state["equipped_runes"] = equipped
	return {
		"ok": reason.is_empty(),
		"reason_ru": reason,
		"slot_id": slot_id,
		"rune_id": rune_id,
		"replaced_rune_id": replaced if reason.is_empty() else "",
	}


## Снять руну из слота (мутирует state), вернуть её id или "".
static func unequip_rune(state: Dictionary, slot_id: String) -> String:
	var equipped := _get_dict(state, "equipped_runes")
	var rune_id := str(equipped.get(slot_id, ""))
	equipped.erase(slot_id)
	state["equipped_runes"] = equipped
	return rune_id


## Бонусы надетых рун + сет-бонусы за 2/4 руны одной стихии
## (set_bonuses в runes.json, применяются на каждую стихию отдельно).
static func rune_bonuses(databases: Dictionary, state: Dictionary) -> Dictionary:
	var out := _empty_pct()
	var per_element: Dictionary = {}
	for slot_id: Variant in _get_dict(state, "equipped_runes"):
		var rune := find_rune(databases,
			str(_get_dict(state, "equipped_runes")[slot_id]))
		if rune.is_empty():
			continue
		_add_pct(out, _get_dict(rune, "bonuses_pct"))
		var element := str(rune.get("element", ""))
		per_element[element] = int(per_element.get(element, 0)) + 1
	for raw: Variant in _get_array(_get_dict(databases, "runes"), "set_bonuses"):
		if not (raw is Dictionary):
			continue
		var needed := _get_int(raw, "count", 0)
		for element: Variant in per_element:
			if needed > 0 and int(per_element[element]) >= needed:
				_add_pct(out, _get_dict(raw, "bonuses_pct"))
	return out


# ---------------------------------------------------------------------------
# Артефакты
# ---------------------------------------------------------------------------

## Выдать артефакт (мутирует state). Повторная выдача ничего не меняет.
static func grant_artifact(state: Dictionary, artifact_id: String) -> bool:
	var owned := _get_array(state, "owned_artifacts")
	if owned.has(artifact_id):
		return false
	owned.append(artifact_id)
	state["owned_artifacts"] = owned
	var levels := _get_dict(state, "artifact_levels")
	if not levels.has(artifact_id):
		levels[artifact_id] = 1
		state["artifact_levels"] = levels
	return true


static func artifact_level(state: Dictionary, artifact_id: String) -> int:
	return clampi(int(_get_dict(state, "artifact_levels").get(artifact_id, 1)),
		1, ARTIFACT_MAX_LEVEL)


## Надеть артефакт в единственный слот (мутирует state).
## Возвращает {ok, reason_ru, artifact_id, replaced_artifact_id}.
static func equip_artifact(databases: Dictionary, state: Dictionary,
		artifact_id: String, hero_level: int) -> Dictionary:
	var artifact := find_artifact(databases, artifact_id)
	var reason := ""
	if artifact.is_empty():
		reason = "Артефакт не найден"
	elif not _get_array(state, "owned_artifacts").has(artifact_id):
		reason = "Артефакт ещё не получен"
	elif hero_level < _get_int(artifact, "level_req", ARTIFACT_UNLOCK_LEVEL):
		reason = "Требуется уровень %d" % _get_int(artifact, "level_req", ARTIFACT_UNLOCK_LEVEL)
	var replaced := str(state.get("equipped_artifact", ""))
	if reason.is_empty():
		state["equipped_artifact"] = artifact_id
	return {
		"ok": reason.is_empty(),
		"reason_ru": reason,
		"artifact_id": artifact_id,
		"replaced_artifact_id": replaced if reason.is_empty() else "",
	}


## Цена следующего уровня артефакта: {can_upgrade, level, max_level,
## astral_shards}. Осколки списывает координатор.
static func artifact_upgrade_cost(databases: Dictionary, state: Dictionary,
		artifact_id: String) -> Dictionary:
	var upgrade := _get_dict(_get_dict(databases, "artifacts"), "upgrade")
	var max_level := _get_int(upgrade, "max_level", ARTIFACT_MAX_LEVEL)
	var level := artifact_level(state, artifact_id)
	var owned := _get_array(state, "owned_artifacts").has(artifact_id)
	return {
		"can_upgrade": owned and level < max_level,
		"level": level,
		"max_level": max_level,
		"astral_shards": _get_int(upgrade, "cost_astral_shards_per_level", 15) * level
			if owned and level < max_level else 0,
	}


## Поднять уровень артефакта на 1 (мутирует state, без списания осколков).
static func upgrade_artifact(databases: Dictionary, state: Dictionary,
		artifact_id: String) -> Dictionary:
	var cost := artifact_upgrade_cost(databases, state, artifact_id)
	if bool(cost["can_upgrade"]):
		var levels := _get_dict(state, "artifact_levels")
		levels[artifact_id] = int(cost["level"]) + 1
		state["artifact_levels"] = levels
		cost["level"] = levels[artifact_id]
	return cost


## Пассивные бонусы надетого артефакта с учётом уровня
## (+10% от базового бонуса за каждый уровень сверх первого).
static func artifact_bonuses(databases: Dictionary, state: Dictionary) -> Dictionary:
	var out := _empty_pct()
	var artifact := find_artifact(databases, str(state.get("equipped_artifact", "")))
	if artifact.is_empty():
		return out
	var upgrade := _get_dict(_get_dict(databases, "artifacts"), "upgrade")
	var per_level := _get_float(upgrade, "passive_bonus_per_level_pct", 10.0) / 100.0
	var scale := 1.0 + per_level * float(artifact_level(state, str(artifact["id"])) - 1)
	_add_pct(out, _get_dict(artifact, "passive_bonuses_pct"), scale)
	return out


## Активный эффект надетого артефакта с посчитанными значениями под статы
## героя (Combat.derive_stats). Возвращает {ok, reason_ru, artifact_id,
## active_id, name_ru, description_ru, cooldown_sec, duration_sec,
## effect_kind, value, computed}. computed по видам эффекта:
## damage (damage_burst_pct_atk), heal/shield/revive (hp героя),
## gold_burst_units (множитель базовой награды за монстра — золото считает
## координатор), buff_pct (баффы), seconds (неуязвимость).
## Перезарядку и применение эффекта ведёт координатор.
static func artifact_active_effect(databases: Dictionary, state: Dictionary,
		hero_stats: Dictionary) -> Dictionary:
	var artifact := find_artifact(databases, str(state.get("equipped_artifact", "")))
	if artifact.is_empty():
		return {"ok": false, "reason_ru": "Артефакт не надет"}
	var active := _get_dict(artifact, "active")
	var effect := _get_dict(active, "effect")
	var kind := str(effect.get("kind", ""))
	var upgrade := _get_dict(_get_dict(databases, "artifacts"), "upgrade")
	var per_level := _get_float(upgrade, "active_value_per_level_pct", 5.0) / 100.0
	var level := artifact_level(state, str(artifact["id"]))
	var value := _get_float(effect, "value", 0.0)
	if kind != "invulnerable_sec" and kind != "cooldown_reset":
		value *= 1.0 + per_level * float(level - 1)
	var hp := float(hero_stats.get("hp", 0.0))
	var avg_atk := (float(hero_stats.get("phys_atk", 0.0))
		+ float(hero_stats.get("mag_atk", 0.0))) * 0.5
	var computed: Dictionary = {}
	match kind:
		"damage_burst_pct_atk":
			computed["damage"] = maxi(1, int(round(avg_atk * value / 100.0)))
		"heal_pct_max_hp", "revive_pct_max_hp":
			computed["heal"] = maxi(0, int(round(hp * value / 100.0)))
		"shield_pct_max_hp":
			computed["shield"] = maxi(0, int(round(hp * value / 100.0)))
		"gold_burst":
			computed["gold_burst_units"] = value
		"invulnerable_sec":
			computed["seconds"] = value
		"cooldown_reset":
			computed["reset_pct"] = value
		_:
			computed["buff_pct"] = value
	return {
		"ok": true,
		"reason_ru": "",
		"artifact_id": str(artifact["id"]),
		"active_id": str(active.get("id", "")),
		"name_ru": str(active.get("name_ru", "")),
		"description_ru": str(active.get("description_ru", "")),
		"cooldown_sec": _get_float(active, "cooldown_sec", 0.0),
		"duration_sec": _get_float(active, "duration_sec", 0.0),
		"effect_kind": kind,
		"value": value,
		"level": level,
		"computed": computed,
	}


# ---------------------------------------------------------------------------
# Коллекции
# ---------------------------------------------------------------------------

## Записать событие коллекций (мутирует state). Ключи событий — event_keys_ru
## в collections.json: "kill:<monster_id>", "own:<target_id>" для entries,
## остальные — счётчики (kills_total, dungeon_clears_total,
## tower_highest_floor с агрегацией max, gold_earned_total и т.д.).
## kill:<id> дополнительно увеличивает kills_total.
## Возвращает {event_key, amount, claimable_rewards} — награды, которые
## теперь можно выдать (см. claim_all_rewards).
static func record_event(databases: Dictionary, state: Dictionary,
		event_key: String, amount: int = 1) -> Dictionary:
	amount = maxi(0, amount)
	if amount > 0 and not event_key.is_empty():
		if event_key.begins_with("kill:") or event_key.begins_with("own:"):
			var target_id := event_key.split(":", true, 1)[1]
			var entry_counts := _get_dict(state, "entry_counts")
			entry_counts[target_id] = int(entry_counts.get(target_id, 0)) + amount
			state["entry_counts"] = entry_counts
			if event_key.begins_with("kill:"):
				_bump_counter(databases, state, "kills_total", amount)
		else:
			_bump_counter(databases, state, event_key, amount)
	return {
		"event_key": event_key,
		"amount": amount,
		"claimable_rewards": claimable_rewards(databases, state),
	}


## Прогресс одной коллекции: {id, name_ru, description_ru, category, mode,
## completed, progress_current, progress_target, progress_pct,
## entries: [{target_id, name_ru, current, required, completed}],
## unlocked_steps, total_steps, next_step_at}.
## Для counter-коллекций progress — значение счётчика и следующий порог
## (или последний при завершении); для entries — число закрытых записей.
static func collection_progress(databases: Dictionary, state: Dictionary,
		collection_id: String) -> Dictionary:
	var collection := find_collection(databases, collection_id)
	if collection.is_empty():
		return {}
	var mode := str(collection.get("mode", "counter"))
	var out := {
		"id": collection_id,
		"name_ru": str(collection.get("name_ru", "")),
		"description_ru": str(collection.get("description_ru", "")),
		"category": str(collection.get("category", "")),
		"mode": mode,
		"completed": false,
		"progress_current": 0,
		"progress_target": 0,
		"progress_pct": 0.0,
		"entries": [],
		"unlocked_steps": 0,
		"total_steps": 0,
		"next_step_at": 0,
	}
	if mode == "entries":
		var entry_counts := _get_dict(state, "entry_counts")
		var entries_out: Array = []
		var done := 0
		for raw: Variant in _get_array(collection, "entries"):
			if not (raw is Dictionary):
				continue
			var target_id := str((raw as Dictionary).get("target_id", ""))
			var required := maxi(1, _get_int(raw, "required_count", 1))
			var current := int(entry_counts.get(target_id, 0))
			if current >= required:
				done += 1
			entries_out.append({
				"target_id": target_id,
				"name_ru": str((raw as Dictionary).get("name_ru", target_id)),
				"current": mini(current, required),
				"required": required,
				"completed": current >= required,
			})
		out["entries"] = entries_out
		out["progress_current"] = done
		out["progress_target"] = entries_out.size()
		out["completed"] = not entries_out.is_empty() and done >= entries_out.size()
		out["total_steps"] = _get_array(collection, "milestones").size() + 1
		out["unlocked_steps"] = _unlocked_milestones(collection, done).size() \
			+ (1 if bool(out["completed"]) else 0)
		out["next_step_at"] = _next_milestone_at(collection, done)
	else:
		var counter_key := str(collection.get("counter_key", ""))
		var current := int(_get_dict(state, "counters").get(counter_key, 0))
		var thresholds := _get_array(collection, "thresholds")
		var unlocked := 0
		var next_at := 0
		var last_at := 0
		for raw: Variant in thresholds:
			if not (raw is Dictionary):
				continue
			var needed := _get_int(raw, "count", 0)
			last_at = maxi(last_at, needed)
			if current >= needed:
				unlocked += 1
			elif next_at == 0 or needed < next_at:
				next_at = needed
		out["progress_current"] = current
		out["progress_target"] = next_at if next_at > 0 else last_at
		out["completed"] = not thresholds.is_empty() and unlocked >= thresholds.size()
		out["unlocked_steps"] = unlocked
		out["total_steps"] = thresholds.size()
		out["next_step_at"] = next_at
	var target := int(out["progress_target"])
	out["progress_pct"] = 100.0 if bool(out["completed"]) else (
		clampf(100.0 * float(out["progress_current"]) / float(maxi(1, target)), 0.0, 100.0))
	return out


## Прогресс всех коллекций в порядке базы.
static func all_collections_progress(databases: Dictionary,
		state: Dictionary) -> Array:
	var out: Array = []
	for raw: Variant in collection_list(databases):
		if raw is Dictionary:
			out.append(collection_progress(databases, state,
				str((raw as Dictionary).get("id", ""))))
	return out


## Суммарные бонусы коллекций: открытые пороги counter-коллекций,
## вехи и бонус за завершение entries-коллекций. Бонусы постоянные.
static func collection_bonuses(databases: Dictionary, state: Dictionary) -> Dictionary:
	var out := _empty_pct()
	for raw: Variant in collection_list(databases):
		if not (raw is Dictionary):
			continue
		var collection: Dictionary = raw
		if str(collection.get("mode", "counter")) == "entries":
			var progress := collection_progress(databases, state,
				str(collection.get("id", "")))
			var done := int(progress.get("progress_current", 0))
			for milestone: Dictionary in _unlocked_milestones(collection, done):
				_add_pct(out, _get_dict(milestone, "bonuses_pct"))
			if bool(progress.get("completed", false)):
				_add_pct(out, _get_dict(collection, "completion_bonuses_pct"))
		else:
			var current := int(_get_dict(state, "counters").get(
				str(collection.get("counter_key", "")), 0))
			for threshold_raw: Variant in _get_array(collection, "thresholds"):
				if threshold_raw is Dictionary \
						and current >= _get_int(threshold_raw, "count", 0):
					_add_pct(out, _get_dict(threshold_raw, "bonuses_pct"))
	return out


## Награды коллекций, открытые, но ещё не выданные:
## [{reward_id, collection_id, kind, gold, crystals}],
## kind: threshold / milestone / completion.
static func claimable_rewards(databases: Dictionary, state: Dictionary) -> Array:
	var claimed := _get_array(state, "claimed_rewards")
	var out: Array = []
	for raw: Variant in collection_list(databases):
		if not (raw is Dictionary):
			continue
		var collection: Dictionary = raw
		var collection_id := str(collection.get("id", ""))
		if str(collection.get("mode", "counter")) == "entries":
			var progress := collection_progress(databases, state, collection_id)
			var done := int(progress.get("progress_current", 0))
			var milestones := _get_array(collection, "milestones")
			for i in milestones.size():
				var milestone: Variant = milestones[i]
				if milestone is Dictionary \
						and done >= _get_int(milestone, "entries_completed", 0):
					_append_reward(out, claimed, collection_id,
						"milestone_%d" % i, "milestone",
						_get_dict(milestone, "reward"))
			if bool(progress.get("completed", false)):
				_append_reward(out, claimed, collection_id, "completion",
					"completion", _get_dict(collection, "completion_reward"))
		else:
			var current := int(_get_dict(state, "counters").get(
				str(collection.get("counter_key", "")), 0))
			var thresholds := _get_array(collection, "thresholds")
			for i in thresholds.size():
				var threshold: Variant = thresholds[i]
				if threshold is Dictionary \
						and current >= _get_int(threshold, "count", 0):
					_append_reward(out, claimed, collection_id,
						"threshold_%d" % i, "threshold",
						_get_dict(threshold, "reward"))
	return out


## Пометить награду выданной (мутирует state). false, если уже выдана.
static func mark_reward_claimed(state: Dictionary, reward_id: String) -> bool:
	var claimed := _get_array(state, "claimed_rewards")
	if claimed.has(reward_id):
		return false
	claimed.append(reward_id)
	state["claimed_rewards"] = claimed
	return true


## Выдать все открытые награды разом: помечает их claimed и возвращает
## {gold, crystals, reward_ids}. Координатор начисляет ровно эти суммы
## один раз (повторный вызов вернёт нули).
static func claim_all_rewards(databases: Dictionary, state: Dictionary) -> Dictionary:
	var gold := 0
	var crystals := 0
	var reward_ids: Array = []
	for raw: Variant in claimable_rewards(databases, state):
		var reward: Dictionary = raw
		if mark_reward_claimed(state, str(reward["reward_id"])):
			gold += int(reward["gold"])
			crystals += int(reward["crystals"])
			reward_ids.append(str(reward["reward_id"]))
	return {"gold": gold, "crystals": crystals, "reward_ids": reward_ids}


# ---------------------------------------------------------------------------
# Суммарные бонусы и применение к статам/наградам
# ---------------------------------------------------------------------------

## Итоговые бонусы всех систем: {pct, mult, flat_fraction, breakdown}.
## pct — процентные пункты по BONUS_KEYS; mult — готовые множители
## (atk/hp/def/mp/attack_speed/move_speed/xp/gold/drop/hp_regen);
## flat_fraction — аддитивные доли для статов Combat (crit_chance и т.д.);
## breakdown — вклад каждой системы в pct для UI.
static func total_bonuses(databases: Dictionary, state: Dictionary) -> Dictionary:
	var breakdown := {
		"talents": talent_bonuses(databases, state),
		"runes": rune_bonuses(databases, state),
		"artifact": artifact_bonuses(databases, state),
		"collections": collection_bonuses(databases, state),
	}
	var pct := _empty_pct()
	for source: Variant in breakdown:
		_add_pct(pct, breakdown[source])
	return {
		"pct": pct,
		"mult": {
			"atk": 1.0 + float(pct["atk_pct"]) / 100.0,
			"hp": 1.0 + float(pct["hp_pct"]) / 100.0,
			"def": 1.0 + float(pct["def_pct"]) / 100.0,
			"mp": 1.0 + float(pct["mp_pct"]) / 100.0,
			"attack_speed": 1.0 + float(pct["attack_speed"]) / 100.0,
			"move_speed": 1.0 + float(pct["move_speed"]) / 100.0,
			"xp": 1.0 + float(pct["xp_gain"]) / 100.0,
			"gold": 1.0 + float(pct["gold_gain"]) / 100.0,
			"drop": 1.0 + float(pct["drop_rate"]) / 100.0,
			"hp_regen": 1.0 + float(pct["hp_regen_pct"]) / 100.0,
		},
		"flat_fraction": {
			"crit_chance": float(pct["crit_chance"]) / 100.0,
			"crit_damage": float(pct["crit_damage"]) / 100.0,
			"lifesteal": float(pct["lifesteal"]) / 100.0,
			"cooldown_reduction": float(pct["cooldown_reduction"]) / 100.0,
			"boss_damage": float(pct["boss_damage"]) / 100.0,
			"damage_reduction": float(pct["damage_reduction"]) / 100.0,
			"healing_power": float(pct["healing_power"]) / 100.0,
		},
		"breakdown": breakdown,
	}


## Применить total_bonuses к словарю статов Combat.derive_stats, вернуть
## новый словарь (исходный не меняется). Мощь после этого считается обычным
## Combat.battle_power(result) и автоматически учитывает бонусы.
## xp_bonus/gold_bonus/drop_bonus статов увеличиваются на долю (0.1 = +10%).
static func apply_bonuses_to_stats(stats: Dictionary, total: Dictionary) -> Dictionary:
	var out := stats.duplicate()
	var mult := _get_dict(total, "mult")
	var flat := _get_dict(total, "flat_fraction")
	var pct := _get_dict(total, "pct")
	out["phys_atk"] = float(out.get("phys_atk", 0.0)) * _get_float(mult, "atk", 1.0)
	out["mag_atk"] = float(out.get("mag_atk", 0.0)) * _get_float(mult, "atk", 1.0)
	out["hp"] = float(out.get("hp", 0.0)) * _get_float(mult, "hp", 1.0)
	out["phys_def"] = float(out.get("phys_def", 0.0)) * _get_float(mult, "def", 1.0)
	out["mag_def"] = float(out.get("mag_def", 0.0)) * _get_float(mult, "def", 1.0)
	out["mp"] = float(out.get("mp", 0.0)) * _get_float(mult, "mp", 1.0)
	out["atk_speed"] = float(out.get("atk_speed", 1.0)) * _get_float(mult, "attack_speed", 1.0)
	out["move_speed"] = float(out.get("move_speed", 0.0)) * _get_float(mult, "move_speed", 1.0)
	out["hp_regen"] = float(out.get("hp_regen", 0.0)) * _get_float(mult, "hp_regen", 1.0)
	out["crit_chance"] = clampf(float(out.get("crit_chance", 0.0))
		+ _get_float(flat, "crit_chance", 0.0), 0.0, 0.75)
	out["crit_damage"] = float(out.get("crit_damage", 1.6)) \
		+ _get_float(flat, "crit_damage", 0.0)
	out["lifesteal"] = float(out.get("lifesteal", 0.0)) \
		+ _get_float(flat, "lifesteal", 0.0)
	out["cooldown_reduction"] = clampf(float(out.get("cooldown_reduction", 0.0))
		+ _get_float(flat, "cooldown_reduction", 0.0), 0.0, 0.5)
	out["boss_damage"] = float(out.get("boss_damage", 0.0)) \
		+ _get_float(flat, "boss_damage", 0.0)
	out["damage_reduction"] = clampf(float(out.get("damage_reduction", 0.0))
		+ _get_float(flat, "damage_reduction", 0.0), 0.0, 0.8)
	out["healing_power"] = float(out.get("healing_power", 0.0)) \
		+ _get_float(flat, "healing_power", 0.0)
	out["xp_bonus"] = float(out.get("xp_bonus", 0.0)) \
		+ _get_float(pct, "xp_gain", 0.0) / 100.0
	out["gold_bonus"] = float(out.get("gold_bonus", 0.0)) \
		+ _get_float(pct, "gold_gain", 0.0) / 100.0
	out["drop_bonus"] = float(out.get("drop_bonus", 0.0)) \
		+ _get_float(pct, "drop_rate", 0.0) / 100.0
	return out


## Применить множители золота/опыта к награде: {gold, xp} с округлением.
static func apply_bonuses_to_rewards(gold: int, xp: int, total: Dictionary) -> Dictionary:
	var mult := _get_dict(total, "mult")
	return {
		"gold": maxi(0, int(round(float(gold) * _get_float(mult, "gold", 1.0)))),
		"xp": maxi(0, int(round(float(xp) * _get_float(mult, "xp", 1.0)))),
	}


# ---------------------------------------------------------------------------
# Внутренние помощники (JSON-числа в Godot приходят как float)
# ---------------------------------------------------------------------------

static func _data_array(databases: Dictionary, key: String) -> Array:
	return _get_array(_get_dict(databases, key), "data")


static func _find_by_id(items: Array, item_id: String) -> Dictionary:
	if item_id.is_empty():
		return {}
	for raw: Variant in items:
		if raw is Dictionary and str((raw as Dictionary).get("id", "")) == item_id:
			return raw
	return {}


static func _empty_pct() -> Dictionary:
	var out: Dictionary = {}
	for key: String in BONUS_KEYS:
		out[key] = 0.0
	return out


## Прибавить бонусы source (процентные пункты) в target с масштабом scale.
## Неизвестные ключи игнорируются.
static func _add_pct(target: Dictionary, source: Dictionary, scale: float = 1.0) -> void:
	for key: Variant in source:
		if BONUS_KEYS.has(str(key)):
			target[str(key)] = float(target.get(str(key), 0.0)) \
				+ float(source[key]) * scale


static func _clean_counter_dict(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key: Variant in raw:
		var value := maxi(0, int(raw[key]))
		if value > 0 and not str(key).is_empty():
			out[str(key)] = value
	return out


static func _bump_counter(databases: Dictionary, state: Dictionary,
		counter_key: String, amount: int) -> void:
	var aggregation := "sum"
	for raw: Variant in collection_list(databases):
		if raw is Dictionary \
				and str((raw as Dictionary).get("counter_key", "")) == counter_key:
			aggregation = str((raw as Dictionary).get("aggregation", "sum"))
			break
	var counters := _get_dict(state, "counters")
	var current := int(counters.get(counter_key, 0))
	counters[counter_key] = maxi(current, amount) if aggregation == "max" \
		else current + amount
	state["counters"] = counters


static func _unlocked_milestones(collection: Dictionary, done: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for raw: Variant in _get_array(collection, "milestones"):
		if raw is Dictionary and done >= _get_int(raw, "entries_completed", 0):
			out.append(raw)
	return out


static func _next_milestone_at(collection: Dictionary, done: int) -> int:
	var next_at := 0
	for raw: Variant in _get_array(collection, "milestones"):
		if raw is Dictionary:
			var needed := _get_int(raw, "entries_completed", 0)
			if done < needed and (next_at == 0 or needed < next_at):
				next_at = needed
	return next_at


static func _append_reward(out: Array, claimed: Array, collection_id: String,
		suffix: String, kind: String, reward: Dictionary) -> void:
	var reward_id := "%s:%s" % [collection_id, suffix]
	if claimed.has(reward_id):
		return
	out.append({
		"reward_id": reward_id,
		"collection_id": collection_id,
		"kind": kind,
		"gold": maxi(0, _get_int(reward, "gold", 0)),
		"crystals": maxi(0, _get_int(reward, "crystals", 0)),
	})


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
