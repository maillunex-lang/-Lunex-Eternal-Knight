extends Node2D
## LUNEX: ETERNAL KNIGHT — вертикальный срез: титул, выбор класса, чанк Рассвета,
## AUTO-бой, умения и кинематографичная ульта, HUD Royal Fantasy Glass, окна,
## задания, AFK, сохранения. Данные — из database/*.json, награды — через GameState.

const GameStateScript := preload("res://core/game_state.gd")
const CombatScript := preload("res://gameplay/combat.gd")

const WORLD_SIZE := Vector2(2048, 2048)
const CLASS_DEFS := [
	{"id": "paladin", "name": "Паладин", "desc": "Меч и щит · свет · Небесный меч", "portrait": 0,
		"primary": {"strength": 16, "agility": 8, "intellect": 8, "endurance": 16, "spirit": 12, "luck": 8}},
	{"id": "ranger", "name": "Следопыт", "desc": "Лук · природа · Буря стрел", "portrait": 1,
		"primary": {"strength": 10, "agility": 18, "intellect": 9, "endurance": 10, "spirit": 10, "luck": 13}},
	{"id": "priest", "name": "Жрец", "desc": "Скипетр · лечение · Небесный ангел", "portrait": 2,
		"primary": {"strength": 8, "agility": 9, "intellect": 14, "endurance": 11, "spirit": 18, "luck": 10}},
	{"id": "assassin", "name": "Ассасин", "desc": "Парные кинжалы · тень · Теневые копии", "portrait": 3,
		"primary": {"strength": 13, "agility": 19, "intellect": 8, "endurance": 9, "spirit": 8, "luck": 15}},
]
const MONSTER_DEFS := [
	{"name": "Каменный хранитель", "sprite": 0, "hp": 9.0, "atk": 1.6, "scale": 0.62, "boss": true},
	{"name": "Сумеречный волк", "sprite": 1, "hp": 1.0, "atk": 1.0, "scale": 0.34, "boss": false},
	{"name": "Гоблин-разбойник", "sprite": 2, "hp": 0.9, "atk": 0.9, "scale": 0.32, "boss": false},
	{"name": "Скелет-воин", "sprite": 3, "hp": 1.2, "atk": 1.1, "scale": 0.36, "boss": false},
	{"name": "Золотой слизень", "sprite": 4, "hp": 0.8, "atk": 0.7, "scale": 0.28, "boss": false},
	{"name": "Дикий кабан", "sprite": 5, "hp": 1.4, "atk": 1.2, "scale": 0.36, "boss": false},
	{"name": "Тёмный культист", "sprite": 6, "hp": 1.0, "atk": 1.3, "scale": 0.36, "boss": false},
	{"name": "Элементаль земли", "sprite": 7, "hp": 1.8, "atk": 1.2, "scale": 0.42, "boss": false},
]
const SKILL_DEFS := [
	{"name": "Удар света", "icon": 0, "cd": 4.0, "mult": 1.9, "vfx": 0, "radius": 0.0},
	{"name": "Щит веры", "icon": 1, "cd": 12.0, "mult": 0.0, "vfx": 3, "radius": -1.0},
	{"name": "Крылья рассвета", "icon": 2, "cd": 9.0, "mult": 1.5, "vfx": 4, "radius": 260.0},
	{"name": "Огненный взрыв", "icon": 3, "cd": 7.0, "mult": 2.3, "vfx": 2, "radius": 220.0},
	{"name": "Ледяная нова", "icon": 4, "cd": 10.0, "mult": 1.8, "vfx": 6, "radius": 280.0},
]
const QUESTS := [
	{"text": "Победите монстров у Деревни Рассвета", "need": 8},
	{"text": "Очистите Золотые поля", "need": 12},
	{"text": "Разбейте стражей Руин первого рыцаря", "need": 15},
	{"text": "Победите Каменного хранителя", "need": 1},
]

var state: RefCounted
var rng := RandomNumberGenerator.new()
var textures: Dictionary = {}
var db: Dictionary = {}

var hero: Sprite2D
var hero_shadow: Sprite2D
var hero_pos := Vector2(1024, 1150)
var hero_hp := 100.0
var hero_mp := 100.0
var hero_stats: Dictionary = {}
var hero_frame_timer := 0.0
var hero_anim := "idle"
var hero_anim_t := 0.0
var facing := 1.0
var ult_energy := 0.0
var shield_until := 0.0
var combo_step := 0

var monsters: Array = []
var target: Dictionary = {}
var attack_cd := 0.0
var skill_cds: Array = [0.0, 0.0, 0.0, 0.0, 0.0]
var elapsed := 0.0
var save_timer := 0.0
var in_world := false
var cinematic := false
var joy_vector := Vector2.ZERO
var joy_touch_id := -1
var joy_origin := Vector2.ZERO
var shake := 0.0
var boss_spawned_for_quest := false

var camera: Camera2D
var world_root: Node2D
var fx_root: Node2D
var hud: CanvasLayer
var title_layer: CanvasLayer
var hp_bar: ProgressBar
var mp_bar: ProgressBar
var xp_bar: ProgressBar
var info_label: Label
var quest_label: Label
var auto_button: Button
var ult_button: Button
var skill_buttons: Array = []
var window_panel: PanelContainer
var window_title: Label
var window_text: RichTextLabel
var toast_label: Label
var letterbox_top: ColorRect
var letterbox_bottom: ColorRect
var ult_title: Label
var audio_player: AudioStreamPlayer

func _ready() -> void:
	rng.randomize()
	state = GameStateScript.new()
	var args := OS.get_cmdline_user_args()
	if "--autotest" in args:
		_run_autotest()
		return
	_load_textures()
	_load_database()
	var had_save: bool = state.load_game()
	_build_audio()
	_build_title(had_save)
	if "--screenshot" in args or OS.has_feature("editor"):
		pass
	for a in args:
		if a.begins_with("--screenshot"):
			_start_world()
			await get_tree().create_timer(1.6).timeout
			var img := get_viewport().get_texture().get_image()
			img.save_png("res://../Screenshots/screenshot_game.png")
			ult_energy = 100.0
			_cast_ult()
			await get_tree().create_timer(0.75).timeout
			img = get_viewport().get_texture().get_image()
			img.save_png("res://../Screenshots/screenshot_ult.png")
			print("SCREENSHOT_OK")
			get_tree().quit()

