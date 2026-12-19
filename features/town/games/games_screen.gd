extends BaseScreen
## Games screen (Town > Games). Styled like the Town/Home screens: a header
## card, the Campaign button, then a 2-column grid of mini-games.
##
## A mini-game only shows once it's playable:
##   Gold Panning      — player Lv.3
##   Lucky's machines  — each picked machine, while Lucky's is Lv.1+ and slotted (or maxed)
##   Wood Splitting    — Carpenter's Shop Lv.1+ and slotted (or maxed)
##   Fruit Catch       — Lemonaid Stand Lv.1+ and slotted (or maxed)
## Locked games show nothing. Back from a mini-game goes to its usual parent
## screen (see ScreenNavigator.SCREEN_PARENTS).
##
## Requirements: 1.2, 1.3, 1.5, 1.6

const GOLD_PANNING_LEVEL := 3
const CAMPAIGN_LEVEL := 4   ## matches the Home screen's Play Game of Pho lock

@onready var margin_container: MarginContainer = $CenterWrapper/MarginContainer
@onready var vbox: VBoxContainer = $CenterWrapper/MarginContainer/VBox
@onready var title_label: Label = $CenterWrapper/MarginContainer/VBox/TitleLabel
@onready var play_game_btn: Button = $CenterWrapper/MarginContainer/VBox/PlayGameBtn
@onready var back_btn: Button = $CenterWrapper/MarginContainer/VBox/BackBtn

var _games_grid: GridContainer = null


func _ready() -> void:
	play_game_btn.pressed.connect(_on_play_game_pressed)
	back_btn.pressed.connect(_on_back_pressed)
	_apply_games_redesign()
	_clamp_width()
	get_viewport().size_changed.connect(_clamp_width)


func enter(_params: Dictionary = {}) -> void:
	var campaign_open := PlayerData.level >= CAMPAIGN_LEVEL
	play_game_btn.disabled = not campaign_open
	play_game_btn.text = "Game of Pho (Campaign)" if campaign_open \
		else "🔒 Game of Pho (Campaign) — Lv.%d" % CAMPAIGN_LEVEL
	_refresh_games()


func get_screen_name() -> String:
	return "games"


## ── Layout (matches TownScreen) ──────────────────────────────────

func _clamp_width() -> void:
	const MAX_W := 400.0
	var vp_w: float = get_viewport_rect().size.x
	var target_w: float = min(vp_w - 24.0, MAX_W)
	margin_container.custom_minimum_size.x = target_w
	margin_container.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	margin_container.set_deferred("size", Vector2(target_w, margin_container.size.y))


func _make_card_style(
		bg: Color = Color(0.06, 0.12, 0.08, 0.45),
		border: Color = Color(0.38, 0.72, 0.42, 0.45),
		radius: int = 10,
		pad_x: int = 12,
		pad_y: int = 8
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.22)
	sb.shadow_size = 4
	sb.shadow_offset = Vector2(0, 2)
	return sb


func _style_nav_button(btn: Button, accent: bool = false) -> void:
	if btn == null:
		return
	var base_bg := Color(0.32, 0.80, 0.44, 0.95) if accent else Color(0.38, 0.78, 0.48, 0.92)
	var hover_bg := Color(0.40, 0.86, 0.52, 0.98) if accent else Color(0.45, 0.84, 0.55, 0.98)
	var press_bg := Color(0.26, 0.66, 0.36, 0.98) if accent else Color(0.30, 0.66, 0.39, 0.98)
	var border_col := Color(0.14, 0.36, 0.19, 0.85)

	var normal := _make_card_style(base_bg, border_col, 10, 10, 8)
	normal.border_width_bottom = 3
	var hover := _make_card_style(hover_bg, border_col, 10, 10, 8)
	hover.border_width_bottom = 3
	var pressed := _make_card_style(press_bg, border_col, 10, 10, 10)
	pressed.border_width_bottom = 1
	pressed.content_margin_top = 10
	pressed.content_margin_bottom = 6

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", hover)
	var disabled_sb := _make_card_style(Color(0.14, 0.24, 0.18, 0.85), Color(0.14, 0.36, 0.19, 0.65), 10, 10, 8)
	disabled_sb.border_width_bottom = 2
	btn.add_theme_stylebox_override("disabled", disabled_sb)
	btn.add_theme_color_override("font_color", UIColors.TEXT_DARK)
	btn.add_theme_color_override("font_hover_color", UIColors.TEXT_DARK)
	btn.add_theme_color_override("font_pressed_color", UIColors.TEXT_DARK)
	btn.add_theme_color_override("font_disabled_color", Color(0.92, 0.94, 0.92, 0.95))
	btn.custom_minimum_size.y = 44
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.clip_text = true


func _apply_games_redesign() -> void:
	if margin_container != null:
		margin_container.add_theme_constant_override("margin_left", 0)
		margin_container.add_theme_constant_override("margin_right", 0)
	vbox.add_theme_constant_override("separation", 12)

	# 1. Header card for the title
	if not vbox.has_node("HeaderCard"):
		var header_card := PanelContainer.new()
		header_card.name = "HeaderCard"
		header_card.add_theme_stylebox_override("panel", _make_card_style())
		vbox.add_child(header_card)
		vbox.move_child(header_card, 0)
		if title_label != null:
			title_label.reparent(header_card)
			UIColors.apply_hud_text(title_label, UIColors.TEXT_GOLD, 2)

	# 2. Campaign button (prominent)
	_style_nav_button(play_game_btn, true)

	# 3. 2-column mini-games grid, filled in _refresh_games()
	if _games_grid == null:
		_games_grid = GridContainer.new()
		_games_grid.name = "GamesGrid"
		_games_grid.columns = 2
		_games_grid.add_theme_constant_override("h_separation", 10)
		_games_grid.add_theme_constant_override("v_separation", 10)
		_games_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.add_child(_games_grid)
		vbox.move_child(_games_grid, back_btn.get_index())

	# 4. Back button below the grid
	_style_nav_button(back_btn, false)


## ── Mini-game buttons ────────────────────────────────────────────

func _refresh_games() -> void:
	if _games_grid == null:
		return
	for c in _games_grid.get_children():
		_games_grid.remove_child(c)
		c.queue_free()

	if PlayerData.level >= GOLD_PANNING_LEVEL:
		_add_game_button("🪙 Gold Panning", "gold_panning")

	if _shop_playable("lucky"):
		for f in Business.district.lucky_unlocked_features():
			_add_game_button("%s %s" % [Business.lucky_loot.MACHINE_ICONS[f], Business.lucky_loot.MACHINE_NAMES[f]],
				"lucky_loot", {"machine": f})

	if _shop_playable("carpenter"):
		_add_game_button("🪓 Wood Splitting", "wood_splitting")

	if _shop_playable("lemonaid"):
		_add_game_button("🍋 Fruit Catch", "fruit_catch")

	_games_grid.visible = _games_grid.get_child_count() > 0


## A business's games show only while the shop is Level 1+ and slotted, or maxed.
func _shop_playable(shop_id: String) -> bool:
	return Business.district.get_level(shop_id) >= 1 and Business.district.is_bonus_active(shop_id)


func _add_game_button(text: String, screen: String, params: Dictionary = {}) -> void:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 15)
	b.pressed.connect(func(): _get_navigator().navigate_to(screen, params))
	_style_nav_button(b, false)
	_games_grid.add_child(b)


## ── Private: Button handlers ─────────────────────────────────────

func _on_play_game_pressed() -> void:
	_get_navigator().navigate_to("setup")


func _on_back_pressed() -> void:
	_get_navigator().navigate_back()
