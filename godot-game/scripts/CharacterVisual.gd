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

var _name_label: Label
var _bubble_panel: PanelContainer
var _bubble_label: Label
var _bubble_timer: float = 0.0

var _dir: String = "down"
var _moving: bool = false
var _anim_time: float = 0.0
var _frame_col: int = 0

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

	# Nome flutuante sobre a cabeca
	_name_label = Label.new()
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_label.position = Vector2(-56, -42)
	_name_label.size = Vector2(112, 16)
	_name_label.add_theme_font_size_override("font_size", 10)
	_name_label.add_theme_color_override("font_color", Color(1.0, 0.98, 0.90))
	_name_label.add_theme_color_override("font_outline_color", Color(0.12, 0.09, 0.08, 0.95))
	_name_label.add_theme_constant_override("outline_size", 3)
	_name_label.z_index = 20
	add_child(_name_label)

	# Balao de fala temporario quando o jogador envia mensagem no chat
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
	_bubble_panel.position = Vector2(-72, -68)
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
	# Pivota nos pes do personagem (24x32 -> centro X=12, pes Y=29)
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

func set_name_visible(show_name: bool) -> void:
	_build_layers()
	_name_label.visible = show_name

func set_motion(dir: String, moving: bool) -> void:
	if DIR_ROW.has(dir):
		_dir = dir
	_moving = moving
	if not _moving:
		_frame_col = 0
		_anim_time = 0.0
		_apply_frame()

func show_chat_bubble(text: String) -> void:
	_build_layers()
	_bubble_label.text = text.substr(0, 72)
	_bubble_panel.visible = true
	_bubble_timer = 4.5

func _process(delta: float) -> void:
	if _moving:
		_anim_time += delta
		if _anim_time >= 0.14:
			_anim_time = 0.0
			_frame_col = (_frame_col + 1) % 4
			_apply_frame()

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