func _load_textures() -> void:
	var names := ["title_art", "ground"]
	for i in 8:
		names.append("hero_%d" % i)
		names.append("monster_%d" % i)
		names.append("prop_%d" % i)
		names.append("vfx_%d" % i)
		names.append("icon_%d" % i)
	for i in 4:
		names.append("portrait_%d" % i)
	for n in names:
		var path := "res://assets/%s.png" % n
		if ResourceLoader.exists(path):
			textures[n] = load(path)

func _load_database() -> void:
	for n in ["classes", "skills", "regions", "monsters", "items", "quests", "companions", "progression"]:
		var path := "res://database/%s.json" % n
		if FileAccess.file_exists(path):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			if parsed != null:
				db[n] = parsed

func _tex(name: String) -> Texture2D:
	return textures.get(name, null)

func _style(bg: Color, border: Color, radius: int = 18) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 18; s.content_margin_right = 18
	s.content_margin_top = 12; s.content_margin_bottom = 12
	return s

func _label(text: String, size: int, color := Color(1, 0.96, 0.88)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l

func _button(text: String, size: int = 34) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", Color(1, 0.95, 0.85))
	b.add_theme_stylebox_override("normal", _style(Color(0.08, 0.09, 0.16, 0.88), Color(0.85, 0.68, 0.3, 0.95)))
	b.add_theme_stylebox_override("hover", _style(Color(0.16, 0.14, 0.24, 0.95), Color(1, 0.85, 0.45)))
	b.add_theme_stylebox_override("pressed", _style(Color(0.35, 0.26, 0.1, 0.95), Color(1, 0.9, 0.55)))
	return b

func _build_title(had_save: bool) -> void:
	title_layer = CanvasLayer.new()
	add_child(title_layer)
	var bg := TextureRect.new()
	bg.texture = _tex("title_art")
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	title_layer.add_child(bg)
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.08, 0.35)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	title_layer.add_child(shade)
	var vbox := VBoxContainer.new()
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.alignment = BoxContainer.ALIGNMENT_END
	vbox.add_theme_constant_override("separation", 16)
	title_layer.add_child(vbox)
	var title := _label("LUNEX", 110, Color(1, 0.88, 0.5))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)
	var sub := _label("ETERNAL KNIGHT · Вечный рыцарь", 40)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(sub)
	var hint := _label("Выберите класс героя", 34, Color(0.9, 0.92, 1))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(hint)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	vbox.add_child(row)
	for i in CLASS_DEFS.size():
		var c: Dictionary = CLASS_DEFS[i]
		var card := VBoxContainer.new()
		var btn := TextureButton.new()
		btn.texture_normal = _tex("portrait_%d" % int(c["portrait"]))
		btn.custom_minimum_size = Vector2(230, 300)
		btn.ignore_texture_size = true
		btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_COVERED
		btn.pressed.connect(_on_class_chosen.bind(str(c["id"])))
		card.add_child(btn)
		var nm := _label(str(c["name"]), 32, Color(1, 0.9, 0.6))
		nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(nm)
		row.add_child(card)
	var start := _button("▶  Играть" + ("  (продолжить, ур. %d)" % state.level if had_save else ""), 44)
	start.custom_minimum_size = Vector2(560, 110)
	var center := CenterContainer.new()
	center.add_child(start)
	vbox.add_child(center)
	start.pressed.connect(_start_world)
	var foot := _label("Офлайн · без рекламы и доната · AUTO-бой одной рукой", 28, Color(0.85, 0.88, 0.95))
	foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(foot)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(1, 70)
	vbox.add_child(spacer)

func _on_class_chosen(class_id: String) -> void:
	state.class_id = class_id
	_toast("Класс: " + _class_def()["name"])
	_play_tone(660.0, 0.12)

func _class_def() -> Dictionary:
	for c in CLASS_DEFS:
		if str(c["id"]) == state.class_id:
			return c
	return CLASS_DEFS[0]

func _recalc_stats() -> void:
	var primary: Dictionary = _class_def()["primary"].duplicate()
	for k in primary:
		primary[k] = int(primary[k]) + int(float(state.level - 1) * 1.4)
	var bonus := {}
	for slot_name in state.equipment:
		var item: Dictionary = state.equipment[slot_name]
		var enh: int = int(state.enhance.get(slot_name, 0))
		bonus["phys_atk"] = float(bonus.get("phys_atk", 0.0)) + float(item.get("atk", 0)) * (1.0 + enh * 0.12)
		bonus["hp"] = float(bonus.get("hp", 0.0)) + float(item.get("hp", 0)) * (1.0 + enh * 0.12)
	hero_stats = CombatScript.derive_stats(primary, state.level, bonus)

func _start_world() -> void:
	if in_world:
		return
	in_world = true
	if title_layer:
		title_layer.queue_free()
	_recalc_stats()
	hero_hp = float(hero_stats["hp"])
	hero_mp = float(hero_stats["mp"])
	_build_world()
	_build_hud()
	# AFK-награда за время отсутствия.
	var now := int(Time.get_unix_time_from_system())
	if state.last_seen_unix > 0:
		var r: Dictionary = state.claim_afk(now, 400 + state.level * 60, 300 + state.level * 50)
		if int(r["gold"]) > 0:
			_toast("AFK-награда: +%d золота, +%d опыта" % [int(r["gold"]), int(r["xp"])])
			_recalc_stats()
	state.save_game()

