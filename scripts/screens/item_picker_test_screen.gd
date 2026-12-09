extends BaseScreen
## Test screen demonstrating ItemPickerBox and ItemPickerModal with embedded search.

var _status_label: Label


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := ColorRect.new()
	bg.color = Color(0.10, 0.11, 0.15, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 24)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 16)
	margin.add_child(vbox)

	# Header
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	vbox.add_child(header)

	var back_btn := Button.new()
	back_btn.text = "← Back"
	back_btn.custom_minimum_size = Vector2(90, 42)
	back_btn.pressed.connect(func() -> void:
		_get_navigator().navigate_to("home")
	)
	header.add_child(back_btn)

	var title := Label.new()
	title.text = "Item Picker Test"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", UIColors.TEXT_GOLD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)

	var owned_items := _get_inventory_items(true)
	var all_items := _get_inventory_items(false)

	# Example 1: Marketplace Listing Picker (owned items only)
	var mkt_lbl := Label.new()
	mkt_lbl.text = "1. Marketplace Listing (owned inventory items):"
	mkt_lbl.add_theme_color_override("font_color", UIColors.TEXT_LIGHT)
	vbox.add_child(mkt_lbl)

	var mkt_picker := ItemPickerBox.new()
	mkt_picker.setup({
		"title": "Select Item to Sell",
		"placeholder": "Tap to choose an item...",
		"search_placeholder": "Search inventory...",
		"allow_clear": false,
		"items": func() -> Array: return _get_inventory_items(true),
	})
	mkt_picker.item_selected.connect(func(item_id: String, item_data: Dictionary) -> void:
		_status_label.text = "Marketplace selected: %s (%s)" % [item_data.get("name", item_id), item_id]
	)
	vbox.add_child(mkt_picker)

	# Example 2: Profile Display Picker (all pieces, with Clear)
	var prof_lbl := Label.new()
	prof_lbl.text = "2. Profile Display Slot (all items, clearable):"
	prof_lbl.add_theme_color_override("font_color", UIColors.TEXT_LIGHT)
	vbox.add_child(prof_lbl)

	var prof_picker := ItemPickerBox.new()
	prof_picker.setup({
		"title": "Profile Display Item",
		"placeholder": "None (tap to display an item)",
		"search_placeholder": "Search all items...",
		"allow_clear": true,
		"items": all_items,
	})
	prof_picker.item_selected.connect(func(item_id: String, item_data: Dictionary) -> void:
		_status_label.text = "Profile display set to: %s (%s)" % [item_data.get("name", item_id), item_id]
	)
	prof_picker.item_cleared.connect(func() -> void:
		_status_label.text = "Profile display cleared."
	)
	vbox.add_child(prof_picker)

	# Live status output
	_status_label = Label.new()
	_status_label.text = "Tap either box above to test the picker + search bar."
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_color_override("font_color", UIColors.TEXT_MUTED_LIGHT)
	vbox.add_child(_status_label)


func _get_inventory_items(owned_only: bool) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for d in PieceRegistry.get_all():
		if d == null or d.display_name == null or d.display_name == "":
			continue
		if d.piece_type == Piece.Type.CLAW or d.piece_type == Piece.Type.BITE:
			continue
		var count: int = PlayerData.count_in_inventory(d.piece_type)
		if owned_only and count <= 0:
			continue
		result.append({
			"id": str(d.piece_type),
			"name": d.display_name,
			"icon": PieceSprites.get_icon(d.sprite_index),
			"count": count,
		})
	return result
