extends Node
## Autoload: adds a bundled emoji font as a FALLBACK to the game's default font.
##
## Desktop/Android builds borrow emoji glyphs from the operating system, but
## Web (itch.io) builds can't see system fonts — so every emoji (📖 💍 ⚗️ 🍜 …)
## rendered as blank. Appending a bundled emoji font to the default font's
## fallback chain makes Godot draw emoji from it whenever the main font lacks
## the glyph. Regular text is unchanged (it still comes from the main font).
##
## Safe no-op if the font file is missing.

const UNICODE_FONT_PATH := "res://Assets/Fonts/NotoSans-VariableFont.ttf"
const EMOJI_FONT_PATH := "res://Assets/Fonts/NotoColorEmoji.ttf"


func _ready() -> void:
	## Desktop, Android, and iOS automatically fall back to system emoji fonts.
	## Only load the 10 MB bundled emoji font on Web exports (where system fonts
	## aren't accessible), and stream it asynchronously so startup isn't blocked.
	if not OS.has_feature("web"):
		return
	call_deferred("_load_web_font_fallbacks")


func _load_web_font_fallbacks() -> void:
	for font_path in [UNICODE_FONT_PATH, EMOJI_FONT_PATH]:
		if not ResourceLoader.exists(font_path):
			continue
		var fallback: Font = null
		if get_node_or_null("/root/LazyLoader") != null:
			fallback = await LazyLoader.fetch(font_path) as Font
		else:
			fallback = load(font_path) as Font
		if fallback == null:
			continue
		## The project theme has no default_font, so every Control uses the engine
		## fallback font — attach the fallback font to that.
		_add_fallback(ThemeDB.fallback_font, fallback)
		## Also cover a custom default font if the project theme ever sets one.
		var project_theme := ThemeDB.get_project_theme()
		if project_theme != null and project_theme.default_font != null:
			_add_fallback(project_theme.default_font, fallback)


func _add_fallback(base: Font, emoji: Font) -> void:
	if base == null or base == emoji:
		return
	var chain: Array[Font] = base.fallbacks.duplicate()
	if emoji in chain:
		return
	chain.append(emoji)
	base.fallbacks = chain
