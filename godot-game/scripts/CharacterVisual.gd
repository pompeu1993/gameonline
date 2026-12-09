extends Node2D
class_name CharacterVisual

const DIR_ROW := {
	"down": 0,
	"up": 1,
	"left": 2,
	"right": 3,
}

var _shadow: Sprite2D
var _body: Sprite2D
var _eyes: Sprite2D
var _outfit: Sprite2D
var _hair: Sprite2D
var _weapon_sp: Sprite2D
var _slash_sp: Sprite2D

var _name_label: Label
var _hp_bg: ColorRect
var _hp_fill: ColorRect
var _bubble_panel: PanelContainer
var _bubble_label: Label
var _bubble_timer: float = 0.0

var _dir: String = "down"
var _moving: bool = false
var _anim_time: float = 0.0
var _frame_col: int = 0

var _equipped_weapon: String = ""
var _slash_timer: float = 0.0
var _hit_flash_timer: float = 0.0
var _invuln_active: bool = false
var _invuln_blink: float = 0.0
var _cur_hp: int = 100
var _max_hp: int = 100

func _get_tex(file_name: String) -> Texture2D:
	return GameState.load_sprite(file_name)

func _ready() -> void:
	_build_layers()

func _build_layers() -> void:
	if _shadow != null:
		return

	_shadow = _make_layer("char_shadow.png", 0)
	_body = _make_layer("char_body.png", 1)
	_eyes = _make_layer("char_eyes.png", 2)
	_outfit = _make_layer("outfit_adventurer.png", 3)
	_hair = _make_layer("hair_spiky.png", 4)

	# Arma equipada na mao do personagem
	_weapon_sp = Sprite2D.new()
	_weapon_sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_weapon_sp.visible = false
	_weapon_sp.z_index = 6
	add_child(_weapon_sp)

	# Efeito visual de golpe/corte
	_slash_sp = Sprite2D.new()
	_slash_sp.texture = _get_tex("slash_fx.png")
	_slash_sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_slash_sp.visible = false
	_slash_sp.z_index = 12
	add_child(_slash_sp)

	# Nome flutuante sobre a cabeca
	_name_label = Label.new()
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_label.position = Vector2(-56, -46)
	_name_label.size = Vector2(112, 16)
	_name_label.add_theme_font_size_override("font_size", 10)
	_name_label.add_theme_color_override("font_color", Color(1.0, 0.98, 0.90))
	_name_label.add_theme_color_override("font_outline_color", Color(0.12, 0.09, 0.08, 0.95))
	_name_label.add_theme_constant_override("outline_size", 3)
	_name_label.z_index = 20
	add_child(_name_label)

	# Barra de vida compacta (aparece quando ferido ou com arma equipada)
	_hp_bg = ColorRect.new()
	_hp_bg.position = Vector2(-15, -31)
	_hp_bg.size = Vector2(30, 4)
	_hp_bg.color = Color(0.12, 0.09, 0.09, 0.88)
	_hp_bg.visible = false
	_hp_bg.z_index = 20
	add_child(_hp_bg)

	_hp_fill = ColorRect.new()
	_hp_fill.position = Vector2(1, 1)
	_hp_fill.size = Vector2(28, 2)
	_hp_fill.color = Color(0.30, 0.88, 0.36)
	_hp_bg.add_child(_hp_fill)

	# Balao de fala temporario
	_bubble_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.13, 0.16, 0.14, 0.92)
	sb.border_color = Color(0.86, 0.78, 0.56, 0.95)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	_bubble_panel.add_theme_stylebox_override("panel", sb)
	_bubble_panel.position = Vector2(-72, -72)
	_bubble_panel.custom_minimum_size = Vector2(144, 0)
	_bubble_panel.visible = false
	_bubble_panel.z_index = 25

	_bubble_label = Label.new()
	_bubble_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bubble_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bubble_label.add_theme_font_size_override("font_size", 9)
	_bubble_label.add_theme_color_override("font_color", Color(0.98, 0.96, 0.88))
	_bubble_panel.add_child(_bubble_label)
	add_child(_bubble_panel)

	_apply_frame()

func _make_layer(tex_file: String, z: int) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = _get_tex(tex_file)
	sp.hframes = 4
	sp.vframes = 4
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sp.offset = Vector2(0, -13)
	sp.z_index = z
	add_child(sp)
	return sp

func apply_appearance(data: Dictionary) -> void:
	_build_layers()
	var skin_hex := str(data.get("skin_color", "#f7d5b8"))
	var hair_style := str(data.get("hair_style", "spiky"))
	var hair_hex := str(data.get("hair_color", "#f2cb57"))
	var outfit_style := str(data.get("outfit_style", "adventurer"))
	var outfit_hex := str(data.get("outfit_color", "#3f7ec2"))
	var char_name := str(data.get("name", ""))

	_body.self_modulate = Color(skin_hex)
	_outfit.texture = _get_tex("outfit_%s.png" % outfit_style)
	_outfit.self_modulate = Color(outfit_hex)
	_hair.texture = _get_tex("hair_%s.png" % hair_style)
	_hair.self_modulate = Color(hair_hex)

	if not char_name.is_empty():
		_name_label.text = char_name
		_name_label.visible = true
	else:
		_name_label.visible = false

	if data.has("weapon"):
		set_weapon(str(data.get("weapon", "")))
	if data.has("hp"):
		set_hp(int(data.get("hp", 100)), 100)

