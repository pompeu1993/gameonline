extends Node

signal auth_succeeded(character_data)
signal auth_failed(error_message: String)
signal character_created(character_data)
signal character_create_failed(error_message: String)

signal ws_connected
signal ws_disconnected
signal ping_updated(ms: int)
signal world_welcome(self_data: Dictionary, players: Array, chat_history: Array, online_count: int)
signal player_joined(player_data: Dictionary, online_count: int)
signal player_moved(user_id: String, x: float, y: float, vx: float, vy: float, dir: String, moving: bool, seq: int)
signal player_left(user_id: String, character_name: String, online_count: int)
signal chat_received(msg: Dictionary)
signal sync_requested
signal tycoon_plot_synced(plot_state: Dictionary)
signal player_weapon_changed(user_id: String, weapon_id: String)
signal player_attacked(user_id: String, weapon_id: String, dir: String, x: float, y: float)
signal player_hit_received(from_uid: String, from_name: String, damage: int, weapon_id: String, knock: Vector2)
signal player_hp_changed(user_id: String, new_hp: int)
signal player_eliminated(killer_id: String, killer_name: String, victim_id: String, victim_name: String, weapon_id: String)

const REALTIME_TOPIC := "realtime:forest_world"

var ping_ms: int = 0

var _ws: WebSocketPeer = null
var _ws_was_open: bool = false
var _ws_auth_sent: bool = false
var _should_stay_connected: bool = false
var _reconnect_timer: float = 0.0
var _reconnect_delay: float = 1.5

var _ping_timer: float = 0.0
var _ping_sent_msec: int = 0
var _ping_ref: String = ""

# Estado especifico do Supabase Realtime (Phoenix Channels)
var _sb_ref: int = 0
var _sb_joined: bool = false
var _sb_presence_players: Dictionary = {} # user_id -> player_dict
var _sb_pos_save_timer: float = 0.0
var _sb_last_pos: Vector2 = Vector2(480, 360)
var _sb_last_dir: String = "down"
var _sb_last_moving: bool = false
var _sb_pos_dirty: bool = false
var _move_seq: int = 0

func _process(delta: float) -> void:
	# Reconexao automatica (essencial no mobile ao trocar Wi-Fi/4G ou minimizar tela)
	if _ws == null:
		if _should_stay_connected and not GameState.token.is_empty():
			_reconnect_timer -= delta
			if _reconnect_timer <= 0.0:
				_open_ws()
		return

	_ws.poll()
	var state := _ws.get_ready_state()

	if state == WebSocketPeer.STATE_OPEN:
		if not _ws_was_open:
			_ws_was_open = true
			_reconnect_delay = 1.5
			ws_connected.emit()
			if Config.is_supabase_mode():
				_sb_join_channel()

		if not Config.is_supabase_mode() and not _ws_auth_sent and not GameState.token.is_empty():
			_ws_auth_sent = true
			_send_ws_json({"type": "auth", "token": GameState.token})

		# Heartbeat + medicao real de ping a cada 5s (mantem socket mobile sempre ativo!)
		_ping_timer += delta
		if _ping_timer >= 5.0:
			_ping_timer = 0.0
			if Config.is_supabase_mode():
				_sb_send_heartbeat()
			else:
				_ping_sent_msec = Time.get_ticks_msec()
				_send_ws_json({"type": "ping"})

		# Persiste posicao no Postgres SOMENTE quando parado (zero trafego HTTP competindo ao andar!)
		if Config.is_supabase_mode() and _sb_pos_dirty and not _sb_last_moving:
			_sb_pos_save_timer += delta
			if _sb_pos_save_timer >= 2.5:
				_sb_pos_save_timer = 0.0
				_sb_pos_dirty = false
				_sb_rpc("rpc_update_position", {
					"p_token": GameState.token,
					"p_x": _sb_last_pos.x,
					"p_y": _sb_last_pos.y,
				}, func(_r, _c, _d): pass)
		else:
			_sb_pos_save_timer = 0.0

		# Drena todos os pacotes recebidos neste frame e coalesciona movimentos por jogador
		# (evita acumulo/atraso de fila se o navegador mobile pausar por alguns ms)
		var latest_moves: Dictionary = {} # user_id -> move_dict
		while _ws.get_available_packet_count() > 0:
			var raw := _ws.get_packet().get_string_from_utf8()
			if Config.is_supabase_mode():
				_handle_sb_packet(raw, latest_moves)
			else:
				_handle_local_ws_packet(raw, latest_moves)

		for uid in latest_moves.keys():
			var mv: Dictionary = latest_moves[uid]
			player_moved.emit(
				uid,
				float(mv["x"]),
				float(mv["y"]),
				float(mv["vx"]),
				float(mv["vy"]),
				str(mv["dir"]),
				bool(mv["moving"]),
				int(mv["seq"])
			)

	elif state == WebSocketPeer.STATE_CLOSED:
		var was_open := _ws_was_open
		_ws = null
		_ws_was_open = false
		_ws_auth_sent = false
		_sb_joined = false
		if was_open:
			ws_disconnected.emit()
		if _should_stay_connected:
			_reconnect_timer = _reconnect_delay
			_reconnect_delay = minf(_reconnect_delay * 1.6, 6.0)

