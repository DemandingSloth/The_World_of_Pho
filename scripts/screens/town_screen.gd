class_name TownScreen
extends BaseScreen
## Town screen with navigation buttons to marketplace, mines, garden, school, and games.
## Requirements: 1.2, 1.3, 1.5, 1.6


@onready var mines_btn: Button = $CenterWrapper/MarginContainer/TownVBox/MinesBtn
@onready var garden_btn: Button = $CenterWrapper/MarginContainer/TownVBox/GardenBtn
@onready var school_btn: Button = $CenterWrapper/MarginContainer/TownVBox/SchoolBtn
@onready var games_btn: Button = $CenterWrapper/MarginContainer/TownVBox/GamesBtn
@onready var back_btn: Button = $CenterWrapper/MarginContainer/TownVBox/BackBtn
@onready var mission_btn: Button = $CenterWrapper/MarginContainer/TownVBox/MissionBtn
@onready var prestige_btn: Button = $CenterWrapper/MarginContainer/TownVBox/PrestigeBtn
@onready var business_district_btn: Button = $CenterWrapper/MarginContainer/TownVBox/BusinessDistrictBtn
@onready var equestrian_btn: Button = $CenterWrapper/MarginContainer/TownVBox/EquestrianBtn


@onready var margin_container: MarginContainer = $CenterWrapper/MarginContainer
@onready var town_vbox: VBoxContainer = $CenterWrapper/MarginContainer/TownVBox
@onready var town_title: Label = $CenterWrapper/MarginContainer/TownVBox/TownTitle

var crowd_btn: Button = null


func _ready() -> void:
	mines_btn.pressed.connect(_on_mines_pressed)
	garden_btn.pressed.connect(_on_garden_pressed)
	school_btn.pressed.connect(_on_school_pressed)
	games_btn.pressed.connect(_on_games_pressed)
	back_btn.pressed.connect(_on_back_pressed)
	mission_btn.pressed.connect(_on_mission_pressed)
	prestige_btn.pressed.connect(_on_prestige_pressed)
	business_district_btn.pressed.connect(_on_business_district_pressed)
	equestrian_btn.pressed.connect(_on_equestrian_pressed)
	## Money Gun + Jewelry (equipment) now live on the Inventory screen.
	_add_crowd_section()
	_apply_level_locks()
	_apply_town_redesign()
	_clamp_width()
	get_viewport().size_changed.connect(_clamp_width)


func _clamp_width() -> void:
	const MAX_W := 400.0
	var vp_w: float = get_viewport_rect().size.x
	var target_w: float = min(vp_w - 24.0, MAX_W)
	margin_container.custom_minimum_size.x = target_w
	margin_container.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	margin_container.set_deferred("size", Vector2(target_w, margin_container.size.y))


func _apply_level_locks() -> void:
	var lvl: int = PlayerData.level
	garden_btn.disabled = lvl < 1
	garden_btn.text = "Garden" if lvl >= 1 else "🔒 Garden — Lv.1"
	## Games opens at Lv.3 (Gold Panning); the Campaign inside stays Lv.4.
	games_btn.disabled = lvl < 3
	games_btn.text = "Games" if lvl >= 3 else "🔒 Games — Lv.3"
	business_district_btn.disabled = lvl < 25
	business_district_btn.text = "🏢 Business District" if lvl >= 25 else "🔒 Business District — Lv.25"


## "The Crowd" button (player profiles), added in code.
func _add_crowd_section() -> void:
	var vbox := back_btn.get_parent()
	crowd_btn = Button.new()
	crowd_btn.text = "👥 The Crowd"
	crowd_btn.custom_minimum_size = back_btn.custom_minimum_size
	crowd_btn.pressed.connect(func(): _get_navigator().navigate_to("profile"))
	vbox.add_child(crowd_btn)
	## Keep Back as the last button.
	vbox.move_child(crowd_btn, back_btn.get_index())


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


func _apply_town_redesign() -> void:
	if town_vbox == null:
		return
	if margin_container != null:
		margin_container.add_theme_constant_override("margin_left", 0)
		margin_container.add_theme_constant_override("margin_right", 0)
	town_vbox.add_theme_constant_override("separation", 12)

	# 1. Header Card for TownTitle
	if not town_vbox.has_node("HeaderCard"):
		var header_card := PanelContainer.new()
		header_card.name = "HeaderCard"
		header_card.add_theme_stylebox_override("panel", _make_card_style())
		town_vbox.add_child(header_card)
		town_vbox.move_child(header_card, 0)
		if town_title != null:
			town_title.reparent(header_card)
			UIColors.apply_hud_text(town_title, UIColors.TEXT_GOLD, 2)

	# 2. Full-width "The Crowd" button above the grid
	var header_card := town_vbox.get_node_or_null("HeaderCard")
	if crowd_btn != null:
		if header_card != null:
			town_vbox.move_child(crowd_btn, header_card.get_index() + 1)
		_style_nav_button(crowd_btn, false)

	# 3. 2-Column Navigation Grid
	if not town_vbox.has_node("TownGrid"):
		var town_grid := GridContainer.new()
		town_grid.name = "TownGrid"
		town_grid.columns = 2
		town_grid.add_theme_constant_override("h_separation", 10)
		town_grid.add_theme_constant_override("v_separation", 10)
		town_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		town_vbox.add_child(town_grid)
		var insert_after: Node = crowd_btn if crowd_btn != null else header_card
		if insert_after != null:
			town_vbox.move_child(town_grid, insert_after.get_index() + 1)

		var nav_buttons: Array[Button] = [
			games_btn,
			mission_btn,
			garden_btn,
			mines_btn,
			school_btn,
			prestige_btn,
			business_district_btn,
			equestrian_btn,
		]
		for b in nav_buttons:
			if b != null:
				b.reparent(town_grid)
				_style_nav_button(b, false)

	# 4. Back button below the grid
	if back_btn != null:
		_style_nav_button(back_btn, false)


func get_screen_name() -> String:
	return "town"


func _on_mines_pressed() -> void:
	_get_navigator().navigate_to("mining")


func _on_garden_pressed() -> void:
	_get_navigator().navigate_to("garden")


func _on_school_pressed() -> void:
	_get_navigator().navigate_to("school")


func _on_games_pressed() -> void:
	_get_navigator().navigate_to("games")


func _on_back_pressed() -> void:
	_get_navigator().navigate_back()


func _on_mission_pressed() -> void:
	_get_navigator().navigate_to("mission_board")


func _on_prestige_pressed() -> void:
	_get_navigator().navigate_to("prestige")


func _on_business_district_pressed() -> void:
	_get_navigator().navigate_to("business_district")


func _on_equestrian_pressed() -> void:
	_get_navigator().navigate_to("equestrian")


	## ── Close Button ────────────────────────────────────────────────
	#var close_btn := Button.new()
	#close_btn.text = "Close"
	#close_btn.add_theme_font_size_override("font_size", 12)
	#close_btn.custom_minimum_size.y = 36
	#close_btn.pressed.connect(func(): popup.queue_free())
	#vbox.add_child(close_btn)
##
	#popup.close_requested.connect(func(): popup.queue_free())
#
	#add_child(popup)
	#popup.popup_centered()
