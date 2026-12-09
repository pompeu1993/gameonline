extends Node2D

# Terreno / Base Tycoon interativa (320 x 256 px)
# Antes de reivindicar: terreno livre com placa e botao no chao.
# Apos reivindicar: muda o layout inteiro -> piso de pedra, coletor, esteiras animadas,
# droppers, upgrader, paredes, novos comodos (Sala de Armas, Oficina, Quarto) e compra de armas!

signal plot_claimed(plot_id: int, state: Dictionary)
signal plot_updated(plot_id: int, state: Dictionary)
signal gold_collected(amount: int, world_pos: Vector2)
signal weapon_purchased(weapon_id: String, world_pos: Vector2)
signal toast_message(text: String)

const PLOT_SIZE := Vector2(320, 256)
const CONVEYOR_SPEEDS := [0.0, 42.0, 68.0, 98.0, 134.0]
const DROP_INTERVALS := [99.0, 2.2, 1.55, 1.15, 0.82]
const UPGRADE_MULTS := [1.0, 2.0, 3.5, 5.0]

const CONV_COSTS := [0, 0, 45, 110, 220]
const UPG_COSTS := [0, 75, 170, 320]

var plot_id: int = 0
var plot_title: String = "Lote"

var state: Dictionary = {}

# Acumulo de producao pendente no Coletor (do dono local)
var pending_cash: int = 0

var _floor_layer: Node2D
var _structure_layer: Node2D
var _belt_layer: Node2D
var _item_layer: Node2D
var _pad_layer: Node2D
var _wall_layer: Node2D
var _banner_label: Label
var _collector_label: Label

var _conveyor_sprites: Array = []
var _belt_items: Array = [] # [{ node, x, y, value, upgraded, row }]
var _belt_anim_time: float = 0.0
var _belt_frame: int = 0
var _drop_timer: float = 0.0
var _workshop_drop_timer: float = 0.0

var _active_pads: Array = [] # [{ id, rect, label, price, color, action }]
var _pad_cooldown: float = 0.0
var _collect_cooldown: float = 0.0
var _heal_timer: float = 0.0

func init_plot(p_id: int, p_title: String, world_pos: Vector2) -> void:
	plot_id = p_id
	plot_title = p_title
	position = world_pos
	state = _default_state()
	_build_containers()
	_rebuild_visuals()

func _default_state() -> Dictionary:
	return {
		"plot_id": plot_id,
		"owner_id": "",
		"owner_name": "",
		"conveyor_lv": 0,
		"dropper_lv": 0,
		"upgrader_lv": 0,
		"walls": false,
		"room_armory": false,
		"room_workshop": false,
		"room_bedroom": false,
	}

func _build_containers() -> void:
	if _floor_layer != null:
		return
	_floor_layer = Node2D.new()
	_belt_layer = Node2D.new()
	_item_layer = Node2D.new()
	_structure_layer = Node2D.new()
	_wall_layer = Node2D.new()
	_pad_layer = Node2D.new()
	add_child(_floor_layer)
	add_child(_belt_layer)
	add_child(_item_layer)
	add_child(_structure_layer)
	add_child(_wall_layer)
	add_child(_pad_layer)

	_banner_label = Label.new()
	_banner_label.position = Vector2(0, -24)
	_banner_label.size = Vector2(PLOT_SIZE.x, 22)
	_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_label.add_theme_font_size_override("font_size", 11)
	_banner_label.add_theme_color_override("font_outline_color", Color(0.10, 0.09, 0.08, 0.95))
	_banner_label.add_theme_constant_override("outline_size", 3)
	_banner_label.z_index = 18
	add_child(_banner_label)

func is_owned() -> bool:
	return not str(state.get("owner_id", "")).is_empty()

func is_owned_by(uid: String) -> bool:
	return not uid.is_empty() and str(state.get("owner_id", "")) == uid

func get_respawn_position() -> Vector2:
	# Se tiver Quarto construido, renasce ao lado da cama; senao no centro acolhedor da base
	if bool(state.get("room_bedroom", false)):
		return global_position + Vector2(68, 212)
	return global_position + Vector2(96, 198)

