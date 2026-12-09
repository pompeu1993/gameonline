extends Control

# Joystick analogico virtual 360 graus (suporte multi-touch + mouse)
signal direction_changed(vec: Vector2)

const BASE_RADIUS := 54.0
const KNOB_RADIUS := 22.0
const MAX_DIST := 38.0
const DEADZONE := 0.12

var _active: bool = false
var _touch_index: int = -1
var _knob_offset: Vector2 = Vector2.ZERO
var _current_vec: Vector2 = Vector2.ZERO

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(136, 136)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed and not _active:
			_active = true
			_touch_index = event.index
			_update_stick(event.position)
			accept_event()
		elif not event.pressed and _active and event.index == _touch_index:
			_reset_stick()
			accept_event()
	elif event is InputEventScreenDrag:
		if _active and event.index == _touch_index:
			_update_stick(event.position)
			accept_event()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_active = true
			_touch_index = -1
			_update_stick(event.position)
			accept_event()
		elif _active:
			_reset_stick()
			accept_event()
	elif event is InputEventMouseMotion and _active and _touch_index == -1:
		_update_stick(event.position)
		accept_event()

func _update_stick(local_pos: Vector2) -> void:
	var center := size * 0.5
	var delta := local_pos - center
	var clamped := delta.limit_length(MAX_DIST)
	_knob_offset = clamped
	var norm := clamped / MAX_DIST
	if norm.length() < DEADZONE:
		norm = Vector2.ZERO
	_current_vec = norm
	direction_changed.emit(_current_vec)
	queue_redraw()

func _reset_stick() -> void:
	_active = false
	_touch_index = -1
	_knob_offset = Vector2.ZERO
	if _current_vec != Vector2.ZERO:
		_current_vec = Vector2.ZERO
		direction_changed.emit(Vector2.ZERO)
	queue_redraw()

func _draw() -> void:
	var center := size * 0.5
	# Base externa translucida estilo RPG floresta
	draw_circle(center, BASE_RADIUS, Color(0.08, 0.12, 0.09, 0.48))
	draw_arc(center, BASE_RADIUS, 0.0, TAU, 36, Color(0.80, 0.70, 0.46, 0.72), 2.0, true)
	draw_arc(center, BASE_RADIUS * 0.55, 0.0, TAU, 24, Color(0.80, 0.70, 0.46, 0.25), 1.0, true)

	# Pontinhos cardeais sutis
	var dot_col := Color(0.92, 0.86, 0.66, 0.45)
	for offset in [Vector2(0, -38), Vector2(0, 38), Vector2(-38, 0), Vector2(38, 0)]:
		draw_circle(center + offset, 2.5, dot_col)

	# Botao central (knob)
	var knob_pos := center + _knob_offset
	var knob_bg := Color(0.32, 0.54, 0.30, 0.88) if _active else Color(0.18, 0.26, 0.19, 0.78)
	draw_circle(knob_pos, KNOB_RADIUS, knob_bg)
	draw_arc(knob_pos, KNOB_RADIUS, 0.0, TAU, 28, Color(0.96, 0.88, 0.62, 0.92), 2.0, true)
