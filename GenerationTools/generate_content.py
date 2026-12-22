#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
LUNEX: ETERNAL KNIGHT — генератор версионируемого контента (JSON-базы).

Детерминированный: один и тот же seed + параметры => байт-в-байт те же файлы
(без временных меток). По умолчанию генерирует объёмы из задания; целевые
объёмы GDD достигаются параметрами CLI, например:

    python3 generate_content.py --items 1500 --quests 700 \
        --wings 50 --pets 50 --mounts 40

Монстры по умолчанию уже генерируются в целевом объёме GDD (430);
--monsters масштабирует общее число с сохранением пропорций категорий.
"""
import argparse
import json
import random
import sys
from pathlib import Path

VERSION = "1.0.0"
SCHEMA_VERSION = 1
DEFAULT_SEED = 20261222

BASE_DIR = Path(__file__).resolve().parent.parent
DEFAULT_OUT = BASE_DIR / "GodotProject" / "database"

ELEMENTS_RU = {
    "light": "Свет", "blood": "Кровь", "shadow": "Тень", "nature": "Природа",
    "fire": "Огонь", "ice": "Лёд", "lightning": "Молния", "death": "Смерть",
    "healing": "Лечение", "flame": "Пламя", "wind": "Ветер",
    "gravity": "Гравитация", "earth": "Земля", "water": "Вода",
    "poison": "Яд", "arcane": "Тайная магия", "physical": "Физический",
}

# ---------------------------------------------------------------- классы
# (id, имя, пол, оружие, стихии, ульта, ресурс(id,имя), роль, описание,
#  базовые статы str/agi/int/vit/spi/luk, рост за уровень, ветви профессий)
CLASSES = [
    ("paladin", "Паладин", "male", "Меч и щит", ["light"], "Небесный меч",
     ("faith", "Вера"), "Танк / поддержка",
     "Рыцарь рассвета, чья вера превращает щит в стену света, а меч — в приговор тьме.",
     (16, 8, 10, 18, 14, 8), (2.6, 0.9, 1.4, 3.2, 2.0, 0.7),
     [("Хранитель рассвета", "Рыцарь света", "Паладин небес", "Вечный хранитель"),
      ("Каратель", "Инквизитор", "Судья богов", "Архангел возмездия")]),
    ("berserk", "Берсерк", "male", "Двуручный меч", ["blood", "fire"], "Огненный титан",
     ("rage", "Ярость"), "Боец ближнего боя",
     "Воин, который питается собственной болью: чем ближе смерть, тем страшнее его клинок.",
     (20, 10, 4, 16, 6, 10), (3.4, 1.2, 0.5, 2.8, 0.7, 1.0),
     [("Разрушитель", "Мясник битв", "Владыка резни", "Аватар войны"),
      ("Кровавый воин", "Пожиратель боли", "Титан крови", "Бессмертный берсерк")]),
    ("assassin", "Ассасин", "male", "Парные кинжалы", ["shadow", "poison"], "Теневые копии",
     ("energy", "Энергия"), "Убийца / взрывной урон",
     "Тень, которая успевает нанести десять ударов раньше, чем жертва заметит первый.",
     (12, 20, 8, 10, 6, 16), (1.8, 3.4, 1.0, 1.6, 0.7, 2.2),
     [("Тень", "Ночной клинок", "Мастер теней", "Живая тьма"),
      ("Отравитель", "Алхимик смерти", "Владыка ядов", "Чума в человеческом облике")]),
    ("ranger", "Следопыт", "female", "Лук", ["nature", "wind"], "Буря стрел",
     ("focus", "Концентрация"), "Стрелок / контроль",
     "Охотница изумрудных лесов: её стрелы находят цель сквозь листву, туман и время.",
     (10, 19, 9, 11, 12, 13), (1.4, 3.1, 1.1, 1.8, 1.6, 1.8),
     [("Охотница", "Снайпер зари", "Соколиный глаз", "Легенда дальних земель"),
      ("Хранительница леса", "Друид-лучница", "Голос природы", "Мать дикой чащи")]),
    ("elemental_mage", "Маг стихий", "male", "Посох", ["fire", "ice", "lightning"], "Катаклизм",
     ("mana", "Мана"), "Маг урона по площади",
     "Повелитель трёх стихий: пламя, стужа и гроза повинуются одному взмаху посоха.",
     (6, 9, 21, 10, 15, 9), (0.7, 1.0, 3.6, 1.6, 2.2, 0.9),
     [("Пиромант", "Повелитель пламени", "Архимаг огня", "Живое солнце"),
      ("Громовержец", "Владыка бури", "Архимаг стихий", "Сердце катаклизма")]),
    ("necromancer", "Некромант", "male", "Коса", ["death", "shadow"], "Армия нежити",
     ("souls", "Души"), "Призыватель",
     "Жнец, для которого кладбище — не конец пути, а начало войска.",
     (8, 8, 20, 11, 16, 7), (0.9, 0.9, 3.3, 1.8, 2.4, 0.7),
     [("Призыватель нежити", "Владыка склепов", "Король мёртвых", "Император вечной ночи"),
      ("Жнец душ", "Пожиратель жизней", "Судья загробного мира", "Сама Смерть")]),
    ("priest", "Жрец", "female", "Скипетр", ["light", "healing"], "Небесный ангел",
     ("mana", "Мана"), "Целитель / поддержка",
     "Служительница света, чья молитва поднимает павших и испепеляет нежить.",
     (7, 9, 16, 12, 20, 10), (0.8, 1.0, 2.4, 2.0, 3.4, 1.0),
     [("Целительница", "Хранительница жизни", "Святая мать", "Живая благодать"),
      ("Экзорцистка", "Карающая длань", "Гнев небес", "Ангел суда")]),
    ("dragon_knight", "Рыцарь дракона", "male", "Копьё", ["flame", "fire"], "Призыв дракона",
     ("dragon_blood", "Кровь дракона"), "Боец / призыватель",
     "Воин с драконьей кровью в жилах: его копьё дышит пламенем древнего прародителя.",
     (18, 11, 10, 15, 9, 11), (3.0, 1.4, 1.4, 2.6, 1.1, 1.2),
     [("Драконий всадник", "Повелитель неба", "Наследник прародителя", "Живой дракон"),
      ("Пожиратель пламени", "Сердце вулкана", "Владыка пепла", "Вечное пламя")]),
    ("blade_dancer", "Танцор клинков", "female", "Парные мечи", ["wind", "physical"], "Вихрь клинков",
     ("rhythm", "Ритм"), "Боец ближнего боя / скорость",
     "Её бой — танец, в котором каждый пируэт заканчивается вспышкой двух клинков.",
     (13, 20, 7, 11, 10, 14), (1.9, 3.3, 0.9, 1.8, 1.3, 1.9),
     [("Танцовщица ветра", "Гроза клинков", "Мастерица вихря", "Богиня танца смерти"),
      ("Дуэлянтка", "Королева арены", "Недосягаемая", "Легенда тысячи дуэлей")]),
    ("astral_mage", "Астральный маг", "female", "Сферы", ["gravity", "arcane"], "Чёрная дыра",
     ("starlight", "Звёздный свет"), "Маг контроля / урон",
     "Читает судьбу по звёздам и сгибает само пространство вокруг своих сфер.",
     (6, 11, 20, 10, 16, 12), (0.7, 1.3, 3.4, 1.6, 2.4, 1.4),
     [("Астральная странница", "Звездочёт судьбы", "Владычица созвездий", "Хранительница вечности"),
      ("Повелительница гравитации", "Архитектор пространства", "Мать чёрных дыр", "Сердце вселенной")]),
]
STAT_KEYS = ["str", "agi", "int", "vit", "spi", "luk"]
STAT_RU = {"str": "Сила", "agi": "Ловкость", "int": "Интеллект",
           "vit": "Выносливость", "spi": "Дух", "luk": "Удача"}

# --------------------------------------------------------------- умения
# На класс: 12 активных | 8 пассивных | 3 ульты (первая ульта — из GDD).
SKILL_NAMES = {
    "paladin": (
        "Удар рассвета|Щит праведника|Карающий свет|Священный рывок|Молот правосудия|Аура возмездия|Клинок зари|Небесный приговор|Круг освящения|Вспышка веры|Стойкость мученика|Луч очищения",
        "Благословение света|Несокрушимая воля|Священная броня|Милость небес|Праведный гнев|Свет во тьме|Обет защитника|Сияние души",
        "Небесный меч|Суд семи небес|Аватар рассвета"),
    "berserk": (
        "Кровавый размах|Яростный натиск|Раскол земли|Клич войны|Казнь|Вихрь стали|Жажда крови|Сокрушающий удар|Кровавый рывок|Безумие битвы|Разлом брони|Последний вздох",
        "Кипящая кровь|Презрение к боли|Жажда убийства|Неудержимость|Кожа титана|Гнев предков|Кровь за кровь|Сердце вулкана",
        "Огненный титан|Кровавый апокалипсис|Гнев первобытного бога"),
    "assassin": (
        "Удар из тени|Отравленный клинок|Теневой шаг|Веер кинжалов|Удар в спину|Дымовая завеса|Кровотечение|Танец смерти|Метка жертвы|Ослепляющий порошок|Смертельный выпад|Эхо клинка",
        "Тихая поступь|Смертельная точность|Яд в крови|Скрытность|Хладнокровие|Инстинкт убийцы|Тень за спиной|Лезвие судьбы",
        "Теневые копии|Тысяча разрезов|Ночь вечных кинжалов"),
    "ranger": (
        "Меткий выстрел|Залп стрел|Ледяная стрела|Ловушка следопыта|Стрела природы|Отступающий выстрел|Град стрел|Пронзающая стрела|Призыв сокола|Ядовитый наконечник|Выстрел в упор|Звёздная стрела",
        "Соколиный глаз|Лёгкий шаг|Дитя леса|Быстрые руки|Чутьё охотницы|Ветер в спину|Терпение снайпера|Связь с природой",
        "Буря стрел|Гнев древнего леса|Падение тысячи звёзд"),
    "elemental_mage": (
        "Огненный шар|Ледяное копьё|Цепная молния|Огненная стена|Ледяная nova|Грозовой разряд|Метеор|Заморозка|Шаровая молния|Вулканический взрыв|Снежная буря|Плазменный луч",
        "Сродство со стихиями|Мана-щит|Быстрое колдовство|Сердце пламени|Ледяное спокойствие|Грозовой разум|Элементальный резонанс|Архимаг",
        "Катаклизм|Столкновение стихий|Конец времён"),
    "necromancer": (
        "Призыв скелета|Костяное копьё|Проклятие слабости|Похищение жизни|Взрыв трупа|Призыв призрака|Коса жнеца|Могильный холод|Цепи душ|Призыв голема плоти|Тёмный ритуал|Вой банши",
        "Владыка мёртвых|Тёмная энергия|Бессмертная воля|Сборщик душ|Аура ужаса|Костяная броня|Голос могилы|Вечный покой",
        "Армия нежити|Врата загробного мира|Апокалипсис мёртвых"),
    "priest": (
        "Слово исцеления|Священный огонь|Щит веры|Кара небес|Массовое исцеление|Очищение|Луч света|Воскрешение|Священный круг|Благословение|Изгнание нежити|Молитва защиты",
        "Милосердие|Светлая душа|Усиленная молитва|Ангел-хранитель|Святость|Неугасимая вера|Благодать|Сердце света",
        "Небесный ангел|Врата рая|Судный день"),
    "dragon_knight": (
        "Драконье копьё|Огненное дыхание|Крылья дракона|Чешуя прародителя|Пламенный рывок|Коготь дракона|Рёв дракона|Огненный след|Копьё вулкана|Драконья ярость|Пепельный вихрь|Сердце дракона",
        "Кровь дракона|Чешуйчатая кожа|Драконья гордость|Пламенное сердце|Наследие прародителя|Несгораемость|Глаза дракона|Вечное пламя",
        "Призыв дракона|Гнев прародителя|Пламя конца света"),
    "blade_dancer": (
        "Вихревой разрез|Танец лепестков|Двойной выпад|Ветровой шаг|Клинки-бумеранги|Пируэт смерти|Воздушный разрез|Танец тысячи лезвий|Порыв ветра|Зеркальный танец|Смертельный вальс|Шквал клинков",
        "Грация|Ритм боя|Лёгкость пера|Танцующая тень|Ветровая поступь|Идеальный баланс|Клинки как крылья|Муза войны",
        "Вихрь клинков|Танец богини войны|Шторм десяти тысяч лезвий"),
    "astral_mage": (
        "Гравитационный колодец|Звёздный луч|Астральные сферы|Сжатие пространства|Метеоритный дождь|Телепортация|Чёрная сфера|Звёздная пыль|Гравитационный удар|Созвездие охотника|Разрыв реальности|Комета судьбы",
        "Чтение звёзд|Астральный щит|Гравитационная аура|Дитя вселенной|Звёздный свет|Искривление пространства|Вечная орбита|Сердце галактики",
        "Чёрная дыра|Сверхновая|Схлопывание вселенной"),
}
SHAPES = ["circle", "cone", "line", "chain", "projectile", "self"]

# --------------------------------------------------------------- регионы
REGIONS = [
    ("region_01_dawn", "Рассвет", 1, 30, "light",
     ["Деревня Рассвета", "Золотые поля", "Руины первого рыцаря"], "Король гоблинов Грызз"),
    ("region_02_emerald_forest", "Изумрудный лес", 31, 60, "nature",
     ["Изумрудный лес", "Долина водопадов", "Храм древних духов"], "Древний энt Корнебород".replace("энt", "энт")),
    ("region_03_swamps", "Болота забвения", 61, 90, "death",
     ["Болота забвения", "Лес призраков", "Некрополь павших"], "Лич Морвен, Хранитель склепов"),
    ("region_04_capital", "Столица Этернии", 91, 120, "physical",
     ["Столица Этернии", "Королевские предместья", "Крепость изменников"], "Генерал-изменник Вальтер"),
    ("region_05_desert", "Пустыня тысячи солнц", 121, 150, "fire",
     ["Пустыня тысячи солнц", "Оазис миражей", "Гробница песчаного царя"], "Песчаный царь Амон-Рах"),
    ("region_06_ash_wastes", "Пепельные пустоши", 151, 180, "flame",
     ["Пепельные пустоши", "Обсидиановые шахты", "Цитадель пламени"], "Повелитель пепла Игнис"),
    ("region_07_dragon_valley", "Долина драконов", 181, 210, "flame",
     ["Долина драконов", "Костяное ущелье", "Гнездо прародителя"], "Прародитель драконов Вулкарион"),
    ("region_08_abyss", "Проклятая долина", 211, 240, "shadow",
     ["Проклятая долина", "Разлом реальности", "Трон Бездны"], "Владыка Бездны Н'Заррот"),
    ("region_09_frozen", "Ледяные равнины", 241, 270, "ice",
     ["Ледяные равнины", "Хрустальные пещеры", "Дворец вечной зимы"], "Королева вечной зимы Снежана"),
    ("region_10_heavens", "Небеса", 271, 300, "light",
     ["Парящие острова", "Небесное святилище", "Храм бессмертия"], "Падший серафим Люциэль"),
]

# Виды существ по регионам (12 на регион = 120 базовых видов).
SPECIES = [
    "Гоблин-разведчик|Гоблин-воин|Дикий волк|Кабан-секач|Полевой слизень|Разбойник с большой дороги|Ядовитая змея|Каменный големчик|Летучая мышь|Скелет-ополченец|Бешеный пёс|Гоблин-шаман",
    "Лесной волк|Энт-молодняк|Ядовитый паук|Дриада-страж|Дикий вепрь|Сова-хищница|Болотный тролль|Фея-озорница|Корневой голем|Лесной разбойник|Гигантская оса|Дух водопада",
    "Болотный утопленник|Призрак павшего|Скелет-воин|Ядовитая жаба|Трясинный змей|Банши|Могильный червь|Вурдалак|Тёмный культист|Призрачный рыцарь|Костяной голем|Ведьма болот",
    "Дезертир|Городской головорез|Королевский стражник-отступник|Ассасин гильдии|Боевой пёс|Рыцарь-изменник|Алхимик-отравитель|Механический страж|Тёмный маг|Гладиатор арены|Наёмник-арбалетчик|Капитан изменников",
    "Песчаный скорпион|Пустынный шакал|Мумия стражника|Песчаный червь|Миражный дух|Разбойник дюн|Солнечный элементаль|Каменный сфинкс|Ядовитая кобра|Скелет фараона|Джинн оазиса|Скорпион-матка",
    "Пепельный бес|Обсидиановый голем|Огненный элементаль|Лавовый слизень|Шахтёр-нежить|Пламенный культист|Пепельный волк|Магматический краб|Демон-искуситель|Рыцарь пламени|Вулканический червь|Страж цитадели",
    "Молодой дракон|Виверна|Костяной дракон|Драконид-воин|Драконид-шаман|Гарпия|Каменный дракон|Огненная саламандра|Драконий голем|Летающий змей|Древняя виверна|Страж гнезда",
    "Демон Бездны|Теневой пожиратель|Культист Бездны|Разломный элементаль|Проклятый рыцарь|Суккуб|Адская гончая|Пожиратель душ|Теневой ассасин|Демон-воевода|Глаз Бездны|Вестник конца",
    "Ледяной волк|Снежный тролль|Ледяной элементаль|Морозный призрак|Йети|Хрустальный голем|Ледяная ведьма|Северный варвар|Морозный дракончик|Снежная королева-служительница|Ледяной рыцарь|Дух метели",
    "Небесный страж|Падший ангел|Серафим-воин|Астральный элементаль|Хранитель храма|Небесный голем|Звёздный дух|Ангел возмездия|Парящий рыцарь|Херувим-лучник|Дух бессмертия|Страж вечности",
]
AI_TYPES = ["melee_chaser", "pack_hunter", "ranged_kiter", "ambusher",
            "summoner", "caster", "tank_brute", "fleeing_skirmisher"]

# ---------------------------------------------------------------- предметы
SLOTS = [("weapon", "Оружие"), ("shield", "Щит / вторая рука"), ("helmet", "Шлем"),
         ("armor", "Броня"), ("gloves", "Перчатки"), ("boots", "Сапоги"),
         ("belt", "Пояс"), ("cloak", "Плащ"), ("amulet", "Амулет"),
         ("ring_1", "Кольцо I"), ("ring_2", "Кольцо II"), ("earring", "Серьга"),
         ("bracelet", "Браслет"), ("wings", "Крылья"), ("pet_gear", "Снаряжение питомца"),
         ("mount_gear", "Снаряжение скакуна"), ("artifact", "Артефакт"), ("rune", "Руна")]
SLOT_NOUNS = {"weapon": "Клинок", "shield": "Щит", "helmet": "Шлем", "armor": "Доспех",
              "gloves": "Перчатки", "boots": "Сапоги", "belt": "Пояс", "cloak": "Плащ",
              "amulet": "Амулет", "ring_1": "Кольцо силы", "ring_2": "Кольцо духа",
              "earring": "Серьга", "bracelet": "Браслет", "wings": "Крылья",
              "pet_gear": "Ошейник", "mount_gear": "Седло", "artifact": "Артефакт",
              "rune": "Руна"}
WEAPON_TYPES = [("sword", "Меч"), ("greatsword", "Двуручный меч"), ("dagger", "Кинжал"),
                ("bow", "Лук"), ("staff", "Посох"), ("scythe", "Коса"),
                ("scepter", "Скипетр"), ("spear", "Копьё"), ("twin_blades", "Парные мечи"),
                ("orb", "Сфера"), ("axe", "Топор"), ("mace", "Булава"),
                ("crossbow", "Арбалет"), ("wand", "Жезл"), ("claw", "Когти"),
                ("hammer", "Молот")]
RARITIES = [("common", "Обычная", "#B8B8B8"), ("uncommon", "Необычная", "#4CAF50"),
            ("rare", "Редкая", "#2196F3"), ("epic", "Эпическая", "#9C27B0"),
            ("legendary", "Легендарная", "#FF9800"), ("mythic", "Мифическая", "#F44336"),
            ("divine", "Божественная", "#FFD700"), ("ancient", "Древняя", "#00BCD4"),
            ("eternal", "Вечная", "#E040FB"), ("primordial", "Первозданная", "#FFFFFF")]
MATERIALS = ["бронзы", "железа", "стали", "серебра", "мифрила", "адаманта",
             "обсидиана", "драконьей кости", "звёздного металла", "небесной стали",
             "чёрного мифрила", "кристалла Бездны", "солнечного золота",
             "лунного серебра", "металла вечности"]
EPITHETS = ["Рассвета", "Зари", "Теней", "Пламени", "Стужи", "Грозы", "Леса",
            "Бездны", "Небес", "Вечности", "Дракона", "Звёзд", "Пепла", "Моря",
            "Ветра", "Крови", "Света", "Смерти", "Судьбы", "Первого рыцаря"]


def dump(out: Path, name: str, payload: dict):
    (out / name).write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def envelope(seed: int, data, **extra) -> dict:
    d = {"version": VERSION, "schema_version": SCHEMA_VERSION, "seed": seed,
         "count": len(data) if isinstance(data, list) else 1}
    d.update(extra)
    d["data"] = data
    return d


def gen_classes():
    out = []
    for cid, name, gender, weapon, elements, ult, res, role, desc, base, growth, branches in CLASSES:
        out.append({
            "id": cid, "name_ru": name, "gender": gender,
            "gender_ru": "Мужской" if gender == "male" else "Женский",
            "weapon_ru": weapon, "elements": elements,
            "elements_ru": [ELEMENTS_RU[e] for e in elements],
            "ultimate_ru": ult, "role_ru": role, "description_ru": desc,
            "resource": {"id": res[0], "name_ru": res[1], "max": 100,
                         "regen_per_sec": 5.0},
            "base_stats": dict(zip(STAT_KEYS, base)),
            "growth_per_level": dict(zip(STAT_KEYS, growth)),
            "professions": [
                {"branch": i + 1, "stages": [
                    {"level": lv, "name_ru": nm}
                    for lv, nm in zip((40, 100, 200, 300), branch)]}
                for i, branch in enumerate(branches)],
        })
    return out


def gen_skills(rng: random.Random):
    out = []
    for cid, name, _g, _w, elements, _u, _r, _role, _d, _b, _gr, _br in CLASSES:
        actives, passives, ults = (s.split("|") for s in SKILL_NAMES[cid])
        groups = [("active", actives, 1), ("passive", passives, 5), ("ultimate", ults, 30)]
        for typ, names, unlock0 in groups:
            for i, nm in enumerate(names):
                el = elements[i % len(elements)]
                if typ == "active":
                    cd, mp, mult = round(3 + i * 1.7, 1), 8 + i * 4, round(1.1 + i * 0.22, 2)
                    radius, shape = 2.0 + (i % 5), SHAPES[i % len(SHAPES)]
                    unlock = unlock0 + i * 4
                    desc = (f"«{nm}» — умение класса «{name}» ({ELEMENTS_RU[el].lower()}): "
                            f"наносит {int(mult * 100)}% урона"
                            + (" по площади." if shape in ("circle", "cone") else
                               " по цепочке целей." if shape == "chain" else
                               " выбранной цели." if shape == "projectile" else
                               " всем врагам на линии." if shape == "line" else
                               ", усиливая героя."))
                elif typ == "passive":
                    cd, mp, mult, radius, shape = 0, 0, 0.0, 0.0, "self"
                    unlock = unlock0 + i * 8
                    desc = (f"«{nm}» — пассивное умение класса «{name}»: навсегда усиливает "
                            f"героя и его связь со стихией «{ELEMENTS_RU[el]}».")
                else:
                    cd, mp, mult = 60 + i * 30, 50 + i * 25, round(5.0 + i * 2.5, 2)
                    radius, shape = 8.0 + i * 2, "circle"
                    unlock = unlock0 + i * 70
                    desc = (f"«{nm}» — ультимативное умение класса «{name}»: "
                            f"{int(mult * 100)}% урона стихией «{ELEMENTS_RU[el]}» "
                            f"по большой площади, переворачивает ход боя.")
                out.append({
                    "id": f"skill_{cid}_{typ}_{i + 1:02d}", "class_id": cid,
                    "name_ru": nm, "type": typ, "element": el,
                    "element_ru": ELEMENTS_RU[el], "cooldown": cd, "mp_cost": mp,
                    "damage_mult": mult, "radius": radius, "shape": shape,
                    "unlock_level": unlock, "description_ru": desc,
                })
    return out


def gen_monsters(rng: random.Random, total: int):
    # Пропорции GDD: 240/60/30/30/10/60 = 430; мировые боссы всегда по 1 на регион.
    cats = [("normal", "Обычный", 240, 1.0), ("elite", "Элитный", 60, 2.6),
            ("rare", "Редкий", 30, 2.0), ("field_boss", "Полевой босс", 30, 6.0),
            ("world_boss", "Мировой босс", 10, 25.0), ("dungeon_boss", "Босс подземелья", 60, 10.0)]
    if total == 430:
        counts = {c[0]: c[2] for c in cats}
    else:
        counts = {"world_boss": min(10, total)}
        rest = total - counts["world_boss"]
        base = sum(c[2] for c in cats if c[0] != "world_boss")
        assigned = 0
        for key, _ru, n, _m in cats:
            if key == "world_boss":
                continue
            counts[key] = max(0, round(rest * n / base))
            assigned += counts[key]
        counts["normal"] += rest - assigned

    species = [s.split("|") for s in SPECIES]
    prefixes = {"normal": ["", "Закалённый ", "Молодой ", "Старый ", "Дикий ", "Разъярённый "],
                "elite": ["Элитный ", "Древний ", "Грозный ", "Несокрушимый "],
                "rare": ["Сияющий ", "Золотой ", "Редкий ", "Благословенный "],
                "field_boss": [""], "dungeon_boss": [""]}
    titles = {"field_boss": ["гроза окрестностей", "бич путников", "владыка этих земель",
                             "кошмар караванов", "страж перевала"],
              "dungeon_boss": ["Владыка подземелий", "Хранитель глубин", "Страж сокровищницы",
                               "Пожиратель героев", "Тень катакомб", "Король руин"]}
    out, used_names = [], set()
    for key, ru, _n, mult in cats:
        for i in range(counts[key]):
            if key == "world_boss":
                ridx = i
                name = REGIONS[ridx][6]
            else:
                ridx = i % 10
                sp = species[ridx][(i // 10) % 12]
                variant = i // 120
                if key in titles:
                    name = f"{sp} — {titles[key][(i // 10) % len(titles[key])]}"
                    if variant:
                        name += f", {EPITHETS[variant % len(EPITHETS)]}"
                else:
                    p = prefixes[key][variant % len(prefixes[key])]
                    name = p + (sp[0].lower() + sp[1:] if p else sp)
                if name in used_names:  # масштабирование сверх 430
                    name = f"{name} {EPITHETS[(i // 7) % len(EPITHETS)]}"
                k = 2
                base_name = name
                while name in used_names:
                    name = f"{base_name} ({EPITHETS[k % len(EPITHETS)]})"
                    k += 1
            used_names.add(name)
            rid, rname, lv_min, lv_max, element, _locs, _wb = REGIONS[ridx]
            span = lv_max - lv_min
            lo = lv_min + (i * 7) % max(1, span - 9)
            hi = min(lv_max, lo + 9)
            if key in ("field_boss", "dungeon_boss"):
                lo, hi = max(lv_min, lv_max - 9), lv_max
            if key == "world_boss":
                lo = hi = lv_max
            mid = (lo + hi) / 2
            out.append({
                "id": f"monster_{key}_{i + 1:03d}", "name_ru": name,
                "category": key, "category_ru": ru, "region_id": rid,
                "region_ru": rname, "level_range": [lo, hi], "element": element,
                "element_ru": ELEMENTS_RU[element],
                "hp": int((120 + mid * 55 + mid ** 1.55) * mult),
                "atk": int((8 + mid * 3.4) * (1 + (mult - 1) * 0.35)),
                "def": int((3 + mid * 1.7) * (1 + (mult - 1) * 0.3)),
                "hp_per_level": round(55 + mid * 1.2, 1),
                "atk_per_level": round(3.4 + mid * 0.05, 2),
                "def_per_level": round(1.7 + mid * 0.03, 2),
                "xp": int((25 + mid * 14) * mult),
                "gold": int((6 + mid * 4.5) * mult),
                "loot_table_id": f"loot_{rid}_{key}",
                "ai_type": "boss_phases" if "boss" in key else AI_TYPES[(i + ridx) % len(AI_TYPES)],
            })
    return out


def gen_regions(monsters):
    world = {m["region_id"]: m["id"] for m in monsters if m["category"] == "world_boss"}
    out = []
    for ridx, (rid, rname, lv_min, lv_max, element, locs, wb_name) in enumerate(REGIONS):
        locations = []
        for lidx, lname in enumerate(locs):
            lid = f"{rid}_loc_{lidx + 1}"
            lo = lv_min + lidx * 10
            locations.append({
                "id": lid, "name_ru": lname, "level_range": [lo, min(lv_max, lo + 9)],
                "chunks": [f"{lid}_chunk_{c + 1:02d}" for c in range(16)],
                "spots": [{"id": f"{lid}_spot_{s + 1}",
                           "name_ru": f"{lname}: точка фарма {s + 1}",
                           "x": (s * 37 + lidx * 11) % 100, "y": (s * 53 + ridx * 7) % 100,
                           "density": 4 + s * 2} for s in range(4)],
            })
        out.append({
            "id": rid, "name_ru": rname, "level_range": [lv_min, lv_max],
            "element": element, "element_ru": ELEMENTS_RU[element],
            "chapter": ridx + 1, "locations": locations,
            "world_boss_id": world.get(rid), "world_boss_name_ru": wb_name,
        })
    return out


def gen_items(rng: random.Random, count: int):
    out = []
    for i in range(count):
        slot_id, slot_ru = SLOTS[i % len(SLOTS)]
        rarity_id, rarity_ru, color = RARITIES[min(9, (i // max(1, count // 10)) if count >= 10 else 0)]
        # редкость детерминированно «размазана», а не блоками:
        rarity_id, rarity_ru, color = RARITIES[(i * 7 + i // 13) % 10]
        material = MATERIALS[(i // 360) % len(MATERIALS)]
        epithet = EPITHETS[(i // 18) % len(EPITHETS)]
        weapon_type = None
        if slot_id == "weapon":
            wt_id, wt_ru = WEAPON_TYPES[(i // 18) % len(WEAPON_TYPES)]
            weapon_type = wt_id
            noun = wt_ru
        else:
            noun = SLOT_NOUNS[slot_id]
        tier = 1 + (i * 30) // max(1, count)          # 1..30, уровень предмета ~ tier*10
        level_req = min(300, tier * 10)
        rmult = 1 + RARITIES.index((rarity_id, rarity_ru, color)) * 0.35
        out.append({
            "id": f"item_{i + 1:04d}",
            "name_ru": f"{noun} из {material} {epithet}",
            "slot": slot_id, "slot_ru": slot_ru, "weapon_type": weapon_type,
            "rarity": rarity_id, "rarity_ru": rarity_ru, "color": color,
            "tier": tier, "level_req": level_req,
            "base_stats": {
                "atk": int((5 + tier * 9) * rmult) if slot_id == "weapon" else int(tier * 1.5 * rmult),
                "def": int((3 + tier * 6) * rmult) if slot_id in ("armor", "helmet", "shield") else int(tier * rmult),
                "hp": int((20 + tier * 45) * rmult),
            },
            "affix_slots": min(6, RARITIES.index((rarity_id, rarity_ru, color)) // 2),
            "sell_price": int((10 + tier * 25) * rmult),
        })
    return out


def gen_affixes():
    stats = [("atk_pct", "к атаке"), ("def_pct", "к защите"), ("hp_pct", "к здоровью"),
             ("crit_chance", "к шансу крита"), ("crit_damage", "к урону крита"),
             ("attack_speed", "к скорости атаки"), ("move_speed", "к скорости движения"),
             ("xp_gain", "к опыту"), ("gold_gain", "к золоту"), ("drop_rate", "к шансу добычи")]
    prefixes = ["Свирепый", "Стойкий", "Живучий", "Точный", "Сокрушающий",
                "Стремительный", "Лёгкий", "Мудрый", "Щедрый", "Удачливый"]
    suffixes = ["ярости", "камня", "жизни", "сокола", "грома",
                "ветра", "перьев", "звёзд", "королей", "судьбы"]
    out = []
    for i in range(100):
        stat_id, stat_ru = stats[i % 10]
        tier = i // 10 + 1
        is_prefix = i % 2 == 0
        name = (f"{prefixes[i % 10]} ({'префикс' if is_prefix else 'суффикс'} {suffixes[i % 10]})"
                if False else
                (f"{prefixes[i % 10]}" if is_prefix else f"«{suffixes[i % 10]}»"))
        out.append({
            "id": f"affix_{i + 1:03d}", "name_ru": f"{name} — {stat_ru} (ур. {tier})",
            "kind": "prefix" if is_prefix else "suffix", "stat": stat_id,
            "tier": tier, "value_min": round(0.5 * tier, 1),
            "value_max": round(1.5 * tier, 1), "unit": "percent",
        })
    return out


QUEST_TITLES = {
    "kill": ["Очистить окрестности ({loc}): {target}", "Охота на существо «{target}»",
             "Сократить поголовье: {target}", "Безопасность дорог: {target}"],
    "collect": ["Собрать трофеи с существ «{target}»", "Запасы для деревни: {target}",
                "Алхимику нужны образцы: {target}", "Добыча для кузнеца: {target}"],
    "explore": ["Разведать окрестности: {loc}", "Карта региона: {loc}", "Следы древности в локации «{loc}»",
                "Дорога героя: {loc}"],
    "talk": ["Поговорить со старостой ({loc})", "Вести из региона «{loc}»",
             "Совет мудреца: {loc}", "Поручение гильдии: {loc}"],
}


def gen_quests(rng: random.Random, count: int, monsters, regions, items):
    normals = [m for m in monsters if m["category"] in ("normal", "elite", "rare")] or monsters
    locations = [(r, loc) for r in regions for loc in r["locations"]]
    out, used_titles = [], set()
    for i in range(count):
        frac = i / max(1, count)
        category = "story" if frac < 0.4 else "side" if frac < 0.8 else "daily"
        qtype = ["kill", "collect", "explore", "talk"][i % 4]
        region, loc = locations[i % len(locations)]
        monster = normals[(i * 13) % len(normals)]
        if qtype in ("kill", "collect"):
            target_id, target_ru = monster["id"], monster["name_ru"]
            region = next(r for r in regions if r["id"] == monster["region_id"])
            loc = region["locations"][i % 3]
        elif qtype == "explore":
            target_id, target_ru = loc["id"], loc["name_ru"]
        else:
            target_id, target_ru = region["id"], region["name_ru"]
        title = QUEST_TITLES[qtype][(i // 4) % 4].format(loc=loc["name_ru"], target=target_ru)
        if category == "story":
            title = f"Глава {region['chapter']}. {title}"
        elif category == "daily":
            title = f"[Ежедневное] {title}"
        if title in used_titles:  # уникальность названий при масштабировании до 700+
            title = f"{title} — {region['name_ru']}"
        k = 0
        base_title = title
        while title in used_titles:
            title = f"{base_title} ({EPITHETS[k % len(EPITHETS)]})"
            k += 1
        used_titles.add(title)
        lvl = loc["level_range"][0]
        out.append({
            "id": f"quest_{category}_{i + 1:04d}", "name_ru": title,
            "category": category,
            "category_ru": {"story": "Сюжетное", "side": "Побочное", "daily": "Ежедневное"}[category],
            "type": qtype, "chapter": region["chapter"], "region_id": region["id"],
            "location_id": loc["id"], "target_id": target_id, "target_ru": target_ru,
            "count": 1 if qtype in ("explore", "talk") else 5 + (i % 16),
            "required_level": lvl,
            "description_ru": f"{title}. Награда ждёт героя в регионе «{region['name_ru']}».",
            "rewards": {"xp": int(100 + lvl * 45), "gold": int(50 + lvl * 22),
                        "item_id": items[(i * 7) % len(items)]["id"] if items else None},
        })
    return out


def gen_companions(rng: random.Random, wings_n: int, pets_n: int, mounts_n: int):
    def make(kind, kind_ru, n, nouns, bonuses):
        out = []
        for i in range(n):
            rarity_id, rarity_ru, color = RARITIES[(i * 3) % 10]
            out.append({
                "id": f"{kind}_{i + 1:03d}",
                "name_ru": f"{nouns[i % len(nouns)]} {EPITHETS[(i // len(nouns)) % len(EPITHETS)]}",
                "kind": kind, "kind_ru": kind_ru, "rarity": rarity_id,
                "rarity_ru": rarity_ru, "color": color,
                "unlock_level": min(300, 10 + i * 5),
                "bonuses": {bonuses[i % len(bonuses)]: round(2 + i * 0.8, 1),
                            bonuses[(i + 1) % len(bonuses)]: round(1 + i * 0.5, 1)},
                "speed_bonus_pct": round(5 + i * 1.2, 1) if kind == "mount" else 0,
            })
        return out
    wings = make("wing", "Крылья", wings_n,
                 ["Крылья", "Крылья ангела", "Крылья дракона", "Крылья феникса", "Крылья тьмы"],
                 ["atk_pct", "crit_damage", "move_speed", "hp_pct"])
    pets = make("pet", "Питомец", pets_n,
                ["Дракончик", "Феникс", "Волчонок", "Сова", "Слизень", "Единорог", "Лисёнок", "Големчик"],
                ["xp_gain", "gold_gain", "drop_rate", "atk_pct"])
    mounts = make("mount", "Скакун", mounts_n,
                  ["Конь", "Волк", "Дракон", "Грифон", "Единорог", "Пантера", "Олень", "Виверна"],
                  ["move_speed", "hp_pct", "def_pct", "xp_gain"])
    return wings, pets, mounts


def gen_progression():
    xp_curve = []
    total = 0
    for lv in range(1, 301):
        need = int(100 * lv ** 1.85 + 50 * lv)
        total += need
        xp_curve.append({"level": lv, "xp_to_next": need, "xp_total": total})
    immortality = [{"immortality_level": lv,
                    "xp_to_next": int(5_000_000 * lv ** 1.6),
                    "bonus_atk_pct": round(lv * 0.5, 1),
                    "bonus_hp_pct": round(lv * 0.5, 1)} for lv in range(1, 101)]
    unlocks = [(1, "Бой"), (5, "AUTO-бой"), (10, "Питомец"), (15, "Заточка"),
               (20, "Скакун"), (25, "Подземелья"), (30, "Крылья"),
               (40, "Первая профессия"), (50, "Руны"), (60, "Форма"),
               (70, "Башня испытаний"), (80, "Артефакты"), (100, "Подкласс"),
               (120, "Созвездия"), (150, "Вторая форма"), (200, "Профессия III"),
               (250, "Третья форма"), (300, "Бессмертие")]
    enhancement = []
    for plus in range(1, 31):
        chance = max(1.0, round(100 - (plus - 1) * 3.4 - max(0, plus - 15) ** 1.35, 1))
        enhancement.append({"plus": plus, "success_chance_pct": chance,
                            "stat_bonus_pct": round(plus * 4 + plus ** 1.5, 1),
                            "fail_penalty": "none" if plus <= 10 else
                                            "downgrade_1" if plus <= 20 else "downgrade_to_20",
                            "protection_stone_from": 11})
    return {
        "max_level": 300, "max_immortality_level": 100,
        "xp_curve": xp_curve, "immortality_curve": immortality,
        "unlocks": [{"level": lv, "feature_ru": nm} for lv, nm in unlocks],
        "enhancement": enhancement,
        "afk": {"max_offline_hours": 24, "efficiency_pct": 70,
                "description_ru": "AFK-награды начисляются до 24 часов офлайна с эффективностью 70% от онлайна."},
    }


def write_readme(out: Path, counts: dict, seed: int):
    rows = "\n".join(f"| `{k}` | {v} |" for k, v in counts.items())
    text = f"""# Базы контента LUNEX: ETERNAL KNIGHT