# ============================================================================
# AUTH E PERSONAGEM (Supabase RPC ou Servidor Local)
# ============================================================================

func register_account(username: String, password: String) -> void:
	if Config.is_supabase_mode():
		_sb_rpc("rpc_register", {"p_username": username, "p_password": password}, _on_sb_auth_response)
	else:
		_post_local_json("/api/auth/register", {"username": username, "password": password}, false, _on_local_auth_response)

func login_account(username: String, password: String) -> void:
	if Config.is_supabase_mode():
		_sb_rpc("rpc_login", {"p_username": username, "p_password": password}, _on_sb_auth_response)
	else:
		_post_local_json("/api/auth/login", {"username": username, "password": password}, false, _on_local_auth_response)

func create_character(payload: Dictionary) -> void:
	if Config.is_supabase_mode():
		_sb_rpc("rpc_create_character", {
			"p_token": GameState.token,
			"p_name": payload.get("name", ""),
			"p_skin_color": payload.get("skin_color", "#f7d5b8"),
			"p_hair_style": payload.get("hair_style", "spiky"),
			"p_hair_color": payload.get("hair_color", "#f2cb57"),
			"p_outfit_style": payload.get("outfit_style", "adventurer"),
			"p_outfit_color": payload.get("outfit_color", "#3f7ec2"),
		}, _on_sb_create_character_response)
	else:
		_post_local_json("/api/character", payload, true, _on_local_create_character_response)

# ============================================================================
# MULTIPLAYER + CHAT GLOBAL
# ============================================================================

func connect_world() -> void:
	disconnect_world()
	if GameState.token.is_empty():
		return
	_should_stay_connected = true
	_reconnect_delay = 1.5
	_open_ws()

func _open_ws() -> void:
	if _ws != null:
		_ws.close(1000)
		_ws = null
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 131072
	_ws.outbound_buffer_size = 131072
	_ws_was_open = false
	_ws_auth_sent = false
	_sb_joined = false
	_sb_presence_players.clear()
	_ping_timer = 0.0

	var url := ""
	if Config.is_supabase_mode():
		url = Config.get_supabase_realtime_url()
	else:
		url = "%s/ws?token=%s" % [Config.ws_base_url, GameState.token.uri_encode()]

	var err := _ws.connect_to_url(url)
	if err != OK:
		push_warning("Falha ao abrir WebSocket: %s" % str(err))
		_ws = null
		ws_disconnected.emit()
		_reconnect_timer = _reconnect_delay

func disconnect_world() -> void:
	_should_stay_connected = false
	if _ws != null:
		if Config.is_supabase_mode() and _sb_pos_dirty and not GameState.token.is_empty():
			_sb_pos_dirty = false
			_sb_rpc("rpc_update_position", {
				"p_token": GameState.token,
				"p_x": _sb_last_pos.x,
				"p_y": _sb_last_pos.y,
			}, func(_r, _c, _d): pass)
		_ws.close(1000, "Saindo")
		_ws = null
	_ws_was_open = false
	_ws_auth_sent = false
	_sb_joined = false
	_sb_presence_players.clear()