func get_collector_world_pos() -> Vector2:
	return global_position + Vector2(204, 128)

func apply_remote_state(new_state: Dictionary) -> void:
	var old_owner := str(state.get("owner_id", ""))
	for k in _default_state().keys():
		if new_state.has(k):
			state[k] = new_state[k]
	state["plot_id"] = plot_id
	if old_owner != str(state.get("owner_id", "")):
		pending_cash = 0
		_clear_items()
	_rebuild_visuals()

func release_if_owner(uid: String) -> bool:
	if not is_owned_by(uid):
		return false
	state = _default_state()
	pending_cash = 0
	_clear_items()
	_rebuild_visuals()
	return true

func _clear_children(node: Node) -> void:
	for c in node.get_children():
		c.queue_free()

func _clear_items() -> void:
	for it in _belt_items:
		if is_instance_valid(it["node"]):
			it["node"].queue_free()
	_belt_items.clear()

func _rebuild_visuals() -> void:
	_clear_children(_floor_layer)
	_clear_children(_belt_layer)
	_clear_children(_structure_layer)
	_clear_children(_wall_layer)
	_clear_children(_pad_layer)
	_conveyor_sprites.clear()
	_active_pads.clear()
	_collector_label = null

	var my_uid := str(GameState.user.get("id", ""))
	var owned := is_owned()
	var mine := is_owned_by(my_uid)

	if not owned:
		# Lote LIVRE: visual de terreno cercado pronto para reivindicar
		_banner_label.text = "%s (LIVRE)" % plot_title
		_banner_label.add_theme_color_override("font_color", Color(0.68, 0.98, 0.68))

		var border := ColorRect.new()
		border.position = Vector2(4, 4)
		border.size = PLOT_SIZE - Vector2(8, 8)
		border.color = Color(0.45, 0.85, 0.42, 0.14)
		_floor_layer.add_child(border)

		# Estacas nos 4 cantos do terreno disponivel
		for corner in [Vector2(14, 16), Vector2(306, 16), Vector2(14, 240), Vector2(306, 240)]:
			var post := Sprite2D.new()
			post.texture = GameState.load_sprite("signpost.png")
			post.position = corner
			post.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_structure_layer.add_child(post)

		# Pad verde para reivindicar a base (so aparece se o jogador ainda nao tiver base)
		if GameState.claimed_plot_id == -1:
			_add_pad(
				"claim",
				Rect2(104, 100, 112, 54),
				"CRIAR BASE AQUI\n(GRATIS)",
				0,
				Color(0.18, 0.66, 0.28, 0.90)
			)
		queue_redraw()
		return

	# =========================================================================
	# BASE REIVINDICADA -> O LAYOUT DA AREA MUDA COMPLETAMENTE!
	# =========================================================================
	_banner_label.text = "BASE DE %s" % str(state.get("owner_name", "JOGADOR")).to_upper()
	_banner_label.add_theme_color_override(
		"font_color",
		Color(1.0, 0.90, 0.48) if mine else Color(0.76, 0.90, 1.0)
	)

	var tex_stone := GameState.load_sprite("tycoon_floor_stone.png")
	var tex_wood := GameState.load_sprite("tycoon_floor_room.png")

	# 1. Fundacao de pedra da fabrica principal (area central: 224 x 128)
	for row in range(2, 6):
		for col in range(0, 7):
			var tile := Sprite2D.new()
			tile.texture = tex_stone
			tile.centered = false
			tile.position = Vector2(col * 32, row * 32)
			tile.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_floor_layer.add_child(tile)

	# 2. Novo Comodo 1: Oficina Avancada (ala superior: rows 0..1, cols 0..6)
	if bool(state.get("room_workshop", false)):
		for row in range(0, 2):
			for col in range(0, 7):
				var t := Sprite2D.new()
				t.texture = tex_wood
				t.centered = false
				t.position = Vector2(col * 32, row * 32)
				t.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				_floor_layer.add_child(t)
		_add_room_label("OFICINA DE OURO", Vector2(12, 4))

	# 3. Novo Comodo 2: Sala de Armas (ala direita: rows 0..7, cols 7..9)
	if bool(state.get("room_armory", false)):
		for row in range(0, 8):
			for col in range(7, 10):
				var t := Sprite2D.new()
				t.texture = tex_wood
				t.centered = false
				t.position = Vector2(col * 32, row * 32)
				t.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				_floor_layer.add_child(t)
		_add_room_label("SALA DE ARMAS", Vector2(228, 6))

	# 4. Novo Comodo 3: Quarto & Cura (ala inferior esquerda: rows 6..7, cols 0..6)
	if bool(state.get("room_bedroom", false)):
		for row in range(6, 8):
			for col in range(0, 7):
				var t := Sprite2D.new()
				t.texture = tex_wood
				t.centered = false
				t.position = Vector2(col * 32, row * 32)
				t.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				_floor_layer.add_child(t)
		_add_room_label("QUARTO (CURA +HP)", Vector2(12, 236))
		var bed := Sprite2D.new()
		bed.texture = GameState.load_sprite("tycoon_bed.png")
		bed.position = Vector2(36, 218)
		bed.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_structure_layer.add_child(bed)

	# 5. Coletor de Ouro (sempre visivel na base!)
	var collector := Sprite2D.new()
	collector.texture = GameState.load_sprite("tycoon_collector.png")
	collector.position = Vector2(204, 128)
	collector.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_structure_layer.add_child(collector)

	_collector_label = Label.new()
	_collector_label.position = Vector2(154, 96)
	_collector_label.size = Vector2(100, 18)
	_collector_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_collector_label.add_theme_font_size_override("font_size", 10)
	_collector_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.42))
	_collector_label.add_theme_color_override("font_outline_color", Color(0.10, 0.08, 0.05, 0.95))
	_collector_label.add_theme_constant_override("outline_size", 2)
	_collector_label.text = ("OURO: $%d" % pending_cash) if mine else "COLETOR"
	_structure_layer.add_child(_collector_label)

	# 6. Esteira principal + Droppers + Upgrader
	var conv_lv: int = int(state.get("conveyor_lv", 0))
	var drop_lv: int = int(state.get("dropper_lv", 0))
	var upg_lv: int = int(state.get("upgrader_lv", 0))

	if conv_lv >= 1:
		for i in range(5):
			var belt := Sprite2D.new()
			belt.texture = GameState.load_sprite("tycoon_conveyor.png")
			belt.hframes = 4
			belt.position = Vector2(48 + i * 32, 128)
			belt.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_belt_layer.add_child(belt)
			_conveyor_sprites.append(belt)

		# Dropper 1 (Madeira)
		var d1 := Sprite2D.new()
		d1.texture = GameState.load_sprite("tycoon_dropper.png")
		d1.position = Vector2(24, 124)
		d1.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_structure_layer.add_child(d1)

		# Dropper 2 (Cristais)
		if drop_lv >= 2:
			var d2 := Sprite2D.new()
			d2.texture = GameState.load_sprite("tycoon_dropper.png")
			d2.self_modulate = Color(0.72, 0.92, 1.0)
			d2.position = Vector2(24, 92)
			d2.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_structure_layer.add_child(d2)

		# Upgrader Dourado sobre a esteira
		if upg_lv >= 1:
			var up := Sprite2D.new()
			up.texture = GameState.load_sprite("tycoon_upgrader.png")
			up.position = Vector2(118, 122)
			up.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_structure_layer.add_child(up)

	# Esteira 2 + Mega Dropper de Ouro dentro da Oficina!
	if bool(state.get("room_workshop", false)):
		for i in range(5):
			var belt2 := Sprite2D.new()
			belt2.texture = GameState.load_sprite("tycoon_conveyor.png")
			belt2.hframes = 4
			belt2.position = Vector2(48 + i * 32, 42)
			belt2.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_belt_layer.add_child(belt2)
			_conveyor_sprites.append(belt2)

		var dm := Sprite2D.new()
		dm.texture = GameState.load_sprite("tycoon_dropper.png")
		dm.self_modulate = Color(1.0, 0.88, 0.42)
		dm.position = Vector2(24, 38)
		dm.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_structure_layer.add_child(dm)

		var c2 := Sprite2D.new()
		c2.texture = GameState.load_sprite("tycoon_collector.png")
		c2.position = Vector2(204, 42)
		c2.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_structure_layer.add_child(c2)

	# 7. Paredes defensivas ao redor da base (com entrada aberta na frente!)
	if bool(state.get("walls", false)):
		var tex_wall := GameState.load_sprite("tycoon_wall.png")
		for col in range(0, 10):
			# Parede norte
			_add_wall_piece(tex_wall, Vector2(col * 32 + 16, 4))
			# Parede sul com portao largo aberto no meio (cols 3..5 livres para entrar)
			if col < 3 or col > 5:
				_add_wall_piece(tex_wall, Vector2(col * 32 + 16, 250))

	# 8. Botoes de Compra no Chao (Tycoon Buy Pads - apenas para o DONO da base!)
	if mine:
		_build_owner_buy_pads()

	queue_redraw()

