extends Node2D

const MAP_COLS := 30 # 30 * 32 = 960 px
const MAP_ROWS := 22 # 22 * 32 = 704 px
const TILE_SIZE := 32
const SPAWN_CENTER := Vector2(480, 360)

const PLAYER_SCENE := preload("res://scenes/Player.tscn")
const REMOTE_PLAYER_SCENE := preload("res://scenes/RemotePlayer.tscn")
const JOYSTICK_SCRIPT := preload("res://scripts/VirtualJoystick.gd")

@onready var ground_layer: Node2D = $GroundLayer
@onready var ysort_layer: Node2D = $YSortLayer
@onready var ui_layer: CanvasLayer = $UI
@onready var chat_ui: PanelContainer = $UI/ChatUI
@onready var hud_name_label: Label = $UI/TopBar/Margin/HBox/PlayerNameLabel
@onready var hud_hint_label: Label = $UI/TopBar/Margin/HBox/HintLabel
@onready var hud_spacer: Control = $UI/TopBar/Margin/HBox/Spacer
@onready var hud_status_label: Label = $UI/TopBar/Margin/HBox/ConnectionLabel
@onready var fullscreen_button: Button = $UI/TopBar/Margin/HBox/FullscreenButton
@onready var logout_button: Button = $UI/TopBar/Margin/HBox/LogoutButton

var _local_player: CharacterBody2D = null
var _remote_players: Dictionary = {} # user_id -> Node2D
var _joystick: Control = null
var _is_connected: bool = false
var _initial_chat_sized: bool = false

func _ready() -> void:
	_build_forest_map()
	_spawn_local_player(GameState.character)
	_build_virtual_joystick()

	chat_ui.chat_focus_changed.connect(func(focused: bool):
		if _local_player != null:
			_local_player.input_locked = focused
	)
	fullscreen_button.pressed.connect(func(): MobileLayout.toggle_fullscreen())
	logout_button.pressed.connect(_on_logout)

	NetworkManager.ws_connected.connect(_on_ws_connected)
	NetworkManager.ws_disconnected.connect(_on_ws_disconnected)
	NetworkManager.ping_updated.connect(_on_ping_updated)
	NetworkManager.world_welcome.connect(_on_world_welcome)
	NetworkManager.player_joined.connect(_on_player_joined)
	NetworkManager.player_moved.connect(_on_player_moved)
	NetworkManager.player_left.connect(_on_player_left)
	NetworkManager.chat_received.connect(_on_chat_received)

	get_viewport().size_changed.connect(_apply_responsive_world_ui)
	MobileLayout.layout_changed.connect(func(_p, _m): _apply_responsive_world_ui())
	call_deferred("_apply_responsive_world_ui")

	hud_name_label.text = str(GameState.character.get("name", "Aventureiro"))
	hud_status_label.text = "Conectando..."
	chat_ui.add_system_message("Voce apareceu na Area de Spawn da Floresta Serena.")
	NetworkManager.connect_world()

func _exit_tree() -> void:
	NetworkManager.disconnect_world()
	if NetworkManager.ws_connected.is_connected(_on_ws_connected):
		NetworkManager.ws_connected.disconnect(_on_ws_connected)
	if NetworkManager.ws_disconnected.is_connected(_on_ws_disconnected):
		NetworkManager.ws_disconnected.disconnect(_on_ws_disconnected)
	if NetworkManager.ping_updated.is_connected(_on_ping_updated):
		NetworkManager.ping_updated.disconnect(_on_ping_updated)
	if NetworkManager.world_welcome.is_connected(_on_world_welcome):
		NetworkManager.world_welcome.disconnect(_on_world_welcome)
	if NetworkManager.player_joined.is_connected(_on_player_joined):
		NetworkManager.player_joined.disconnect(_on_player_joined)
	if NetworkManager.player_moved.is_connected(_on_player_moved):
		NetworkManager.player_moved.disconnect(_on_player_moved)
	if NetworkManager.player_left.is_connected(_on_player_left):
		NetworkManager.player_left.disconnect(_on_player_left)
	if NetworkManager.chat_received.is_connected(_on_chat_received):
		NetworkManager.chat_received.disconnect(_on_chat_received)

