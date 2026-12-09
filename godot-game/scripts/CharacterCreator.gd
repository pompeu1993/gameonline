extends Control

var _skin_idx: int = 0
var _hair_style_idx: int = 0
var _hair_color_idx: int = 0
var _outfit_style_idx: int = 0
var _outfit_color_idx: int = 0

var _preview_dirs: Array = ["down", "left", "up", "right"]
var _preview_dir_idx: int = 0
var _preview_walking: bool = true

const CharacterVisualScript := preload("res://scripts/CharacterVisual.gd")

var _preview_char: Node2D

@onready var panel: PanelContainer = $Center/Panel
@onready var margin_box: MarginContainer = $Center/Panel/Margin
@onready var main_hbox: HBoxContainer = $Center/Panel/Margin/HBox
@onready var left_col: VBoxContainer = $Center/Panel/Margin/HBox/LeftCol
@onready var right_col: VBoxContainer = $Center/Panel/Margin/HBox/RightCol
@onready var preview_box: PanelContainer = $Center/Panel/Margin/HBox/LeftCol/PreviewBox
@onready var preview_anchor: Node2D = $Center/Panel/Margin/HBox/LeftCol/PreviewBox/PreviewViewport/PreviewAnchor
@onready var name_input: LineEdit = $Center/Panel/Margin/HBox/RightCol/NameInput
@onready var hair_label: Label = $Center/Panel/Margin/HBox/RightCol/HairStyleRow/HairStyleLabel
@onready var outfit_label: Label = $Center/Panel/Margin/HBox/RightCol/OutfitStyleRow/OutfitStyleLabel
@onready var skin_swatches: HBoxContainer = $Center/Panel/Margin/HBox/RightCol/SkinSwatches
@onready var hair_swatches: HBoxContainer = $Center/Panel/Margin/HBox/RightCol/HairSwatches
@onready var outfit_swatches: HBoxContainer = $Center/Panel/Margin/HBox/RightCol/OutfitSwatches
@onready var status_label: Label = $Center/Panel/Margin/HBox/RightCol/StatusLabel
@onready var create_button: Button = $Center/Panel/Margin/HBox/RightCol/CreateButton

@onready var btn_rotate: Button = $Center/Panel/Margin/HBox/LeftCol/PreviewControls/RotateBtn
@onready var btn_walk: Button = $Center/Panel/Margin/HBox/LeftCol/PreviewControls/WalkBtn
@onready var btn_random: Button = $Center/Panel/Margin/HBox/LeftCol/PreviewControls/RandomBtn

@onready var btn_hair_prev: Button = $Center/Panel/Margin/HBox/RightCol/HairStyleRow/HairPrev
@onready var btn_hair_next: Button = $Center/Panel/Margin/HBox/RightCol/HairStyleRow/HairNext
@onready var btn_outfit_prev: Button = $Center/Panel/Margin/HBox/RightCol/OutfitStyleRow/OutfitPrev
@onready var btn_outfit_next: Button = $Center/Panel/Margin/HBox/RightCol/OutfitStyleRow/OutfitNext

func _ready() -> void:
	_preview_char = CharacterVisualScript.new()
	_preview_char.scale = Vector2(4.5, 4.5)
	preview_anchor.add_child(_preview_char)
	_preview_char.set_name_visible(false)

	# Sugere o nome do usuario como padrao inicial
	var default_name := str(GameState.user.get("username", "")).substr(0, 16)
	name_input.text = default_name

	btn_rotate.pressed.connect(_on_rotate)
	btn_walk.pressed.connect(_on_toggle_walk)
	btn_random.pressed.connect(_on_randomize)

	btn_hair_prev.pressed.connect(func():
		_hair_style_idx = wrapi(_hair_style_idx - 1, 0, GameState.HAIR_STYLES.size())
		_refresh_preview()
	)
	btn_hair_next.pressed.connect(func():
		_hair_style_idx = wrapi(_hair_style_idx + 1, 0, GameState.HAIR_STYLES.size())
		_refresh_preview()
	)
	btn_outfit_prev.pressed.connect(func():
		_outfit_style_idx = wrapi(_outfit_style_idx - 1, 0, GameState.OUTFIT_STYLES.size())
		_refresh_preview()
	)
	btn_outfit_next.pressed.connect(func():
		_outfit_style_idx = wrapi(_outfit_style_idx + 1, 0, GameState.OUTFIT_STYLES.size())
		_refresh_preview()
	)

	create_button.pressed.connect(_on_create_pressed)
	name_input.text_submitted.connect(func(_t): _on_create_pressed())

	NetworkManager.character_created.connect(_on_character_created)
	NetworkManager.character_create_failed.connect(_on_character_create_failed)

	_build_color_swatches(skin_swatches, GameState.SKIN_COLORS, func(idx):
		_skin_idx = idx
		_refresh_preview()
	)
	_build_color_swatches(hair_swatches, GameState.HAIR_COLORS, func(idx):
		_hair_color_idx = idx
		_refresh_preview()
	)
	_build_color_swatches(outfit_swatches, GameState.OUTFIT_COLORS, func(idx):
		_outfit_color_idx = idx
		_refresh_preview()
	)

	_refresh_preview()
	_apply_responsive_layout()
	get_viewport().size_changed.connect(_apply_responsive_layout)
	name_input.grab_focus()

var _vertical_container: VBoxContainer = null

