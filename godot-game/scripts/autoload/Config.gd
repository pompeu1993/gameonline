extends Node

# Modo de conexao:
# - "supabase": conecta direto ao Supabase (Postgres RPC + Realtime WebSocket) - ideal para Vercel/navegador!
# - "local": conecta ao servidor Node + SQLite local em http://127.0.0.1:3001
var mode: String = "supabase"

var api_base_url: String = "http://127.0.0.1:3001"
var ws_base_url: String = "ws://127.0.0.1:3001"

var supabase_url: String = "https://pcreesxwkfvknsgkmnju.supabase.co"
var supabase_anon_key: String = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InBjcmVlc3h3a2Z2a25zZ2ttbmp1Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTY3NjYzODMsImV4cCI6MjExMjM0MjM4M30.2wLR4KM_ljUyD1DgLfQ49IXkox-qql6HKmffxzKqFkg"

func _ready() -> void:
	_detect_runtime_config()

func is_supabase_mode() -> bool:
	return mode == "supabase" and not supabase_url.is_empty() and not supabase_anon_key.is_empty()

func get_supabase_realtime_url() -> String:
	var host := supabase_url.trim_suffix("/")
	if host.begins_with("https://"):
		host = "wss://" + host.substr(8)
	elif host.begins_with("http://"):
		host = "ws://" + host.substr(7)
	return "%s/realtime/v1/websocket?apikey=%s&vsn=1.0.0" % [host, supabase_anon_key.uri_encode()]

func _detect_runtime_config() -> void:
	if OS.has_feature("web"):
		var js := """
		(function() {
			try {
				var params = new URLSearchParams(window.location.search);
				var cfg = window.GAME_CONFIG || {};
				var out = {
					mode: params.get('mode') || cfg.mode || '',
					supabaseUrl: params.get('supabaseUrl') || cfg.supabaseUrl || '',
					supabaseAnonKey: params.get('anonKey') || cfg.supabaseAnonKey || '',
					localServerUrl: params.get('server') || cfg.localServerUrl || window.GAME_SERVER_URL || ''
				};
				return JSON.stringify(out);
			} catch (e) {}
			return '{}';
		})()
		"""
		var raw = JavaScriptBridge.eval(js)
		if typeof(raw) == TYPE_STRING and not raw.is_empty():
			var parsed = JSON.parse_string(raw)
			if typeof(parsed) == TYPE_DICTIONARY:
				if not str(parsed.get("supabaseUrl", "")).is_empty():
					supabase_url = str(parsed["supabaseUrl"]).strip_edges().trim_suffix("/")
				if not str(parsed.get("supabaseAnonKey", "")).is_empty():
					supabase_anon_key = str(parsed["supabaseAnonKey"]).strip_edges()
				if not str(parsed.get("localServerUrl", "")).is_empty():
					set_server_url(str(parsed["localServerUrl"]))
				var m := str(parsed.get("mode", "")).to_lower()
				if m == "supabase" or m == "local":
					mode = m
				elif not supabase_anon_key.is_empty():
					mode = "supabase"
	else:
		# No desktop, se a chave do Supabase estiver configurada via env, ativa modo online automaticamente
		var env_url := OS.get_environment("SUPABASE_URL").strip_edges()
		var env_key := OS.get_environment("SUPABASE_ANON_KEY").strip_edges()
		if not env_url.is_empty():
			supabase_url = env_url.trim_suffix("/")
		if not env_key.is_empty():
			supabase_anon_key = env_key
			mode = "supabase"

func set_server_url(url: String) -> void:
	var clean := url.strip_edges().trim_suffix("/")
	if clean.is_empty():
		return
	if not clean.begins_with("http://") and not clean.begins_with("https://"):
		clean = "http://" + clean
	api_base_url = clean
	if clean.begins_with("https://"):
		ws_base_url = "wss://" + clean.substr(8)
	else:
		ws_base_url = "ws://" + clean.substr(7)

func configure_supabase(url: String, anon_key: String) -> void:
	supabase_url = url.strip_edges().trim_suffix("/")
	supabase_anon_key = anon_key.strip_edges()
	mode = "supabase"