func _build_world() -> void:
	world_root = Node2D.new()
	world_root.y_sort_enabled = true
	add_child(world_root)
	fx_root = Node2D.new()
	fx_root.z_index = 500
	add_child(fx_root)
	# Земля чанка: тайлы сгенерированной текстуры + шейдер.
	var ground_tex := _tex("ground")
	var ground_shader: Shader = load("res://shaders/ground.gdshader")
	for tx in 2:
		for ty in 2:
			var g := Sprite2D.new()
			g.texture = ground_tex
			g.centered = false
			g.position = Vector2(tx * 1024, ty * 1024)
			if ground_tex:
				g.scale = Vector2(1024.0 / ground_tex.get_width(), 1024.0 / ground_tex.get_height())
			var mat := ShaderMaterial.new()
			mat.shader = ground_shader
			g.material = mat
			g.z_index = -100
			world_root.add_child(g)
	# Пруд магической воды.
	var pond := ColorRect.new()
	pond.position = Vector2(1380, 420)
	pond.size = Vector2(520, 340)
	var wmat := ShaderMaterial.new()
	wmat.shader = load("res://shaders/water.gdshader")
	pond.material = wmat
	pond.z_index = -90
	world_root.add_child(pond)
	# Пропсы деревни Рассвета.
	var props := [
		[0, 420, 620, 0.85], [0, 1500, 700, 0.75], [1, 760, 520, 0.9], [2, 1024, 860, 0.5],
		[3, 1024, 300, 0.8], [4, 560, 1300, 0.55], [4, 1560, 1400, 0.6], [5, 300, 1000, 0.7],
		[6, 300, 420, 0.85], [6, 1780, 460, 0.9], [6, 1750, 1650, 0.85], [7, 1300, 980, 0.6],
		[1, 420, 1680, 0.8], [5, 1650, 1050, 0.65],
	]
	for p in props:
		var s := Sprite2D.new()
		s.texture = _tex("prop_%d" % int(p[0]))
		s.position = Vector2(p[1], p[2])
		s.scale = Vector2.ONE * float(p[3])
		s.offset = Vector2(0, -200)
		world_root.add_child(s)
	# Герой.
	hero_shadow = _make_shadow(90.0)
	world_root.add_child(hero_shadow)
	hero = Sprite2D.new()
	hero.texture = _tex("hero_0")
	hero.scale = Vector2.ONE * 0.52
	hero.offset = Vector2(0, -230)
	var hmat := ShaderMaterial.new()
	hmat.shader = load("res://shaders/character.gdshader")
	hero.material = hmat
	world_root.add_child(hero)
	camera = Camera2D.new()
	camera.position = hero_pos
	camera.zoom = Vector2(1.15, 1.15)
	add_child(camera)
	camera.make_current()
	# Постобработка-виньетка.
	var post := CanvasLayer.new()
	post.layer = 5
	add_child(post)
	var vig := ColorRect.new()
	vig.set_anchors_preset(Control.PRESET_FULL_RECT)
	var pmat := ShaderMaterial.new()
	pmat.shader = load("res://shaders/postprocess.gdshader")
	vig.material = pmat
	vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	post.add_child(vig)
	for i in 7:
		_spawn_monster(false)

func _make_shadow(radius: float) -> Sprite2D:
	var img := Image.create(128, 64, false, Image.FORMAT_RGBA8)
	for x in 128:
		for y in 64:
			var d := Vector2((x - 64) / 62.0, (y - 32) / 30.0).length()
			img.set_pixel(x, y, Color(0, 0, 0, clampf(0.45 * (1.0 - d), 0.0, 0.45)))
	var s := Sprite2D.new()
	s.texture = ImageTexture.create_from_image(img)
	s.scale = Vector2(radius / 64.0, radius / 64.0)
	s.z_index = -50
	return s

func _bar(color: Color, height: float) -> ProgressBar:
	var b := ProgressBar.new()
	b.min_value = 0; b.max_value = 100; b.value = 100
	b.custom_minimum_size = Vector2(420, height)
	b.show_percentage = false
	b.add_theme_stylebox_override("background", _style(Color(0.05, 0.05, 0.1, 0.85), Color(0.85, 0.68, 0.3, 0.8), 10))
	b.add_theme_stylebox_override("fill", _style(color, color, 10))
	return b

func _build_hud() -> void:
	hud = CanvasLayer.new()
	hud.layer = 10
	add_child(hud)
	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.add_theme_stylebox_override("panel", _style(Color(0.05, 0.06, 0.12, 0.82), Color(0.85, 0.68, 0.3, 0.9), 0))
	hud.add_child(top)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	top.add_child(row)
	var portrait := TextureRect.new()
	portrait.texture = _tex("portrait_%d" % int(_class_def()["portrait"]))
	portrait.custom_minimum_size = Vector2(120, 120)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	row.add_child(portrait)
	var bars := VBoxContainer.new()
	bars.add_theme_constant_override("separation", 6)
	row.add_child(bars)
	info_label = _label("", 34, Color(1, 0.9, 0.6))
	bars.add_child(info_label)
	hp_bar = _bar(Color(0.85, 0.2, 0.25), 30)
	bars.add_child(hp_bar)
	mp_bar = _bar(Color(0.2, 0.45, 0.95), 22)
	bars.add_child(mp_bar)
	xp_bar = _bar(Color(0.95, 0.75, 0.25), 16)
	bars.add_child(xp_bar)
	auto_button = _button("AUTO", 36)
	auto_button.custom_minimum_size = Vector2(170, 100)
	auto_button.pressed.connect(func() -> void:
		state.auto_battle = not state.auto_battle
		_refresh_hud())
	row.add_child(auto_button)
	quest_label = _label("", 32)
	quest_label.position = Vector2(28, 215)
	quest_label.add_theme_stylebox_override("normal", _style(Color(0.05, 0.06, 0.12, 0.75), Color(0.85, 0.68, 0.3, 0.7)))
	hud.add_child(quest_label)
	toast_label = _label("", 38, Color(1, 0.92, 0.6))
	toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_label.position = Vector2(-450, 330)
	toast_label.size = Vector2(900, 60)
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud.add_child(toast_label)
	# Панель умений справа внизу.
	var skills := HBoxContainer.new()
	skills.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	skills.position = Vector2(-760, -330)
	skills.add_theme_constant_override("separation", 12)
	hud.add_child(skills)
	for i in SKILL_DEFS.size():
		var b := TextureButton.new()
		b.texture_normal = _tex("icon_%d" % int(SKILL_DEFS[i]["icon"]))
		b.custom_minimum_size = Vector2(128, 128)
		b.ignore_texture_size = true
		b.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_COVERED
		b.pressed.connect(_cast_skill.bind(i))
		skills.add_child(b)
		skill_buttons.append(b)
	ult_button = _button("УЛЬТА", 36)
	ult_button.custom_minimum_size = Vector2(210, 150)
	ult_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ult_button.position = Vector2(-250, -480)
	ult_button.pressed.connect(_cast_ult)
	hud.add_child(ult_button)
	# Нижнее меню окон.
	var menu := HBoxContainer.new()
	menu.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	menu.offset_top = -104
	menu.offset_bottom = -12
	menu.alignment = BoxContainer.ALIGNMENT_CENTER
	menu.add_theme_constant_override("separation", 10)
	hud.add_child(menu)
	for item in [["Герой", "hero"], ["Сумка", "bag"], ["Умения", "skills"], ["Карта", "map"], ["AUTO", "auto"], ["Настройки", "settings"]]:
		var b := _button(str(item[0]), 30)
		b.custom_minimum_size = Vector2(165, 84)
		b.pressed.connect(_open_window.bind(str(item[1])))
		menu.add_child(b)
	# Окно.
	window_panel = PanelContainer.new()
	window_panel.set_anchors_preset(Control.PRESET_CENTER)
	window_panel.position = Vector2(-470, -620)
	window_panel.size = Vector2(940, 1240)
	window_panel.add_theme_stylebox_override("panel", _style(Color(0.05, 0.06, 0.13, 0.96), Color(0.9, 0.72, 0.35), 24))
	window_panel.visible = false
	hud.add_child(window_panel)
	var wv := VBoxContainer.new()
	window_panel.add_child(wv)
	window_title = _label("", 44, Color(1, 0.9, 0.6))
	wv.add_child(window_title)
	window_text = RichTextLabel.new()
	window_text.custom_minimum_size = Vector2(880, 980)
	window_text.add_theme_font_size_override("normal_font_size", 32)
	window_text.add_theme_color_override("default_color", Color(0.95, 0.94, 0.9))
	window_text.bbcode_enabled = true
	wv.add_child(window_text)
	var close := _button("Закрыть", 36)
	close.pressed.connect(func() -> void: window_panel.visible = false)
	wv.add_child(close)
	# Леттербокс и название ульты.
	letterbox_top = ColorRect.new()
	letterbox_top.color = Color.BLACK
	letterbox_top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	letterbox_top.size = Vector2(1080, 0)
	hud.add_child(letterbox_top)
	letterbox_bottom = ColorRect.new()
	letterbox_bottom.color = Color.BLACK
	letterbox_bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	letterbox_bottom.size = Vector2(1080, 0)
	hud.add_child(letterbox_bottom)
	ult_title = _label("", 64, Color(1, 0.88, 0.5))
	ult_title.set_anchors_preset(Control.PRESET_CENTER)
	ult_title.position = Vector2(-500, -420)
	ult_title.size = Vector2(1000, 90)
	ult_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ult_title.visible = false
	hud.add_child(ult_title)
	_refresh_hud()