Версия данных: **{VERSION}** (schema_version {SCHEMA_VERSION}), seed генератора: `{seed}`.
Все файлы — JSON вида `{{version, schema_version, seed, count, data}}`, ID — уникальные строки.
Генерируются скриптом `../../GenerationTools/generate_content.py`, проверяются
`../../ContentStudio/validate_content.py`.

## Фактические количества

| Файл / сущность | Количество |
|---|---|
{rows}

## Схемы

- **classes.json** — 10 классов: `id, name_ru, gender, weapon_ru, elements[], ultimate_ru,
  resource{{id,name_ru,max,regen_per_sec}}, base_stats{{str,agi,int,vit,spi,luk}},
  growth_per_level{{...}}, professions[2 ветви × этапы 40/100/200/300]`.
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
  (монстр / локация / регион), `count, required_level, rewards{{xp,gold,item_id}}`.
- **companions.json** — `wings / pets / mounts` с редкостью, бонусами и уровнем открытия.
- **progression.json** — кривая опыта 1–300, бессмертие 1–100, открытия по уровням,
  заточка +1..+30 (шансы, бонусы, штрафы), AFK (24 ч, 70%).

## Масштабирование до целевых объёмов GDD

```bash
python3 ../../GenerationTools/generate_content.py \\
    --items 1500 --quests 700 --wings 50 --pets 50 --mounts 40
python3 ../../ContentStudio/validate_content.py
```

