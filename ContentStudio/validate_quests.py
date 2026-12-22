#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LUNEX: ETERNAL KNIGHT — валидатор NPC и цепочек квестов (P12).

Отдельный валидатор рядом с validate_content.py / validate_dungeons.py:
проверяет GodotProject/database/npcs.json и quest_chains.json против
regions.json / dungeons.json — уникальность ID, покрытие всех регионов
NPC, роли и услуги, реплики, ссылки квестов на NPC/цепочки/следующий
квест, непрерывность chain_order, отсутствие циклов, диапазоны целей
по типам и диапазоны наград, покрытие категорий и типов целей.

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

MIN_NPCS = 12
MIN_QUESTS = 30
ROLES = {"blacksmith", "alchemist", "elder", "merchant", "mentor",
         "hunter", "priest", "guild_master", "enchanter", "collector",
         "innkeeper", "sage"}
SERVICES = {"shop", "enhance", "enchant", "alchemy", "heal", "quests",
            "guild", "storage", "training", "exchange", "repair", "blessing"}
CATEGORIES = {"story", "daily", "hunt", "dungeon", "tower", "enhance",
              "collect"}
# Диапазоны target_count по типам целей. tower/enhance/level — абсолютные
# пороги (этаж / заточка +N / уровень), остальные — счётчики событий.
TARGET_RANGES = {
    "kill": (1, 500),
    "boss": (1, 50),
    "collect": (1, 500),
    "dungeon": (1, 100),
    "tower": (1, 100),      # этажей в Башне Вечности — 100
    "enhance": (1, 30),     # заточка по GDD: +1..+30
    "level": (2, 300),      # max_level из progression.json
}
REWARD_RANGES = {"gold": (0, 100_000), "crystals": (0, 500),
                 "xp": (0, 200_000)}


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


def _check_envelope(name, envelope, errors):
    if not envelope:
        return []
    if envelope.get("schema_version") != 1:
        errors.append(f"{name}: schema_version != 1")
    data = envelope.get("data")
    if not isinstance(data, list):
        errors.append(f"{name}: data не список")
        return []
    if envelope.get("count") != len(data):
        errors.append(f"{name}: count={envelope.get('count')} != {len(data)}")
    return data


