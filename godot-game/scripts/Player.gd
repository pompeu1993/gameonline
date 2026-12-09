extends CharacterBody2D

const MOVE_SPEED := 128.0
const SYNC_INTERVAL := 0.065 # ~15 pacotes/s apenas enquanto anda (super leve)

@onready var visual: Node2D = $Visual
@onready var camera: Camera2D = $Camera2D

var input_locked: bool = false
var facing_dir: String = "down"
var _is_moving: bool = false
var _sync_timer: float = 0.0
var _last_sent_pos: Vector2 = Vector2.ZERO
var _last_sent_moving: bool = false
var _last_sent_dir: String = "down"

# Suporte a toque/clique no celular e D-Pad virtual
var _dpad_dir: Vector2 = Vector2.ZERO
var _touch_target: Vector2 = Vector2.ZERO
var _has_touch_target: bool = false
var _pointer_held: bool = false

func setup(data: Dictionary) -> void:
	visual.apply_appearance(data)
	global_position = Vector2(float(data.get("x", data.get("pos_x", 480.0))), float(data.get("y", data.get("pos_y", 360.0))))
	_last_sent_pos = global_position
	_has_touch_target = false
	_pointer_held = false
	visual.set_motion(facing_dir, false)

func show_bubble(text: String) -> void:
	visual.show_chat_bubble(text)

func set_dpad_dir(vec: Vector2) -> void:
	_dpad_dir = vec
	if vec.length_squared() > 0.01:
		_has_touch_target = false

func _unhandled_input(event: InputEvent) -> void:
	if input_locked:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_pointer_held = true
			_touch_target = get_global_mouse_position()
			_has_touch_target = true
		else:
			_pointer_held = false
	elif event is InputEventScreenDrag:
		_pointer_held = true
		_touch_target = get_global_mouse_position()
		_has_touch_target = true
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_pointer_held = true
			_touch_target = get_global_mouse_position()
			_has_touch_target = true
		else:
			_pointer_held = false
	elif event is InputEventMouseMotion and _pointer_held:
		_touch_target = get_global_mouse_position()
		_has_touch_target = true

func _physics_process(delta: float) -> void:
	var dir_vec := Vector2.ZERO
	if not input_locked:
		dir_vec.x = Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
		dir_vec.y = Input.get_action_strength("move_down") - Input.get_action_strength("move_up")

		if dir_vec.length() > 0.05:
			_has_touch_target = false
		elif _dpad_dir.length() > 0.05:
			dir_vec = _dpad_dir
		elif _has_touch_target:
			var to_target := _touch_target - global_position
			if to_target.length() <= 6.0:
				_has_touch_target = false
			else:
				dir_vec = to_target.normalized()

	if dir_vec.length() > 0.05:
		dir_vec = dir_vec.normalized()
		velocity = dir_vec * MOVE_SPEED
		_is_moving = true
		if absf(dir_vec.x) > absf(dir_vec.y):
			facing_dir = "right" if dir_vec.x > 0.0 else "left"
		else:
			facing_dir = "down" if dir_vec.y > 0.0 else "up"
	else:
		velocity = Vector2.ZERO
		_is_moving = false

	var prev_pos := global_position
	move_and_slide()
	# Se bateu em arvore/pedra no modo toque, para sem ficar travado tentando atravessar
	if _has_touch_target and not _pointer_held and global_position.distance_to(prev_pos) < 0.35:
		_has_touch_target = false

	# Garante que o jogador fique dentro dos limites do mapa da floresta
	global_position.x = clampf(global_position.x, 56.0, 904.0)
	global_position.y = clampf(global_position.y, 112.0, 668.0)

	visual.set_motion(facing_dir, _is_moving)

	# Envia movimentacao para o servidor multiplayer de forma eficiente
	_sync_timer += delta
	var moved_far := global_position.distance_squared_to(_last_sent_pos) > 1.5
	var state_changed := (_is_moving != _last_sent_moving) or (facing_dir != _last_sent_dir)
	if state_changed or (moved_far and _sync_timer >= SYNC_INTERVAL):
		_sync_timer = 0.0
		_last_sent_pos = global_position
		_last_sent_moving = _is_moving
		_last_sent_dir = facing_dir
		NetworkManager.send_move(global_position, facing_dir, _is_moving)