func _refresh_hud() -> void:
	if not in_world or info_label == null:
		return
	info_label.text = "%s · %s · ур. %d · БМ %d\n🪙 %d   💎 %d" % [
		state.hero_name, _class_def()["name"], state.level,
		CombatScript.battle_power(hero_stats), state.gold, state.crystals]
	hp_bar.value = 100.0 * hero_hp / maxf(1.0, float(hero_stats["hp"]))
	mp_bar.value = 100.0 * hero_mp / maxf(1.0, float(hero_stats["mp"]))
	xp_bar.value = 100.0 * float(state.xp) / float(state.xp_for_level(state.level))
	var q: Dictionary = QUESTS[mini(state.quest_index, QUESTS.size() - 1)]
	quest_label.text = "📜 %s  %d/%d" % [q["text"], state.quest_progress, int(q["need"])]
	auto_button.text = "AUTO ✓" if state.auto_battle else "AUTO"
	ult_button.text = "УЛЬТА\n%d%%" % int(ult_energy)
	ult_button.modulate = Color(1.4, 1.25, 0.8) if ult_energy >= 100.0 else Color.WHITE

func _toast(text: String) -> void:
	if toast_label:
		toast_label.text = text
		toast_label.modulate.a = 1.0
		var tw := create_tween()
		tw.tween_interval(2.2)
		tw.tween_property(toast_label, "modulate:a", 0.0, 0.8)

func _spawn_monster(boss: bool) -> void:
	var def: Dictionary = MONSTER_DEFS[0] if boss else MONSTER_DEFS[rng.randi_range(1, MONSTER_DEFS.size() - 1)]
	var lvl: int = state.level + rng.randi_range(0, 2) + (3 if boss else 0)
	var node := Sprite2D.new()
	node.texture = _tex("monster_%d" % int(def["sprite"]))
	node.scale = Vector2.ONE * float(def["scale"])
	node.offset = Vector2(0, -220)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/character.gdshader")
	node.material = mat
	var angle := rng.randf() * TAU
	var dist := rng.randf_range(520.0, 820.0)
	node.position = (hero_pos + Vector2(cos(angle), sin(angle) * 0.7) * dist).clamp(Vector2(160, 300), WORLD_SIZE - Vector2(160, 160))
	world_root.add_child(node)
	var shadow := _make_shadow(70.0 if not boss else 130.0)
	shadow.position = node.position
	world_root.add_child(shadow)
	var hp: float = (140.0 + lvl * 46.0) * float(def["hp"])
	var bar := ProgressBar.new()
	bar.min_value = 0; bar.max_value = 100; bar.value = 100
	bar.custom_minimum_size = Vector2(150 if not boss else 320, 16)
	bar.size = bar.custom_minimum_size
	bar.show_percentage = false
	bar.add_theme_stylebox_override("background", _style(Color(0.05, 0.05, 0.1, 0.8), Color(0.6, 0.2, 0.2), 6))
	bar.add_theme_stylebox_override("fill", _style(Color(0.9, 0.25, 0.3), Color(0.9, 0.25, 0.3), 6))
	bar.z_index = 400
	world_root.add_child(bar)
	var name_label := _label("%s · %d" % [def["name"], lvl], 26, Color(1, 0.85, 0.8))
	name_label.z_index = 400
	world_root.add_child(name_label)
	monsters.append({
		"node": node, "shadow": shadow, "bar": bar, "label": name_label, "def": def,
		"level": lvl, "hp": hp, "max_hp": hp, "boss": boss, "atk_cd": rng.randf_range(0.4, 1.2),
		"flash": 0.0, "dead": false, "wander_t": rng.randf_range(1.0, 3.0),
		"wander_dir": Vector2.ZERO, "stun": 0.0,
	})
	if boss:
		_toast("⚔ Каменный хранитель пробудился!")
		shake = 14.0