func _add_wall_piece(tex: Texture2D, local_pos: Vector2) -> void:
	var body := StaticBody2D.new()
	body.position = local_pos
	var sp := Sprite2D.new()
	sp.texture = tex
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	body.add_child(sp)
	var cs := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(30, 14)
	cs.shape = rect
	body.add_child(cs)
	_wall_layer.add_child(body)

func _add_room_label(txt: String, pos: Vector2) -> void:
	var lb := Label.new()
	lb.text = txt
	lb.position = pos
	lb.add_theme_font_size_override("font_size", 9)
	lb.add_theme_color_override("font_color", Color(0.98, 0.94, 0.72, 0.92))
	lb.add_theme_color_override("font_outline_color", Color(0.12, 0.08, 0.06, 0.95))
	lb.add_theme_constant_override("outline_size", 2)
	_floor_layer.add_child(lb)

func _build_owner_buy_pads() -> void:
	var conv_lv: int = int(state.get("conveyor_lv", 0))
	var drop_lv: int = int(state.get("dropper_lv", 0))
	var upg_lv: int = int(state.get("upgrader_lv", 0))

	# Passo 1: Ligar a primeira esteira gratis!
	if conv_lv == 0:
		_add_pad("start_conveyor", Rect2(56, 152, 114, 34), "LIGAR ESTEIRA\n(GRATIS)", 0, Color(0.18, 0.72, 0.30, 0.92))
		return

	# Upgrade Velocidade de Esteira (Lv 2..4)
	if conv_lv < 4:
		var next_lv := conv_lv + 1
		var cost: int = CONV_COSTS[next_lv]
		_add_pad("upgrade_conveyor", Rect2(14, 154, 92, 32), "ESTEIRA LV.%d\n$%d" % [next_lv, cost], cost, Color(0.22, 0.56, 0.84, 0.88))

	# Dropper 2 (Cristais)
	if drop_lv < 2:
		_add_pad("buy_dropper2", Rect2(114, 154, 92, 32), "DROPPER 2\n$40", 40, Color(0.20, 0.68, 0.72, 0.88))
	elif upg_lv < 3:
		# Upgrader de Producao (Lv 1..3)
		var next_u := upg_lv + 1
		var ucost: int = UPG_COSTS[next_u]
		_add_pad("upgrade_prod", Rect2(114, 154, 92, 32), "PRODUCAO x%d\n$%d" % [next_u + 1, ucost], ucost, Color(0.84, 0.62, 0.16, 0.90))

	# Faca acessivel logo no inicio para PvP!
	if not GameState.owned_weapons.has("knife"):
		_add_pad("buy_knife", Rect2(14, 70, 88, 30), "FACA PvP\n$60", 60, Color(0.82, 0.28, 0.26, 0.90))

	# Paredes defensivas
	if not bool(state.get("walls", false)):
		_add_pad("buy_walls", Rect2(114, 70, 92, 30), "PAREDES\n$100", 100, Color(0.48, 0.46, 0.56, 0.88))

	# Novos Comodos!
	if not bool(state.get("room_armory", false)):
		_add_pad("buy_armory", Rect2(228, 108, 84, 42), "SALA ARMAS\n$150", 150, Color(0.76, 0.26, 0.34, 0.90))
	else:
		# Pedestais de armas dentro da Sala de Armas construida!
		if not GameState.owned_weapons.has("sword"):
			_add_pad("buy_sword", Rect2(230, 34, 80, 34), "ESPADA\n$180", 180, Color(0.78, 0.30, 0.28, 0.90))
		if not GameState.owned_weapons.has("axe"):
			_add_pad("buy_axe", Rect2(230, 96, 80, 34), "MACHADO\n$320", 320, Color(0.78, 0.38, 0.20, 0.90))
		if not GameState.owned_weapons.has("staff"):
			_add_pad("buy_staff", Rect2(230, 158, 80, 34), "CAJADO\n$460", 460, Color(0.56, 0.26, 0.82, 0.90))

	if not bool(state.get("room_workshop", false)):
		_add_pad("buy_workshop", Rect2(64, 16, 104, 34), "OFICINA OURO\n$240", 240, Color(0.86, 0.66, 0.16, 0.90))

	if not bool(state.get("room_bedroom", false)):
		_add_pad("buy_bedroom", Rect2(64, 202, 104, 34), "QUARTO CURA\n$180", 180, Color(0.24, 0.68, 0.44, 0.90))

