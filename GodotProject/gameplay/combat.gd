class_name Combat
extends RefCounted
## Формулы боя, независимые от рендера. 42 характеристики по GDD.

const PRIMARY_STATS := ["strength", "agility", "intellect", "endurance", "spirit", "luck"]
const SECONDARY_STATS := [
	"phys_atk", "mag_atk", "phys_def", "mag_def", "hp", "mp",
	"crit_chance", "crit_damage", "atk_speed", "move_speed", "accuracy", "evasion",
	"phys_penetration", "mag_penetration", "block_chance", "block_power",
	"lifesteal", "hp_regen", "mp_regen", "cooldown_reduction", "healing_power",
	"boss_damage", "monster_damage", "damage_reduction", "xp_bonus", "gold_bonus",
	"drop_bonus", "fire_damage", "ice_damage", "lightning_damage", "light_damage",
	"dark_damage", "element_resist", "control_resist", "summon_power", "effect_duration",
]

static func derive_stats(primary: Dictionary, level: int, equip_bonus: Dictionary) -> Dictionary:
	var s := {}
	var str_v := float(primary.get("strength", 10))
	var agi := float(primary.get("agility", 10))
	var int_v := float(primary.get("intellect", 10))
	var end_v := float(primary.get("endurance", 10))
	var spi := float(primary.get("spirit", 10))
	var luk := float(primary.get("luck", 10))
	s["phys_atk"] = 12.0 + str_v * 2.2 + level * 3.0
	s["mag_atk"] = 12.0 + int_v * 2.2 + level * 3.0
	s["phys_def"] = 4.0 + end_v * 0.9 + level * 1.2
	s["mag_def"] = 4.0 + spi * 0.9 + level * 1.2
	s["hp"] = 220.0 + end_v * 26.0 + level * 55.0
	s["mp"] = 90.0 + spi * 9.0 + level * 12.0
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
	for k in SECONDARY_STATS:
		if not s.has(k):
			s[k] = 0.0
	for k in equip_bonus:
		s[k] = float(s.get(k, 0.0)) + float(equip_bonus[k])
	return s

static func battle_power(stats: Dictionary) -> int:
	return int(float(stats["phys_atk"]) * 4.0 + float(stats["mag_atk"]) * 4.0
		+ float(stats["hp"]) * 0.6 + float(stats["phys_def"]) * 8.0
		+ float(stats["crit_chance"]) * 4000.0)

## Один удар. Возвращает {damage, crit, blocked, missed}.
static func strike(attacker: Dictionary, defender: Dictionary, mult: float,
		magic: bool, rng: RandomNumberGenerator) -> Dictionary:
	if rng.randf() > float(attacker.get("accuracy", 0.92)) - float(defender.get("evasion", 0.0)):
		return {"damage": 0, "crit": false, "blocked": false, "missed": true}
	var atk := float(attacker["mag_atk"] if magic else attacker["phys_atk"])
	var def := float(defender["mag_def"] if magic else defender["phys_def"])
	var pen := float(attacker.get("mag_penetration" if magic else "phys_penetration", 0.0))
	var effective_def := maxf(0.0, def - pen)
	var raw := atk * mult * rng.randf_range(0.9, 1.1)
	var dmg := raw * 100.0 / (100.0 + effective_def)
	var crit := rng.randf() < float(attacker.get("crit_chance", 0.05))
	if crit:
		dmg *= float(attacker.get("crit_damage", 1.6))
	var blocked := false
	if not crit and rng.randf() < float(defender.get("block_chance", 0.0)):
		blocked = true
		dmg *= 1.0 - float(defender.get("block_power", 0.4))
	dmg *= 1.0 - clampf(float(defender.get("damage_reduction", 0.0)), 0.0, 0.8)
	return {"damage": maxi(1, int(dmg)), "crit": crit, "blocked": blocked, "missed": false}

## Стихийные реакции GDD.
static func reaction(a: String, b: String) -> String:
	var pair := [a, b]
	pair.sort()
	match pair:
		["fire", "ice"]: return "explosion"      # взрыв
		["ice", "lightning"]: return "shatter"   # раскол/оглушение
		["fire", "wind"]: return "vortex"        # вихрь
		["dark", "light"]: return "rift"         # разлом
		["blood", "dark"]: return "absorb"       # поглощение
	return ""