func _process(delta: float) -> void:
	if not in_world:
		return
	elapsed += delta
	save_timer += delta
	if save_timer > 30.0:
		save_timer = 0.0
		state.save_game()
	attack_cd = maxf(0.0, attack_cd - delta)
	for i in skill_cds.size():
		skill_cds[i] = maxf(0.0, float(skill_cds[i]) - delta)
		if i < skill_buttons.size():
			skill_buttons[i].modulate = Color(0.45, 0.45, 0.55) if float(skill_cds[i]) > 0.0 else Color.WHITE
	hero_mp = minf(float(hero_stats["mp"]), hero_mp + float(hero_stats["mp_regen"]) * delta)
	hero_hp = minf(float(hero_stats["hp"]), hero_hp + float(hero_stats["hp_regen"]) * delta * 0.4)
	_update_target()
	_update_hero(delta)
	_update_monsters(delta)
	if camera:
		var target_pos := hero_pos + Vector2(0, -120)
		camera.position = camera.position.lerp(target_pos, clampf(delta * 5.0, 0.0, 1.0))
		if shake > 0.1:
			camera.offset = Vector2(rng.randf_range(-shake, shake), rng.randf_range(-shake, shake))
			shake = lerpf(shake, 0.0, delta * 7.0)
		else:
			camera.offset = Vector2.ZERO
	_refresh_hud()

func _update_target() -> void:
	if not target.is_empty() and (bool(target.get("dead", true)) or not is_instance_valid(target.get("node"))):
		target = {}
	if target.is_empty():
		var best := 1e9
		for m in monsters:
			if bool(m["dead"]):
				continue
			var d: float = hero_pos.distance_to(m["node"].position)
			if d < best:
				best = d
				target = m

func _hero_frame(idx: int) -> void:
	var t := _tex("hero_%d" % idx)
	if t:
		hero.texture = t

func _update_hero(delta: float) -> void:
	hero_anim_t += delta
	var move := Vector2.ZERO
	if joy_vector.length() > 0.15:
		move = joy_vector
	elif state.auto_battle and not target.is_empty() and not cinematic:
		var tp: Vector2 = target["node"].position
		var d := hero_pos.distance_to(tp)
		if d > 190.0:
			move = (tp - hero_pos).normalized()
		elif attack_cd <= 0.0:
			_hero_attack()
			attack_cd = 0.85 / float(hero_stats["atk_speed"])
		# AUTO-умения по готовности.
		if ult_energy >= 100.0:
			_cast_ult()
		else:
			for i in SKILL_DEFS.size():
				if float(skill_cds[i]) <= 0.0 and hero_mp >= 18.0:
					_cast_skill(i)
					break
	if move != Vector2.ZERO:
		hero_pos = (hero_pos + move * float(hero_stats["move_speed"]) * delta).clamp(Vector2(120, 260), WORLD_SIZE - Vector2(120, 120))
		facing = signf(move.x) if absf(move.x) > 0.1 else facing
		if hero_anim != "attack" and hero_anim != "cast" and hero_anim != "ult":
			_hero_frame(1 if int(elapsed * 7.0) % 2 == 0 else 2)
	elif hero_anim == "idle":
		_hero_frame(0)
	if hero_anim in ["attack", "cast", "ult"] and hero_anim_t > 0.45:
		hero_anim = "idle"
		hero_anim_t = 0.0
	hero.position = hero_pos + Vector2(0, sin(elapsed * 2.4) * 4.0)
	hero.scale.x = 0.52 * facing
	hero_shadow.position = hero_pos
	var mat := hero.material as ShaderMaterial
	if mat:
		mat.set_shader_parameter("cast_glow", 0.8 if hero_anim in ["cast", "ult"] else 0.15)

func _hero_attack() -> void:
	if target.is_empty():
		return
	combo_step = (combo_step + 1) % 3
	hero_anim = "attack"
	hero_anim_t = 0.0
	_hero_frame(3)
	await get_tree().create_timer(0.12).timeout
	if not is_instance_valid(hero):
		return
	_hero_frame(4)
	_play_tone(320.0 + combo_step * 60.0, 0.07)
	if target.is_empty() or bool(target.get("dead", true)):
		return
	var mstats := {"phys_def": 3.0 + float(target["level"]) * 1.1, "mag_def": 3.0,
		"evasion": 0.03, "block_chance": 0.05, "block_power": 0.4, "damage_reduction": 0.0}
	var r: Dictionary = CombatScript.strike(hero_stats, mstats, 1.0 + combo_step * 0.18, false, rng)
	_damage_monster(target, int(r["damage"]), bool(r["crit"]))
	ult_energy = minf(100.0, ult_energy + 7.0)

func _damage_monster(m: Dictionary, dmg: int, crit: bool) -> void:
	if bool(m["dead"]):
		return
	m["hp"] = float(m["hp"]) - dmg
	m["flash"] = 1.0
	_damage_number(m["node"].position + Vector2(rng.randf_range(-40, 40), -300), str(dmg), crit)
	if crit:
		shake = maxf(shake, 6.0)
	if float(m["hp"]) <= 0.0:
		_kill_monster(m)

func _kill_monster(m: Dictionary) -> void:
	m["dead"] = true
	var boss := bool(m["boss"])
	var lvl := int(m["level"])
	var gold_gain := int((18 + lvl * 7) * rng.randf_range(0.8, 1.4) * (12.0 if boss else 1.0))
	var xp_gain := int((26 + lvl * 12) * (10.0 if boss else 1.0))
	var levels: int = state.add_rewards(gold_gain, 5 if boss else 0, xp_gain)
	state.kills += 1
	_damage_number(m["node"].position + Vector2(0, -360), "+%d 🪙" % gold_gain, false, Color(1, 0.85, 0.4))
	_spawn_vfx(0 if boss else 4, m["node"].position, 0.7 if boss else 0.45)
	_maybe_drop(boss)
	if levels > 0:
		_toast("🎉 Уровень %d!" % state.level)
		_spawn_vfx(3, hero_pos, 0.9)
		_recalc_stats()
		hero_hp = float(hero_stats["hp"])
		_play_tone(880.0, 0.25)
	# Задание.
	state.quest_progress += 1
	var q: Dictionary = QUESTS[mini(state.quest_index, QUESTS.size() - 1)]
	if state.quest_progress >= int(q["need"]):
		state.quest_progress = 0
		state.quest_index = mini(state.quest_index + 1, QUESTS.size() - 1)
		state.add_rewards(300 + state.level * 40, 10, 120)
		_toast("📜 Задание выполнено! Награда получена")
		boss_spawned_for_quest = false
	if state.quest_index == 3 and not boss_spawned_for_quest:
		boss_spawned_for_quest = true
		_spawn_monster(true)
	# Растворение и респаун.
	var node: Sprite2D = m["node"]
	var mat := node.material as ShaderMaterial
	var tw := create_tween()
	tw.tween_method(func(v: float) -> void:
		if mat: mat.set_shader_parameter("dissolve", v), 0.0, 1.0, 0.7)
	tw.tween_callback(func() -> void:
		for key in ["node", "shadow", "bar", "label"]:
			if is_instance_valid(m[key]):
				m[key].queue_free()
		monsters.erase(m)
		if in_world:
			_spawn_monster(false))
	state.save_game()