func send_move(pos: Vector2, vel: Vector2, dir: String, moving: bool) -> void:
	var rx := roundf(pos.x * 10.0) / 10.0
	var ry := roundf(pos.y * 10.0) / 10.0
	var vx := roundf(vel.x)
	var vy := roundf(vel.y)

	_sb_last_pos = Vector2(rx, ry)
	_sb_last_dir = dir
	_sb_last_moving = moving
	_sb_pos_dirty = true

	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return

	_move_seq += 1
	if Config.is_supabase_mode():
		if not _sb_joined:
			return
		# Pacote ultra-compacto (~75 bytes) para minimizar latencia e uso da cota Realtime
		_send_ws_json({
			"topic": REALTIME_TOPIC,
			"event": "broadcast",
			"payload": {
				"type": "broadcast",
				"event": "m",
				"payload": {
					"u": str(GameState.user.get("id", "")),
					"x": rx,
					"y": ry,
					"vx": vx,
					"vy": vy,
					"d": _pack_dir(dir),
					"m": 1 if moving else 0,
					"s": _move_seq,
				},
			},
			"ref": _next_ref(),
		})
	else:
		_send_ws_json({
			"type": "move",
			"x": rx,
			"y": ry,
			"vx": vx,
			"vy": vy,
			"dir": dir,
			"moving": moving,
			"seq": _move_seq,
		})

func send_chat(message: String) -> void:
	var clean := message.strip_edges()
	if clean.is_empty():
		return

	if Config.is_supabase_mode():
		_sb_rpc("rpc_send_chat", {"p_token": GameState.token, "p_message": clean}, func(res: int, code: int, data: Dictionary):
			if res != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
				return
			if not bool(data.get("ok", false)):
				return
			var msg_obj: Dictionary = data.get("message", {})
			chat_received.emit(msg_obj)
			_broadcast_game_event("chat", msg_obj)
		)
	else:
		if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return
		_send_ws_json({"type": "chat", "message": clean})

func send_tycoon_update(plot_state: Dictionary) -> void:
	_broadcast_game_event("tycoon", plot_state)

func send_weapon_equip(weapon_id: String) -> void:
	_broadcast_game_event("equip", {"u": str(GameState.user.get("id", "")), "w": weapon_id})

func send_attack(weapon_id: String, dir: String, pos: Vector2) -> void:
	_broadcast_game_event("atk", {
		"u": str(GameState.user.get("id", "")),
		"w": weapon_id,
		"d": _pack_dir(dir),
		"x": roundf(pos.x),
		"y": roundf(pos.y),
	})

func send_hit(target_uid: String, damage: int, weapon_id: String, knock: Vector2) -> void:
	_broadcast_game_event("hit", {
		"f": str(GameState.user.get("id", "")),
		"fn": str(GameState.character.get("name", "Jogador")),
		"t": target_uid,
		"dmg": damage,
		"w": weapon_id,
		"kx": roundf(knock.x),
		"ky": roundf(knock.y),
	})

func send_hp(new_hp: int) -> void:
	_broadcast_game_event("hp", {"u": str(GameState.user.get("id", "")), "hp": new_hp})

func send_kill(killer_id: String, killer_name: String, weapon_id: String) -> void:
	var payload := {
		"ki": killer_id,
		"kn": killer_name,
		"vi": str(GameState.user.get("id", "")),
		"vn": str(GameState.character.get("name", "Jogador")),
		"w": weapon_id,
	}
	_broadcast_game_event("kill", payload)
	player_eliminated.emit(killer_id, killer_name, payload["vi"], payload["vn"], weapon_id)

func _broadcast_game_event(ev_name: String, payload: Dictionary) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	if Config.is_supabase_mode():
		if not _sb_joined:
			return
		_send_ws_json({
			"topic": REALTIME_TOPIC,
			"event": "broadcast",
			"payload": {
				"type": "broadcast",
				"event": ev_name,
				"payload": payload,
			},
			"ref": _next_ref(),
		})
	else:
		_send_ws_json({"type": "relay", "event": ev_name, "payload": payload})

