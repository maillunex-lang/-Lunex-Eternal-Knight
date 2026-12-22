# Базы контента LUNEX: ETERNAL KNIGHT

Версия данных: **1.0.0** (schema_version 1), seed генератора: `20261222`.
Все файлы — JSON вида `{version, schema_version, seed, count, data}`, ID — уникальные строки.
Генерируются скриптом `../../GenerationTools/generate_content.py`, проверяются
`../../ContentStudio/validate_content.py`.

## Фактические количества

| Файл / сущность | Количество |
|---|---|
| `classes.json (классы)` | 10 |
| `skills.json (умения)` | 230 |
| `regions.json (регионы)` | 10 |
| `regions.json (локации)` | 30 |
| `monsters.json (существа)` | 430 |
| `items.json (шаблоны предметов)` | 300 |
| `affixes.json (аффиксы)` | 100 |
| `quests.json (задания)` | 100 |
| `companions.json (крылья)` | 20 |
| `companions.json (питомцы)` | 20 |
| `companions.json (скакуны)` | 16 |

## Схемы

- **classes.json** — 10 классов: `id, name_ru, gender, weapon_ru, elements[], ultimate_ru,
  resource{id,name_ru,max,regen_per_sec}, base_stats{str,agi,int,vit,spi,luk},
  growth_per_level{...}, professions[2 ветви × этапы 40/100/200/300]`.
- **skills.json** — 230 умений (12 активных + 8 пассивных + 3 ульты на класс):
  `id, class_id, name_ru, type, element, cooldown, mp_cost, damage_mult, radius,
  shape (circle/cone/line/chain/projectile/self), unlock_level, description_ru`.
- **regions.json** — 10 регионов × 3 локации; у локации 16 чанков (`chunks[]` с ID)
  и 4 спота фарма; `world_boss_id` ссылается на monsters.json.
- **monsters.json** — категории normal/elite/rare/field_boss/world_boss/dungeon_boss;
  `region_id, level_range, hp/atk/def + *_per_level, xp, gold, loot_table_id, ai_type, element`.
- **items.json** — шаблоны предметов; метаданные файла содержат 18 слотов, 10 редкостей
  с цветами и 16 типов оружия. **affixes.json** — 100 аффиксов (префиксы/суффиксы, тиры 1–10).
- **quests.json** — `category story/side/daily, type kill/collect/explore/talk, target_id`
  (монстр / локация / регион), `count, required_level, rewards{xp,gold,item_id}`.
- **companions.json** — `wings / pets / mounts` с редкостью, бонусами и уровнем открытия.
- **progression.json** — кривая опыта 1–300, бессмертие 1–100, открытия по уровням,
  заточка +1..+30 (шансы, бонусы, штрафы), AFK (24 ч, 70%).

## Масштабирование до целевых объёмов GDD

```bash
python3 ../../GenerationTools/generate_content.py \
    --items 1500 --quests 700 --wings 50 --pets 50 --mounts 40
python3 ../../ContentStudio/validate_content.py
```

Монстры уже в целевом объёме (430); `--monsters N` масштабирует с пропорциями категорий.
