extends Node

var token: String = ""
var user: Dictionary = {}
var character: Dictionary = {}
var _sprite_cache: Dictionary = {}

func load_sprite(file_name: String) -> Texture2D:
	if _sprite_cache.has(file_name):
		return _sprite_cache[file_name]
	var path := "res://assets/sprites/" + file_name
	var tex: Texture2D = null
	if ResourceLoader.exists(path, "Texture2D"):
		var loaded = ResourceLoader.load(path, "Texture2D")
		if loaded is Texture2D:
			tex = loaded
	if tex == null and FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		var img := Image.new()
		if img.load_png_from_buffer(bytes) == OK:
			tex = ImageTexture.create_from_image(img)
	_sprite_cache[file_name] = tex
	return tex

# Catalogos de personalizacao rapida do personagem
const SKIN_COLORS: Array = [
	{"name": "Clara", "hex": "#f7d5b8"},
	{"name": "Pessego", "hex": "#e8b68c"},
	{"name": "Dourada", "hex": "#d49b6a"},
	{"name": "Bronze", "hex": "#a87048"},
	{"name": "Escura", "hex": "#724830"},
]

const HAIR_STYLES: Array = [
	{"id": "spiky", "label": "Espetado (Heroi)"},
	{"id": "long", "label": "Longo Fluido"},
	{"id": "ponytail", "label": "Rabo de Cavalo"},
	{"id": "bob", "label": "Corte Medio"},
	{"id": "bandana", "label": "Com Bandana"},
]

const HAIR_COLORS: Array = [
	{"name": "Loiro Sol", "hex": "#f2cb57"},
	{"name": "Azul Celeste", "hex": "#6ec9f5"},
	{"name": "Castanho", "hex": "#7b4c2d"},
	{"name": "Preto Corvo", "hex": "#343746"},
	{"name": "Ruivo Fogo", "hex": "#d65a38"},
	{"name": "Prata Lua", "hex": "#dce4f0"},
	{"name": "Verde Folha", "hex": "#52b868"},
	{"name": "Violeta", "hex": "#9b6ce6"},
]

const OUTFIT_STYLES: Array = [
	{"id": "adventurer", "label": "Tunica Aventureiro"},
	{"id": "knight", "label": "Armadura Leve"},
	{"id": "mage", "label": "Manto Arcano"},
	{"id": "ranger", "label": "Explorador Floresta"},
]

const OUTFIT_COLORS: Array = [
	{"name": "Azul Real", "hex": "#3f7ec2"},
	{"name": "Verde Musgo", "hex": "#4f964e"},
	{"name": "Rubi", "hex": "#c44545"},
	{"name": "Dourado", "hex": "#d99b38"},
	{"name": "Roxo Mistico", "hex": "#7d4eb8"},
	{"name": "Cinza Aco", "hex": "#7c8899"},
	{"name": "Turquesa", "hex": "#3aa69b"},
	{"name": "Carvao", "hex": "#47434b"},
]

func clear_session() -> void:
	token = ""
	user = {}
	character = {}

func has_character() -> bool:
	return not character.is_empty() and character.has("name")
