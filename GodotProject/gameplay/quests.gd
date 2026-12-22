class_name Quests
extends RefCounted
## P12: NPC и цепочки квестов (данные — database/npcs.json и
## database/quest_chains.json).
##
## Чистый модуль без зависимости от сцены и рендера. В отличие от
## Expeditions (статические функции) здесь есть состояние прогресса,
## поэтому модуль — экземплярный: координатор создаёт один Quests,
## загружает базы, шлёт игровые события (on_kill/on_boss/...) и сам
## начисляет награды из claim() через GameState.add_rewards().
##
## Семантика целей (objective_type / target_count):
##   kill, boss, collect, dungeon — счётчики событий, пока квест активен;
##   tower   — достичь этажа target_count (абсолютное значение);
##   enhance — заточить любое снаряжение до +target_count (абсолютное);
##   level   — достичь уровня target_count (абсолютное).
## Абсолютные цели засчитываются сразу при принятии, если порог уже взят.
## Босс засчитывается и как убийство, и как трофей: координатор вызывает
## только on_boss(), on_kill() для босса вызывать не нужно. Обычное
## убийство также даёт трофей для collect-квестов без target_id.
##
## Статусы: locked (предыдущий квест цепочки не сдан или мал уровень) ->
## available (можно принять) -> active -> ready (готов к сдаче) ->
## completed. Повторяемые (ежедневные) цепочки сбрасываются вызовом
## reset_daily_if_needed() при смене календарной даты.
##
## Интеграция (main.gd, координатор):
##   var quests := Quests.new()
##   quests.load_from_files()
##   quests.from_dict(state.quests_state)   # новое поле сейва, см. to_dict()
##   quests.on_level(state.level)
##   quests.accept_all_available()          # если state.auto_quest
##   # после убийства монстра: quests.on_kill() / quests.on_boss()
##   # сдача: for r in quests.claim_all_ready():
##   #            state.add_rewards(r.gold, r.crystals, r.xp)
##   # сохранение: state.quests_state = quests.to_dict()

const STATE_VERSION := 1
const NPCS_PATH := "res://database/npcs.json"
const QUEST_CHAINS_PATH := "res://database/quest_chains.json"

const STATUS_LOCKED := "locked"
const STATUS_AVAILABLE := "available"
const STATUS_ACTIVE := "active"
const STATUS_READY := "ready"
const STATUS_COMPLETED := "completed"

## Уровень героя; обновляется через on_level() или напрямую координатором.
var player_level: int = 1

var _npcs: Dictionary = {}        # npc_id -> словарь NPC
var _chains: Dictionary = {}      # chain_id -> словарь цепочки
var _quests: Dictionary = {}      # quest_id -> словарь квеста
var _quest_order: Array[String] = []  # quest_id в порядке базы
var _state: Dictionary = {}       # quest_id -> {status, progress} (active/ready/completed)
var _highest_tower_floor: int = 0
var _max_enhance_level: int = 0
var _daily_date: String = ""      # "YYYY-MM-DD" последнего сброса ежедневных цепочек


# ---------------------------------------------------------------------------
# Загрузка данных
# ---------------------------------------------------------------------------

