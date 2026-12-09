extends CharacterBody2D

const MOVE_SPEED := 128.0
const SYNC_HEARTBEAT := 0.085 # ~12 Hz enquanto anda reto + envio IMEDIATO ao mudar direcao/parar

@onready var visual: Node2D = $Visual
@onready var camera: Camera2D = $Camera2D

var input_locked: bool = false
var facing_dir: String = "down"
var _is_moving: bool = false
var _sync_timer: float = 0.0
var _last_sent_pos: Vector2 = Vector2.ZERO
var _last_sent_vel: Vector2 = Vector2.ZERO
var _last_sent_moving: bool = false
var _last_sent_dir: String = "down"

# Controle analogico (VirtualJoystick) + toque/clique para andar
var _joy_vec: Vector2 = Vector2.ZERO
var _touch_target: Vector2 = Vector2.ZERO
var _has_touch_target: bool = false
var _pointer_held: bool = false
var _walk_touch_idx: int = -1

func setup(data: Dictionary) -> void:
	visual.apply_appearance(data)
	global_position = Vector2(float(data.get("x", data.get("pos_x", 480.0))), float(data.get("y", data.get("pos_y", 360.0))))
	_last_sent_pos = global_position
	_last_sent_vel = Vector2.ZERO
	_has_touch_target = false
	_pointer_held = false
	_walk_touch_idx = -1
	visual.set_motion(facing_dir, false)

func show_bubble(text: String) -> void:
	visual.show_chat_bubble(text)

func set_joystick_dir(vec: Vector2) -> void:
	_joy_vec = vec
	if vec.length_squared() > 0.01:
		_has_touch_target = false
		_pointer_held = false

func set_camera_zoom(zoom_val: float) -> void:
	if camera != null:
		camera.zoom = Vector2(zoom_val, zoom_val)

func _unhandled_input(event: InputEvent) -> void:
	if input_locked:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if _walk_touch_idx == -1:
				_walk_touch_idx = event.index
				_pointer_held = true
				_touch_target = get_global_mouse_position()
				_has_touch_target = true
		elif event.index == _walk_touch_idx:
			_walk_touch_idx = -1
			_pointer_held = false
	elif event is InputEventScreenDrag:
		if event.index == _walk_touch_idx:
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
			dir_vec = dir_vec.normalized()
		elif _joy_vec.length() > 0.08:
			dir_vec = _joy_vec.limit_length(1.0)
		elif _has_touch_target:
			var to_target := _touch_target - global_position
			if to_target.length() <= 7.0:
				_has_touch_target = false
			else:
				dir_vec = to_target.normalized()

	if dir_vec.length() > 0.05:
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
	if _has_touch_target and not _pointer_held and global_position.distance_to(prev_pos) < 0.35:
		_has_touch_target = false

	# Limites do mapa da floresta
	global_position.x = clampf(global_position.x, 56.0, 904.0)
	global_position.y = clampf(global_position.y, 112.0, 668.0)

	# Velocidade real apos colisao (evita dead-reckoning atravessando arvores nos outros clientes!)
	var actual_vel := (global_position - prev_pos) / maxf(delta, 0.001)
	if actual_vel.length() < 4.0:
		actual_vel = Vector2.ZERO

	visual.set_motion(facing_dir, _is_moving and actual_vel.length() > 4.0)

	# Sincronia inteligente de baixa latencia:
	# - Envia IMEDIATAMENTE quando comeca a andar, para, ou muda de direcao/velocidade
	# - Enquanto anda em linha reta, envia correcao leve a ~12 Hz (~75 bytes)
	_sync_timer += delta
	var moved_enough := global_position.distance_squared_to(_last_sent_pos) > 2.25
	var vel_changed := actual_vel.distance_to(_last_sent_vel) > 28.0
	var state_changed := (_is_moving != _last_sent_moving) or (facing_dir != _last_sent_dir) or vel_changed
	var should_send := false
	if state_changed and _sync_timer >= 0.03:
		should_send = true
	elif not _is_moving and _last_sent_moving:
		should_send = true
	elif _is_moving and moved_enough and _sync_timer >= SYNC_HEARTBEAT:
		should_send = true

	if should_send:
		_sync_timer = 0.0
		_last_sent_pos = global_position
		_last_sent_vel = actual_vel
		_last_sent_moving = _is_moving
		_last_sent_dir = facing_dir
		NetworkManager.send_move(global_position, actual_vel, facing_dir, _is_moving and actual_vel.length() > 4.0)
