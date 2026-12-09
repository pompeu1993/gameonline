extends PanelContainer

signal chat_focus_changed(is_focused: bool)

@onready var title_label: Label = $Margin/VBox/Header/Title
@onready var online_label: Label = $Margin/VBox/Header/OnlineLabel
@onready var toggle_btn: Button = $Margin/VBox/Header/ToggleButton
@onready var log_box: RichTextLabel = $Margin/VBox/ChatLog
@onready var input_row: HBoxContainer = $Margin/VBox/InputRow
@onready var input_line: LineEdit = $Margin/VBox/InputRow/ChatInput
@onready var send_button: Button = $Margin/VBox/InputRow/SendButton

var _collapsed: bool = false
var _unread_count: int = 0
var _expanded_height: float = 192.0
var _expanded_width: float = 356.0

func _ready() -> void:
	log_box.bbcode_enabled = true
	log_box.scroll_following = true

	toggle_btn.pressed.connect(toggle_collapsed)
	send_button.pressed.connect(_submit_message)
	input_line.text_submitted.connect(func(_t): _submit_message())
	input_line.focus_entered.connect(func(): chat_focus_changed.emit(true))
	input_line.focus_exited.connect(func(): chat_focus_changed.emit(false))

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
			if _collapsed:
				set_collapsed(false)
			if not input_line.has_focus():
				input_line.grab_focus()
				get_viewport().set_input_as_handled()
		elif event.keycode == KEY_ESCAPE and input_line.has_focus():
			input_line.release_focus()
			get_viewport().set_input_as_handled()

func configure_for_viewport(vp: Vector2, is_mobile: bool) -> void:
	var portrait := vp.y > vp.x
	if portrait:
		_expanded_width = clampf(vp.x - 168.0, 235.0, 320.0)
		_expanded_height = 175.0
	elif is_mobile:
		_expanded_width = clampf(vp.x * 0.42, 260.0, 340.0)
		_expanded_height = 160.0
	else:
		_expanded_width = 356.0
		_expanded_height = 192.0
	_apply_box_geometry()

func toggle_collapsed() -> void:
	set_collapsed(not _collapsed)

func set_collapsed(collapsed: bool) -> void:
	_collapsed = collapsed
	if not _collapsed:
		_unread_count = 0
	log_box.visible = not _collapsed
	input_row.visible = not _collapsed
	toggle_btn.text = "+" if _collapsed else "-"
	_refresh_title()
	_apply_box_geometry()

func _apply_box_geometry() -> void:
	offset_left = 10.0
	offset_bottom = -10.0
	if _collapsed:
		offset_right = 186.0
		offset_top = -46.0
	else:
		offset_right = 10.0 + _expanded_width
		offset_top = -10.0 - _expanded_height

func _refresh_title() -> void:
	if _collapsed and _unread_count > 0:
		title_label.text = "Chat (%d)" % _unread_count
	else:
		title_label.text = "Chat Global"

func set_online_count(count: int) -> void:
	online_label.text = "On: %d" % max(1, count)

func clear_messages() -> void:
	log_box.clear()

func add_system_message(text: String) -> void:
	log_box.append_text("[color=#9ad68b]* %s[/color]\n" % _escape_bbcode(text))

func add_chat_message(author: String, message: String, is_self: bool = false) -> void:
	var name_color := "#ffe07d" if is_self else "#8fd4ff"
	log_box.append_text("[color=%s][b]%s[/b][/color]: %s\n" % [
		name_color,
		_escape_bbcode(author),
		_escape_bbcode(message),
	])
	if _collapsed and not is_self:
		_unread_count += 1
		_refresh_title()

func _submit_message() -> void:
	var text := input_line.text.strip_edges()
	input_line.text = ""
	if not text.is_empty():
		NetworkManager.send_chat(text)
	input_line.release_focus()

func _escape_bbcode(s: String) -> String:
	return s.replace("[", "[lb]").replace("]", "[rb]")
