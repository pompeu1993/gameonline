extends PanelContainer

signal chat_focus_changed(is_focused: bool)

@onready var online_label: Label = $Margin/VBox/Header/OnlineLabel
@onready var log_box: RichTextLabel = $Margin/VBox/ChatLog
@onready var input_line: LineEdit = $Margin/VBox/InputRow/ChatInput
@onready var send_button: Button = $Margin/VBox/InputRow/SendButton

func _ready() -> void:
	log_box.bbcode_enabled = true
	log_box.scroll_following = true

	send_button.pressed.connect(_submit_message)
	input_line.text_submitted.connect(func(_t): _submit_message())
	input_line.focus_entered.connect(func(): chat_focus_changed.emit(true))
	input_line.focus_exited.connect(func(): chat_focus_changed.emit(false))

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
			if not input_line.has_focus():
				input_line.grab_focus()
				get_viewport().set_input_as_handled()
		elif event.keycode == KEY_ESCAPE and input_line.has_focus():
			input_line.release_focus()
			get_viewport().set_input_as_handled()

func set_online_count(count: int) -> void:
	online_label.text = "Online: %d" % max(1, count)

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

func _submit_message() -> void:
	var text := input_line.text.strip_edges()
	input_line.text = ""
	if not text.is_empty():
		NetworkManager.send_chat(text)
	input_line.release_focus()

func _escape_bbcode(s: String) -> String:
	return s.replace("[", "[lb]").replace("]", "[rb]")