func _send_ws_json(data: Dictionary) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	_ws.send_text(JSON.stringify(data))

func _pack_dir(d: String) -> String:
	match d:
		"up": return "u"
		"left": return "l"
		"right": return "r"
		_: return "d"

func _unpack_dir(d: String) -> String:
	match d:
		"u", "up": return "up"
		"l", "left": return "left"
		"r", "right": return "right"
		_: return "down"

# ============================================================================
# SUPABASE REALTIME (PHOENIX CHANNELS - SELF: FALSE PARA CORTAR 50% DO TRAFEGO)
# ============================================================================

func _next_ref() -> String:
	_sb_ref += 1
	return str(_sb_ref)

func _sb_join_channel() -> void:
	var my_uid := str(GameState.user.get("id", ""))
	_send_ws_json({
		"topic": REALTIME_TOPIC,
		"event": "phx_join",
		"payload": {
			"config": {
				"broadcast": {"self": false, "ack": false},
				"presence": {"key": my_uid},
			}
		},
		"ref": _next_ref(),
	})

func _sb_send_heartbeat() -> void:
	_ping_ref = _next_ref()
	_ping_sent_msec = Time.get_ticks_msec()
	_send_ws_json({
		"topic": "phoenix",
		"event": "heartbeat",
		"payload": {},
		"ref": _ping_ref,
	})

func _build_self_state() -> Dictionary:
	var ch := GameState.character
	var my_uid := str(GameState.user.get("id", ""))
	var sx := _sb_last_pos.x if _sb_pos_dirty else float(ch.get("pos_x", ch.get("x", 480.0)))
	var sy := _sb_last_pos.y if _sb_pos_dirty else float(ch.get("pos_y", ch.get("y", 360.0)))
	return {
		"user_id": my_uid,
		"name": str(ch.get("name", "Aventureiro")),
		"skin_color": str(ch.get("skin_color", "#f7d5b8")),
		"hair_style": str(ch.get("hair_style", "spiky")),
		"hair_color": str(ch.get("hair_color", "#f2cb57")),
		"outfit_style": str(ch.get("outfit_style", "adventurer")),
		"outfit_color": str(ch.get("outfit_color", "#3f7ec2")),
		"x": sx,
		"y": sy,
		"dir": _sb_last_dir,
		"moving": _sb_last_moving,
		"weapon": GameState.equipped_weapon,
		"hp": GameState.hp,
	}

func _sb_track_self() -> void:
	var my_uid := str(GameState.user.get("id", ""))
	var self_state := _build_self_state()
	_sb_last_pos = Vector2(float(self_state["x"]), float(self_state["y"]))
	_sb_presence_players[my_uid] = self_state

	_send_ws_json({
		"topic": REALTIME_TOPIC,
		"event": "presence",
		"payload": {
			"type": "presence",
			"event": "track",
			"payload": self_state,
		},
		"ref": _next_ref(),
	})

	# Pede a posicao REAL atual de quem ja esta online no mapa (evita ver jogadores presos no spawn antigo)
	_send_ws_json({
		"topic": REALTIME_TOPIC,
		"event": "broadcast",
		"payload": {
			"type": "broadcast",
			"event": "sync_req",
			"payload": {"u": my_uid},
		},
		"ref": _next_ref(),
	})

	# Mede o primeiro ping logo ao entrar
	_sb_send_heartbeat()

	# Carrega historico de chat do banco Supabase e emite welcome
	_sb_rpc("rpc_get_chat_history", {"p_limit": 40}, func(_res: int, _code: int, data: Dictionary):
		var history: Array = data.get("messages", []) if typeof(data) == TYPE_DICTIONARY else []
		var others: Array = []
		for uid in _sb_presence_players.keys():
			if uid != my_uid:
				others.append(_sb_presence_players[uid])
		world_welcome.emit(self_state, others, history, max(1, _sb_presence_players.size()))
	)

