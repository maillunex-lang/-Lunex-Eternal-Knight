#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LUNEX: ETERNAL KNIGHT — валидатор баз контента.

Проверяет: наличие файлов, уникальность ID, ссылки skills->classes,
quests->monsters/regions/locations/items, regions->world_boss,
monsters->regions, диапазоны уровней/шансов, обязательные количества.
Печатает фактические количества против целевых GDD и итог PASS/FAIL.
Код выхода 0 = PASS, 1 = FAIL. Целевые объёмы GDD сверх обязательных
минимумов задания показываются как WARN, а не FAIL.
"""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
DEFAULT_DB = BASE_DIR / "GodotProject" / "database"

# (ключ, подпись, минимум задания, цель GDD)
TARGETS = [
    ("classes", "Классы", 10, 10),
    ("skills", "Умения", 230, 230),
    ("regions", "Регионы", 10, 10),
    ("locations", "Локации", 30, 30),
    ("monsters", "Существа", 120, 430),
    ("items", "Шаблоны предметов", 300, 1500),
    ("affixes", "Аффиксы", 100, 100),
    ("quests", "Задания", 100, 700),
    ("wings", "Крылья", 20, 50),
    ("pets", "Питомцы", 20, 50),
    ("mounts", "Скакуны", 16, 40),
]
SHAPES = {"circle", "cone", "line", "chain", "projectile", "self"}
MONSTER_CATS = {"normal": 240, "elite": 60, "rare": 30,
                "field_boss": 30, "world_boss": 10, "dungeon_boss": 60}


def main(argv=None):
    ap = argparse.ArgumentParser(description="Валидатор контента LUNEX")
    ap.add_argument("--database-dir", type=Path, default=DEFAULT_DB)
    args = ap.parse_args(argv)
    db = args.database_dir
    errors, warnings = [], []

    def load(name):
        path = db / name
        if not path.exists():
            errors.append(f"нет файла {name}")
            return {}
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as e:
            errors.append(f"{name}: невалидный JSON ({e})")
            return {}

    files = {n: load(n) for n in
             ["classes.json", "skills.json", "regions.json", "monsters.json",
              "items.json", "affixes.json", "quests.json", "companions.json",
              "progression.json"]}
    for name, payload in files.items():
        if payload and not payload.get("version"):
            errors.append(f"{name}: нет поля version")

    classes = files["classes.json"].get("data", [])
    skills = files["skills.json"].get("data", [])
    regions = files["regions.json"].get("data", [])
    monsters = files["monsters.json"].get("data", [])
    items = files["items.json"].get("data", [])
    affixes = files["affixes.json"].get("data", [])
    quests = files["quests.json"].get("data", [])
    comp = files["companions.json"].get("data", {})
    wings, pets, mounts = comp.get("wings", []), comp.get("pets", []), comp.get("mounts", [])
    prog = files["progression.json"].get("data", {})
    locations = [loc for r in regions for loc in r.get("locations", [])]

    def check_unique(label, rows):
        ids = [r.get("id") for r in rows]
        if any(not i or not isinstance(i, str) for i in ids):
            errors.append(f"{label}: есть пустые/нестроковые ID")
        dup = [i for i, c in Counter(ids).items() if c > 1]
        if dup:
            errors.append(f"{label}: дубли ID {dup[:5]}")
        names = [r.get("name_ru") for r in rows]
        if any(not n for n in names):
            errors.append(f"{label}: есть записи без name_ru")
        return set(ids)

    class_ids = check_unique("classes", classes)
    check_unique("skills", skills)
    region_ids = check_unique("regions", regions)
    location_ids = check_unique("locations", locations)
    monster_ids = check_unique("monsters", monsters)
    item_ids = check_unique("items", items)
    check_unique("affixes", affixes)
    check_unique("quests", quests)
    check_unique("wings", wings)
    check_unique("pets", pets)
    check_unique("mounts", mounts)

    # классы: статы, рост, профессии 40/100/200/300, ресурс
    for c in classes:
        if len(c.get("base_stats", {})) != 6 or len(c.get("growth_per_level", {})) != 6:
            errors.append(f"class {c.get('id')}: нужно 6 первичных статов и рост")
        branches = c.get("professions", [])
        if len(branches) != 2 or any(
                [s["level"] for s in b.get("stages", [])] != [40, 100, 200, 300]
                for b in branches):
            errors.append(f"class {c.get('id')}: профессии должны быть 2 ветви × 40/100/200/300")
        if not c.get("resource", {}).get("name_ru") or not c.get("ultimate_ru"):
            errors.append(f"class {c.get('id')}: нет ресурса или ульты")

    # умения: ссылки, распределение 12/8/3, диапазоны
    per_class = Counter((s.get("class_id"), s.get("type")) for s in skills)
    for cid in class_ids:
        got = (per_class[(cid, "active")], per_class[(cid, "passive")],
               per_class[(cid, "ultimate")])
        if got != (12, 8, 3):
            errors.append(f"skills {cid}: распределение {got}, нужно (12, 8, 3)")
    for s in skills:
        if s.get("class_id") not in class_ids:
            errors.append(f"skill {s.get('id')}: битая ссылка class_id={s.get('class_id')}")
        if s.get("shape") not in SHAPES:
            errors.append(f"skill {s.get('id')}: недопустимая форма {s.get('shape')}")
        if not (1 <= s.get("unlock_level", 0) <= 300):
            errors.append(f"skill {s.get('id')}: unlock_level вне 1..300")
        if s.get("cooldown", -1) < 0 or s.get("mp_cost", -1) < 0 or s.get("damage_mult", -1) < 0:
            errors.append(f"skill {s.get('id')}: отрицательные cooldown/mp_cost/damage_mult")
        if not s.get("description_ru"):
            errors.append(f"skill {s.get('id')}: нет description_ru")

    # регионы: 3 локации, 16 чанков, споты, мировой босс, диапазоны уровней
    chunk_ids = []
    for r in regions:
        lo, hi = r.get("level_range", [0, 0])
        if not (1 <= lo < hi <= 300):
            errors.append(f"region {r.get('id')}: диапазон уровней {lo}-{hi}")
        if len(r.get("locations", [])) != 3:
            errors.append(f"region {r.get('id')}: нужно 3 локации")
        if r.get("world_boss_id") not in monster_ids:
            errors.append(f"region {r.get('id')}: битая ссылка world_boss_id")
        for loc in r.get("locations", []):
            if len(loc.get("chunks", [])) != 16:
                errors.append(f"location {loc.get('id')}: нужно 16 чанков")
            chunk_ids += loc.get("chunks", [])
            if not loc.get("spots"):
                errors.append(f"location {loc.get('id')}: нет спотов")
    if len(chunk_ids) != len(set(chunk_ids)):
        errors.append("chunks: дубли ID чанков")

    # монстры: ссылки, категории, диапазоны
    cat_counts = Counter(m.get("category") for m in monsters)
    for m in monsters:
        if m.get("region_id") not in region_ids:
            errors.append(f"monster {m.get('id')}: битая ссылка region_id")
        lo, hi = m.get("level_range", [0, 0])
        if not (1 <= lo <= hi <= 300):
            errors.append(f"monster {m.get('id')}: диапазон уровней {lo}-{hi}")
        if min(m.get("hp", 0), m.get("atk", 0), m.get("def", 0),
               m.get("xp", 0), m.get("gold", 0)) <= 0:
            errors.append(f"monster {m.get('id')}: неположительные hp/atk/def/xp/gold")
        if not m.get("loot_table_id") or not m.get("ai_type") or not m.get("element"):
            errors.append(f"monster {m.get('id')}: нет loot_table_id/ai_type/element")

    # предметы: метаданные 18/10/16, ссылки на слоты/редкости/оружие
    meta = files["items.json"]
    slot_ids = {s["id"] for s in meta.get("slots", [])}
    rarity_ids = {r["id"] for r in meta.get("rarities", [])}
    weapon_ids = {w["id"] for w in meta.get("weapon_types", [])}
    if len(slot_ids) != 18:
        errors.append(f"items: слотов {len(slot_ids)}, нужно 18")
    if len(rarity_ids) != 10 or any(not r.get("color") for r in meta.get("rarities", [])):
        errors.append("items: нужно 10 редкостей с цветами")
    if len(weapon_ids) != 16:
        errors.append(f"items: типов оружия {len(weapon_ids)}, нужно 16")
    for it in items:
        if it.get("slot") not in slot_ids or it.get("rarity") not in rarity_ids:
            errors.append(f"item {it.get('id')}: битый slot/rarity")
        if it.get("weapon_type") is not None and it["weapon_type"] not in weapon_ids:
            errors.append(f"item {it.get('id')}: битый weapon_type")
        if not (1 <= it.get("level_req", 0) <= 300):
            errors.append(f"item {it.get('id')}: level_req вне 1..300")

    # задания: ссылки target/region/location/item, типы
    valid_targets = monster_ids | region_ids | location_ids
    for q in quests:
        if q.get("type") not in ("kill", "collect", "explore", "talk"):
            errors.append(f"quest {q.get('id')}: недопустимый type {q.get('type')}")
        if q.get("target_id") not in valid_targets:
            errors.append(f"quest {q.get('id')}: битая ссылка target_id={q.get('target_id')}")
        if q.get("type") in ("kill", "collect") and q.get("target_id") not in monster_ids:
            errors.append(f"quest {q.get('id')}: kill/collect должен ссылаться на монстра")
        if q.get("region_id") not in region_ids or q.get("location_id") not in location_ids:
            errors.append(f"quest {q.get('id')}: битая ссылка region/location")
        if q.get("count", 0) < 1 or not (1 <= q.get("required_level", 0) <= 300):
            errors.append(f"quest {q.get('id')}: count/required_level вне диапазона")
        rew = q.get("rewards", {})
        if rew.get("xp", 0) <= 0 or rew.get("gold", 0) <= 0:
            errors.append(f"quest {q.get('id')}: неположительные награды")
        if rew.get("item_id") is not None and rew["item_id"] not in item_ids:
            errors.append(f"quest {q.get('id')}: битая ссылка rewards.item_id")

    # прогрессия
    if len(prog.get("xp_curve", [])) != 300:
        errors.append("progression: кривая опыта должна быть до 300")
    if len(prog.get("immortality_curve", [])) != 100:
        errors.append("progression: бессмертие должно быть до 100")
    unlock_levels = [u["level"] for u in prog.get("unlocks", [])]
    for lv in (1, 5, 10, 15, 20, 25, 30, 40, 50, 60, 70, 80, 100, 120, 150, 200, 250, 300):
        if lv not in unlock_levels:
            errors.append(f"progression: нет открытия на уровне {lv}")
    enh = prog.get("enhancement", [])
    if [e["plus"] for e in enh] != list(range(1, 31)):
        errors.append("progression: заточка должна быть +1..+30")
    chances = [e["success_chance_pct"] for e in enh]
    if any(not (0 < c <= 100) for c in chances) or chances != sorted(chances, reverse=True):
        errors.append("progression: шансы заточки вне 0..100 или не убывают")
    afk = prog.get("afk", {})
    if afk.get("max_offline_hours") != 24 or afk.get("efficiency_pct") != 70:
        errors.append("progression: AFK должен быть 24ч / 70%")

    # количества: минимумы = FAIL, цели GDD сверх минимумов = WARN
    actual = {"classes": len(classes), "skills": len(skills), "regions": len(regions),
              "locations": len(locations), "monsters": len(monsters),
              "items": len(items), "affixes": len(affixes), "quests": len(quests),
              "wings": len(wings), "pets": len(pets), "mounts": len(mounts)}
    print("=== LUNEX: ETERNAL KNIGHT — отчёт валидатора контента ===")
    print(f"{'Сущность':<24}{'Факт':>8}{'Минимум':>10}{'Цель GDD':>10}  Статус")
    for key, label, minimum, target in TARGETS:
        n = actual[key]
        status = "OK" if n >= target else "ниже цели GDD" if n >= minimum else "НИЖЕ МИНИМУМА"
        print(f"{label:<24}{n:>8}{minimum:>10}{target:>10}  {status}")
        if n < minimum:
            errors.append(f"{label}: {n} < минимума {minimum}")
        elif n < target:
            warnings.append(f"{label}: {n} из целевых {target} GDD (масштабируется генератором)")
    print("\nМонстры по категориям (факт / цель GDD):")
    for cat, target in MONSTER_CATS.items():
        print(f"  {cat:<14}{cat_counts.get(cat, 0):>5} / {target}")

    if warnings:
        print("\nПредупреждения (не блокируют PASS):")
        for w in warnings:
            print(f"  WARN: {w}")
    if errors:
        print(f"\nОшибки ({len(errors)}):")
        for e in errors[:50]:
            print(f"  FAIL: {e}")
        if len(errors) > 50:
            print(f"  ... и ещё {len(errors) - 50}")
        print("\nИТОГ: FAIL")
        return 1
    print("\nИТОГ: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