func _apply_responsive_world_ui() -> void:
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0 or vp.y <= 0:
		return
	var portrait := vp.y > vp.x
	hud_hint_label.visible = vp.x >= 760.0
	hud_spacer.visible = not hud_hint_label.visible
	chat_ui.configure_for_viewport(vp, MobileLayout.is_mobile)
	if not _initial_chat_sized:
		_initial_chat_sized = true
		if MobileLayout.is_mobile and portrait:
			chat_ui.set_collapsed(true)

	# Em telas verticais mobile, amplia o campo de visao para ver bem o mapa da floresta
	if _local_player != null:
		if portrait:
			_local_player.set_camera_zoom(1.38)
		elif MobileLayout.is_mobile:
			_local_player.set_camera_zoom(1.65)
		else:
			_local_player.set_camera_zoom(1.85)

	# Posiciona joystick analogico confortavelmente no canto inferior direito
	if _joystick != null:
		_joystick.offset_left = -152.0
		_joystick.offset_top = -152.0
		_joystick.offset_right = -16.0
		_joystick.offset_bottom = -16.0

func _build_virtual_joystick() -> void:
	_joystick = JOYSTICK_SCRIPT.new()
	_joystick.name = "VirtualJoystick"
	_joystick.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_joystick.offset_left = -152.0
	_joystick.offset_top = -152.0
	_joystick.offset_right = -16.0
	_joystick.offset_bottom = -16.0
	_joystick.direction_changed.connect(func(vec: Vector2):
		if _local_player != null:
			_local_player.set_joystick_dir(vec)
	)
	ui_layer.add_child(_joystick)