def validate(db_dir):
    """Вернуть (errors, stats) для баз в db_dir."""
    db = Path(db_dir)
    errors = []
    npcs = _check_envelope("npcs.json", _load(db, "npcs.json", errors), errors)
    chains_env = _load(db, "quest_chains.json", errors)
    quests = _check_envelope("quest_chains.json", chains_env, errors)
    chains = chains_env.get("chains", []) if isinstance(chains_env, dict) else []
    regions = _load(db, "regions.json", errors).get("data", [])
    dungeons_env = _load(db, "dungeons.json", errors)
    dungeon_ids = set()
    if isinstance(dungeons_env.get("data"), dict):
        dungeon_ids = {d.get("id")
                       for d in dungeons_env["data"].get("dungeons", [])}

    region_locations = {}
    for region in regions:
        region_locations[region.get("id")] = {
            loc.get("id") for loc in region.get("locations", [])}

    # --- NPC -------------------------------------------------------------
    if len(npcs) < MIN_NPCS:
        errors.append(f"NPC: {len(npcs)} < минимума {MIN_NPCS}")
    npc_ids = [n.get("id") for n in npcs]
    for npc_id, cnt in Counter(npc_ids).items():
        if cnt > 1:
            errors.append(f"NPC: дублирующийся id {npc_id}")
    npc_id_set = set(npc_ids)
    covered_regions, roles_seen = set(), set()
    for n in npcs:
        nid = n.get("id", "?")
        for field in ("name_ru", "role", "role_ru", "region_id",
                      "description_ru"):
            if not n.get(field):
                errors.append(f"NPC {nid}: пустое поле {field}")
        if n.get("role") not in ROLES:
            errors.append(f"NPC {nid}: неизвестная роль {n.get('role')}")
        roles_seen.add(n.get("role"))
        region_id = n.get("region_id")
        if region_id not in region_locations:
            errors.append(f"NPC {nid}: неизвестный регион {region_id}")
        else:
            covered_regions.add(region_id)
            if n.get("location_id") not in region_locations[region_id]:
                errors.append(f"NPC {nid}: локация {n.get('location_id')} "
                              f"не в регионе {region_id}")
        dialogue = n.get("dialogue_ru", [])
        if not (3 <= len(dialogue) <= 4) or not all(
                isinstance(s, str) and s.strip() for s in dialogue):
            errors.append(f"NPC {nid}: нужно 3-4 непустые реплики, "
                          f"есть {len(dialogue)}")
        services = n.get("services", [])
        service_ids = [s.get("id") for s in services if isinstance(s, dict)]
        if not service_ids:
            errors.append(f"NPC {nid}: нет услуг")
        for sid in service_ids:
            if sid not in SERVICES:
                errors.append(f"NPC {nid}: неизвестная услуга {sid}")
        if len(service_ids) != len(set(service_ids)):
            errors.append(f"NPC {nid}: дублирующиеся услуги")
    missing_regions = set(region_locations) - covered_regions
    if missing_regions:
        errors.append(f"NPC: нет NPC в регионах {sorted(missing_regions)}")
    if len(roles_seen) < 6:
        errors.append(f"NPC: ролей {len(roles_seen)} < 6")

    # --- Цепочки ---------------------------------------------------------
    chain_ids = [c.get("id") for c in chains]
    for chain_id, cnt in Counter(chain_ids).items():
        if cnt > 1:
            errors.append(f"цепочки: дублирующийся id {chain_id}")
    chain_by_id = {c.get("id"): c for c in chains}
    for c in chains:
        if c.get("category") not in CATEGORIES:
            errors.append(f"цепочка {c.get('id')}: неизвестная категория "
                          f"{c.get('category')}")
        if not c.get("name_ru") or not c.get("description_ru"):
            errors.append(f"цепочка {c.get('id')}: пустое название/описание")

    # --- Квесты ----------------------------------------------------------
    if len(quests) < MIN_QUESTS:
        errors.append(f"квесты: {len(quests)} < минимума {MIN_QUESTS}")
    quest_ids = [q.get("id") for q in quests]
    for quest_id, cnt in Counter(quest_ids).items():
        if cnt > 1:
            errors.append(f"квесты: дублирующийся id {quest_id}")
    quest_by_id = {q.get("id"): q for q in quests}
    types_seen, categories_seen = set(), set()
    for q in quests:
        qid = q.get("id", "?")
        for field in ("name_ru", "description_ru", "target_ru"):
            if not q.get(field):
                errors.append(f"квест {qid}: пустое поле {field}")
        if q.get("chain_id") not in chain_by_id:
            errors.append(f"квест {qid}: неизвестная цепочка "
                          f"{q.get('chain_id')}")
        if q.get("npc_id") not in npc_id_set:
            errors.append(f"квест {qid}: неизвестный NPC {q.get('npc_id')}")
        if q.get("category") not in CATEGORIES:
            errors.append(f"квест {qid}: неизвестная категория "
                          f"{q.get('category')}")
        categories_seen.add(q.get("category"))
        chain = chain_by_id.get(q.get("chain_id"), {})
        if chain and q.get("category") != chain.get("category"):
            errors.append(f"квест {qid}: категория не совпадает с цепочкой")
        otype = q.get("objective_type")
        types_seen.add(otype)
        if otype not in TARGET_RANGES:
            errors.append(f"квест {qid}: неизвестный тип цели {otype}")
        else:
            lo, hi = TARGET_RANGES[otype]
            target = q.get("target_count")
            if not isinstance(target, int) or not (lo <= target <= hi):
                errors.append(f"квест {qid}: target_count={target} вне "
                              f"диапазона {lo}..{hi} для {otype}")
        if otype == "dungeon" and q.get("target_id") \
                and q["target_id"] not in dungeon_ids:
            errors.append(f"квест {qid}: неизвестный данж {q['target_id']}")
        level = q.get("required_level")
        if not isinstance(level, int) or not (1 <= level <= 300):
            errors.append(f"квест {qid}: required_level={level} вне 1..300")
        rewards = q.get("rewards", {})
        for key, (lo, hi) in REWARD_RANGES.items():
            value = rewards.get(key)
            if not isinstance(value, int) or not (lo <= value <= hi):
                errors.append(f"квест {qid}: награда {key}={value} вне "
                              f"{lo}..{hi}")
        if all(rewards.get(k, 0) == 0 for k in REWARD_RANGES):
            errors.append(f"квест {qid}: все награды нулевые")
        nxt = q.get("next_quest_id", "")
        if nxt:
            if nxt not in quest_by_id:
                errors.append(f"квест {qid}: next_quest_id {nxt} не существует")
            elif quest_by_id[nxt].get("chain_id") != q.get("chain_id"):
                errors.append(f"квест {qid}: next_quest_id {nxt} из другой "
                              f"цепочки")

    # Структура каждой цепочки: order 1..N без разрывов, next по порядку,
    # quest_ids в метаданных совпадает, циклов нет.
    for chain_id, chain in chain_by_id.items():
        items = sorted((q for q in quests if q.get("chain_id") == chain_id),
                       key=lambda q: q.get("chain_order", 0))
        if not items:
            errors.append(f"цепочка {chain_id}: нет квестов")
            continue
        orders = [q.get("chain_order") for q in items]
        if orders != list(range(1, len(items) + 1)):
            errors.append(f"цепочка {chain_id}: chain_order {orders} "
                          f"не 1..{len(items)}")
        for i, q in enumerate(items):
            expected_next = items[i + 1]["id"] if i + 1 < len(items) else ""
            if q.get("next_quest_id", "") != expected_next:
                errors.append(f"квест {q.get('id')}: next_quest_id="
                              f"{q.get('next_quest_id')!r}, ожидался "
                              f"{expected_next!r}")
        if chain.get("quest_ids") != [q["id"] for q in items]:
            errors.append(f"цепочка {chain_id}: quest_ids не совпадает "
                          f"с порядком квестов")
        seen, cursor = set(), items[0]["id"]
        while cursor:
            if cursor in seen:
                errors.append(f"цепочка {chain_id}: цикл на {cursor}")
                break
            seen.add(cursor)
            cursor = quest_by_id.get(cursor, {}).get("next_quest_id", "")

    missing_types = set(TARGET_RANGES) - types_seen
    if missing_types:
        errors.append(f"квесты: нет типов целей {sorted(missing_types)}")
    missing_cats = CATEGORIES - categories_seen
    if missing_cats:
        errors.append(f"квесты: нет категорий {sorted(missing_cats)}")

    stats = {
        "npcs": len(npcs),
        "npc_regions": len(covered_regions),
        "npc_roles": len(roles_seen),
        "chains": len(chains),
        "quests": len(quests),
        "quest_types": len(types_seen & set(TARGET_RANGES)),
        "quest_categories": len(categories_seen & CATEGORIES),
    }
    return errors, stats


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Валидатор NPC и цепочек квестов LUNEX (P12)")
    ap.add_argument("--database-dir", type=Path, default=DEFAULT_DB)
    args = ap.parse_args(argv)
    errors, stats = validate(args.database_dir)
    print("=== LUNEX: ETERNAL KNIGHT — валидатор NPC и квестов (P12) ===")
    if stats:
        print(f"NPC: {stats['npcs']} (регионов покрыто: "
              f"{stats['npc_regions']}, ролей: {stats['npc_roles']})")
        print(f"Цепочек: {stats['chains']}, квестов: {stats['quests']} "
              f"(типов целей: {stats['quest_types']}, "
              f"категорий: {stats['quest_categories']})")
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