Монстры уже в целевом объёме (430); `--monsters N` масштабирует с пропорциями категорий.
"""
    (out / "README.md").write_text(text, encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description="Генератор контента LUNEX: ETERNAL KNIGHT")
    ap.add_argument("--seed", type=int, default=DEFAULT_SEED)
    ap.add_argument("--items", type=int, default=300, help="шаблонов предметов (цель GDD 1500)")
    ap.add_argument("--quests", type=int, default=100, help="заданий (цель GDD 700)")
    ap.add_argument("--monsters", type=int, default=430, help="существ (цель GDD 430)")
    ap.add_argument("--wings", type=int, default=20, help="крыльев (цель GDD 50)")
    ap.add_argument("--pets", type=int, default=20, help="питомцев (цель GDD 50)")
    ap.add_argument("--mounts", type=int, default=16, help="скакунов (цель GDD 40)")
    ap.add_argument("--output-dir", type=Path, default=DEFAULT_OUT)
    args = ap.parse_args(argv)

    rng = random.Random(args.seed)
    out = args.output_dir
    out.mkdir(parents=True, exist_ok=True)

    classes = gen_classes()
    skills = gen_skills(rng)
    monsters = gen_monsters(rng, args.monsters)
    regions = gen_regions(monsters)
    items = gen_items(rng, args.items)
    affixes = gen_affixes()
    quests = gen_quests(rng, args.quests, monsters, regions, items)
    wings, pets, mounts = gen_companions(rng, args.wings, args.pets, args.mounts)
    progression = gen_progression()

    dump(out, "classes.json", envelope(args.seed, classes, stats_ru=STAT_RU,
                                       elements_ru=ELEMENTS_RU))
    dump(out, "skills.json", envelope(args.seed, skills))
    dump(out, "regions.json", envelope(args.seed, regions))
    dump(out, "monsters.json", envelope(args.seed, monsters))
    dump(out, "items.json", envelope(
        args.seed, items,
        slots=[{"id": s, "name_ru": n} for s, n in SLOTS],
        rarities=[{"id": r, "name_ru": n, "color": c} for r, n, c in RARITIES],
        weapon_types=[{"id": w, "name_ru": n} for w, n in WEAPON_TYPES]))
    dump(out, "affixes.json", envelope(args.seed, affixes))
    dump(out, "quests.json", envelope(args.seed, quests))
    dump(out, "companions.json", envelope(
        args.seed, {"wings": wings, "pets": pets, "mounts": mounts},
        counts={"wings": len(wings), "pets": len(pets), "mounts": len(mounts)}))
    dump(out, "progression.json", envelope(args.seed, progression))

    counts = {"classes.json (классы)": len(classes), "skills.json (умения)": len(skills),
              "regions.json (регионы)": len(regions),
              "regions.json (локации)": sum(len(r["locations"]) for r in regions),
              "monsters.json (существа)": len(monsters),
              "items.json (шаблоны предметов)": len(items),
              "affixes.json (аффиксы)": len(affixes),
              "quests.json (задания)": len(quests),
              "companions.json (крылья)": len(wings),
              "companions.json (питомцы)": len(pets),
              "companions.json (скакуны)": len(mounts)}
    write_readme(out, counts, args.seed)
    for k, v in counts.items():
        print(f"{k}: {v}")
    print(f"Готово: {out} (seed={args.seed})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