func _build_forest_map() -> void:
	var tex_grass: Texture2D = GameState.load_sprite("tile_grass.png")
	var tex_flowers: Texture2D = GameState.load_sprite("tile_grass_flowers.png")
	var tex_path: Texture2D = GameState.load_sprite("tile_path.png")
	var tex_water: Texture2D = GameState.load_sprite("tile_water.png")
	var tex_cliff: Texture2D = GameState.load_sprite("cliff_wall.png")
	var tex_spawn: Texture2D = GameState.load_sprite("spawn_circle.png")

	# 1. Chao leve (grama, flores, trilha arenosa e pequeno lago oeste)
	for row in range(MAP_ROWS):
		for col in range(MAP_COLS):
			var sp := Sprite2D.new()
			sp.centered = false
			sp.position = Vector2(col * TILE_SIZE, row * TILE_SIZE)
			sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

			var is_pond := (col >= 2 and col <= 6 and row >= 11 and row <= 15) and not (col == 2 and row == 11) and not (col == 6 and row == 15)
			var is_path := (
				(row >= 10 and row <= 12 and col >= 8 and col <= 22)
				or (col >= 14 and col <= 16 and row >= 5 and row <= 18)
				or (row >= 15 and row <= 16 and col >= 11 and col <= 24)
			)

			if is_pond:
				sp.texture = tex_water
			elif is_path:
				sp.texture = tex_path
			elif ((col * 7 + row * 13) % 9) == 0:
				sp.texture = tex_flowers
			else:
				sp.texture = tex_grass

			ground_layer.add_child(sp)

	# 2. Paredao rochoso ao norte
	for x in range(0, MAP_COLS * TILE_SIZE, 64):
		var cliff := Sprite2D.new()
		cliff.texture = tex_cliff
		cliff.centered = false
		cliff.position = Vector2(x, 24)
		cliff.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ground_layer.add_child(cliff)

	# Colisao da borda norte e do lago
	_add_blocker(Rect2(0, 0, MAP_COLS * TILE_SIZE, 94))
	_add_blocker(Rect2(2 * TILE_SIZE, 11 * TILE_SIZE, 5 * TILE_SIZE, 5 * TILE_SIZE))

	# 3. Area de Spawn central
	var spawn_pad := Sprite2D.new()
	spawn_pad.texture = tex_spawn
	spawn_pad.position = SPAWN_CENTER
	spawn_pad.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ground_layer.add_child(spawn_pad)

	var spawn_tag := Label.new()
	spawn_tag.text = "AREA DE SPAWN"
	spawn_tag.position = SPAWN_CENTER + Vector2(-46, 36)
	spawn_tag.add_theme_font_size_override("font_size", 9)
	spawn_tag.add_theme_color_override("font_color", Color(0.95, 0.94, 0.78, 0.85))
	spawn_tag.add_theme_color_override("font_outline_color", Color(0.12, 0.14, 0.10, 0.9))
	spawn_tag.add_theme_constant_override("outline_size", 2)
	ground_layer.add_child(spawn_tag)

	# 4. Arvores, arbustos com frutinhas vermelhas, pedras e lanternas (com Y-Sort!)
	var oak_positions := [
		Vector2(95, 165), Vector2(215, 155), Vector2(340, 145), Vector2(620, 148),
		Vector2(760, 160), Vector2(870, 180), Vector2(115, 295), Vector2(265, 255),
		Vector2(705, 275), Vector2(845, 315), Vector2(835, 470), Vector2(735, 595),
		Vector2(285, 575), Vector2(130, 605), Vector2(585, 610),
	]
	for p in oak_positions:
		_add_prop("tree_birch_oak.png", p, Vector2(0, -30), Vector2(24, 14), Vector2(0, -4))

	var pine_positions := [
		Vector2(160, 210), Vector2(795, 225), Vector2(885, 410),
		Vector2(880, 560), Vector2(75, 540), Vector2(360, 625), Vector2(665, 630),
	]
	for p in pine_positions:
		_add_prop("tree_pine.png", p, Vector2(0, -28), Vector2(18, 12), Vector2(0, -3))

	var bush_positions := [
		Vector2(375, 285), Vector2(585, 290), Vector2(335, 420), Vector2(640, 425),
		Vector2(245, 465), Vector2(545, 215), Vector2(695, 345), Vector2(400, 520),
	]
	for p in bush_positions:
		_add_prop("bush_berries.png", p, Vector2(0, -10), Vector2(20, 10), Vector2(0, -3))

	var rock_positions := [
		Vector2(240, 330), Vector2(265, 495), Vector2(640, 215), Vector2(765, 415), Vector2(350, 200),
	]
	for p in rock_positions:
		_add_prop("rock_moss.png", p, Vector2(0, -9), Vector2(24, 12), Vector2(0, -3))

	for p in [Vector2(416, 326), Vector2(544, 326), Vector2(480, 228)]:
		_add_prop("lantern.png", p, Vector2(0, -20), Vector2(10, 8), Vector2(0, -2))

	_add_prop("signpost.png", Vector2(548, 392), Vector2(0, -13), Vector2(12, 8), Vector2(0, -2))

func _add_prop(tex_name: String, pos: Vector2, sprite_offset: Vector2, col_size: Vector2, col_offset: Vector2) -> void:
	var body := StaticBody2D.new()
	body.position = pos

	var sp := Sprite2D.new()
	sp.texture = GameState.load_sprite(tex_name)
	sp.offset = sprite_offset
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	body.add_child(sp)

	if col_size.x > 0 and col_size.y > 0:
		var cs := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = col_size
		cs.shape = rect
		cs.position = col_offset
		body.add_child(cs)

	ysort_layer.add_child(body)

func _add_blocker(rect_area: Rect2) -> void:
	var body := StaticBody2D.new()
	body.position = rect_area.position + rect_area.size * 0.5
	var cs := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = rect_area.size
	cs.shape = rect
	body.add_child(cs)
	ground_layer.add_child(body)

func _spawn_local_player(data: Dictionary) -> void:
	if _local_player != null:
		_local_player.queue_free()
	_local_player = PLAYER_SCENE.instantiate()
	ysort_layer.add_child(_local_player)
	var spawn_data := data.duplicate()
	if not spawn_data.has("x") and not spawn_data.has("pos_x"):
		spawn_data["x"] = SPAWN_CENTER.x
		spawn_data["y"] = SPAWN_CENTER.y
	_local_player.setup(spawn_data)

