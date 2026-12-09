extends Node2D

const MAP_COLS := 45 # 45 * 32 = 1440 px
const MAP_ROWS := 32 # 32 * 32 = 1024 px
const TILE_SIZE := 32
const SPAWN_CENTER := Vector2(720, 512)

const PLAYER_SCENE := preload("res://scenes/Player.tscn")
const REMOTE_PLAYER_SCENE := preload("res://scenes/RemotePlayer.tscn")
const JOYSTICK_SCRIPT := preload("res://scripts/VirtualJoystick.gd")
const TYCOON_PLOT_SCRIPT := preload("res://scripts/TycoonPlot.gd")

const PLOT_DEFS := [
	{"id": 0, "title": "Lote Noroeste", "pos": Vector2(96, 128)},
	{"id": 1, "title": "Lote Nordeste", "pos": Vector2(1024, 128)},
	{"id": 2, "title": "Lote Sudoeste", "pos": Vector2(96, 656)},
	{"id": 3, "title": "Lote Sudeste", "pos": Vector2(1024, 656)},
]

@onready var ground_layer: Node2D = $GroundLayer
@onready var tycoon_layer: Node2D = $TycoonLayer
@onready var ysort_layer: Node2D = $YSortLayer
@onready var fx_layer: Node2D = $FxLayer
@onready var ui_layer: CanvasLayer = $UI
@onready var chat_ui: PanelContainer = $UI/ChatUI
@onready var hud_name_label: Label = $UI/TopBar/Margin/HBox/PlayerNameLabel
@onready var hud_gold_label: Label = $UI/TopBar/Margin/HBox/GoldLabel
@onready var hud_hp_label: Label = $UI/TopBar/Margin/HBox/HpLabel
@onready var hud_spacer: Control = $UI/TopBar/Margin/HBox/Spacer
@onready var hud_status_label: Label = $UI/TopBar/Margin/HBox/ConnectionLabel
@onready var fullscreen_button: Button = $UI/TopBar/Margin/HBox/FullscreenButton
@onready var logout_button: Button = $UI/TopBar/Margin/HBox/LogoutButton
@onready var toast_panel: PanelContainer = $UI/ToastBanner
@onready var toast_label: Label = $UI/ToastBanner/Margin/ToastLabel

var _local_player: CharacterBody2D = null
var _remote_players: Dictionary = {} # user_id -> Node2D
var _plots: Array = [] # Array of TycoonPlot
var _projectiles: Array = [] # [{ node, vel, dist, max_dist, owner_is_local, weapon_id, damage, knock }]

var _joystick: Control = null
var _attack_btn: Button = null
var _weapon_bar: HBoxContainer = null
var _is_connected: bool = false
var _toast_timer: float = 0.0
var _last_hud_hp: int = 100

func _ready() -> void:
	GameState.reset_tycoon_runtime()
	_build_forest_map()
	_build_tycoon_plots()
	_spawn_local_player(GameState.character)
	_build_mobile_controls()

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
	NetworkManager.sync_requested.connect(_on_sync_requested)
	NetworkManager.tycoon_plot_synced.connect(_on_tycoon_plot_synced)
	NetworkManager.player_weapon_changed.connect(_on_player_weapon_changed)
	NetworkManager.player_attacked.connect(_on_player_attacked)
	NetworkManager.player_hit_received.connect(_on_player_hit_received)
	NetworkManager.player_hp_changed.connect(_on_player_hp_changed)
	NetworkManager.player_eliminated.connect(_on_player_eliminated)

	get_viewport().size_changed.connect(_apply_responsive_world_ui)
	MobileLayout.layout_changed.connect(func(_p, _m): _apply_responsive_world_ui())
	call_deferred("_apply_responsive_world_ui")

	hud_name_label.text = str(GameState.character.get("name", "Aventureiro"))
	hud_status_label.text = "Conectando..."
	_refresh_economy_hud()
	_show_toast("Modo Tycoon: siga pelas trilhas ate um LOTE LIVRE para criar sua Base!")
	chat_ui.add_system_message("Floresta Tycoon + PvP! Escolha um Lote Livre para criar sua base e esteiras.")
	NetworkManager.connect_world()