func _add_pad(pad_id: String, rect: Rect2, label_txt: String, price: int, col: Color) -> void:
	var panel := PanelContainer.new()
	panel.position = rect.position
	panel.size = rect.size
	var can_afford := GameState.gold >= price
	var sb := StyleBoxFlat.new()
	sb.bg_color = col if can_afford else Color(col.r * 0.45, col.g * 0.45, col.b * 0.45, 0.72)
	sb.border_color = Color(1.0, 0.96, 0.68, 0.95) if can_afford else Color(0.55, 0.52, 0.46, 0.65)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", sb)

	var lb := Label.new()
	lb.text = label_txt
	lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lb.add_theme_font_size_override("font_size", 9)
	lb.add_theme_color_override("font_color", Color(1.0, 1.0, 0.95) if can_afford else Color(0.82, 0.82, 0.80))
	lb.add_theme_color_override("font_outline_color", Color(0.08, 0.06, 0.05, 0.95))
	lb.add_theme_constant_override("outline_size", 2)
	panel.add_child(lb)
	_pad_layer.add_child(panel)

	_active_pads.append({
		"id": pad_id,
		"rect": rect,
		"price": price,
		"panel": panel,
		"base_color": col,
		"label": lb,
	})

func refresh_pad_affordability() -> void:
	for p in _active_pads:
		var can_afford := GameState.gold >= int(p["price"])
		var col: Color = p["base_color"]
		var sb: StyleBoxFlat = p["panel"].get_theme_stylebox("panel")
		sb.bg_color = col if can_afford else Color(col.r * 0.45, col.g * 0.45, col.b * 0.45, 0.72)
		sb.border_color = Color(1.0, 0.96, 0.68, 0.95) if can_afford else Color(0.55, 0.52, 0.46, 0.65)
		p["label"].add_theme_color_override("font_color", Color(1.0, 1.0, 0.95) if can_afford else Color(0.82, 0.82, 0.80))