func _spawn_or_update_remote(player_data: Dictionary) -> void:
	var uid := str(player_data.get("user_id", ""))
	if uid.is_empty() or uid == str(GameState.user.get("id", "")):
		return

	if _remote_players.has(uid):
		_remote_players[uid].queue_free()

	var remote := REMOTE_PLAYER_SCENE.instantiate()
	ysort_layer.add_child(remote)
	remote.setup(player_data)
	_remote_players[uid] = remote

func _on_ws_connected() -> void:
	_is_connected = true
	_refresh_status_label()

func _on_ws_disconnected() -> void:
	_is_connected = false
	hud_status_label.text = "Reconectando..."
	hud_status_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.42))

func _on_ping_updated(_ms: int) -> void:
	if _is_connected:
		_refresh_status_label()

func _refresh_status_label() -> void:
	var label_base := "Online" if Config.is_supabase_mode() else "Local"
	if NetworkManager.ping_ms > 0:
		hud_status_label.text = "%s • %dms" % [label_base, NetworkManager.ping_ms]
		if NetworkManager.ping_ms <= 90:
			hud_status_label.add_theme_color_override("font_color", Color(0.56, 0.95, 0.58))
		elif NetworkManager.ping_ms <= 180:
			hud_status_label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.45))
		else:
			hud_status_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.48))
	else:
		hud_status_label.text = label_base
		hud_status_label.add_theme_color_override("font_color", Color(0.56, 0.95, 0.58))

func _on_world_welcome(self_data: Dictionary, players: Array, chat_history: Array, online_count: int) -> void:
	if _local_player != null and not self_data.is_empty():
		_local_player.setup(self_data)
		hud_name_label.text = str(self_data.get("name", ""))

	for uid in _remote_players.keys():
		_remote_players[uid].queue_free()
	_remote_players.clear()

	for p in players:
		if typeof(p) == TYPE_DICTIONARY:
			_spawn_or_update_remote(p)

	chat_ui.set_online_count(online_count)
	chat_ui.clear_messages()
	chat_ui.add_system_message("Bem-vindo a Floresta Serena! Use joystick, toque ou WASD para andar.")
	var my_uid := str(GameState.user.get("id", ""))
	for m in chat_history:
		if typeof(m) == TYPE_DICTIONARY:
			chat_ui.add_chat_message(
				str(m.get("character_name", "???")),
				str(m.get("message", "")),
				str(m.get("user_id", "")) == my_uid
			)

func _on_player_joined(player_data: Dictionary, online_count: int) -> void:
	var uid := str(player_data.get("user_id", ""))
	var already_here := _remote_players.has(uid)
	_spawn_or_update_remote(player_data)
	chat_ui.set_online_count(online_count)
	var pname := str(player_data.get("name", "Alguem"))
	if not already_here and not pname.is_empty():
		chat_ui.add_system_message("%s entrou na floresta." % pname)

func _on_player_moved(user_id: String, x: float, y: float, vx: float, vy: float, dir: String, moving: bool, seq: int) -> void:
	if _remote_players.has(user_id):
		_remote_players[user_id].apply_network_move(x, y, vx, vy, dir, moving, seq)

func _on_player_left(user_id: String, character_name: String, online_count: int) -> void:
	if _remote_players.has(user_id):
		_remote_players[user_id].queue_free()
		_remote_players.erase(user_id)
	chat_ui.set_online_count(online_count)
	if not character_name.is_empty():
		chat_ui.add_system_message("%s saiu da floresta." % character_name)

func _on_chat_received(msg: Dictionary) -> void:
	var uid := str(msg.get("user_id", ""))
	var author := str(msg.get("character_name", "???"))
	var text := str(msg.get("message", ""))
	var is_self := uid == str(GameState.user.get("id", ""))
	chat_ui.add_chat_message(author, text, is_self)

	if is_self and _local_player != null:
		_local_player.show_bubble(text)
	elif _remote_players.has(uid):
		_remote_players[uid].show_bubble(text)

func _on_logout() -> void:
	NetworkManager.disconnect_world()
	GameState.clear_session()
	get_tree().change_scene_to_file("res://scenes/AuthScreen.tscn")