func _handle_sb_packet(raw: String, latest_moves: Dictionary) -> void:
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return

	var ev := str(parsed.get("event", ""))
	var payload = parsed.get("payload", {})
	if typeof(payload) != TYPE_DICTIONARY:
		return

	var my_uid := str(GameState.user.get("id", ""))

	match ev:
		"phx_reply":
			var ref := str(parsed.get("ref", ""))
			if not _ping_ref.is_empty() and ref == _ping_ref and _ping_sent_msec > 0:
				ping_ms = maxi(1, Time.get_ticks_msec() - _ping_sent_msec)
				_ping_ref = ""
				ping_updated.emit(ping_ms)
			if not _sb_joined and str(parsed.get("topic", "")) == REALTIME_TOPIC and str(payload.get("status", "")) == "ok":
				_sb_joined = true
				_sb_track_self()

		"presence_state":
			for uid in payload.keys():
				var meta := _extract_presence_meta(payload[uid])
				if meta.is_empty():
					continue
				_sb_presence_players[str(uid)] = meta
				if str(uid) != my_uid:
					player_joined.emit(meta, _sb_presence_players.size())

		"presence_diff":
			var joins = payload.get("joins", {})
			var leaves = payload.get("leaves", {})
			if typeof(joins) == TYPE_DICTIONARY:
				for uid in joins.keys():
					var meta := _extract_presence_meta(joins[uid])
					if meta.is_empty():
						continue
					var existed := _sb_presence_players.has(str(uid))
					_sb_presence_players[str(uid)] = meta
					if str(uid) != my_uid and not existed:
						player_joined.emit(meta, _sb_presence_players.size())
			if typeof(leaves) == TYPE_DICTIONARY:
				for uid in leaves.keys():
					var s_uid := str(uid)
					if s_uid == my_uid:
						continue
					var leaving_name := ""
					if _sb_presence_players.has(s_uid):
						leaving_name = str(_sb_presence_players[s_uid].get("name", ""))
						_sb_presence_players.erase(s_uid)
					player_left.emit(s_uid, leaving_name, max(1, _sb_presence_players.size()))

		"broadcast":
			var b_event := str(payload.get("event", ""))
			var b_data = payload.get("payload", {})
			if typeof(b_data) != TYPE_DICTIONARY:
				return
			if b_event == "m" or b_event == "move":
				var uid := str(b_data.get("u", b_data.get("user_id", "")))
				if uid.is_empty() or uid == my_uid:
					return
				latest_moves[uid] = {
					"x": float(b_data.get("x", 480.0)),
					"y": float(b_data.get("y", 360.0)),
					"vx": float(b_data.get("vx", 0.0)),
					"vy": float(b_data.get("vy", 0.0)),
					"dir": _unpack_dir(str(b_data.get("d", b_data.get("dir", "d")))),
					"moving": bool(b_data.get("m", b_data.get("moving", false))),
					"seq": int(b_data.get("s", b_data.get("seq", 0))),
				}
			elif b_event == "sync_req":
				var from_uid := str(b_data.get("u", ""))
				if not from_uid.is_empty() and from_uid != my_uid and _sb_joined:
					_send_ws_json({
						"topic": REALTIME_TOPIC,
						"event": "broadcast",
						"payload": {
							"type": "broadcast",
							"event": "sync_pos",
							"payload": _build_self_state(),
						},
						"ref": _next_ref(),
					})
					sync_requested.emit()
			elif b_event == "sync_pos":
				var uid := str(b_data.get("user_id", ""))
				if uid.is_empty() or uid == my_uid:
					return
				var existed := _sb_presence_players.has(uid)
				_sb_presence_players[uid] = b_data
				if not existed:
					player_joined.emit(b_data, _sb_presence_players.size())
				player_weapon_changed.emit(uid, str(b_data.get("weapon", "")))
				player_hp_changed.emit(uid, int(b_data.get("hp", 100)))
				latest_moves[uid] = {
					"x": float(b_data.get("x", 720.0)),
					"y": float(b_data.get("y", 512.0)),
					"vx": 0.0,
					"vy": 0.0,
					"dir": _unpack_dir(str(b_data.get("dir", "down"))),
					"moving": bool(b_data.get("moving", false)),
					"seq": 0,
				}
			elif b_event == "chat":
				var uid := str(b_data.get("user_id", ""))
				if uid != my_uid:
					chat_received.emit(b_data)
			else:
				_dispatch_game_event(b_event, b_data, my_uid)

