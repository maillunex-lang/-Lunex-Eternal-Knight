#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LUNEX: ETERNAL KNIGHT — валидатор ИИ-героев-союзников (P14).

Отдельный валидатор рядом с validate_content.py / validate_dungeons.py:
проверяет GodotProject/database/ai_heroes.json против classes.json и
assets/ — уникальность ID, классы существуют, спрайты
class_<class_id>_0..4.png на месте, роли/редкости/стратегии из допустимых
множеств, диапазоны статов/роста/кулдаунов/цен, реплики, покрытие всех
четырёх ролей (танк/урон/лечение/контроль), минимум 8 героев.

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

MIN_HEROES = 8
ROLES = {"tank", "damage", "heal", "control"}
RARITIES = {"common", "uncommon", "rare", "epic", "legendary", "mythic",
            "ancient", "divine", "eternal", "primordial"}
TARGETING = {"nearest", "weakest", "boss_first"}
ABILITY_KINDS = {"damage", "heal", "taunt", "control", "shield"}
MULT_OF = {"phys_atk", "mag_atk", "healing_power"}
PRIMARY_STATS = ["strength", "agility", "intellect", "endurance", "spirit", "luck"]
REPLICA_EVENTS = ["hire", "battle_start", "ability", "low_hp", "victory", "idle"]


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


