extends Node2D

# Netcode com Dead Reckoning + Compensacao de Latencia + Suavizacao Exponencial
# Mantem 60 FPS fluidos nos outros jogadores mesmo em 4G/Wi-Fi com ping de 80-200ms!
const SMOOTH_SPEED := 10.5
const SNAP_DISTANCE := 160.0
const MAX_EXTRAPOLATE_SEC := 0.42
const STOP_TIMEOUT_SEC := 0.55

@onready var visual: Node2D = $Visual

var user_id: String = ""
var character_name: String = ""

var _auth_pos: Vector2 = Vector2.ZERO
var _vel: Vector2 = Vector2.ZERO
var _facing_dir: String = "down"
var _is_moving: bool = false
var _last_seq: int = -1
var _time_since_pkt: float = 0.0

func setup(data: Dictionary) -> void:
	user_id = str(data.get("user_id", ""))
	character_name = str(data.get("name", "Aventureiro"))
	global_position = Vector2(float(data.get("x", 480.0)), float(data.get("y", 360.0)))
	_auth_pos = global_position
	_vel = Vector2.ZERO
	_facing_dir = str(data.get("dir", "down"))
	_is_moving = bool(data.get("moving", false))
	_last_seq = -1
	_time_since_pkt = 0.0
	visual.apply_appearance(data)
	visual.set_motion(_facing_dir, _is_moving)

func apply_network_move(x: float, y: float, vx: float, vy: float, dir: String, moving: bool, seq: int) -> void:
	# Descarta pacotes fora de ordem antigos (exceto sync_pos que vem com seq=0)
	if seq > 0 and _last_seq > 0 and seq < _last_seq and (_last_seq - seq) < 500:
		return
	if seq > 0:
		_last_seq = seq

	var incoming_pos := Vector2(x, y)
	var incoming_vel := Vector2(vx, vy)
	_facing_dir = dir
	_is_moving = moving
	_vel = incoming_vel if moving else Vector2.ZERO
	_time_since_pkt = 0.0

	# Compensacao sutil de meio-RTT (funciona suave ate em conexoes 200ms+ Brasil -> US)
	var lead_sec := clampf(float(NetworkManager.ping_ms) * 0.0004, 0.0, 0.095) if moving else 0.0
	_auth_pos = incoming_pos + _vel * lead_sec
	_auth_pos.x = clampf(_auth_pos.x, 56.0, 904.0)
	_auth_pos.y = clampf(_auth_pos.y, 112.0, 668.0)

func show_bubble(text: String) -> void:
	visual.show_chat_bubble(text)

func _process(delta: float) -> void:
	_time_since_pkt += delta

	# Dead reckoning entre pacotes: continua deslizando suavemente na velocidade real
	if _is_moving and _vel.length_squared() > 4.0:
		if _time_since_pkt <= MAX_EXTRAPOLATE_SEC:
			_auth_pos += _vel * delta
			_auth_pos.x = clampf(_auth_pos.x, 56.0, 904.0)
			_auth_pos.y = clampf(_auth_pos.y, 112.0, 668.0)
		elif _time_since_pkt >= STOP_TIMEOUT_SEC:
			_is_moving = false
			_vel = Vector2.ZERO

	var dist := global_position.distance_to(_auth_pos)
	if dist > SNAP_DISTANCE:
		global_position = _auth_pos
	elif dist > 0.35:
		# Suavizacao exponencial independente de FPS (zero tremedeira!)
		var factor := 1.0 - exp(-SMOOTH_SPEED * delta)
		global_position = global_position.lerp(_auth_pos, factor)
	else:
		global_position = _auth_pos

	var visually_moving := _is_moving or dist > 2.2
	visual.set_motion(_facing_dir, visually_moving)