func check_player_interaction(player_world_pos: Vector2, delta: float) -> void:
	if _pad_cooldown > 0.0:
		_pad_cooldown -= delta
	if _collect_cooldown > 0.0:
		_collect_cooldown -= delta

	var local_pos := player_world_pos - global_position
	var my_uid := str(GameState.user.get("id", ""))

	# 1. Coletar Ouro acumulado ao pisar perto do Coletor!
	if is_owned_by(my_uid) and pending_cash > 0 and _collect_cooldown <= 0.0:
		if local_pos.distance_to(Vector2(204, 128)) <= 32.0 or (bool(state.get("room_workshop", false)) and local_pos.distance_to(Vector2(204, 42)) <= 30.0):
			var gained := pending_cash
			pending_cash = 0
			_collect_cooldown = 0.35
			if _collector_label != null:
				_collector_label.text = "OURO: $0"
			gold_collected.emit(gained, player_world_pos)
			refresh_pad_affordability()

	# 2. Cura passiva dentro do Quarto construido!
	if is_owned_by(my_uid) and bool(state.get("room_bedroom", false)):
		if Rect2(0, 192, 224, 64).has_point(local_pos) and GameState.hp < GameState.max_hp:
			_heal_timer += delta
			if _heal_timer >= 0.75:
				_heal_timer = 0.0
				GameState.hp = mini(GameState.max_hp, GameState.hp + 10)
		else:
			_heal_timer = 0.0

	# 3. Interacao com os Botoes de Compra no Chao (Tycoon Pads)
	if _pad_cooldown > 0.0:
		return
	for p in _active_pads:
		var r: Rect2 = p["rect"]
		if r.grow(4.0).has_point(local_pos):
			_trigger_pad(str(p["id"]), int(p["price"]))
			break