func _maybe_drop(boss: bool) -> void:
	if rng.randf() > (0.9 if boss else 0.16):
		return
	var slots := ["weapon", "armor", "helmet", "boots", "ring", "amulet"]
	var rarities := ["Обычный", "Необычный", "Редкий", "Эпический", "Легендарный", "Мифический"]
	var ri := clampi(int(pow(rng.randf(), 2.2) * rarities.size()) + (2 if boss else 0), 0, rarities.size() - 1)
	var slot_name: String = slots[rng.randi_range(0, slots.size() - 1)]
	var item := {
		"slot": slot_name, "rarity": rarities[ri],
		"name": "%s предмет Рассвета" % rarities[ri],
		"atk": int((4 + state.level * 2) * (1.0 + ri * 0.55)),
		"hp": int((20 + state.level * 9) * (1.0 + ri * 0.5)),
	}
	state.inventory.append(item)
	_toast("🎁 Добыча: %s (атака +%d)" % [item["name"], int(item["atk"])])
	# AUTO-экипировка, если лучше текущего.
	var cur: Dictionary = state.equipment.get(slot_name, {})
	if int(item["atk"]) > int(cur.get("atk", 0)):
		state.equipment[slot_name] = item
		_recalc_stats()

func _update_monsters(delta: float) -> void:
	for m in monsters.duplicate():
		if bool(m["dead"]) or not is_instance_valid(m["node"]):
			continue
		var node: Sprite2D = m["node"]
		m["flash"] = maxf(0.0, float(m["flash"]) - delta * 6.0)
		var mat := node.material as ShaderMaterial
		if mat:
			mat.set_shader_parameter("hit_flash", float(m["flash"]) * 0.85)
		var d := node.position.distance_to(hero_pos)
		m["stun"] = maxf(0.0, float(m["stun"]) - delta)
		if float(m["stun"]) <= 0.0:
			if d < 760.0 and d > 165.0:
				node.position += (hero_pos - node.position).normalized() * (95.0 if bool(m["boss"]) else 130.0) * delta
			elif d <= 175.0:
				m["atk_cd"] = float(m["atk_cd"]) - delta
				if float(m["atk_cd"]) <= 0.0:
					m["atk_cd"] = rng.randf_range(1.1, 1.7)
					_monster_attack(m)
			else:
				m["wander_t"] = float(m["wander_t"]) - delta
				if float(m["wander_t"]) <= 0.0:
					m["wander_t"] = rng.randf_range(1.5, 3.5)
					m["wander_dir"] = Vector2(rng.randf_range(-1, 1), rng.randf_range(-0.6, 0.6)).normalized()
				node.position = (node.position + m["wander_dir"] * 55.0 * delta).clamp(Vector2(140, 300), WORLD_SIZE - Vector2(140, 140))
		node.scale.x = absf(node.scale.x) * (1.0 if hero_pos.x >= node.position.x else -1.0)
		m["shadow"].position = node.position
		var bar: ProgressBar = m["bar"]
		bar.position = node.position + Vector2(-bar.size.x / 2.0, -430 if bool(m["boss"]) else -330)
		bar.value = 100.0 * float(m["hp"]) / float(m["max_hp"])
		m["label"].position = bar.position + Vector2(0, -38)

func _monster_attack(m: Dictionary) -> void:
	if elapsed < shield_until:
		_damage_number(hero_pos + Vector2(0, -340), "БЛОК", false, Color(0.7, 0.85, 1))
		return
	var astats := hero_stats.duplicate()
	var mstats := {"phys_atk": (9.0 + float(m["level"]) * 3.4) * float(m["def"]["atk"]),
		"mag_atk": 8.0, "accuracy": 0.9, "crit_chance": 0.06, "crit_damage": 1.5,
		"phys_penetration": 0.0, "mag_penetration": 0.0}
	var r: Dictionary = CombatScript.strike(mstats, astats, 1.0, false, rng)
	var dmg := int(r["damage"])
	hero_hp -= dmg
	_damage_number(hero_pos + Vector2(rng.randf_range(-40, 40), -340), "-%d" % dmg, bool(r["crit"]), Color(1, 0.55, 0.5))
	ult_energy = minf(100.0, ult_energy + 4.0)
	if hero_hp <= 0.0:
		# Бесплатное возрождение без потерь (GDD).
		hero_hp = float(hero_stats["hp"])
		hero_pos = Vector2(1024, 1250)
		_toast("✨ Возрождение у Деревни Рассвета")
		_spawn_vfx(4, hero_pos, 0.9)

func _cast_skill(i: int) -> void:
	if not in_world or cinematic or float(skill_cds[i]) > 0.0 or hero_mp < 18.0:
		return
	var def: Dictionary = SKILL_DEFS[i]
	skill_cds[i] = float(def["cd"])
	hero_mp -= 18.0
	hero_anim = "cast"
	hero_anim_t = 0.0
	_hero_frame(5)
	_play_tone(520.0 + i * 70.0, 0.16)
	if float(def["radius"]) < 0.0:
		shield_until = elapsed + 4.0
		_spawn_vfx(int(def["vfx"]), hero_pos, 0.75)
		_toast("🛡 Щит веры")
		return
	var center: Vector2 = target["node"].position if not target.is_empty() else hero_pos + Vector2(facing * 240, 0)
	_spawn_vfx(int(def["vfx"]), center, 0.8)
	shake = maxf(shake, 7.0)
	for m in monsters.duplicate():
		if bool(m["dead"]):
			continue
		if float(def["radius"]) == 0.0 and m != target:
			continue
		if float(def["radius"]) > 0.0 and m["node"].position.distance_to(center) > float(def["radius"]):
			continue
		var mstats := {"phys_def": 3.0 + float(m["level"]), "mag_def": 3.0, "evasion": 0.0,
			"block_chance": 0.0, "block_power": 0.4, "damage_reduction": 0.0}
		var r: Dictionary = CombatScript.strike(hero_stats, mstats, float(def["mult"]), true, rng)
		if i == 4:
			m["stun"] = 2.2
			var mm := m["node"].material as ShaderMaterial
			if mm:
				mm.set_shader_parameter("frozen", 0.9)
				get_tree().create_timer(2.2).timeout.connect(func() -> void:
					if is_instance_valid(m["node"]) and mm:
						mm.set_shader_parameter("frozen", 0.0))
		_damage_monster(m, int(r["damage"]), bool(r["crit"]))
	ult_energy = minf(100.0, ult_energy + 10.0)