func _extract_presence_meta(entry) -> Dictionary:
	if typeof(entry) != TYPE_DICTIONARY:
		return {}
	var metas = entry.get("metas", [])
	if typeof(metas) == TYPE_ARRAY and metas.size() > 0 and typeof(metas[0]) == TYPE_DICTIONARY:
		return metas[0]
	return {}

# ============================================================================
# PROTOCOLO LOCAL (Node.js + SQLite)
# ============================================================================

func _handle_local_ws_packet(raw: String, latest_moves: Dictionary) -> void:
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return

	var msg_type := str(parsed.get("type", ""))
	match msg_type:
		"pong":
			if _ping_sent_msec > 0:
				ping_ms = maxi(1, Time.get_ticks_msec() - _ping_sent_msec)
				ping_updated.emit(ping_ms)
		"welcome":
			var self_data: Dictionary = parsed.get("self", {})
			var players: Array = parsed.get("players", [])
			var history: Array = parsed.get("chat_history", [])
			var online_count: int = int(parsed.get("online_count", 1))
			if not self_data.is_empty():
				GameState.character = self_data
			world_welcome.emit(self_data, players, history, online_count)
		"player_joined":
			player_joined.emit(parsed.get("player", {}), int(parsed.get("online_count", 1)))
		"player_moved":
			var uid := str(parsed.get("user_id", ""))
			if not uid.is_empty():
				latest_moves[uid] = {
					"x": float(parsed.get("x", 0.0)),
					"y": float(parsed.get("y", 0.0)),
					"vx": float(parsed.get("vx", 0.0)),
					"vy": float(parsed.get("vy", 0.0)),
					"dir": str(parsed.get("dir", "down")),
					"moving": bool(parsed.get("moving", false)),
					"seq": int(parsed.get("seq", 0)),
				}
		"player_left":
			player_left.emit(
				str(parsed.get("user_id", "")),
				str(parsed.get("character_name", "")),
				int(parsed.get("online_count", 1))
			)
		"chat_message":
			chat_received.emit(parsed)
		"relay":
			var ev_name := str(parsed.get("event", ""))
			var p = parsed.get("payload", {})
			if typeof(p) == TYPE_DICTIONARY:
				_dispatch_game_event(ev_name, p, str(GameState.user.get("id", "")))

func _dispatch_game_event(ev_name: String, data: Dictionary, my_uid: String) -> void:
	match ev_name:
		"tycoon":
			tycoon_plot_synced.emit(data)
		"equip":
			var uid := str(data.get("u", ""))
			if not uid.is_empty() and uid != my_uid:
				player_weapon_changed.emit(uid, str(data.get("w", "")))
		"atk":
			var uid := str(data.get("u", ""))
			if not uid.is_empty() and uid != my_uid:
				player_attacked.emit(
					uid,
					str(data.get("w", "")),
					_unpack_dir(str(data.get("d", "d"))),
					float(data.get("x", 0.0)),
					float(data.get("y", 0.0))
				)
		"hit":
			if str(data.get("t", "")) == my_uid:
				player_hit_received.emit(
					str(data.get("f", "")),
					str(data.get("fn", "Alguem")),
					int(data.get("dmg", 20)),
					str(data.get("w", "knife")),
					Vector2(float(data.get("kx", 0.0)), float(data.get("ky", 0.0)))
				)
		"hp":
			var uid := str(data.get("u", ""))
			if not uid.is_empty() and uid != my_uid:
				player_hp_changed.emit(uid, int(data.get("hp", 100)))
		"kill":
			player_eliminated.emit(
				str(data.get("ki", "")),
				str(data.get("kn", "Alguem")),
				str(data.get("vi", "")),
				str(data.get("vn", "Alguem")),
				str(data.get("w", "knife"))
			)

