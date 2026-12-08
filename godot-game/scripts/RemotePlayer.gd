extends Node2D

@onready var visual: Node2D = $Visual

var user_id: String = ""
var character_name: String = ""
var _target_pos: Vector2 = Vector2.ZERO
var _facing_dir: String = "down"
var _is_moving: bool = false

func setup(data: Dictionary) -> void:
	user_id = str(data.get("user_id", ""))
	character_name = str(data.get("name", "Aventureiro"))
	global_position = Vector2(float(data.get("x", 480.0)), float(data.get("y", 360.0)))
	_target_pos = global_position
	_facing_dir = str(data.get("dir", "down"))
	_is_moving = bool(data.get("moving", false))
	visual.apply_appearance(data)
	visual.set_motion(_facing_dir, _is_moving)

func apply_network_move(x: float, y: float, dir: String, moving: bool) -> void:
	_target_pos = Vector2(x, y)
	_facing_dir = dir
	_is_moving = moving

func show_bubble(text: String) -> void:
	visual.show_chat_bubble(text)

func _process(delta: float) -> void:
	var dist := global_position.distance_to(_target_pos)
	if dist > 120.0:
		global_position = _target_pos
	elif dist > 0.5:
		global_position = global_position.lerp(_target_pos, minf(1.0, delta * 14.0))
	else:
		global_position = _target_pos

	var visually_moving := _is_moving or dist > 2.0
	visual.set_motion(_facing_dir, visually_moving)