func _cast_ult() -> void:
	if not in_world or cinematic or ult_energy < 100.0:
		return
	ult_energy = 0.0
	cinematic = true
	hero_anim = "ult"
	hero_anim_t = 0.0
	_hero_frame(7)
	_play_tone(196.0, 0.5)
	var ult_names := {"paladin": "⚔ НЕБЕСНЫЙ МЕЧ", "ranger": "🏹 БУРЯ СТРЕЛ",
		"priest": "👼 НЕБЕСНЫЙ АНГЕЛ", "assassin": "🌑 ТЕНЕВЫЕ КОПИИ"}
	ult_title.text = str(ult_names.get(state.class_id, "УЛЬТА"))
	ult_title.visible = true
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(letterbox_top, "size:y", 190.0, 0.35)
	tw.tween_property(letterbox_bottom, "size:y", 190.0, 0.35)
	if camera:
		tw.tween_property(camera, "zoom", Vector2(1.45, 1.45), 0.4)
	Engine.time_scale = 0.35
	await get_tree().create_timer(0.45, true, false, true).timeout
	Engine.time_scale = 1.0
	_spawn_vfx(1, hero_pos + Vector2(facing * 260, -60), 0.95)
	_spawn_vfx(0, hero_pos + Vector2(facing * 260, 0), 0.8)
	shake = 20.0
	_play_tone(98.0, 0.6)
	for m in monsters.duplicate():
		if bool(m["dead"]):
			continue
		if m["node"].position.distance_to(hero_pos) < 620.0:
			var mstats := {"phys_def": 2.0, "mag_def": 2.0, "evasion": 0.0,
				"block_chance": 0.0, "block_power": 0.4, "damage_reduction": 0.0}
			var r: Dictionary = CombatScript.strike(hero_stats, mstats, 5.2, true, rng)
			_damage_monster(m, int(r["damage"]), true)
	await get_tree().create_timer(0.8).timeout
	ult_title.visible = false
	var tw2 := create_tween()
	tw2.set_parallel(true)
	tw2.tween_property(letterbox_top, "size:y", 0.0, 0.35)
	tw2.tween_property(letterbox_bottom, "size:y", 0.0, 0.35)
	if camera:
		tw2.tween_property(camera, "zoom", Vector2(1.15, 1.15), 0.4)
	cinematic = false
	hero_anim = "idle"

func _spawn_vfx(idx: int, pos: Vector2, scl: float) -> void:
	var s := Sprite2D.new()
	s.texture = _tex("vfx_%d" % idx)
	s.position = pos + Vector2(0, -140)
	s.scale = Vector2.ONE * scl
	s.z_index = 600
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	s.material = mat
	fx_root.add_child(s)
	s.modulate.a = 0.0
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(s, "modulate:a", 1.0, 0.1)
	tw.tween_property(s, "scale", Vector2.ONE * scl * 1.35, 0.55)
	tw.chain().tween_property(s, "modulate:a", 0.0, 0.35)
	tw.chain().tween_callback(s.queue_free)
	# Частицы-искры.
	var p := CPUParticles2D.new()
	p.position = pos + Vector2(0, -120)
	p.amount = 42
	p.lifetime = 0.8
	p.one_shot = true
	p.explosiveness = 0.9
	p.direction = Vector2(0, -1)
	p.spread = 180.0
	p.initial_velocity_min = 140.0
	p.initial_velocity_max = 380.0
	p.gravity = Vector2(0, 260)
	p.scale_amount_min = 3.0
	p.scale_amount_max = 7.0
	p.color = Color(1, 0.85, 0.45)
	p.z_index = 610
	fx_root.add_child(p)
	p.emitting = true
	get_tree().create_timer(1.2).timeout.connect(p.queue_free)

func _damage_number(pos: Vector2, text: String, crit: bool, color := Color(1, 0.95, 0.85)) -> void:
	var l := _label(text, 46 if crit else 34, Color(1, 0.8, 0.3) if crit else color)
	l.position = pos
	l.z_index = 700
	fx_root.add_child(l)
	l.pivot_offset = Vector2(40, 30)
	l.scale = Vector2.ONE * 0.4
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "scale", Vector2.ONE * (1.25 if crit else 1.0), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "position:y", pos.y - 130.0, 0.85)
	tw.chain().tween_property(l, "modulate:a", 0.0, 0.3)
	tw.chain().tween_callback(l.queue_free)

func _unhandled_input(event: InputEvent) -> void:
	if not in_world:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and t.position.x < 480.0 and t.position.y > 900.0:
			joy_touch_id = t.index
			joy_origin = t.position
		elif not t.pressed and t.index == joy_touch_id:
			joy_touch_id = -1
			joy_vector = Vector2.ZERO
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == joy_touch_id:
			joy_vector = ((d.position - joy_origin) / 130.0).limit_length(1.0)
	elif event is InputEventKey and event.pressed:
		match (event as InputEventKey).keycode:
			KEY_1: _cast_skill(0)
			KEY_2: _cast_skill(1)
			KEY_3: _cast_skill(2)
			KEY_4: _cast_skill(3)
			KEY_5: _cast_skill(4)
			KEY_SPACE: _cast_ult()

func _physics_process(_delta: float) -> void:
	if not in_world:
		return
	var kb := Vector2(
		Input.get_action_strength("ui_right") - Input.get_action_strength("ui_left"),
		Input.get_action_strength("ui_down") - Input.get_action_strength("ui_up"))
	if kb.length() > 0.1:
		joy_vector = kb.normalized()
	elif joy_touch_id == -1:
		joy_vector = Vector2.ZERO