func set_name_visible(show_name: bool) -> void:
	_build_layers()
	_name_label.visible = show_name

func set_weapon(weapon_id: String) -> void:
	_build_layers()
	_equipped_weapon = weapon_id
	if GameState.WEAPONS.has(weapon_id):
		var icon_file := str(GameState.WEAPONS[weapon_id]["icon"])
		_weapon_sp.texture = _get_tex(icon_file)
		_weapon_sp.visible = true
	else:
		_weapon_sp.visible = false
	_update_weapon_pose()
	_refresh_hp_visibility()

func set_hp(val: int, max_val: int = 100) -> void:
	_build_layers()
	_cur_hp = clampi(val, 0, max_val)
	_max_hp = max(1, max_val)
	var ratio := float(_cur_hp) / float(_max_hp)
	_hp_fill.size.x = maxf(0.0, 28.0 * ratio)
	if ratio > 0.55:
		_hp_fill.color = Color(0.30, 0.88, 0.36)
	elif ratio > 0.28:
		_hp_fill.color = Color(0.96, 0.78, 0.24)
	else:
		_hp_fill.color = Color(0.94, 0.28, 0.26)
	_refresh_hp_visibility()

func _refresh_hp_visibility() -> void:
	if _hp_bg == null:
		return
	_hp_bg.visible = _name_label.visible and (_cur_hp < _max_hp or not _equipped_weapon.is_empty())

func set_invulnerable(active: bool) -> void:
	_invuln_active = active
	if not active:
		modulate.a = 1.0

func play_hit_flash() -> void:
	_hit_flash_timer = 0.22
	modulate = Color(1.6, 0.55, 0.55, modulate.a)

func play_attack_anim(weapon_id: String, dir: String) -> void:
	_build_layers()
	if not weapon_id.is_empty() and weapon_id != _equipped_weapon:
		set_weapon(weapon_id)
	_dir = dir if DIR_ROW.has(dir) else _dir
	_slash_timer = 0.20

	var offset := Vector2(0, 14)
	var rot := PI * 0.5
	match _dir:
		"right":
			offset = Vector2(18, -10)
			rot = 0.0
		"left":
			offset = Vector2(-18, -10)
			rot = PI
		"up":
			offset = Vector2(0, -24)
			rot = -PI * 0.5
		"down":
			offset = Vector2(0, 2)
			rot = PI * 0.5

	_slash_sp.position = offset
	_slash_sp.rotation = rot
	_slash_sp.self_modulate = Color(0.55, 0.90, 1.0) if weapon_id == "staff" else Color(1.0, 0.95, 0.78)
	_slash_sp.visible = true
	_update_weapon_pose()

func set_motion(dir: String, moving: bool) -> void:
	if DIR_ROW.has(dir):
		_dir = dir
	_moving = moving
	if not _moving:
		_frame_col = 0
		_anim_time = 0.0
		_apply_frame()
	_update_weapon_pose()

func show_chat_bubble(text: String) -> void:
	_build_layers()
	_bubble_label.text = text.substr(0, 72)
	_bubble_panel.visible = true
	_bubble_timer = 4.5

func _update_weapon_pose() -> void:
	if _weapon_sp == null or not _weapon_sp.visible:
		return
	var swing := 0.85 if _slash_timer > 0.0 else 0.0
	match _dir:
		"right":
			_weapon_sp.flip_h = false
			_weapon_sp.position = Vector2(9, -11)
			_weapon_sp.rotation = swing
			_weapon_sp.z_index = 6
		"left":
			_weapon_sp.flip_h = true
			_weapon_sp.position = Vector2(-9, -11)
			_weapon_sp.rotation = -swing
			_weapon_sp.z_index = 6
		"up":
			_weapon_sp.flip_h = false
			_weapon_sp.position = Vector2(7, -14)
			_weapon_sp.rotation = -0.35 - swing * 0.8
			_weapon_sp.z_index = 0
		"down":
			_weapon_sp.flip_h = false
			_weapon_sp.position = Vector2(8, -9)
			_weapon_sp.rotation = 0.25 + swing
			_weapon_sp.z_index = 6

func _process(delta: float) -> void:
	if _moving:
		_anim_time += delta
		if _anim_time >= 0.14:
			_anim_time = 0.0
			_frame_col = (_frame_col + 1) % 4
			_apply_frame()

	if _slash_timer > 0.0:
		_slash_timer -= delta
		if _slash_timer <= 0.0:
			_slash_sp.visible = false
			_update_weapon_pose()

	if _hit_flash_timer > 0.0:
		_hit_flash_timer -= delta
		if _hit_flash_timer <= 0.0:
			modulate = Color(1.0, 1.0, 1.0, modulate.a)

	if _invuln_active:
		_invuln_blink += delta * 14.0
		modulate.a = 0.45 + 0.55 * absf(sin(_invuln_blink))

	if _bubble_timer > 0.0:
		_bubble_timer -= delta
		if _bubble_timer <= 0.0 and _bubble_panel != null:
			_bubble_panel.visible = false

func _apply_frame() -> void:
	if _body == null:
		return
	var row: int = DIR_ROW.get(_dir, 0)
	var frame_idx := row * 4 + _frame_col
	_shadow.frame = frame_idx
	_body.frame = frame_idx
	_eyes.frame = frame_idx
	_outfit.frame = frame_idx
	_hair.frame = frame_idx