func _trigger_pad(pad_id: String, price: int) -> void:
	_pad_cooldown = 0.55

	if pad_id == "claim":
		if is_owned() or GameState.claimed_plot_id != -1:
			return
		state["owner_id"] = str(GameState.user.get("id", ""))
		state["owner_name"] = str(GameState.character.get("name", "Jogador"))
		GameState.claimed_plot_id = plot_id
		_rebuild_visuals()
		plot_claimed.emit(plot_id, state.duplicate(true))
		toast_message.emit("Base criada! Pise em LIGAR ESTEIRA para iniciar a producao.")
		return

	if GameState.gold < price:
		toast_message.emit("Precisa de $%d de ouro! Colete na esteira." % price)
		return

	GameState.gold -= price
	var changed_base := true

	match pad_id:
		"start_conveyor":
			state["conveyor_lv"] = 1
			state["dropper_lv"] = 1
			toast_message.emit("Esteira ligada! Colete o ouro no bau a direita.")
		"upgrade_conveyor":
			state["conveyor_lv"] = mini(4, int(state["conveyor_lv"]) + 1)
			toast_message.emit("Velocidade da esteira melhorada para Nivel %d!" % int(state["conveyor_lv"]))
		"buy_dropper2":
			state["dropper_lv"] = 2
			toast_message.emit("Dropper de Cristais instalado! Producao dobrada.")
		"upgrade_prod":
			state["upgrader_lv"] = mini(3, int(state["upgrader_lv"]) + 1)
			toast_message.emit("Arco de Producao melhorado (x%d valor)!" % (int(state["upgrader_lv"]) + 1))
		"buy_walls":
			state["walls"] = true
			toast_message.emit("Paredes defensivas construidas na sua Base!")
		"buy_armory":
			state["room_armory"] = true
			toast_message.emit("Novo comodo: Sala de Armas construida! Compre armas dentro dela.")
		"buy_workshop":
			state["room_workshop"] = true
			toast_message.emit("Novo comodo: Oficina de Ouro com 2a esteira ativa!")
		"buy_bedroom":
			state["room_bedroom"] = true
			toast_message.emit("Novo comodo: Quarto construido! Cura HP e renascimento garantido.")
		"buy_knife":
			changed_base = false
			GameState.add_weapon("knife")
			weapon_purchased.emit("knife", global_position + Vector2(58, 85))
			toast_message.emit("Faca adquirida! Use ATACAR ou Espaco no PvP.")
		"buy_sword":
			changed_base = false
			GameState.add_weapon("sword")
			weapon_purchased.emit("sword", global_position + Vector2(270, 50))
			toast_message.emit("Espada de Ferro equipada!")
		"buy_axe":
			changed_base = false
			GameState.add_weapon("axe")
			weapon_purchased.emit("axe", global_position + Vector2(270, 112))
			toast_message.emit("Machado da Floresta equipado!")
		"buy_staff":
			changed_base = false
			GameState.add_weapon("staff")
			weapon_purchased.emit("staff", global_position + Vector2(270, 174))
			toast_message.emit("Cajado Arcano equipado! Ataque a distancia liberado.")

	_rebuild_visuals()
	if changed_base:
		plot_updated.emit(plot_id, state.duplicate(true))