func _exit_tree() -> void:
	# Libera o lote ao sair do jogo
	if GameState.claimed_plot_id >= 0 and GameState.claimed_plot_id < _plots.size():
		var p = _plots[GameState.claimed_plot_id]
		if p.release_if_owner(str(GameState.user.get("id", ""))):
			NetworkManager.send_tycoon_update(p.state.duplicate(true))

	NetworkManager.disconnect_world()
	for pair in [
		[NetworkManager.ws_connected, _on_ws_connected],
		[NetworkManager.ws_disconnected, _on_ws_disconnected],
		[NetworkManager.ping_updated, _on_ping_updated],
		[NetworkManager.world_welcome, _on_world_welcome],
		[NetworkManager.player_joined, _on_player_joined],
		[NetworkManager.player_moved, _on_player_moved],
		[NetworkManager.player_left, _on_player_left],
		[NetworkManager.chat_received, _on_chat_received],
		[NetworkManager.sync_requested, _on_sync_requested],
		[NetworkManager.tycoon_plot_synced, _on_tycoon_plot_synced],
		[NetworkManager.player_weapon_changed, _on_player_weapon_changed],
		[NetworkManager.player_attacked, _on_player_attacked],
		[NetworkManager.player_hit_received, _on_player_hit_received],
		[NetworkManager.player_hp_changed, _on_player_hp_changed],
		[NetworkManager.player_eliminated, _on_player_eliminated],
	]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])

func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			toast_panel.visible = false

	# Verifica interacao do jogador com os 4 lotes Tycoon (reivindicar, comprar, coletar, curar)
	if _local_player != null:
		for p in _plots:
			p.check_player_interaction(_local_player.global_position, delta)
		if GameState.hp != _last_hud_hp:
			_last_hud_hp = GameState.hp
			_local_player.update_hp_visual()
			_refresh_economy_hud()
			NetworkManager.send_hp(GameState.hp)

	_update_projectiles(delta)

func _apply_responsive_world_ui() -> void:
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 0 or vp.y <= 0:
		return
	var portrait := vp.y > vp.x
	chat_ui.configure_for_viewport(vp, MobileLayout.is_mobile)

	# Zoom garante 100% floresta de ponta a ponta (zero faixas vazias no topo/fundo)
	if _local_player != null:
		var min_zoom_fill := maxf(vp.y / 1012.0, vp.x / 1420.0)
		var base_zoom := 1.48 if portrait else (1.55 if MobileLayout.is_mobile else 1.72)
		_local_player.set_camera_zoom(maxf(base_zoom, min_zoom_fill))

	if _joystick != null:
		_joystick.offset_left = -148.0
		_joystick.offset_top = -148.0
		_joystick.offset_right = -12.0
		_joystick.offset_bottom = -12.0
	if _attack_btn != null:
		_attack_btn.offset_left = -218.0
		_attack_btn.offset_top = -108.0
		_attack_btn.offset_right = -152.0
		_attack_btn.offset_bottom = -42.0
	if _weapon_bar != null:
		_weapon_bar.offset_left = -224.0
		_weapon_bar.offset_top = -184.0
		_weapon_bar.offset_right = -12.0
		_weapon_bar.offset_bottom = -152.0

func _build_mobile_controls() -> void:
	# 1. Joystick analogico 360 graus no canto inferior direito
	_joystick = JOYSTICK_SCRIPT.new()
	_joystick.name = "VirtualJoystick"
	_joystick.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_joystick.direction_changed.connect(func(vec: Vector2):
		if _local_player != null:
			_local_player.set_joystick_dir(vec)
	)
	ui_layer.add_child(_joystick)

	# 2. Botao ATACAR (PvP) confortavel ao lado esquerdo do Joystick
	_attack_btn = Button.new()
	_attack_btn.name = "AttackButton"
	_attack_btn.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_attack_btn.focus_mode = Control.FOCUS_NONE
	_attack_btn.text = "ARMA"
	_attack_btn.add_theme_font_size_override("font_size", 11)
	_attack_btn.pressed.connect(func():
		if _local_player != null:
			if GameState.equipped_weapon.is_empty():
				_show_toast("Compre uma Faca ($60) ou Sala de Armas na sua Base para atacar!")
			else:
				_local_player.trigger_attack()
	)
	ui_layer.add_child(_attack_btn)

	# 3. Barra rapida para alternar entre armas adquiridas
	_weapon_bar = HBoxContainer.new()
	_weapon_bar.name = "WeaponBar"
	_weapon_bar.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_weapon_bar.alignment = BoxContainer.ALIGNMENT_END
	_weapon_bar.add_theme_constant_override("separation", 4)
	ui_layer.add_child(_weapon_bar)

	_refresh_weapon_controls()

