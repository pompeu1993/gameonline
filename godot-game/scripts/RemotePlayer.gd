extends Node2D

const SMOOTH_SPEED := 10.5
const SNAP_DISTANCE := 170.0
const MAX_EXTRAPOLATE_SEC := 0.42
const STOP_TIMEOUT_SEC := 0.55

const MAP_MIN_X := 32.0
const MAP_MAX_X := 1408.0
const MAP_MIN_Y := 92.0
const MAP_MAX_Y := 988.0

@onready var visual: Node2D = $Visual

var user_id: String = ""
var character_name: String = ""
var hp: int = 100
var equipped_weapon: String = ""

var _auth_pos: Vector2 = Vector2.ZERO
var _vel: Vector2 = Vector2.ZERO
var _facing_dir: String = "down"
var _is_moving: bool = false
var _last_seq: int = -1
var _time_since_pkt: float = 0.0

func setup(data: Dictionary) -> void:
	user_id = str(data.get("user_id", ""))
	character_name = str(data.get("name", "Aventureiro"))
	hp = int(data.get("hp", 100))
	equipped_weapon = str(data.get("weapon", ""))
	global_position = Vector2(
		clampf(float(data.get("x", 720.0)), MAP_MIN_X, MAP_MAX_X),
		clampf(float(data.get("y", 512.0)), MAP_MIN_Y, MAP_MAX_Y)
	)
	_auth_pos = global_position
	_vel = Vector2.ZERO
	_facing_dir = str(data.get("dir", "down"))
	_is_moving = bool(data.get("moving", false))
	_last_seq = -1
	_time_since_pkt = 0.0
	visual.apply_appearance(data)
	visual.set_weapon(equipped_weapon)
	visual.set_hp(hp, 100)
	visual.set_motion(_facing_dir, _is_moving)

func apply_network_move(x: float, y: float, vx: float, vy: float, dir: String, moving: bool, seq: int) -> void:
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

	var lead_sec := clampf(float(NetworkManager.ping_ms) * 0.0004, 0.0, 0.095) if moving else 0.0
	_auth_pos = incoming_pos + _vel * lead_sec
	_auth_pos.x = clampf(_auth_pos.x, MAP_MIN_X, MAP_MAX_X)
	_auth_pos.y = clampf(_auth_pos.y, MAP_MIN_Y, MAP_MAX_Y)

func set_weapon(weapon_id: String) -> void:
	equipped_weapon = weapon_id
	visual.set_weapon(weapon_id)

func set_hp_value(new_hp: int, flash: bool = false) -> void:
	hp = clampi(new_hp, 0, 100)
	visual.set_hp(hp, 100)
	if flash:
		visual.play_hit_flash()

func play_attack(weapon_id: String, dir: String) -> void:
	if not weapon_id.is_empty():
		equipped_weapon = weapon_id
	visual.play_attack_anim(weapon_id, dir)

func show_bubble(text: String) -> void:
	visual.show_chat_bubble(text)

func _process(delta: float) -> void:
	_time_since_pkt += delta

	if _is_moving and _vel.length_squared() > 4.0:
		if _time_since_pkt <= MAX_EXTRAPOLATE_SEC:
			_auth_pos += _vel * delta
			_auth_pos.x = clampf(_auth_pos.x, MAP_MIN_X, MAP_MAX_X)
			_auth_pos.y = clampf(_auth_pos.y, MAP_MIN_Y, MAP_MAX_Y)
		elif _time_since_pkt >= STOP_TIMEOUT_SEC:
			_is_moving = false
			_vel = Vector2.ZERO

	var dist := global_position.distance_to(_auth_pos)
	if dist > SNAP_DISTANCE:
		global_position = _auth_pos
	elif dist > 0.35:
		var factor := 1.0 - exp(-SMOOTH_SPEED * delta)
		global_position = global_position.lerp(_auth_pos, factor)
	else:
		global_position = _auth_pos

	var visually_moving := _is_moving or dist > 2.2
	visual.set_motion(_facing_dir, visually_moving)
