extends BaseScreen

## Orchard screen — HUD stays viewport-centered; OrchardUI scrolls the plot grid.
## Connects to Orchard autoload signals for live plot updates.

var _orchard_ui: OrchardUI = null


func enter(params: Dictionary = {}) -> void:
	_build_ui()
	if get_node_or_null("/root/World") != null:
		if not World.orchard.orchard_updated.is_connected(_on_orchard_updated):
			World.orchard.orchard_updated.connect(_on_orchard_updated)


func exit() -> void:
	if get_node_or_null("/root/World") != null:
		if World.orchard.orchard_updated.is_connected(_on_orchard_updated):
			World.orchard.orchard_updated.disconnect(_on_orchard_updated)

	if _orchard_ui != null:
		_orchard_ui = null

	for child in get_children():
		child.queue_free()


func get_screen_name() -> String:
	return "orchard"


func show_top_bar() -> bool:
	return true


func get_background_override() -> String:
	return "res://Assets/Backgrounds/Summer1.png"


func _build_ui() -> void:
	var vbox := VBoxContainer.new()
	vbox.name = "OrchardVBox"
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 4)
	add_child(vbox)

	# Compact header row: [< Back]  [🌳 The Orchard]  [spacer]
	var header_row := HBoxContainer.new()
	header_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_theme_constant_override("separation", 8)
	vbox.add_child(header_row)

	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(84, 34)
	back_btn.add_theme_font_size_override("font_size", 12)
	back_btn.pressed.connect(_on_back_pressed)
	header_row.add_child(back_btn)

	var title := Label.new()
	title.text = "🌳 The Orchard"
	title.add_theme_color_override("font_color", Color(0.08, 0.12, 0.08))
	title.add_theme_color_override("font_outline_color", Color(0.95, 0.97, 0.92, 0.8))
	title.add_theme_constant_override("outline_size", 2)
	title.add_theme_font_size_override("font_size", 15)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_child(title)

	var header_spacer := Control.new()
	header_spacer.custom_minimum_size = Vector2(84, 34)
	header_row.add_child(header_spacer)

	# OrchardUI fills remaining space
	_orchard_ui = OrchardUI.new()
	_orchard_ui.name = "OrchardUI"
	_orchard_ui.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_orchard_ui.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_orchard_ui)

	_orchard_ui.coins_changed.connect(_on_coins_changed)


func _on_orchard_updated() -> void:
	pass


func _on_coins_changed() -> void:
	PlayerData.save_data()


func _on_back_pressed() -> void:
	_get_navigator().navigate_back()