func _refresh_weapon_controls() -> void:
	if _attack_btn != null:
		var has_w := not GameState.equipped_weapon.is_empty()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.76, 0.20, 0.20, 0.88) if has_w else Color(0.18, 0.20, 0.19, 0.55)
		sb.border_color = Color(1.0, 0.88, 0.56, 0.95) if has_w else Color(0.55, 0.55, 0.50, 0.50)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(32)
		var sb_p := sb.duplicate()
		sb_p.bg_color = Color(0.95, 0.30, 0.24, 0.95)
		_attack_btn.add_theme_stylebox_override("normal", sb)
		_attack_btn.add_theme_stylebox_override("hover", sb)
		_attack_btn.add_theme_stylebox_override("pressed", sb_p)
		if has_w and GameState.WEAPONS.has(GameState.equipped_weapon):
			_attack_btn.text = "ATACAR"
		else:
			_attack_btn.text = "SEM\nARMA"

	if _weapon_bar != null:
		for c in _weapon_bar.get_children():
			c.queue_free()
		for wid in GameState.owned_weapons:
			if not GameState.WEAPONS.has(wid):
				continue
			var w: Dictionary = GameState.WEAPONS[wid]
			var btn := Button.new()
			btn.focus_mode = Control.FOCUS_NONE
			btn.text = str(w["name"])
			btn.add_theme_font_size_override("font_size", 10)
			var selected: bool = (wid == GameState.equipped_weapon)
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(0.78, 0.56, 0.16, 0.92) if selected else Color(0.12, 0.16, 0.13, 0.82)
			sb.border_color = Color(1.0, 0.94, 0.62) if selected else Color(0.58, 0.52, 0.38, 0.7)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(6)
			sb.content_margin_left = 6
			sb.content_margin_right = 6
			btn.add_theme_stylebox_override("normal", sb)
			btn.add_theme_stylebox_override("hover", sb)
			btn.add_theme_stylebox_override("pressed", sb)
			var w_copy: String = wid
			btn.pressed.connect(func():
				GameState.equipped_weapon = w_copy
				if _local_player != null:
					_local_player.set_equipped_weapon(w_copy)
				NetworkManager.send_weapon_equip(w_copy)
				_refresh_weapon_controls()
			)
			_weapon_bar.add_child(btn)

func _build_tycoon_plots() -> void:
	for def in PLOT_DEFS:
		var plot = TYCOON_PLOT_SCRIPT.new()
		tycoon_layer.add_child(plot)
		plot.init_plot(int(def["id"]), str(def["title"]), def["pos"])
		plot.plot_claimed.connect(_on_local_plot_claimed)
		plot.plot_updated.connect(_on_local_plot_updated)
		plot.gold_collected.connect(_on_local_gold_collected)
		plot.weapon_purchased.connect(_on_local_weapon_purchased)
		plot.toast_message.connect(_show_toast)
		_plots.append(plot)