def _is_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def validate(db):
    """Вернуть (errors, stats) для ai_heroes.json в каталоге db."""
    errors = []
    classes_doc = _load(db, "classes.json", errors)
    heroes_doc = _load(db, "ai_heroes.json", errors)
    if errors:
        return errors, {}

    class_ids = {c.get("id") for c in classes_doc.get("data", [])}
    assets_dir = db.parent / "assets"

    if not heroes_doc.get("version") or heroes_doc.get("schema_version") != 1:
        errors.append("ai_heroes.json: нужны version и schema_version=1")
    heroes = heroes_doc.get("data", [])
    if not isinstance(heroes, list):
        return ["ai_heroes.json: data должен быть списком"], {}
    if heroes_doc.get("count") != len(heroes):
        errors.append(
            f"ai_heroes.json: count={heroes_doc.get('count')} != {len(heroes)} героев")
    if len(heroes) < MIN_HEROES:
        errors.append(f"ИИ-героев {len(heroes)}, нужно минимум {MIN_HEROES}")

    ids = [h.get("id") for h in heroes if isinstance(h, dict)]
    for hid, n in Counter(ids).items():
        if n > 1:
            errors.append(f"дублирующийся id героя: {hid}")
    ability_ids = []

    for h in heroes:
        if not isinstance(h, dict):
            errors.append(f"запись героя не словарь: {h!r}")
            continue
        hid = h.get("id", "?")
        for field in ("id", "name_ru", "class_id", "role", "rarity",
                      "unlock_level", "hire_cost_gold", "base_stats",
                      "growth_per_level", "ability", "replicas"):
            if field not in h:
                errors.append(f"{hid}: нет поля {field}")
        if h.get("role") not in ROLES:
            errors.append(f"{hid}: роль {h.get('role')!r} не из {sorted(ROLES)}")
        if h.get("rarity") not in RARITIES:
            errors.append(f"{hid}: редкость {h.get('rarity')!r} недопустима")
        if h.get("targeting") not in TARGETING:
            errors.append(f"{hid}: targeting {h.get('targeting')!r} недопустим")

        class_id = h.get("class_id")
        if class_id not in class_ids:
            errors.append(f"{hid}: класс {class_id!r} отсутствует в classes.json")
        else:
            for frame in range(5):
                sprite = assets_dir / f"class_{class_id}_{frame}.png"
                if not sprite.exists():
                    errors.append(f"{hid}: нет спрайта {sprite.name} в assets/")

        unlock = h.get("unlock_level")
        if not _is_num(unlock) or not 1 <= unlock <= 300:
            errors.append(f"{hid}: unlock_level вне 1..300: {unlock!r}")
        for cost_field in ("hire_cost_gold", "hire_cost_crystals"):
            cost = h.get(cost_field, 0)
            if not _is_num(cost) or cost < 0:
                errors.append(f"{hid}: {cost_field} должен быть >= 0: {cost!r}")

        for stats_field, lo, hi in (("base_stats", 1, 40),
                                    ("growth_per_level", 0, 6)):
            stats = h.get(stats_field, {})
            if not isinstance(stats, dict):
                errors.append(f"{hid}: {stats_field} должен быть словарём")
                continue
            for key in PRIMARY_STATS:
                v = stats.get(key)
                if not _is_num(v) or not lo <= v <= hi:
                    errors.append(
                        f"{hid}: {stats_field}.{key} вне {lo}..{hi}: {v!r}")

        for range_field in ("attack_range", "preferred_range", "kite_range"):
            v = h.get(range_field)
            if not _is_num(v) or not 0 <= v <= 800:
                errors.append(f"{hid}: {range_field} вне 0..800: {v!r}")
        retreat = h.get("retreat_hp_pct")
        if not _is_num(retreat) or not 0 <= retreat <= 0.6:
            errors.append(f"{hid}: retreat_hp_pct вне 0..0.6: {retreat!r}")

        ability = h.get("ability", {})
        if isinstance(ability, dict):
            ability_ids.append(ability.get("id"))
            if ability.get("kind") not in ABILITY_KINDS:
                errors.append(f"{hid}: ability.kind {ability.get('kind')!r} недопустим")
            if ability.get("mult_of") not in MULT_OF:
                errors.append(f"{hid}: ability.mult_of {ability.get('mult_of')!r} недопустим")
            cd = ability.get("cooldown_sec")
            if not _is_num(cd) or not 1 <= cd <= 60:
                errors.append(f"{hid}: ability.cooldown_sec вне 1..60: {cd!r}")
            mult = ability.get("mult")
            if not _is_num(mult) or not 0 <= mult <= 6:
                errors.append(f"{hid}: ability.mult вне 0..6: {mult!r}")
            radius = ability.get("radius")
            if not _is_num(radius) or not 0 <= radius <= 600:
                errors.append(f"{hid}: ability.radius вне 0..600: {radius!r}")
            if not ability.get("name_ru"):
                errors.append(f"{hid}: у умения нет name_ru")
        else:
            errors.append(f"{hid}: ability должен быть словарём")

        replicas = h.get("replicas", {})
        if isinstance(replicas, dict):
            for event in REPLICA_EVENTS:
                lines = replicas.get(event)
                if not isinstance(lines, list) or not lines \
                        or not all(isinstance(s, str) and s for s in lines):
                    errors.append(f"{hid}: replicas.{event} — нужны непустые строки")
        else:
            errors.append(f"{hid}: replicas должен быть словарём")

    for aid, n in Counter(ability_ids).items():
        if aid and n > 1:
            errors.append(f"дублирующийся id умения: {aid}")

    roles = Counter(h.get("role") for h in heroes if isinstance(h, dict))
    for role in sorted(ROLES):
        if roles.get(role, 0) < 1:
            errors.append(f"нет ИИ-героя роли {role}")

    stats = {
        "heroes": len(heroes),
        "roles": dict(roles),
        "classes_used": len({h.get("class_id") for h in heroes
                             if isinstance(h, dict)}),
        "rarities": dict(Counter(h.get("rarity") for h in heroes
                                 if isinstance(h, dict))),
    }
    return errors, stats


def main(argv=None):
    ap = argparse.ArgumentParser(description="Валидатор ИИ-героев LUNEX (P14)")
    ap.add_argument("--database-dir", type=Path, default=DEFAULT_DB)
    args = ap.parse_args(argv)
    errors, stats = validate(args.database_dir)
    print("=== LUNEX: ETERNAL KNIGHT — валидатор ИИ-героев-союзников (P14) ===")
    if stats:
        print(f"ИИ-героев: {stats['heroes']} (классов использовано: "
              f"{stats['classes_used']})")
        print(f"Роли: {stats['roles']}")
        print(f"Редкости: {stats['rarities']}")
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
