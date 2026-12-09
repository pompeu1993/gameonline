extends Node

signal layout_changed(is_portrait: bool, is_mobile: bool)

var is_mobile: bool = false
var is_portrait: bool = false
var _last_aspect_portrait: bool = false
var _initialized: bool = false

func _ready() -> void:
	is_mobile = _detect_mobile()
	get_tree().root.size_changed.connect(_on_viewport_resized)
	call_deferred("_apply_scale", true)

func _detect_mobile() -> bool:
	if OS.has_feature("android") or OS.has_feature("ios"):
		return true
	if OS.has_feature("web"):
		var res = JavaScriptBridge.eval("Boolean(('ontouchstart' in window) || (navigator.maxTouchPoints > 0) || /Mobi|Android|iPhone|iPad|iPod/i.test(navigator.userAgent))")
		if typeof(res) == TYPE_BOOL and res:
			return true
	return false

func _on_viewport_resized() -> void:
	# Evita recalcular escala enquanto o teclado virtual do celular esta aberto num LineEdit
	var focus_owner := get_viewport().gui_get_focus_owner()
	if is_mobile and focus_owner is LineEdit:
		return
	_apply_scale(false)

func _apply_scale(force: bool) -> void:
	var win_size := DisplayServer.window_get_size()
	if win_size.x <= 0 or win_size.y <= 0:
		return

	var portrait := win_size.y > win_size.x
	var target_scale := 1.0
	if portrait:
		# Com base 960x540 e aspect=expand, scale 1.78 entrega largura virtual fixa ~540px
		# garantindo texto grande e botoes confortaveis em qualquer celular na vertical!
		target_scale = 1.78
	elif is_mobile:
		# Celular na horizontal: 100% tela cheia sem barras pretas com UI um pouco maior pro dedo
		target_scale = 1.15
	else:
		target_scale = 1.0

	var root_win := get_tree().root
	if absf(root_win.content_scale_factor - target_scale) > 0.02:
		root_win.content_scale_factor = target_scale

	if force or not _initialized or portrait != _last_aspect_portrait:
		_initialized = true
		_last_aspect_portrait = portrait
		is_portrait = portrait
		layout_changed.emit(is_portrait, is_mobile)

func toggle_fullscreen() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("""
		(function() {
			try {
				var doc = document;
				var el = doc.documentElement;
				var isFs = doc.fullscreenElement || doc.webkitFullscreenElement;
				if (!isFs) {
					if (el.requestFullscreen) el.requestFullscreen();
					else if (el.webkitRequestFullscreen) el.webkitRequestFullscreen();
				} else {
					if (doc.exitFullscreen) doc.exitFullscreen();
					else if (doc.webkitExitFullscreen) doc.webkitExitFullscreen();
				}
			} catch (e) {}
		})();
		""")
	else:
		var mode := DisplayServer.window_get_mode()
		if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
