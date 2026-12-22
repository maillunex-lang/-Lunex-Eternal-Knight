#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LUNEX: ETERNAL KNIGHT — валидатор подземелий и Башни Вечности (P13).

Отдельный валидатор рядом с validate_content.py: проверяет
GodotProject/database/dungeons.json против regions.json / monsters.json /
items.json — уникальность ID, покрытие всех регионов, ссылки на боссов,
элиту, пулы монстров и локации, план этажей/волн, награды и шансы,
этажи башни 1..100 с боссом каждые 10 этажей и монотонный рост сложности.

Печатает количества и итог PASS/FAIL. Код выхода 0 = PASS, 1 = FAIL.
Функцию validate(db_dir) можно подключить из validate_content.py.
"""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
DEFAULT_DB = BASE_DIR / "GodotProject" / "database"


def _load(db, name, errors):
    path = db / name
    if not path.exists():
        errors.append(f"нет файла {name}")
        return {}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        errors.append(f"{name}: невалидный JSON ({e})")
        return {}


def validate(db):
    """Вернуть (errors, stats) для dungeons.json в каталоге db."""
    errors = []
    regions_doc = _load(db, "regions.json", errors)
    monsters_doc = _load(db, "monsters.json", errors)
    items_doc = _load(db, "items.json", errors)
    dungeons_doc = _load(db, "dungeons.json", errors)
    if errors:
        return errors, {}

    regions = regions_doc.get("data", [])
    monsters = monsters_doc.get("data", [])
    region_by_id = {r["id"]: r for r in regions}
    monster_by_id = {m["id"]: m for m in monsters}
    location_region = {loc["id"]: r["id"] for r in regions
                       for loc in r.get("locations", [])}
    rarity_ids = {r["id"] for r in items_doc.get("rarities", [])}

    if not dungeons_doc.get("version") or dungeons_doc.get("schema_version") != 1:
        errors.append("dungeons.json: нужны version и schema_version=1")
    data = dungeons_doc.get("data", {})
    dungeons = data.get("dungeons", [])
    tower = data.get("tower", {})
    if dungeons_doc.get("count") != len(dungeons):
        errors.append(f"dungeons.json: count={dungeons_doc.get('count')} "
                      f"!= числу данжей {len(dungeons)}")
    if len(dungeons) < 10:
        errors.append(f"dungeons: {len(dungeons)} < минимума 10")

    ids = [d.get("id") for d in dungeons]
    if any(not i for i in ids) or len(ids) != len(set(ids)):
        errors.append("dungeons: пустые или дублирующиеся ID")
    names = [d.get("name_ru") for d in dungeons]
    if any(not n for n in names) or len(names) != len(set(names)):
        errors.append("dungeons: пустые или дублирующиеся name_ru")

    # Покрытие: ровно один данж на каждый регион.
    per_region = Counter(d.get("region_id") for d in dungeons)
    for rid in region_by_id:
        if per_region.get(rid, 0) != 1:
            errors.append(f"dungeons: на регион {rid} приходится "
                          f"{per_region.get(rid, 0)} данжей, нужен 1")
    for rid in per_region:
        if rid not in region_by_id:
            errors.append(f"dungeons: битая ссылка region_id={rid}")

    def check_rewards(owner, rewards, crystals_required=True):
        if rewards.get("gold", 0) <= 0 or rewards.get("xp", 0) <= 0:
            errors.append(f"{owner}: неположительные rewards.gold/xp")
        crystals = rewards.get("crystals", 0)
        if crystals < 0 or (crystals_required and crystals <= 0):
            errors.append(f"{owner}: некорректные rewards.crystals={crystals}")
        if not (0 <= rewards.get("item_chance_pct", -1) <= 100):
            errors.append(f"{owner}: item_chance_pct вне 0..100")
        if rewards.get("item_rarity_min") not in rarity_ids:
            errors.append(f"{owner}: битая item_rarity_min="
                          f"{rewards.get('item_rarity_min')}")

    def check_monster(owner, mid, region_id=None, categories=None):
        monster = monster_by_id.get(mid)
        if monster is None:
            errors.append(f"{owner}: битая ссылка на монстра {mid}")
            return None
        if region_id is not None and monster.get("region_id") != region_id:
            errors.append(f"{owner}: монстр {mid} не из региона {region_id}")
        if categories is not None and monster.get("category") not in categories:
            errors.append(f"{owner}: монстр {mid} категории "
                          f"{monster.get('category')}, ожидалась {sorted(categories)}")
        return monster

    prev_level_req = 0
    total_waves_all = 0
    for d in sorted(dungeons, key=lambda x: x.get("chapter", 0)):
        did = d.get("id")
        region = region_by_id.get(d.get("region_id"), {})
        if d.get("element") != region.get("element") \
                or d.get("element_ru") != region.get("element_ru"):
            errors.append(f"dungeon {did}: element/element_ru не совпадает с регионом")
        if location_region.get(d.get("location_id")) != d.get("region_id"):
            errors.append(f"dungeon {did}: битая ссылка location_id={d.get('location_id')}")
        level_req, recommended = d.get("level_req", 0), d.get("recommended_level", 0)
        if not (1 <= level_req <= recommended <= 300):
            errors.append(f"dungeon {did}: уровни req={level_req} rec={recommended}")
        if level_req < prev_level_req:
            errors.append(f"dungeon {did}: level_req не монотонно растёт по главам")
        prev_level_req = level_req
        check_monster(f"dungeon {did} boss", d.get("boss_monster_id"),
                      d.get("region_id"), {"dungeon_boss"})
        check_monster(f"dungeon {did} elite", d.get("elite_monster_id"),
                      d.get("region_id"), {"elite"})
        if not d.get("monster_ids"):
            errors.append(f"dungeon {did}: пустой пул monster_ids")
        for mid in d.get("monster_ids", []):
            check_monster(f"dungeon {did} pool", mid, d.get("region_id"),
                          {"normal", "elite"})
        check_rewards(f"dungeon {did}", d.get("rewards", {}))
        if d.get("rewards", {}).get("first_clear_crystals", 0) <= 0:
            errors.append(f"dungeon {did}: нет first_clear_crystals")
        if d.get("daily_entries", 0) < 1 or d.get("stamina_cost", 0) < 1:
            errors.append(f"dungeon {did}: некорректные daily_entries/stamina_cost")
        scaling = d.get("scaling", {})
        if any(scaling.get(k, 0) <= 0 for k in
               ("hp_mult_per_floor", "atk_mult_per_floor", "boss_hp_mult")):
            errors.append(f"dungeon {did}: неположительные коэффициенты scaling")

        floors, waves_per_floor = d.get("floors", 0), d.get("waves_per_floor", 0)
        plan = d.get("floor_plan", [])
        if floors < 1 or waves_per_floor < 1 or len(plan) != floors:
            errors.append(f"dungeon {did}: floors={floors}, в плане {len(plan)} этажей")
        if d.get("total_waves") != floors * waves_per_floor:
            errors.append(f"dungeon {did}: total_waves != floors*waves_per_floor")
        global_wave = 0
        for floor_entry in plan:
            if floor_entry.get("floor") != plan.index(floor_entry) + 1:
                errors.append(f"dungeon {did}: этажи плана не по порядку")
            waves = floor_entry.get("waves", [])
            if len(waves) != waves_per_floor:
                errors.append(f"dungeon {did} этаж {floor_entry.get('floor')}: "
                              f"{len(waves)} волн вместо {waves_per_floor}")
            for wave in waves:
                global_wave += 1
                if wave.get("global_wave") != global_wave:
                    errors.append(f"dungeon {did}: global_wave не по порядку")
                if wave.get("monster_count", 0) < 1 or not wave.get("monster_ids"):
                    errors.append(f"dungeon {did} волна {global_wave}: нет монстров")
                for mid in wave.get("monster_ids", []):
                    check_monster(f"dungeon {did} волна {global_wave}", mid,
                                  d.get("region_id"))
                is_last = global_wave == d.get("total_waves")
                if bool(wave.get("is_boss_wave")) != is_last:
                    errors.append(f"dungeon {did} волна {global_wave}: "
                                  "is_boss_wave только на финальной волне")
                if is_last and wave.get("monster_ids") != [d.get("boss_monster_id")]:
                    errors.append(f"dungeon {did}: финальная волна должна быть боссом")
        total_waves_all += global_wave

    # --- Башня Вечности ---
    tower_floors = tower.get("floors", [])
    if tower.get("id") != "tower_eternity" or not tower.get("name_ru"):
        errors.append("tower: нужны id=tower_eternity и name_ru")
    if not (1 <= tower.get("level_req", 0) <= 300):
        errors.append(f"tower: level_req={tower.get('level_req')} вне 1..300")
    if tower.get("floors_total") != 100 or len(tower_floors) != 100:
        errors.append(f"tower: этажей {len(tower_floors)}, нужно ровно 100")
    if tower.get("boss_every_floors") != 10:
        errors.append("tower: boss_every_floors должен быть 10")
    if dungeons_doc.get("tower_floors_count") != len(tower_floors):
        errors.append("dungeons.json: tower_floors_count не совпадает с башней")

    boss_floors = []
    prev = {"recommended_level": 0, "hp_mult": 0.0, "atk_mult": 0.0,
            "def_mult": 0.0, "difficulty_mult": 0.0}
    for i, entry in enumerate(tower_floors, start=1):
        owner = f"tower этаж {i}"
        if entry.get("floor") != i:
            errors.append(f"{owner}: floor={entry.get('floor')}, этажи не 1..100 по порядку")
        region = region_by_id.get(entry.get("region_id"))
        if region is None:
            errors.append(f"{owner}: битая ссылка region_id={entry.get('region_id')}")
        elif entry.get("element") != region.get("element") \
                or entry.get("element_ru") != region.get("element_ru"):
            errors.append(f"{owner}: element/element_ru не совпадает с регионом")
        for key in prev:
            if entry.get(key, 0) < prev[key]:
                errors.append(f"{owner}: {key} не монотонно растёт")
            prev[key] = entry.get(key, 0)
        if not (1 <= entry.get("recommended_level", 0) <= 300) \
                or entry.get("monster_level") != entry.get("recommended_level"):
            errors.append(f"{owner}: некорректные recommended/monster level")
        if not entry.get("monster_ids") or entry.get("monster_count", 0) < 1:
            errors.append(f"{owner}: нет монстров")
        for mid in entry.get("monster_ids", []):
            check_monster(owner, mid, entry.get("region_id"), {"normal"})
        check_rewards(owner, entry.get("rewards", {}), crystals_required=False)
        is_boss = bool(entry.get("is_boss_floor"))
        if is_boss != (i % 10 == 0):
            errors.append(f"{owner}: is_boss_floor должен быть каждые 10 этажей")
        if is_boss:
            boss_floors.append(i)
            check_monster(f"{owner} boss", entry.get("boss_monster_id"),
                          entry.get("region_id"), {"dungeon_boss", "world_boss"})
        elif entry.get("boss_monster_id") is not None:
            errors.append(f"{owner}: boss_monster_id только на боссовых этажах")

    stats = {
        "dungeons": len(dungeons),
        "regions_covered": len([r for r in per_region if r in region_by_id]),
        "dungeon_waves": total_waves_all,
        "tower_floors": len(tower_floors),
        "tower_boss_floors": boss_floors,
    }
    return errors, stats


def main(argv=None):
    ap = argparse.ArgumentParser(description="Валидатор подземелий и башни LUNEX (P13)")
    ap.add_argument("--database-dir", type=Path, default=DEFAULT_DB)
    args = ap.parse_args(argv)
    errors, stats = validate(args.database_dir)
    print("=== LUNEX: ETERNAL KNIGHT — валидатор подземелий и Башни Вечности (P13) ===")
    if stats:
        print(f"Подземелий: {stats['dungeons']} "
              f"(регионов покрыто: {stats['regions_covered']}, "
              f"волн суммарно: {stats['dungeon_waves']})")
        print(f"Башня Вечности: этажей {stats['tower_floors']}, "
              f"боссовые этажи: {stats['tower_boss_floors']}")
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