# ============================================================================
# HTTP HELPERS
# ============================================================================

func _sb_rpc(fn_name: String, params: Dictionary, callback: Callable) -> void:
	var http := HTTPRequest.new()
	http.accept_gzip = false # Evita dupla descompressao gzip no navegador (Supabase/Cloudflare)
	add_child(http)
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"apikey: " + Config.supabase_anon_key,
		"Authorization: Bearer " + Config.supabase_anon_key,
	])
	var url := "%s/rest/v1/rpc/%s" % [Config.supabase_url, fn_name]
	http.request_completed.connect(func(result: int, code: int, _h: PackedStringArray, body: PackedByteArray):
		http.queue_free()
		var text := body.get_string_from_utf8()
		var data = JSON.parse_string(text) if not text.is_empty() else {}
		if typeof(data) != TYPE_DICTIONARY:
			data = {}
		callback.call(result, code, data)
	)
	var err := http.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(params))
	if err != OK:
		http.queue_free()
		callback.call(HTTPRequest.RESULT_CANT_CONNECT, 0, {"error": "Erro ao conectar ao Supabase."})

func _post_local_json(path: String, payload: Dictionary, use_auth: bool, callback: Callable) -> void:
	var http := HTTPRequest.new()
	http.accept_gzip = false
	add_child(http)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if use_auth and not GameState.token.is_empty():
		headers.append("Authorization: Bearer " + GameState.token)

	var url := Config.api_base_url + path
	http.request_completed.connect(func(result: int, response_code: int, _resp_headers: PackedStringArray, body: PackedByteArray):
		http.queue_free()
		var text := body.get_string_from_utf8()
		var data = JSON.parse_string(text) if not text.is_empty() else {}
		if typeof(data) != TYPE_DICTIONARY:
			data = {}
		callback.call(result, response_code, data)
	)

	var err := http.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(payload))
	if err != OK:
		http.queue_free()
		callback.call(HTTPRequest.RESULT_CANT_CONNECT, 0, {"error": "Nao foi possivel conectar ao servidor em " + Config.api_base_url})

func _on_sb_auth_response(result: int, code: int, data: Dictionary) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300 or not bool(data.get("ok", false)):
		var msg := str(data.get("error", data.get("message", "")))
		if msg.is_empty():
			msg = "Falha no Supabase (result=%d, http=%d)." % [result, code]
		auth_failed.emit(msg)
		return
	GameState.token = str(data.get("token", ""))
	GameState.user = data.get("user", {})
	var ch = data.get("character", null)
	GameState.character = ch if typeof(ch) == TYPE_DICTIONARY else {}
	auth_succeeded.emit(GameState.character)

func _on_sb_create_character_response(result: int, code: int, data: Dictionary) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300 or not bool(data.get("ok", false)):
		var msg := str(data.get("error", data.get("message", "")))
		if msg.is_empty():
			msg = "Erro ao criar personagem no Supabase (result=%d, http=%d)." % [result, code]
		character_create_failed.emit(msg)
		return
	var ch = data.get("character", {})
	if typeof(ch) == TYPE_DICTIONARY:
		GameState.character = ch
	character_created.emit(GameState.character)

func _on_local_auth_response(result: int, code: int, data: Dictionary) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
		var msg := str(data.get("error", ""))
		if msg.is_empty():
			msg = "Servidor local offline (%s). Rode 'npm start' ou configure o Supabase." % Config.api_base_url
		auth_failed.emit(msg)
		return

	GameState.token = str(data.get("token", ""))
	GameState.user = data.get("user", {})
	var ch = data.get("character", null)
	GameState.character = ch if typeof(ch) == TYPE_DICTIONARY else {}
	auth_succeeded.emit(GameState.character)

func _on_local_create_character_response(result: int, code: int, data: Dictionary) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
		var msg := str(data.get("error", "Erro ao criar personagem."))
		character_create_failed.emit(msg)
		return

	var ch = data.get("character", {})
	if typeof(ch) == TYPE_DICTIONARY:
		GameState.character = ch
	character_created.emit(GameState.character)