func _build_forest_map() -> void:
	var tex_grass: Texture2D = GameState.load_sprite("tile_grass.png")
	var tex_flowers: Texture2D = GameState.load_sprite("tile_grass_flowers.png")
	var tex_path: Texture2D = GameState.load_sprite("tile_path.png")
	var tex_water: Texture2D = GameState.load_sprite("tile_water.png")
	var tex_cliff: Texture2D = GameState.load_sprite("cliff_wall.png")
	var tex_spawn: Texture2D = GameState.load_sprite("spawn_circle.png")

	# 1. Chao da floresta com trilhas ligando o Spawn Central aos 4 Lotes Tycoon!
	for row in range(MAP_ROWS):
		for col in range(MAP_COLS):
			var sp := Sprite2D.new()
			sp.centered = false
			sp.position = Vector2(col * TILE_SIZE, row * TILE_SIZE)
			sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

			# Pequeno lago decorativo ao sul do Spawn (fora de todos os lotes)
			var is_pond := (col >= 20 and col <= 24 and row >= 25 and row <= 28)
			# Cruz principal + ramos ate cada um dos 4 lotes
			var is_path := (
				(row >= 15 and row <= 17 and col >= 7 and col <= 37) # avenida leste-oeste
				or (col >= 21 and col <= 23 and row >= 5 and row <= 23) # avenida norte-sul
				or (col >= 7 and col <= 9 and row >= 11 and row <= 21) # acesso lotes oeste
				or (col >= 35 and col <= 37 and row >= 11 and row <= 21) # acesso lotes leste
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
		cliff.position = Vector2(x, 20)
		cliff.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ground_layer.add_child(cliff)

	_add_blocker(Rect2(0, 0, MAP_COLS * TILE_SIZE, 86))
	_add_blocker(Rect2(20 * TILE_SIZE, 25 * TILE_SIZE, 5 * TILE_SIZE, 4 * TILE_SIZE))

	# 3. Area de Spawn Central (720, 512)
	var spawn_pad := Sprite2D.new()
	spawn_pad.texture = tex_spawn
	spawn_pad.position = SPAWN_CENTER
	spawn_pad.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ground_layer.add_child(spawn_pad)

	var spawn_tag := Label.new()
	spawn_tag.text = "AREA DE SPAWN"
	spawn_tag.position = SPAWN_CENTER + Vector2(-46, 36)
	spawn_tag.add_theme_font_size_override("font_size", 9)
	spawn_tag.add_theme_color_override("font_color", Color(0.95, 0.94, 0.78, 0.90))
	spawn_tag.add_theme_color_override("font_outline_color", Color(0.12, 0.14, 0.10, 0.95))
	spawn_tag.add_theme_constant_override("outline_size", 2)
	ground_layer.add_child(spawn_tag)

	# Placas direcionais no Spawn apontando para os 4 Lotes Tycoon
	for guide in [
		{"txt": "<< LOTES OESTE", "pos": SPAWN_CENTER + Vector2(-172, -10)},
		{"txt": "LOTES LESTE >>", "pos": SPAWN_CENTER + Vector2(88, -10)},
	]:
		var gl := Label.new()
		gl.text = guide["txt"]
		gl.position = guide["pos"]
		gl.add_theme_font_size_override("font_size", 9)
		gl.add_theme_color_override("font_color", Color(0.74, 0.98, 0.72, 0.92))
		gl.add_theme_color_override("font_outline_color", Color(0.10, 0.12, 0.08, 0.95))
		gl.add_theme_constant_override("outline_size", 2)
		ground_layer.add_child(gl)

	# 4. Arvores, arbustos e pedras espalhadas nas areas livres (sem bloquear nenhum dos 4 lotes!)
	var oak_positions := [
		Vector2(540, 180), Vector2(900, 180), Vector2(540, 320), Vector2(900, 320),
		Vector2(540, 720), Vector2(900, 720), Vector2(520, 880), Vector2(920, 880),
		Vector2(44, 512), Vector2(1396, 512), Vector2(465, 425), Vector2(975, 425),
		Vector2(465, 610), Vector2(975, 610),
	]
	for p in oak_positions:
		_add_prop("tree_birch_oak.png", p, Vector2(0, -30), Vector2(24, 14), Vector2(0, -4))

	var pine_positions := [
		Vector2(615, 240), Vector2(825, 240), Vector2(605, 815), Vector2(835, 815),
		Vector2(48, 320), Vector2(1392, 320), Vector2(48, 760), Vector2(1392, 760),
	]
	for p in pine_positions:
		_add_prop("tree_pine.png", p, Vector2(0, -28), Vector2(18, 12), Vector2(0, -3))

	var bush_positions := [
		Vector2(620, 445), Vector2(820, 445), Vector2(620, 585), Vector2(820, 585),
		Vector2(500, 260), Vector2(940, 260), Vector2(500, 780), Vector2(940, 780),
	]
	for p in bush_positions:
		_add_prop("bush_berries.png", p, Vector2(0, -10), Vector2(20, 10), Vector2(0, -3))

	var rock_positions := [
		Vector2(590, 360), Vector2(850, 360), Vector2(590, 670), Vector2(850, 670),
	]
	for p in rock_positions:
		_add_prop("rock_moss.png", p, Vector2(0, -9), Vector2(24, 12), Vector2(0, -3))

	for p in [Vector2(656, 476), Vector2(784, 476), Vector2(720, 380)]:
		_add_prop("lantern.png", p, Vector2(0, -20), Vector2(10, 8), Vector2(0, -2))

	_add_prop("signpost.png", Vector2(788, 542), Vector2(0, -13), Vector2(12, 8), Vector2(0, -2))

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
	_local_player.attack_triggered.connect(_on_local_attack_triggered)
	var spawn_data := data.duplicate()
	# Garante spawn inicial sempre na Area de Spawn central (720, 512)
	spawn_data["x"] = SPAWN_CENTER.x + randf_range(-22.0, 22.0)
	spawn_data["y"] = SPAWN_CENTER.y + randf_range(-18.0, 18.0)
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

# ============================================================================
# TYCOON CALLBACKS
# ============================================================================

func _on_local_plot_claimed(plot_id: int, plot_state: Dictionary) -> void:
	for p in _plots:
		if p.plot_id != plot_id and not p.is_owned():
			p._rebuild_visuals() # remove botao de criar base dos outros lotes
	NetworkManager.send_tycoon_update(plot_state)
	_refresh_economy_hud()
	chat_ui.add_system_message("Voce criou sua Base em %s! Se for eliminado, renascera aqui." % _plots[plot_id].plot_title)

func _on_local_plot_updated(_plot_id: int, plot_state: Dictionary) -> void:
	NetworkManager.send_tycoon_update(plot_state)
	_refresh_economy_hud()

func _on_local_gold_collected(amount: int, world_pos: Vector2) -> void:
	GameState.gold += amount
	_refresh_economy_hud()
	_spawn_floating_text("+$%d" % amount, world_pos + Vector2(0, -28), Color(1.0, 0.90, 0.30))

func _on_local_weapon_purchased(weapon_id: String, world_pos: Vector2) -> void:
	if _local_player != null:
		_local_player.set_equipped_weapon(weapon_id)
	NetworkManager.send_weapon_equip(weapon_id)
	_refresh_economy_hud()
	_refresh_weapon_controls()
	_spawn_floating_text("+%s!" % str(GameState.WEAPONS[weapon_id]["name"]), world_pos + Vector2(0, -20), Color(1.0, 0.64, 0.45))

func _on_tycoon_plot_synced(plot_state: Dictionary) -> void:
	var pid := int(plot_state.get("plot_id", -1))
	if pid < 0 or pid >= _plots.size():
		return
	var my_uid := str(GameState.user.get("id", ""))
	if str(plot_state.get("owner_id", "")) == my_uid:
		return
	# Se alguem reivindicou o mesmo lote antes de nos, sincroniza
	if GameState.claimed_plot_id == pid and not str(plot_state.get("owner_id", "")).is_empty():
		GameState.claimed_plot_id = -1
	_plots[pid].apply_remote_state(plot_state)

func _on_sync_requested() -> void:
	if GameState.claimed_plot_id >= 0 and GameState.claimed_plot_id < _plots.size():
		NetworkManager.send_tycoon_update(_plots[GameState.claimed_plot_id].state.duplicate(true))

# ============================================================================
# COMBATE PvP + PROJETEIS + ELIMINACAO E RESPAWN (BASE OU SPAWN!)
# ============================================================================

func _dir_to_vec(d: String) -> Vector2:
	match d:
		"up": return Vector2(0, -1)
		"left": return Vector2(-1, 0)
		"right": return Vector2(1, 0)
		_: return Vector2(0, 1)

func _on_local_attack_triggered(weapon_id: String, origin: Vector2, dir: String) -> void:
	if not GameState.WEAPONS.has(weapon_id):
		return
	var w: Dictionary = GameState.WEAPONS[weapon_id]
	NetworkManager.send_attack(weapon_id, dir, origin)

	var aim := _dir_to_vec(dir)
	var dmg: int = int(w["damage"])
	var knock_force: float = float(w["knockback"])

	if bool(w["ranged"]):
		_spawn_projectile(origin + aim * 12.0, aim * 300.0, float(w["range"]), true, weapon_id, dmg, knock_force)
		return

	# Ataque corpo a corpo (Faca, Espada, Machado)
	var atk_range: float = float(w["range"])
	for uid in _remote_players.keys():
		var rp: Node2D = _remote_players[uid]
		var to_enemy := (rp.global_position + Vector2(0, -10)) - origin
		var dist := to_enemy.length()
		if dist <= atk_range:
			var forward_dot := aim.dot(to_enemy.normalized()) if dist > 1.0 else 1.0
			if dist <= 22.0 or forward_dot >= 0.15:
				var knock := (to_enemy.normalized() if dist > 1.0 else aim) * knock_force * 4.5
				NetworkManager.send_hit(uid, dmg, weapon_id, knock)
				rp.set_hp_value(maxi(0, rp.hp - dmg), true)
				_spawn_floating_text("-%d" % dmg, rp.global_position + Vector2(0, -36), Color(1.0, 0.36, 0.32))

func _spawn_projectile(origin: Vector2, vel: Vector2, max_dist: float, is_local: bool, weapon_id: String, dmg: int, knock: float) -> void:
	var orb := Polygon2D.new()
	orb.polygon = PackedVector2Array([
		Vector2(-5, 0), Vector2(-3, -4), Vector2(0, -5), Vector2(3, -4),
		Vector2(5, 0), Vector2(3, 4), Vector2(0, 5), Vector2(-3, 4),
	])
	orb.color = Color(0.45, 0.92, 1.0, 0.95)
	orb.position = origin
	orb.z_index = 16
	fx_layer.add_child(orb)
	_projectiles.append({
		"node": orb,
		"vel": vel,
		"dist": 0.0,
		"max_dist": max_dist,
		"is_local": is_local,
		"weapon_id": weapon_id,
		"dmg": dmg,
		"knock": knock,
	})

func _update_projectiles(delta: float) -> void:
	var i := _projectiles.size() - 1
	while i >= 0:
		var pr: Dictionary = _projectiles[i]
		var node: Node2D = pr["node"]
		var step: Vector2 = pr["vel"] * delta
		node.position += step
		pr["dist"] = float(pr["dist"]) + step.length()

		var hit := false
		if bool(pr["is_local"]):
			for uid in _remote_players.keys():
				var rp: Node2D = _remote_players[uid]
				if node.position.distance_to(rp.global_position + Vector2(0, -10)) <= 18.0:
					var dmg: int = int(pr["dmg"])
					var knock: Vector2 = pr["vel"].normalized() * float(pr["knock"]) * 4.0
					NetworkManager.send_hit(uid, dmg, str(pr["weapon_id"]), knock)
					rp.set_hp_value(maxi(0, rp.hp - dmg), true)
					_spawn_floating_text("-%d" % dmg, rp.global_position + Vector2(0, -36), Color(0.55, 0.92, 1.0))
					hit = true
					break

		if hit or float(pr["dist"]) >= float(pr["max_dist"]):
			node.queue_free()
			_projectiles.remove_at(i)
		i -= 1

func _on_player_weapon_changed(user_id: String, weapon_id: String) -> void:
	if _remote_players.has(user_id):
		_remote_players[user_id].set_weapon(weapon_id)

func _on_player_attacked(user_id: String, weapon_id: String, dir: String, x: float, y: float) -> void:
	if _remote_players.has(user_id):
		_remote_players[user_id].play_attack(weapon_id, dir)
	if weapon_id == "staff":
		var aim := _dir_to_vec(dir)
		_spawn_projectile(Vector2(x, y) + aim * 12.0, aim * 300.0, 180.0, false, weapon_id, 0, 0.0)

func _on_player_hp_changed(user_id: String, new_hp: int) -> void:
	if _remote_players.has(user_id):
		_remote_players[user_id].set_hp_value(new_hp, false)

func _on_player_hit_received(from_uid: String, from_name: String, damage: int, weapon_id: String, knock: Vector2) -> void:
	if _local_player == null or _local_player.is_invulnerable():
		return

	GameState.hp = maxi(0, GameState.hp - damage)
	_last_hud_hp = GameState.hp
	_local_player.apply_hit_feedback(knock)
	_spawn_floating_text("-%d" % damage, _local_player.global_position + Vector2(0, -36), Color(1.0, 0.30, 0.28))
	_refresh_economy_hud()

	if GameState.hp <= 0:
		# ELIMINADO! Se tiver Base -> renasce na Base; se NAO tiver Base -> volta ao Spawn!
		GameState.hp = GameState.max_hp
		_last_hud_hp = GameState.hp
		NetworkManager.send_hp(GameState.hp)
		NetworkManager.send_kill(from_uid, from_name, weapon_id)

		if GameState.claimed_plot_id >= 0 and GameState.claimed_plot_id < _plots.size():
			var base_pos: Vector2 = _plots[GameState.claimed_plot_id].get_respawn_position()
			_local_player.teleport_to(base_pos, true)
			_show_toast("Voce foi eliminado por %s! Renasceu na sua BASE." % from_name)
		else:
			_local_player.teleport_to(SPAWN_CENTER, true)
			_show_toast("Voce foi eliminado por %s! Sem base, voltou a AREA DE SPAWN." % from_name)
		_local_player.update_hp_visual()
		_refresh_economy_hud()
	else:
		NetworkManager.send_hp(GameState.hp)

func _on_player_eliminated(killer_id: String, killer_name: String, victim_id: String, victim_name: String, weapon_id: String) -> void:
	var w_name := str(GameState.WEAPONS[weapon_id]["name"]) if GameState.WEAPONS.has(weapon_id) else "Arma"
	chat_ui.add_system_message("[PvP] %s eliminou %s usando %s!" % [killer_name, victim_name, w_name])
	var my_uid := str(GameState.user.get("id", ""))
	if killer_id == my_uid and victim_id != my_uid:
		GameState.kills += 1
		GameState.gold += 50
		_refresh_economy_hud()
		_show_toast("Voce eliminou %s! Recompensa: +$50 ouro." % victim_name)
		if _local_player != null:
			_spawn_floating_text("+$50 KILL!", _local_player.global_position + Vector2(0, -40), Color(1.0, 0.88, 0.28))

# ============================================================================
# HUD, FEEDBACK VISUAL & NETWORK EVENTOS
# ============================================================================

func _refresh_economy_hud() -> void:
	hud_gold_label.text = "$%d" % GameState.gold
	hud_hp_label.text = "HP %d" % GameState.hp
	if GameState.hp > 55:
		hud_hp_label.add_theme_color_override("font_color", Color(0.54, 0.96, 0.58))
	elif GameState.hp > 28:
		hud_hp_label.add_theme_color_override("font_color", Color(0.98, 0.84, 0.36))
	else:
		hud_hp_label.add_theme_color_override("font_color", Color(1.0, 0.42, 0.38))

	for p in _plots:
		p.refresh_pad_affordability()

func _show_toast(text: String) -> void:
	toast_label.text = text
	toast_panel.visible = true
	_toast_timer = 4.2

func _spawn_floating_text(text: String, world_pos: Vector2, col: Color) -> void:
	var lb := Label.new()
	lb.text = text
	lb.position = world_pos - Vector2(36, 0)
	lb.size = Vector2(72, 18)
	lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lb.add_theme_font_size_override("font_size", 11)
	lb.add_theme_color_override("font_color", col)
	lb.add_theme_color_override("font_outline_color", Color(0.08, 0.06, 0.05, 0.95))
	lb.add_theme_constant_override("outline_size", 3)
	lb.z_index = 30
	fx_layer.add_child(lb)
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(lb, "position:y", lb.position.y - 26.0, 0.85)
	tw.tween_property(lb, "modulate:a", 0.0, 0.85)
	tw.chain().tween_callback(lb.queue_free)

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
		var merged := self_data.duplicate()
		# Mantem jogador na Area de Spawn central ao entrar
		merged["x"] = SPAWN_CENTER.x + randf_range(-20.0, 20.0)
		merged["y"] = SPAWN_CENTER.y + randf_range(-16.0, 16.0)
		_local_player.setup(merged)
		hud_name_label.text = str(self_data.get("name", ""))

	for uid in _remote_players.keys():
		_remote_players[uid].queue_free()
	_remote_players.clear()

	for p in players:
		if typeof(p) == TYPE_DICTIONARY:
			_spawn_or_update_remote(p)

	chat_ui.set_online_count(online_count)
	chat_ui.clear_messages()
	chat_ui.add_system_message("Modo Tycoon + PvP! Siga a trilha para um Lote Livre, monte sua Base e compre armas.")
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
	for p in _plots:
		p.release_if_owner(user_id)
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
