extends Control

var _is_register_mode: bool = true

@onready var main_panel: PanelContainer = $Center/Panel
@onready var decor_left: TextureRect = $DecorLeftTree
@onready var decor_right: TextureRect = $DecorRightTree
@onready var decor_bush: TextureRect = $DecorBush
@onready var tab_register: Button = $Center/Panel/Margin/VBox/ModeTabs/RegisterTab
@onready var tab_login: Button = $Center/Panel/Margin/VBox/ModeTabs/LoginTab
@onready var username_input: LineEdit = $Center/Panel/Margin/VBox/UsernameInput
@onready var password_input: LineEdit = $Center/Panel/Margin/VBox/PasswordInput
@onready var server_row: HBoxContainer = $Center/Panel/Margin/VBox/ServerRow
@onready var server_input: LineEdit = $Center/Panel/Margin/VBox/ServerRow/ServerInput
@onready var submit_button: Button = $Center/Panel/Margin/VBox/SubmitButton
@onready var status_label: Label = $Center/Panel/Margin/VBox/StatusLabel

func _ready() -> void:
	decor_left.texture = GameState.load_sprite("tree_birch_oak.png")
	decor_right.texture = GameState.load_sprite("tree_birch_oak.png")
	decor_bush.texture = GameState.load_sprite("bush_berries.png")
	if Config.is_supabase_mode():
		server_row.visible = false
	else:
		server_input.text = Config.api_base_url

	tab_register.pressed.connect(func(): _set_mode(true))
	tab_login.pressed.connect(func(): _set_mode(false))
	submit_button.pressed.connect(_on_submit)
	password_input.text_submitted.connect(func(_t): _on_submit())
	username_input.text_submitted.connect(func(_t): password_input.grab_focus())

	NetworkManager.auth_succeeded.connect(_on_auth_succeeded)
	NetworkManager.auth_failed.connect(_on_auth_failed)

	_set_mode(true)
	_update_responsive_layout()
	get_viewport().size_changed.connect(_update_responsive_layout)
	username_input.grab_focus()

func _update_responsive_layout() -> void:
	var vp := get_viewport_rect().size
	if main_panel != null and vp.x > 0:
		main_panel.custom_minimum_size.x = minf(410.0, maxf(290.0, vp.x - 28.0))
	var hide_decor := vp.x < 640.0
	if decor_left != null:
		decor_left.visible = not hide_decor
	if decor_right != null:
		decor_right.visible = not hide_decor
	if decor_bush != null:
		decor_bush.visible = not hide_decor

func _exit_tree() -> void:
	if NetworkManager.auth_succeeded.is_connected(_on_auth_succeeded):
		NetworkManager.auth_succeeded.disconnect(_on_auth_succeeded)
	if NetworkManager.auth_failed.is_connected(_on_auth_failed):
		NetworkManager.auth_failed.disconnect(_on_auth_failed)

func _set_mode(register_mode: bool) -> void:
	_is_register_mode = register_mode
	tab_register.disabled = register_mode
	tab_login.disabled = not register_mode
	submit_button.text = "Criar Conta e Montar Personagem" if register_mode else "Entrar na Floresta"
	status_label.text = ""

func _on_submit() -> void:
	var user := username_input.text.strip_edges()
	var passw := password_input.text

	if user.length() < 3:
		_show_error("Digite um usuario com pelo menos 3 caracteres.")
		return
	if passw.length() < 4:
		_show_error("Digite uma senha com pelo menos 4 caracteres.")
		return

	if not Config.is_supabase_mode():
		Config.set_server_url(server_input.text)
	submit_button.disabled = true
	status_label.add_theme_color_override("font_color", Color(0.86, 0.94, 0.78))
	status_label.text = "Conectando ao Supabase Online..." if Config.is_supabase_mode() else "Conectando ao servidor local..."

	if _is_register_mode:
		NetworkManager.register_account(user, passw)
	else:
		NetworkManager.login_account(user, passw)

func _on_auth_succeeded(character_data) -> void:
	submit_button.disabled = false
	if typeof(character_data) == TYPE_DICTIONARY and not character_data.is_empty():
		get_tree().change_scene_to_file("res://scenes/ForestWorld.tscn")
	else:
		get_tree().change_scene_to_file("res://scenes/CharacterCreator.tscn")

func _on_auth_failed(error_message: String) -> void:
	submit_button.disabled = false
	_show_error(error_message)

func _show_error(msg: String) -> void:
	status_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.50))
	status_label.text = msg