func _open_window(kind: String) -> void:
	window_panel.visible = true
	var lines: Array = []
	match kind:
		"hero":
			window_title.text = "Герой"
			lines.append("[b]%s[/b] · %s · уровень %d" % [state.hero_name, _class_def()["name"], state.level])
			lines.append("Боевая мощь: %d" % CombatScript.battle_power(hero_stats))
			lines.append("HP %d · MP %d" % [int(hero_stats["hp"]), int(hero_stats["mp"])])
			lines.append("Физ. атака %d · Маг. атака %d" % [int(hero_stats["phys_atk"]), int(hero_stats["mag_atk"])])
			lines.append("Физ. защита %d · Маг. защита %d" % [int(hero_stats["phys_def"]), int(hero_stats["mag_def"])])
			lines.append("Крит %.1f%% · урон крита x%.2f" % [float(hero_stats["crit_chance"]) * 100.0, float(hero_stats["crit_damage"])])
			lines.append("Побед: %d" % state.kills)
			lines.append("\nЭкипировка:")
			if state.equipment.is_empty():
				lines.append("— пока пусто, добывайте в бою")
			for slot_name in state.equipment:
				var it: Dictionary = state.equipment[slot_name]
				lines.append("• %s: %s +%d (атака %d, HP %d)" % [slot_name, it["name"],
					int(state.enhance.get(slot_name, 0)), int(it["atk"]), int(it["hp"])])
		"bag":
			window_title.text = "Сумка"
			lines.append("Золото 🪙 %d · Кристаллы 💎 %d" % [state.gold, state.crystals])
			lines.append("Предметов: %d" % state.inventory.size())
			for it in state.inventory.slice(maxi(0, state.inventory.size() - 14)):
				lines.append("• %s [%s] атака %d HP %d" % [it["name"], it["slot"], int(it["atk"]), int(it["hp"])])
			lines.append("\nЗаточка оружия: кнопка ниже в бою — AUTO GROWTH экипирует лучшее автоматически.")
		"skills":
			window_title.text = "Умения"
			for i in SKILL_DEFS.size():
				lines.append("• %s — перезарядка %d с" % [SKILL_DEFS[i]["name"], int(SKILL_DEFS[i]["cd"])])
			lines.append("• Ульта — энергия 100%%, кинематографичная")
			var skills_db: Variant = db.get("skills", null)
			if skills_db is Dictionary:
				lines.append("\nВ базе контента умений: %d (10 классов)" % int(skills_db.get("count", 0)))
			elif skills_db is Array:
				lines.append("\nВ базе контента умений: %d (10 классов)" % skills_db.size())
		"map":
			window_title.text = "Карта Этернии"
			var regions := ["Рассвет (1–30)", "Изумруд (31–60)", "Сумрак (61–90)", "Королевство (91–120)",
				"Пески (121–150)", "Пламя (151–180)", "Драконы (181–210)", "Бездна (211–240)",
				"Мороз (241–270)", "Небеса (271–300)"]
			for i in regions.size():
				lines.append("%s %s" % ["▶" if i == state.region_index else "·", regions[i]])
			lines.append("\nСейчас: Деревня Рассвета. Телепорты открываются по мере глав.")
		"auto":
			window_title.text = "AUTO и AFK"
			lines.append("AUTO-бой: %s" % ("включён" if state.auto_battle else "выключен"))
			lines.append("Автоквест: включён")
			lines.append("AFK-доход: до 24 часов, эффективность 70%%")
			lines.append("Награда начисляется один раз, без повторной выдачи.")
		"settings":
			window_title.text = "Настройки"
			lines.append("Графика: Mobile Vulkan, HD-2.5D")
			lines.append("Язык: русский · Офлайн · Без рекламы и доната")
			lines.append("Сохранение: автоматически каждые 30 секунд, 3 слота")
			lines.append("Версия среза: 0.1.0 (разработка P00–P24)")
	window_text.text = "\n".join(lines)

func _build_audio() -> void:
	audio_player = AudioStreamPlayer.new()
	add_child(audio_player)

func _play_tone(freq: float, duration: float) -> void:
	if audio_player == null:
		return
	var rate := 22050
	var frames := int(rate * duration)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		var t := float(i) / rate
		var env := 1.0 - float(i) / float(frames)
		var v := int(sin(TAU * freq * t) * env * 9000.0)
		data.encode_s16(i * 2, v)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.data = data
	audio_player.stream = stream
	audio_player.play()

func _run_autotest() -> void:
	var failures: Array = []
	# Бой.
	var trng := RandomNumberGenerator.new()
	trng.seed = 42
	var primary := {"strength": 16, "agility": 8, "intellect": 8, "endurance": 16, "spirit": 12, "luck": 8}
	var stats: Dictionary = CombatScript.derive_stats(primary, 10, {})
	if CombatScript.SECONDARY_STATS.size() != 36:
		failures.append("secondary stats count")
	var total_dmg := 0
	for i in 100:
		var r: Dictionary = CombatScript.strike(stats, stats, 1.0, false, trng)
		total_dmg += int(r["damage"])
	if total_dmg <= 0:
		failures.append("combat damage")
	if CombatScript.reaction("fire", "ice") != "explosion":
		failures.append("reaction")
	# Состояние: опыт, заточка, AFK без повторной выдачи, сохранение.
	var s: RefCounted = GameStateScript.new()
	s.slot = 2
	var levels: int = s.add_xp(5000)
	if levels <= 0 or s.level <= 1:
		failures.append("xp levels")
	s.gold = 100000
	var before: int = int(s.enhance.get("weapon", 0))
	for i in 20:
		s.try_enhance("weapon", trng)
	if int(s.enhance.get("weapon", 0)) <= before:
		failures.append("enhance")
	var now := int(Time.get_unix_time_from_system())
	s.last_seen_unix = now - 3600 * 30  # 30 часов -> кап 24
	var r1: Dictionary = s.claim_afk(now, 1000, 800)
	var gold_after: int = s.gold
	var r2: Dictionary = s.claim_afk(now, 1000, 800)
	if int(r1["gold"]) <= 0 or int(r2["gold"]) != 0 or s.gold != gold_after:
		failures.append("afk double claim")
	if int(r1["seconds"]) > 24 * 3600:
		failures.append("afk cap")
	if not s.save_game():
		failures.append("save")
	var s2: RefCounted = GameStateScript.new()
	s2.slot = 2
	if not s2.load_game() or s2.level != s.level or s2.gold != s.gold:
		failures.append("load")
	# Базы контента.
	_load_database()
	for n in ["classes", "skills", "regions", "monsters"]:
		if not db.has(n):
			failures.append("db missing " + n)
	if failures.is_empty():
		print("AUTOTEST_OK level=%d gold=%d dmg100=%d db=%s" % [s.level, s.gold, total_dmg, str(db.keys())])
	else:
		print("AUTOTEST_FAIL ", failures)
	get_tree().quit(0 if failures.is_empty() else 1)
