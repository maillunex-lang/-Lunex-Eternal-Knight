class_name GameState
extends RefCounted
## Локальный backend: состояние персонажа, транзакции наград, сохранения.
## UI не начисляет награды напрямую — только через этот API.

const SAVE_PATH := "user://lunex_save_%d.json"
const SAVE_VERSION := 1

var slot: int = 0
var hero_name: String = "Наследник"
var class_id: String = "paladin"
var level: int = 1
var xp: int = 0
var gold: int = 500
var crystals: int = 50
var astral_shards: int = 0
var soul_essence: int = 0
var kills: int = 0
var quest_index: int = 0
var quest_progress: int = 0
var region_index: int = 0
var auto_battle: bool = true
var auto_quest: bool = true
var last_seen_unix: int = 0
var afk_claimed_until: int = 0
var equipment: Dictionary = {}  # slot -> item dict
var inventory: Array = []
var enhance: Dictionary = {}  # slot -> +N
var fail_stacks: Dictionary = {}
var wing_index: int = -1
var pet_index: int = -1
var owned_wings: Array = []
var owned_pets: Array = []
var tower_floor: int = 1
var dungeon_clears: Dictionary = {}
var skill_levels: Array = [1, 1, 1, 1, 1]
var mount_index: int = -1
var owned_mounts: Array = []
var systems_state: Dictionary = {}  # P12/P14/P18/P19: квесты, ИИ-герои, таланты/руны, коллекции

func xp_for_level(lv: int) -> int:
	return int(80.0 * pow(float(lv), 1.55)) + lv * 40

func add_xp(amount: int) -> int:
	## Возвращает число полученных уровней.
	var gained := 0
	xp += amount
	while level < 300 and xp >= xp_for_level(level):
		xp -= xp_for_level(level)
		level += 1
		gained += 1
	return gained

func add_rewards(g: int, c: int, xp_amount: int) -> int:
	gold += g
	crystals += c
	return add_xp(xp_amount)

func spend_gold(amount: int) -> bool:
	if gold < amount:
		return false
	gold -= amount
	return true

## Заточка по GDD: шансы +1..+30, +10 п.п. за неудачу, без уничтожения.
func enhance_chance(target: int, stacks: int) -> float:
	var base := 1.0
	if target <= 5: base = 1.0
	elif target <= 10: base = 0.9
	elif target <= 15: base = 0.75
	elif target <= 20: base = 0.55
	elif target <= 25: base = 0.35
	elif target <= 29: base = 0.2
	else: base = 0.1
	return minf(1.0, base + 0.1 * float(stacks))

func try_enhance(slot_name: String, rng: RandomNumberGenerator) -> bool:
	var cur: int = int(enhance.get(slot_name, 0))
	if cur >= 30:
		return false
	var cost := 50 * (cur + 1) * (cur + 1)
	if not spend_gold(cost):
		return false
	var stacks: int = int(fail_stacks.get(slot_name, 0))
	if rng.randf() < enhance_chance(cur + 1, stacks):
		enhance[slot_name] = cur + 1
		fail_stacks[slot_name] = 0
		return true
	fail_stacks[slot_name] = stacks + 1
	return false

## AFK: максимум 24 ч, эффективность 70%, защита от повторной выдачи.
func afk_rewards(now_unix: int, gold_per_hour: int, xp_per_hour: int) -> Dictionary:
	var from: int = maxi(last_seen_unix, afk_claimed_until)
	var seconds: int = clampi(now_unix - from, 0, 24 * 3600)
	if seconds < 60:
		return {"gold": 0, "xp": 0, "seconds": 0}
	var hours := float(seconds) / 3600.0
	return {
		"gold": int(hours * float(gold_per_hour) * 0.7),
		"xp": int(hours * float(xp_per_hour) * 0.7),
		"seconds": seconds,
	}

func claim_afk(now_unix: int, gold_per_hour: int, xp_per_hour: int) -> Dictionary:
	var r := afk_rewards(now_unix, gold_per_hour, xp_per_hour)
	if int(r["seconds"]) > 0:
		afk_claimed_until = now_unix
		last_seen_unix = now_unix
		add_rewards(int(r["gold"]), 0, int(r["xp"]))
	return r

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION, "hero_name": hero_name, "class_id": class_id,
		"level": level, "xp": xp, "gold": gold, "crystals": crystals,
		"astral_shards": astral_shards, "soul_essence": soul_essence,
		"kills": kills, "quest_index": quest_index, "quest_progress": quest_progress,
		"region_index": region_index, "auto_battle": auto_battle, "auto_quest": auto_quest,
		"last_seen_unix": last_seen_unix, "afk_claimed_until": afk_claimed_until,
		"equipment": equipment, "inventory": inventory,
		"wing_index": wing_index, "pet_index": pet_index,
		"owned_wings": owned_wings, "owned_pets": owned_pets,
		"tower_floor": tower_floor, "dungeon_clears": dungeon_clears, "skill_levels": skill_levels, "mount_index": mount_index, "owned_mounts": owned_mounts,
		"enhance": enhance, "fail_stacks": fail_stacks, "systems_state": systems_state,
	}

func from_dict(d: Dictionary) -> void:
	hero_name = str(d.get("hero_name", hero_name))
	class_id = str(d.get("class_id", class_id))
	level = int(d.get("level", 1)); xp = int(d.get("xp", 0))
	gold = int(d.get("gold", 500)); crystals = int(d.get("crystals", 50))
	astral_shards = int(d.get("astral_shards", 0)); soul_essence = int(d.get("soul_essence", 0))
	kills = int(d.get("kills", 0)); quest_index = int(d.get("quest_index", 0))
	quest_progress = int(d.get("quest_progress", 0)); region_index = int(d.get("region_index", 0))
	auto_battle = bool(d.get("auto_battle", true)); auto_quest = bool(d.get("auto_quest", true))
	last_seen_unix = int(d.get("last_seen_unix", 0)); afk_claimed_until = int(d.get("afk_claimed_until", 0))
	equipment = d.get("equipment", {}); inventory = d.get("inventory", [])
	enhance = d.get("enhance", {}); fail_stacks = d.get("fail_stacks", {})
	wing_index = int(d.get("wing_index", -1)); pet_index = int(d.get("pet_index", -1))
	owned_wings = d.get("owned_wings", []); owned_pets = d.get("owned_pets", [])
	tower_floor = int(d.get("tower_floor", 1)); dungeon_clears = d.get("dungeon_clears", {})
	skill_levels = d.get("skill_levels", [1, 1, 1, 1, 1])
	mount_index = int(d.get("mount_index", -1)); owned_mounts = d.get("owned_mounts", [])
	systems_state = d.get("systems_state", {})

func save_game() -> bool:
	last_seen_unix = int(Time.get_unix_time_from_system())
	var path := SAVE_PATH % slot
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_dict()))
	f.close()
	# Атомарная замена + резервная копия.
	if FileAccess.file_exists(path):
		DirAccess.copy_absolute(path, path + ".bak")
	return DirAccess.rename_absolute(tmp, path) == OK

func load_game() -> bool:
	var path := SAVE_PATH % slot
	if not FileAccess.file_exists(path):
		return false
	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		from_dict(parsed)
		return true
	return false
