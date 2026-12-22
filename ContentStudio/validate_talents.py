#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LUNEX: ETERNAL KNIGHT — валидатор талантов/рун/артефактов/коллекций (P18/P19).

Отдельный валидатор рядом с validate_content.py и validate_dungeons.py:
проверяет GodotProject/database/{talents,runes,artifacts,collections}.json
против monsters.json / companions.json / classes.json / items.json /
dungeons.json — уникальность ID, минимумы объёма, ветки и цепочки требований
талантов (без циклов), слоты и сет-бонусы рун, активные эффекты артефактов,
ссылки записей коллекций, пороги/вехи и диапазоны бонусов.

Все бонусы — процентные пункты по общему словарю BONUS_KEYS (см.
gameplay/talents.gd). Печатает количества и итог PASS/FAIL.
Код выхода 0 = PASS, 1 = FAIL. Функцию validate(db_dir) можно подключить
из validate_content.py.
"""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
DEFAULT_DB = BASE_DIR / "GodotProject" / "database"

BONUS_KEYS = {
    "atk_pct", "hp_pct", "def_pct", "mp_pct", "crit_chance", "crit_damage",
    "attack_speed", "move_speed", "xp_gain", "gold_gain", "drop_rate",
    "lifesteal", "cooldown_reduction", "boss_damage", "damage_reduction",
    "hp_regen_pct", "healing_power",
}
MAX_BONUS_PCT = 30.0
RUNE_TYPES = {"attack", "defense", "utility"}
ARTIFACT_EFFECT_KINDS = {
    "damage_burst_pct_atk", "heal_pct_max_hp", "shield_pct_max_hp",
    "attack_speed_buff_pct", "lifesteal_buff_pct", "gold_burst",
    "cooldown_reset", "invulnerable_sec", "revive_pct_max_hp",
    "atk_crit_buff_pct",
}
ENTRY_KINDS = {"monster", "wing", "pet", "mount", "class"}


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


def _check_envelope(name, doc, data, errors):
    if not doc.get("version") or doc.get("schema_version") != 1:
        errors.append(f"{name}: нужны version и schema_version=1")
    if doc.get("count") != len(data):
        errors.append(f"{name}: count={doc.get('count')} != числу записей {len(data)}")


def _check_ids(name, rows, errors):
    ids = [r.get("id") for r in rows]
    if any(not i for i in ids) or len(ids) != len(set(ids)):
        errors.append(f"{name}: пустые или дублирующиеся ID")
    names = [r.get("name_ru") for r in rows]
    if any(not n for n in names) or len(names) != len(set(names)):
        errors.append(f"{name}: пустые или дублирующиеся name_ru")
    return set(ids)


def _check_bonuses(where, bonuses, errors, allow_empty=False):
    if not isinstance(bonuses, dict) or (not bonuses and not allow_empty):
        errors.append(f"{where}: бонусы должны быть непустым словарём")
        return
    for key, value in bonuses.items():
        if key not in BONUS_KEYS:
            errors.append(f"{where}: неизвестный ключ бонуса {key!r}")
        elif not isinstance(value, (int, float)) or not 0 < value <= MAX_BONUS_PCT:
            errors.append(f"{where}: бонус {key}={value} вне (0, {MAX_BONUS_PCT}]")


def _check_price(where, price, errors):
    if not isinstance(price, dict):
        errors.append(f"{where}: нет цены")
        return
    total = 0
    for currency in ("gold", "crystals", "astral_shards"):
        value = price.get(currency, 0)
        if not isinstance(value, (int, float)) or value < 0:
            errors.append(f"{where}: цена {currency}={value} < 0")
        total += value if isinstance(value, (int, float)) else 0
    if total <= 0:
        errors.append(f"{where}: цена полностью нулевая")


def _check_source(where, source, valid_refs, errors):
    if not isinstance(source, dict) or source.get("kind") not in ("dungeon", "tower"):
        errors.append(f"{where}: source.kind должен быть dungeon/tower")
    elif source.get("ref_id") not in valid_refs:
        errors.append(f"{where}: source.ref_id={source.get('ref_id')!r} не найден в dungeons.json")


def validate(db):
    """Вернуть (errors, stats) для баз P18/P19 в каталоге db."""
    errors = []
    talents_doc = _load(db, "talents.json", errors)
    runes_doc = _load(db, "runes.json", errors)
    artifacts_doc = _load(db, "artifacts.json", errors)
    collections_doc = _load(db, "collections.json", errors)
    monsters_doc = _load(db, "monsters.json", errors)
    companions_doc = _load(db, "companions.json", errors)
    classes_doc = _load(db, "classes.json", errors)
    items_doc = _load(db, "items.json", errors)
    dungeons_doc = _load(db, "dungeons.json", errors)
    if errors:
        return errors, {}

    talents = talents_doc.get("data", [])
    runes = runes_doc.get("data", [])
    artifacts = artifacts_doc.get("data", [])
    collections = collections_doc.get("data", [])
    for name, doc, data in (("talents.json", talents_doc, talents),
                            ("runes.json", runes_doc, runes),
                            ("artifacts.json", artifacts_doc, artifacts),
                            ("collections.json", collections_doc, collections)):
        _check_envelope(name, doc, data, errors)

    monster_ids = {m["id"] for m in monsters_doc.get("data", [])}
    companion_ids = {
        "wing": {x["id"] for x in companions_doc.get("data", {}).get("wings", [])},
        "pet": {x["id"] for x in companions_doc.get("data", {}).get("pets", [])},
        "mount": {x["id"] for x in companions_doc.get("data", {}).get("mounts", [])},
    }
    class_ids = {c["id"] for c in classes_doc.get("data", [])}
    rarities = {r["id"]: r for r in items_doc.get("rarities", [])}
    dungeon_data = dungeons_doc.get("data", {})
    source_refs = {d["id"] for d in dungeon_data.get("dungeons", [])}
    if dungeon_data.get("tower", {}).get("id"):
        source_refs.add(dungeon_data["tower"]["id"])

    # --- Таланты -----------------------------------------------------------
    if len(talents) < 24:
        errors.append(f"talents: {len(talents)} < минимума 24")
    talent_ids = _check_ids("talents", talents, errors)
    talent_by_id = {t["id"]: t for t in talents if t.get("id")}
    branches = Counter(t.get("branch") for t in talents)
    if len(branches) != 3 or min(branches.values(), default=0) < 8:
        errors.append(f"talents: нужны 3 ветки по >=8 талантов, есть {dict(branches)}")
    declared = {b.get("id") for b in talents_doc.get("branches", [])}
    if declared != set(branches):
        errors.append("talents: branches в метаданных не совпадают с ветками талантов")
    positions = set()
    for t in talents:
        where = f"talent {t.get('id')}"
        if not t.get("description_ru"):
            errors.append(f"{where}: нет description_ru")
        if not 1 <= t.get("max_rank", 0) <= 10:
            errors.append(f"{where}: max_rank={t.get('max_rank')} вне 1..10")
        if not 20 <= t.get("level_req", 0) <= 300:
            errors.append(f"{where}: level_req={t.get('level_req')} вне 20..300")
        _check_bonuses(where, t.get("bonus_per_rank"), errors)
        pos = t.get("position") or {}
        pos_key = (t.get("branch"), pos.get("column"), pos.get("row"))
        if pos_key in positions or pos.get("column") not in (0, 1, 2) \
                or not isinstance(pos.get("row"), int) or pos["row"] < 0:
            errors.append(f"{where}: некорректная/дублирующаяся position {pos}")
        positions.add(pos_key)
        req = t.get("requires")
        if req is not None:
            req_talent = talent_by_id.get(req.get("talent_id"))
            if req_talent is None:
                errors.append(f"{where}: requires {req.get('talent_id')!r} не существует")
            elif req_talent.get("branch") != t.get("branch"):
                errors.append(f"{where}: requires из другой ветки")
            elif not 1 <= req.get("rank", 0) <= req_talent.get("max_rank", 0):
                errors.append(f"{where}: requires.rank вне 1..max_rank требуемого таланта")
            elif req_talent.get("level_req", 0) > t.get("level_req", 0):
                errors.append(f"{where}: level_req меньше, чем у требуемого таланта")
    # Циклы в цепочках требований.
    for t in talents:
        seen, cur = set(), t
        while cur is not None and cur.get("requires"):
            nxt = cur["requires"].get("talent_id")
            if nxt in seen:
                errors.append(f"talent {t.get('id')}: цикл требований")
                break
            seen.add(nxt)
            cur = talent_by_id.get(nxt)
    total_ranks = sum(t.get("max_rank", 0) for t in talents)
    rule = talents_doc.get("points_rule", {})
    if rule.get("first_point_level") != 20 or rule.get("levels_per_point") != 2:
        errors.append("talents: points_rule должен совпадать с talents.gd (20, каждые 2)")
    points_at_300 = (300 - 20 + 2) // 2
    if not 0 < points_at_300 < total_ranks:
        errors.append(f"talents: очков на 300 уровне ({points_at_300}) должно быть "
                      f"меньше суммарных рангов ({total_ranks}), иначе нет выбора")
    respec = talents_doc.get("respec", {})
    if respec.get("base_cost_gold", 0) <= 0 or respec.get("cost_gold_per_spent_point", 0) <= 0:
        errors.append("talents: respec-цены должны быть положительными")

    # --- Руны --------------------------------------------------------------
    if len(runes) < 18:
        errors.append(f"runes: {len(runes)} < минимума 18")
    rune_ids = _check_ids("runes", runes, errors)
    elements = Counter(r.get("element") for r in runes)
    if len(elements) < 4:
        errors.append(f"runes: стихий {len(elements)} < 4")
    for r in runes:
        where = f"rune {r.get('id')}"
        if r.get("type") not in RUNE_TYPES or not r.get("element_ru") or not r.get("type_ru"):
            errors.append(f"{where}: некорректные type/element_ru/type_ru")
        rarity = rarities.get(r.get("rarity"))
        if rarity is None:
            errors.append(f"{where}: редкость {r.get('rarity')!r} не из items.json")
        elif r.get("rarity_ru") != rarity["name_ru"] or r.get("color") != rarity["color"]:
            errors.append(f"{where}: rarity_ru/color не совпадают с items.json")
        if not 50 <= r.get("level_req", 0) <= 300:
            errors.append(f"{where}: level_req={r.get('level_req')} вне 50..300")
        _check_bonuses(where, r.get("bonuses_pct"), errors)
        _check_price(where, r.get("price"), errors)
        _check_source(where, r.get("source"), source_refs, errors)
    slots = runes_doc.get("slots", [])
    slot_ids = [s.get("id") for s in slots]
    slot_levels = [s.get("unlock_level", 0) for s in slots]
    if len(slots) < 4 or len(slot_ids) != len(set(slot_ids)) \
            or slot_levels != sorted(slot_levels) or (slot_levels and slot_levels[0] < 50):
        errors.append("runes: слоты — >=4, уникальные id, unlock_level по возрастанию от 50")
    set_counts = [s.get("count", 0) for s in runes_doc.get("set_bonuses", [])]
    if not set_counts or set_counts != sorted(set_counts) \
            or max(set_counts, default=0) > len(slots):
        errors.append("runes: set_bonuses.count должны возрастать и не превышать число слотов")
    for s in runes_doc.get("set_bonuses", []):
        _check_bonuses(f"rune set x{s.get('count')}", s.get("bonuses_pct"), errors)

    # --- Артефакты ---------------------------------------------------------
    if len(artifacts) < 8:
        errors.append(f"artifacts: {len(artifacts)} < минимума 8")
    artifact_ids = _check_ids("artifacts", artifacts, errors)
    active_ids = []
    for a in artifacts:
        where = f"artifact {a.get('id')}"
        rarity = rarities.get(a.get("rarity"))
        if rarity is None:
            errors.append(f"{where}: редкость {a.get('rarity')!r} не из items.json")
        elif a.get("rarity_ru") != rarity["name_ru"] or a.get("color") != rarity["color"]:
            errors.append(f"{where}: rarity_ru/color не совпадают с items.json")
        if not 80 <= a.get("level_req", 0) <= 300:
            errors.append(f"{where}: level_req={a.get('level_req')} вне 80..300")
        _check_bonuses(where, a.get("passive_bonuses_pct"), errors)
        _check_price(where, a.get("price"), errors)
        _check_source(where, a.get("source"), source_refs, errors)
        active = a.get("active") or {}
        active_ids.append(active.get("id"))
        effect = active.get("effect") or {}
        if not active.get("id") or not active.get("name_ru") \
                or not active.get("description_ru"):
            errors.append(f"{where}: активный эффект без id/name_ru/description_ru")
        if effect.get("kind") not in ARTIFACT_EFFECT_KINDS:
            errors.append(f"{where}: неизвестный effect.kind {effect.get('kind')!r}")
        if not isinstance(effect.get("value"), (int, float)) or effect["value"] <= 0:
            errors.append(f"{where}: effect.value должен быть > 0")
        if not active.get("cooldown_sec", 0) > 0 or active.get("duration_sec", -1) < 0:
            errors.append(f"{where}: cooldown_sec > 0, duration_sec >= 0 обязательны")
    if len(active_ids) != len(set(active_ids)):
        errors.append("artifacts: дублирующиеся id активных эффектов")
    upgrade = artifacts_doc.get("upgrade", {})
    if upgrade.get("max_level") != 10 or upgrade.get("passive_bonus_per_level_pct", 0) <= 0 \
            or upgrade.get("active_value_per_level_pct", 0) <= 0 \
            or upgrade.get("cost_astral_shards_per_level", 0) <= 0:
        errors.append("artifacts: upgrade должен совпадать с talents.gd (max_level=10, положительные шаги/цена)")

    # --- Коллекции ---------------------------------------------------------
    if len(collections) < 10:
        errors.append(f"collections: {len(collections)} < минимума 10")
    collection_ids = _check_ids("collections", collections, errors)
    counter_keys = []
    for c in collections:
        where = f"collection {c.get('id')}"
        if not c.get("description_ru") or not c.get("category"):
            errors.append(f"{where}: нет description_ru/category")
        if c.get("aggregation") not in ("sum", "max"):
            errors.append(f"{where}: aggregation должна быть sum/max")
        if c.get("mode") == "entries":
            entries = c.get("entries") or []
            if len(entries) < 3:
                errors.append(f"{where}: entries-коллекции нужно >=3 записей")
            targets = [e.get("target_id") for e in entries]
            if len(targets) != len(set(targets)):
                errors.append(f"{where}: дублирующиеся target_id")
            for e in entries:
                kind, target = e.get("target_kind"), e.get("target_id")
                if kind not in ENTRY_KINDS:
                    errors.append(f"{where}: неизвестный target_kind {kind!r}")
                elif kind == "monster" and target not in monster_ids:
                    errors.append(f"{where}: монстр {target!r} не из monsters.json")
                elif kind in companion_ids and target not in companion_ids[kind]:
                    errors.append(f"{where}: {kind} {target!r} не из companions.json")
                elif kind == "class" and target not in class_ids:
                    errors.append(f"{where}: класс {target!r} не из classes.json")
                if not isinstance(e.get("required_count"), int) or e["required_count"] < 1:
                    errors.append(f"{where}: required_count записи {target} должен быть >=1")
                if not e.get("name_ru"):
                    errors.append(f"{where}: запись {target} без name_ru")
            milestone_at = [m.get("entries_completed", 0) for m in c.get("milestones", [])]
            if milestone_at != sorted(milestone_at) \
                    or any(not 1 <= m < len(entries) for m in milestone_at):
                errors.append(f"{where}: вехи должны возрастать и быть < числа записей")
            for m in c.get("milestones", []):
                _check_bonuses(f"{where} milestone", m.get("bonuses_pct"), errors)
                _check_reward(f"{where} milestone", m.get("reward"), errors)
            _check_bonuses(f"{where} completion", c.get("completion_bonuses_pct"), errors)
            _check_reward(f"{where} completion", c.get("completion_reward"), errors)
        elif c.get("mode") == "counter":
            if not c.get("counter_key"):
                errors.append(f"{where}: counter-коллекции нужен counter_key")
            counter_keys.append(c.get("counter_key"))
            thresholds = c.get("thresholds") or []
            counts = [t.get("count", 0) for t in thresholds]
            if len(thresholds) < 2 or counts != sorted(counts) \
                    or len(counts) != len(set(counts)) or (counts and counts[0] < 1):
                errors.append(f"{where}: пороги — >=2, строго возрастающие, от 1")
            for t in thresholds:
                _check_bonuses(f"{where} threshold {t.get('count')}",
                               t.get("bonuses_pct"), errors)
                _check_reward(f"{where} threshold {t.get('count')}",
                              t.get("reward"), errors)
        else:
            errors.append(f"{where}: mode должен быть entries/counter")
    if len(counter_keys) != len(set(counter_keys)):
        errors.append("collections: дублирующиеся counter_key")

    # ID всех новых сущностей не пересекаются между файлами.
    all_ids = talent_ids | rune_ids | artifact_ids | collection_ids
    if len(all_ids) != len(talent_ids) + len(rune_ids) + len(artifact_ids) + len(collection_ids):
        errors.append("ID пересекаются между talents/runes/artifacts/collections")

    stats = {
        "talents": len(talents), "talent_branches": dict(branches),
        "talent_total_ranks": total_ranks, "talent_points_at_300": points_at_300,
        "runes": len(runes), "rune_elements": dict(elements),
        "rune_slots": len(slots),
        "artifacts": len(artifacts),
        "collections": len(collections),
        "collection_modes": dict(Counter(c.get("mode") for c in collections)),
    }
    return errors, stats


def _check_reward(where, reward, errors):
    if not isinstance(reward, dict):
        errors.append(f"{where}: нет награды")
        return
    for currency in ("gold", "crystals"):
        value = reward.get(currency, 0)
        if not isinstance(value, (int, float)) or value < 0:
            errors.append(f"{where}: награда {currency}={value} < 0")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=DEFAULT_DB,
                        help="каталог database (по умолчанию GodotProject/database)")
    args = parser.parse_args(argv)
    errors, stats = validate(args.db)
    for key, value in stats.items():
        print(f"{key}: {value}")
    if errors:
        print(f"FAIL: {len(errors)} ошибок")
        for error in errors:
            print(f"  - {error}")
        return 1
    print("PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