func _apply_responsive_layout() -> void:
	var vp := get_viewport_rect().size
	if vp.x <= 0:
		return
	var portrait := vp.x < 700.0
	if portrait:
		if _vertical_container == null:
			_vertical_container = VBoxContainer.new()
			_vertical_container.add_theme_constant_override("separation", 10)
			margin_box.add_child(_vertical_container)
		if left_col.get_parent() != _vertical_container:
			left_col.reparent(_vertical_container)
			right_col.reparent(_vertical_container)
		main_hbox.visible = false
		_vertical_container.visible = true
		panel.custom_minimum_size = Vector2(minf(470.0, maxf(300.0, vp.x - 24.0)), 0)
		preview_box.custom_minimum_size = Vector2(180, 156)
		preview_anchor.position = Vector2(90, 126)
		_preview_char.scale = Vector2(3.4, 3.4)
	else:
		if left_col.get_parent() != main_hbox:
			left_col.reparent(main_hbox)
			right_col.reparent(main_hbox)
		main_hbox.visible = true
		if _vertical_container != null:
			_vertical_container.visible = false
		panel.custom_minimum_size = Vector2(720, 440)
		preview_box.custom_minimum_size = Vector2(220, 240)
		preview_anchor.position = Vector2(108, 184)
		_preview_char.scale = Vector2(4.5, 4.5)

func _exit_tree() -> void:
	if NetworkManager.character_created.is_connected(_on_character_created):
		NetworkManager.character_created.disconnect(_on_character_created)
	if NetworkManager.character_create_failed.is_connected(_on_character_create_failed):
		NetworkManager.character_create_failed.disconnect(_on_character_create_failed)

func _build_color_swatches(container: HBoxContainer, palette: Array, on_pick: Callable) -> void:
	for child in container.get_children():
		child.queue_free()

	for i in range(palette.size()):
		var entry: Dictionary = palette[i]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(28, 24)
		btn.tooltip_text = str(entry.get("name", ""))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(str(entry["hex"]))
		sb.border_color = Color(0.14, 0.11, 0.09)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(4)
		var sb_hover := sb.duplicate()
		sb_hover.border_color = Color(1.0, 0.94, 0.65)
		btn.add_theme_stylebox_override("normal", sb)
		btn.add_theme_stylebox_override("hover", sb_hover)
		btn.add_theme_stylebox_override("pressed", sb_hover)
		var idx := i
		btn.pressed.connect(func(): on_pick.call(idx))
		container.add_child(btn)

func _refresh_preview() -> void:
	var hair_entry: Dictionary = GameState.HAIR_STYLES[_hair_style_idx]
	var outfit_entry: Dictionary = GameState.OUTFIT_STYLES[_outfit_style_idx]
	hair_label.text = str(hair_entry["label"])
	outfit_label.text = str(outfit_entry["label"])

	_preview_char.apply_appearance({
		"name": "",
		"skin_color": GameState.SKIN_COLORS[_skin_idx]["hex"],
		"hair_style": hair_entry["id"],
		"hair_color": GameState.HAIR_COLORS[_hair_color_idx]["hex"],
		"outfit_style": outfit_entry["id"],
		"outfit_color": GameState.OUTFIT_COLORS[_outfit_color_idx]["hex"],
	})
	_preview_char.set_motion(_preview_dirs[_preview_dir_idx], _preview_walking)
	btn_walk.text = "Parar" if _preview_walking else "Andar"

func _on_rotate() -> void:
	_preview_dir_idx = (_preview_dir_idx + 1) % _preview_dirs.size()
	_refresh_preview()

func _on_toggle_walk() -> void:
	_preview_walking = not _preview_walking
	_refresh_preview()

func _on_randomize() -> void:
	_skin_idx = randi() % GameState.SKIN_COLORS.size()
	_hair_style_idx = randi() % GameState.HAIR_STYLES.size()
	_hair_color_idx = randi() % GameState.HAIR_COLORS.size()
	_outfit_style_idx = randi() % GameState.OUTFIT_STYLES.size()
	_outfit_color_idx = randi() % GameState.OUTFIT_COLORS.size()
	_refresh_preview()

func _on_create_pressed() -> void:
	var char_name := name_input.text.strip_edges()
	if char_name.length() < 2 or char_name.length() > 16:
		status_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.50))
		status_label.text = "O nome precisa ter entre 2 e 16 caracteres."
		return

	create_button.disabled = true
	status_label.add_theme_color_override("font_color", Color(0.86, 0.94, 0.78))
	status_label.text = "Salvando personagem e preparando spawn..."

	NetworkManager.create_character({
		"name": char_name,
		"skin_color": GameState.SKIN_COLORS[_skin_idx]["hex"],
		"hair_style": GameState.HAIR_STYLES[_hair_style_idx]["id"],
		"hair_color": GameState.HAIR_COLORS[_hair_color_idx]["hex"],
		"outfit_style": GameState.OUTFIT_STYLES[_outfit_style_idx]["id"],
		"outfit_color": GameState.OUTFIT_COLORS[_outfit_color_idx]["hex"],
	})

func _on_character_created(_character_data) -> void:
	# Logo apos criar o personagem, ja entra na area de spawn do mapa!
	get_tree().change_scene_to_file("res://scenes/ForestWorld.tscn")

func _on_character_create_failed(error_message: String) -> void:
	create_button.disabled = false
	status_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.50))
	status_label.text = error_message