## Разобрать текст JSON-базы в конверте {version, count, data[, chains]};
## вернуть весь конверт или {} при ошибке формата.
static func parse_database(json_text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(json_text)
	if parsed is Dictionary and (parsed as Dictionary).get("data") is Array:
		return parsed
	return {}


## Загрузить базы из текстов JSON. Возвращает true, если обе базы валидны
## и содержат хотя бы одного NPC и один квест. Состояние прогресса не трогает.
func load_data(npcs_json_text: String, quest_chains_json_text: String) -> bool:
	var npcs_db := parse_database(npcs_json_text)
	var quests_db := parse_database(quest_chains_json_text)
	if npcs_db.is_empty() or quests_db.is_empty():
		return false
	_npcs.clear()
	_chains.clear()
	_quests.clear()
	_quest_order.clear()
	for raw: Variant in _get_array(npcs_db, "data"):
		if raw is Dictionary:
			_npcs[str((raw as Dictionary).get("id", ""))] = raw
	for raw: Variant in _get_array(quests_db, "chains"):
		if raw is Dictionary:
			_chains[str((raw as Dictionary).get("id", ""))] = raw
	for raw: Variant in _get_array(quests_db, "data"):
		if raw is Dictionary:
			var quest_id := str((raw as Dictionary).get("id", ""))
			_quests[quest_id] = raw
			_quest_order.append(quest_id)
	return not _npcs.is_empty() and not _quests.is_empty()


## Загрузить базы из файлов проекта (по умолчанию database/npcs.json и
## database/quest_chains.json).
func load_from_files(npcs_path: String = NPCS_PATH,
		quest_chains_path: String = QUEST_CHAINS_PATH) -> bool:
	if not FileAccess.file_exists(npcs_path) \
			or not FileAccess.file_exists(quest_chains_path):
		return false
	return load_data(FileAccess.get_file_as_string(npcs_path),
		FileAccess.get_file_as_string(quest_chains_path))


func is_loaded() -> bool:
	return not _quests.is_empty()


# ---------------------------------------------------------------------------
# Доступ к данным NPC и квестов
# ---------------------------------------------------------------------------

## Словарь NPC по id; {} если не найден.
func npc(npc_id: String) -> Dictionary:
	return _get_dict(_npcs, npc_id)


## Все NPC региона (в порядке базы).
func npcs_in_region(region_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for npc_id: String in _npcs:
		var entry: Dictionary = _npcs[npc_id]
		if str(entry.get("region_id", "")) == region_id:
			out.append(entry)
	return out


## Реплики NPC (dialogue_ru); [] если NPC не найден.
func npc_dialogue(npc_id: String) -> Array:
	return _get_array(npc(npc_id), "dialogue_ru")


## Словарь квеста по id; {} если не найден.
func quest(quest_id: String) -> Dictionary:
	return _get_dict(_quests, quest_id)


## Словарь цепочки по id; {} если не найдена.
func chain(chain_id: String) -> Dictionary:
	return _get_dict(_chains, chain_id)


## Квесты цепочки по возрастанию chain_order.
func quests_in_chain(chain_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for quest_id: String in _quest_order:
		var entry: Dictionary = _quests[quest_id]
		if str(entry.get("chain_id", "")) == chain_id:
			out.append(entry)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _get_int(a, "chain_order", 0) < _get_int(b, "chain_order", 0))
	return out


# ---------------------------------------------------------------------------
# Статусы и принятие квестов
# ---------------------------------------------------------------------------

## Текущий статус квеста: locked/available/active/ready/completed.
## Несуществующий квест — locked.
func status(quest_id: String) -> String:
	var entry := quest(quest_id)
	if entry.is_empty():
		return STATUS_LOCKED
	var stored := _get_dict(_state, quest_id)
	if not stored.is_empty():
		return str(stored.get("status", STATUS_ACTIVE))
	# Не начат: доступен, если первый в цепочке или предыдущий сдан,
	# и хватает уровня.
	if player_level < _get_int(entry, "required_level", 1):
		return STATUS_LOCKED
	var order := _get_int(entry, "chain_order", 1)
	if order <= 1:
		return STATUS_AVAILABLE
	for other: Dictionary in quests_in_chain(str(entry.get("chain_id", ""))):
		if _get_int(other, "chain_order", 0) == order - 1:
			return STATUS_AVAILABLE \
				if status(str(other.get("id", ""))) == STATUS_COMPLETED \
				else STATUS_LOCKED
	return STATUS_LOCKED


func can_accept(quest_id: String) -> bool:
	return status(quest_id) == STATUS_AVAILABLE


## Принять квест (available -> active). Абсолютная цель (level/tower/
## enhance), порог которой уже взят, сразу переводит квест в ready.
func accept(quest_id: String) -> bool:
	if not can_accept(quest_id):
		return false
	var entry := quest(quest_id)
	var progress := _absolute_progress(entry)
	var target := maxi(1, _get_int(entry, "target_count", 1))
	_state[quest_id] = {
		"status": STATUS_READY if progress >= target else STATUS_ACTIVE,
		"progress": mini(progress, target),
	}
	return true


## Принять все доступные квесты (режим auto_quest). Возвращает принятые id.
func accept_all_available() -> Array[String]:
	var accepted: Array[String] = []
	for quest_id: String in _quest_order:
		if accept(quest_id):
			accepted.append(quest_id)
	return accepted


# ---------------------------------------------------------------------------
# Игровые события. Каждое возвращает массив изменений активных квестов:
# [{quest_id, status, progress, target_count}] — координатор по нему
# обновляет HUD и показывает тост при переходе в ready.
# ---------------------------------------------------------------------------

## Убийство обычных монстров. monster_id фильтрует квесты с target_id;
## пустой monster_id засчитывается всем. Также даёт трофеи collect-квестам
## без target_id.
func on_kill(count: int = 1, monster_id: String = "") -> Array[Dictionary]:
	var changes := _advance("kill", count, monster_id)
	changes.append_array(_advance("collect", count, monster_id, true))
	return changes


## Получение трофеев явным способом (дроп, обмен). item_id фильтрует
## квесты с target_id; пустой засчитывается всем collect-квестам.
func on_collect(count: int = 1, item_id: String = "") -> Array[Dictionary]:
	return _advance("collect", count, item_id)


## Победа над боссом: продвигает boss-, kill- и collect-квесты (без
## target_id). on_kill() для босса вызывать не нужно.
func on_boss(count: int = 1, boss_id: String = "") -> Array[Dictionary]:
	var changes := _advance("boss", count, boss_id)
	changes.append_array(_advance("kill", count, ""))
	changes.append_array(_advance("collect", count, "", true))
	return changes


## Полное прохождение подземелья. dungeon_id фильтрует квесты с
## target_id; пустой засчитывается всем dungeon-квестам.
func on_dungeon_clear(dungeon_id: String = "") -> Array[Dictionary]:
	return _advance("dungeon", 1, dungeon_id)


## Достигнут этаж Башни Вечности (абсолютная цель tower).
func on_tower_floor(floor: int) -> Array[Dictionary]:
	_highest_tower_floor = maxi(_highest_tower_floor, floor)
	return _advance_absolute("tower", _highest_tower_floor)


## Попытка заточки: success и достигнутый уровень предмета new_level
## (абсолютная цель enhance — максимум по всем предметам).
func on_enhance(success: bool, new_level: int = 0) -> Array[Dictionary]:
	if success:
		_max_enhance_level = maxi(_max_enhance_level, new_level)
	return _advance_absolute("enhance", _max_enhance_level)


## Уровень героя изменился (или инициализация при загрузке).
func on_level(level: int) -> Array[Dictionary]:
	player_level = maxi(1, level)
	return _advance_absolute("level", player_level)


# ---------------------------------------------------------------------------
# Сдача квестов и награды
# ---------------------------------------------------------------------------

## Сдать готовый квест. Возвращает награды {quest_id, gold, crystals, xp,
## next_quest_id} для начисления через GameState.add_rewards(gold,
## crystals, xp); {} если квест не в статусе ready. Повторная сдача
## невозможна: квест переходит в completed.
func claim(quest_id: String) -> Dictionary:
	if status(quest_id) != STATUS_READY:
		return {}
	var entry := quest(quest_id)
	var rewards := _get_dict(entry, "rewards")
	_state[quest_id] = {
		"status": STATUS_COMPLETED,
		"progress": maxi(1, _get_int(entry, "target_count", 1)),
	}
	return {
		"quest_id": quest_id,
		"gold": maxi(0, _get_int(rewards, "gold", 0)),
		"crystals": maxi(0, _get_int(rewards, "crystals", 0)),
		"xp": maxi(0, _get_int(rewards, "xp", 0)),
		"next_quest_id": str(entry.get("next_quest_id", "")),
	}


## Сдать все готовые квесты; массив словарей наград как в claim().
func claim_all_ready() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for quest_id: String in _quest_order:
		var rewards := claim(quest_id)
		if not rewards.is_empty():
			out.append(rewards)
	return out


# ---------------------------------------------------------------------------
# Представления для UI
# ---------------------------------------------------------------------------

## Квест, дополненный состоянием: все поля базы плюс status, progress,
## npc_name_ru. {} если квест не найден.
func quest_view(quest_id: String) -> Dictionary:
	var entry := quest(quest_id)
	if entry.is_empty():
		return {}
	var view := entry.duplicate()
	view["status"] = status(quest_id)
	view["progress"] = _get_int(_get_dict(_state, quest_id), "progress", 0)
	view["npc_name_ru"] = str(npc(str(entry.get("npc_id", ""))).get("name_ru", ""))
	return view


## Представления квестов с заданным статусом (в порядке базы).
func quests_with_status(wanted_status: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for quest_id: String in _quest_order:
		if status(quest_id) == wanted_status:
			out.append(quest_view(quest_id))
	return out


func available_quests() -> Array[Dictionary]:
	return quests_with_status(STATUS_AVAILABLE)


func active_quests() -> Array[Dictionary]:
	return quests_with_status(STATUS_ACTIVE)


func ready_quests() -> Array[Dictionary]:
	return quests_with_status(STATUS_READY)


## Прогресс цепочки: {chain_id, completed, total, current_quest_id};
## current_quest_id — первый несданный квест, "" если цепочка пройдена.
func chain_progress(chain_id: String) -> Dictionary:
	var items := quests_in_chain(chain_id)
	var completed := 0
	var current := ""
	for entry: Dictionary in items:
		var quest_id := str(entry.get("id", ""))
		if status(quest_id) == STATUS_COMPLETED:
			completed += 1
		elif current.is_empty():
			current = quest_id
	return {
		"chain_id": chain_id,
		"completed": completed,
		"total": items.size(),
		"current_quest_id": current,
	}


# ---------------------------------------------------------------------------
# Ежедневные цепочки и сериализация
# ---------------------------------------------------------------------------

## Сбросить повторяемые (ежедневные) цепочки, если календарная дата
## сменилась. today — "YYYY-MM-DD" (Time.get_date_string_from_system()).
## Первый вызов только запоминает дату. Возвращает true при сбросе.
func reset_daily_if_needed(today: String) -> bool:
	if today.is_empty() or today == _daily_date:
		return false
	var first_call := _daily_date.is_empty()
	_daily_date = today
	if first_call:
		return false
	for chain_id: String in _chains:
		if bool((_chains[chain_id] as Dictionary).get("repeatable", false)):
			for entry: Dictionary in quests_in_chain(chain_id):
				_state.erase(str(entry.get("id", "")))
	return true


## Состояние для сейва (кладётся в GameState одним полем, напр.
## quests_state). Формат:
## {version, player_level, highest_tower_floor, max_enhance_level,
##  daily_date, quests: {quest_id: {status, progress}}}
## Сохраняются только начатые квесты; available/locked выводятся из данных.
func to_dict() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"player_level": player_level,
		"highest_tower_floor": _highest_tower_floor,
		"max_enhance_level": _max_enhance_level,
		"daily_date": _daily_date,
		"quests": _state.duplicate(true),
	}


## Восстановить состояние из to_dict(). Неизвестные квесты и статусы
## игнорируются, прогресс ограничивается целью квеста. Вызывать после
## load_data()/load_from_files().
func from_dict(data: Dictionary) -> void:
	player_level = maxi(1, _get_int(data, "player_level", 1))
	_highest_tower_floor = maxi(0, _get_int(data, "highest_tower_floor", 0))
	_max_enhance_level = maxi(0, _get_int(data, "max_enhance_level", 0))
	_daily_date = str(data.get("daily_date", ""))
	_state.clear()
	var saved := _get_dict(data, "quests")
	for quest_id: String in saved:
		var entry := quest(quest_id)
		var saved_state := _get_dict(saved, quest_id)
		if entry.is_empty() or saved_state.is_empty():
			continue
		var saved_status := str(saved_state.get("status", ""))
		if saved_status not in [STATUS_ACTIVE, STATUS_READY, STATUS_COMPLETED]:
			continue
		var target := maxi(1, _get_int(entry, "target_count", 1))
		_state[quest_id] = {
			"status": saved_status,
			"progress": clampi(_get_int(saved_state, "progress", 0), 0, target),
		}


# ---------------------------------------------------------------------------
# Внутренняя механика
# ---------------------------------------------------------------------------

## Текущее абсолютное значение цели квеста; 0 для счётчиковых целей.
func _absolute_progress(entry: Dictionary) -> int:
	match str(entry.get("objective_type", "")):
		"level":
			return player_level
		"tower":
			return _highest_tower_floor
		"enhance":
			return _max_enhance_level
	return 0


## Продвинуть активные квесты типа objective_type на count.
## only_without_target — пропускать квесты с непустым target_id
## (трофеи с обычных убийств не закрывают именные цели).
func _advance(objective_type: String, count: int, event_id: String,
		only_without_target: bool = false) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if count <= 0:
		return changes
	for quest_id: String in _quest_order:
		var stored := _get_dict(_state, quest_id)
		if stored.is_empty() or str(stored.get("status", "")) != STATUS_ACTIVE:
			continue
		var entry: Dictionary = _quests[quest_id]
		if str(entry.get("objective_type", "")) != objective_type:
			continue
		var target_id := str(entry.get("target_id", ""))
		if only_without_target and not target_id.is_empty():
			continue
		if not target_id.is_empty() and not event_id.is_empty() \
				and target_id != event_id:
			continue
		var target := maxi(1, _get_int(entry, "target_count", 1))
		var progress := mini(_get_int(stored, "progress", 0) + count, target)
		var new_status := STATUS_READY if progress >= target else STATUS_ACTIVE
		_state[quest_id] = {"status": new_status, "progress": progress}
		changes.append({
			"quest_id": quest_id,
			"status": new_status,
			"progress": progress,
			"target_count": target,
		})
	return changes


## Обновить активные квесты абсолютного типа по текущему значению.
func _advance_absolute(objective_type: String, value: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	for quest_id: String in _quest_order:
		var stored := _get_dict(_state, quest_id)
		if stored.is_empty() or str(stored.get("status", "")) != STATUS_ACTIVE:
			continue
		var entry: Dictionary = _quests[quest_id]
		if str(entry.get("objective_type", "")) != objective_type:
			continue
		var target := maxi(1, _get_int(entry, "target_count", 1))
		var progress := clampi(maxi(_get_int(stored, "progress", 0), value),
			0, target)
		var new_status := STATUS_READY if progress >= target else STATUS_ACTIVE
		_state[quest_id] = {"status": new_status, "progress": progress}
		changes.append({
			"quest_id": quest_id,
			"status": new_status,
			"progress": progress,
			"target_count": target,
		})
	return changes


# ---------------------------------------------------------------------------
# Внутренние помощники (JSON-числа в Godot приходят как float)
# ---------------------------------------------------------------------------

static func _get_int(dict: Dictionary, key: String, default_value: int) -> int:
	return int(dict.get(key, default_value))


static func _get_dict(dict: Dictionary, key: String) -> Dictionary:
	var value: Variant = dict.get(key, {})
	return value if value is Dictionary else {}


static func _get_array(dict: Dictionary, key: String) -> Array:
	var value: Variant = dict.get(key, [])
	return value if value is Array else []
