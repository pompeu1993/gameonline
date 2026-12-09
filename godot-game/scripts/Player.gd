extends CharacterBody2D

signal attack_triggered(weapon_id: String, origin: Vector2, dir: String)

const MOVE_SPEED := 134.0
const SYNC_HEARTBEAT := 0.10
const TURN_COOLDOWN := 0.065

const MAP_MIN_X := 32.0
const MAP_MAX_X := 1408.0
const MAP_MIN_Y := 92.0
const MAP_MAX_Y := 988.0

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

# Combate PvP + Knockback + Invulnerabilidade pos-respawn
var _attack_cooldown: float = 0.0
var _knockback_vel: Vector2 = Vector2.ZERO
var _invuln_timer: float = 0.0

# Controle analogico (VirtualJoystick) + toque/clique para andar
var _joy_vec: Vector2 = Vector2.ZERO
var _touch_target: Vector2 = Vector2.ZERO
var _has_touch_target: bool = false
var _pointer_held: bool = false
var _walk_touch_idx: int = -1

func setup(data: Dictionary) -> void:
	visual.apply_appearance(data)
	visual.set_weapon(GameState.equipped_weapon)
	visual.set_hp(GameState.hp, GameState.max_hp)
	global_position = Vector2(
		clampf(float(data.get("x", data.get("pos_x", 720.0))), MAP_MIN_X, MAP_MAX_X),
		clampf(float(data.get("y", data.get("pos_y", 512.0))), MAP_MIN_Y, MAP_MAX_Y)
	)
	_last_sent_pos = global_position
	_last_sent_vel = Vector2.ZERO
	_has_touch_target = false
	_pointer_held = false
	_walk_touch_idx = -1
	visual.set_motion(facing_dir, false)

func teleport_to(pos: Vector2, grant_invuln: bool = false) -> void:
	global_position = Vector2(clampf(pos.x, MAP_MIN_X, MAP_MAX_X), clampf(pos.y, MAP_MIN_Y, MAP_MAX_Y))
	_has_touch_target = false
	_pointer_held = false
	_knockback_vel = Vector2.ZERO
	if grant_invuln:
		_invuln_timer = 2.5
		visual.set_invulnerable(true)
	_last_sent_pos = global_position
	NetworkManager.send_move(global_position, Vector2.ZERO, facing_dir, false)

func is_invulnerable() -> bool:
	return _invuln_timer > 0.0

func set_equipped_weapon(weapon_id: String) -> void:
	visual.set_weapon(weapon_id)

func update_hp_visual() -> void:
	visual.set_hp(GameState.hp, GameState.max_hp)

func apply_hit_feedback(knock_vec: Vector2) -> void:
	visual.play_hit_flash()
	_knockback_vel = knock_vec
	visual.set_hp(GameState.hp, GameState.max_hp)

func trigger_attack() -> void:
	if input_locked or _attack_cooldown > 0.0:
		return
	var wid := GameState.equipped_weapon
	if wid.is_empty() or not GameState.WEAPONS.has(wid):
		return
	var w: Dictionary = GameState.WEAPONS[wid]
	_attack_cooldown = float(w["cooldown"])
	visual.play_attack_anim(wid, facing_dir)
	attack_triggered.emit(wid, global_position + Vector2(0, -10), facing_dir)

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
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE or event.keycode == KEY_F:
			trigger_attack()
			get_viewport().set_input_as_handled()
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
	if _attack_cooldown > 0.0:
		_attack_cooldown -= delta

	if _invuln_timer > 0.0:
		_invuln_timer -= delta
		if _invuln_timer <= 0.0:
			visual.set_invulnerable(false)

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
		velocity = dir_vec * MOVE_SPEED + _knockback_vel
		_is_moving = true
		if absf(dir_vec.x) > absf(dir_vec.y):
			facing_dir = "right" if dir_vec.x > 0.0 else "left"
		else:
			facing_dir = "down" if dir_vec.y > 0.0 else "up"
	else:
		velocity = _knockback_vel
		_is_moving = false

	_knockback_vel = _knockback_vel.move_toward(Vector2.ZERO, 420.0 * delta)

	var prev_pos := global_position
	move_and_slide()
	if _has_touch_target and not _pointer_held and global_position.distance_to(prev_pos) < 0.35:
		_has_touch_target = false

	global_position.x = clampf(global_position.x, MAP_MIN_X, MAP_MAX_X)
	global_position.y = clampf(global_position.y, MAP_MIN_Y, MAP_MAX_Y)

	var moved_dist := global_position.distance_to(prev_pos)
	var net_vel := (dir_vec * MOVE_SPEED) if (_is_moving and moved_dist > 0.25) else Vector2.ZERO
	var actually_moving := _is_moving and moved_dist > 0.25

	visual.set_motion(facing_dir, actually_moving)

	_sync_timer += delta
	var moved_enough := global_position.distance_squared_to(_last_sent_pos) > 3.0
	var vel_changed := net_vel.distance_to(_last_sent_vel) > 42.0
	var dir_changed := facing_dir != _last_sent_dir
	var should_send := false

	if not actually_moving and _last_sent_moving:
		should_send = true
	elif actually_moving and not _last_sent_moving:
		should_send = true
	elif (dir_changed or vel_changed) and _sync_timer >= TURN_COOLDOWN:
		should_send = true
	elif actually_moving and moved_enough and _sync_timer >= SYNC_HEARTBEAT:
		should_send = true

	if should_send:
		_sync_timer = 0.0
		_last_sent_pos = global_position
		_last_sent_vel = net_vel
		_last_sent_moving = actually_moving
		_last_sent_dir = facing_dir
		NetworkManager.send_move(global_position, net_vel, facing_dir, actually_moving)