func _process(delta: float) -> void:
	var conv_lv: int = int(state.get("conveyor_lv", 0))
	if not is_owned() or conv_lv <= 0:
		return

	var belt_speed: float = CONVEYOR_SPEEDS[clampi(conv_lv, 1, 4)]

	# 1. Anima as setinhas das esteiras de acordo com a velocidade
	_belt_anim_time += delta * (belt_speed / 12.0)
	if _belt_anim_time >= 1.0:
		_belt_anim_time = 0.0
		_belt_frame = (_belt_frame + 1) % 4
		for b in _conveyor_sprites:
			if is_instance_valid(b):
				b.frame = _belt_frame

	# 2. Spawna itens na esteira principal (Dropper 1 e Dropper 2)
	var drop_interval: float = DROP_INTERVALS[clampi(conv_lv, 1, 4)]
	_drop_timer += delta
	if _drop_timer >= drop_interval:
		_drop_timer = 0.0
		if _belt_items.size() < 16:
			_spawn_belt_item(36.0, 128.0, 5, "tycoon_item_wood.png")
			if int(state.get("dropper_lv", 0)) >= 2:
				_spawn_belt_item(36.0, 122.0, 14, "tycoon_item_crystal.png")

	# 3. Spawna barras de ouro na 2a esteira da Oficina!
	if bool(state.get("room_workshop", false)):
		_workshop_drop_timer += delta
		if _workshop_drop_timer >= drop_interval * 1.1:
			_workshop_drop_timer = 0.0
			if _belt_items.size() < 20:
				_spawn_belt_item(36.0, 42.0, 32, "tycoon_item_gold.png")

	# 4. Move itens sobre a esteira, aplica Upgrader e entrega no Coletor!
	var upg_lv: int = int(state.get("upgrader_lv", 0))
	var mult: float = UPGRADE_MULTS[clampi(upg_lv, 0, 3)]
	var my_uid := str(GameState.user.get("id", ""))
	var mine := is_owned_by(my_uid)

	var i := _belt_items.size() - 1
	while i >= 0:
		var it: Dictionary = _belt_items[i]
		var sp: Sprite2D = it["node"]
		it["x"] = float(it["x"]) + belt_speed * delta
		sp.position.x = float(it["x"])

		# Passou pelo Arco de Melhoria (x=118) -> multiplica valor e brilha dourado!
		if upg_lv >= 1 and not bool(it["upgraded"]) and float(it["x"]) >= 118.0:
			it["upgraded"] = true
			it["value"] = int(round(float(it["value"]) * mult))
			sp.self_modulate = Color(1.15, 1.05, 0.55)

		# Chegou no Coletor (x >= 198)!
		if float(it["x"]) >= 198.0:
			if mine:
				pending_cash += int(it["value"])
				if _collector_label != null:
					_collector_label.text = "OURO: $%d" % pending_cash
			sp.queue_free()
			_belt_items.remove_at(i)
		i -= 1

func _spawn_belt_item(start_x: float, start_y: float, val: int, tex_name: String) -> void:
	var sp := Sprite2D.new()
	sp.texture = GameState.load_sprite(tex_name)
	sp.position = Vector2(start_x, start_y)
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_item_layer.add_child(sp)
	_belt_items.append({
		"node": sp,
		"x": start_x,
		"y": start_y,
		"value": val,
		"upgraded": false,
	})

func _draw() -> void:
	var col := Color(0.56, 0.94, 0.54, 0.65) if not is_owned() else Color(0.86, 0.76, 0.44, 0.72)
	draw_rect(Rect2(Vector2.ZERO, PLOT_SIZE), col, false, 2.0)
