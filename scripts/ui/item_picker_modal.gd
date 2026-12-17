class_name ItemPickerModal
extends RefCounted
## Reusable, touch-friendly item selection modal with an embedded search bar.
## Uses ModalHelper and TouchScrollContainer for consistent mobile UX.
##
## Each item dictionary supports:
##   - "id": String (required)
##   - "name": String (required)
##   - "icon": Texture2D (optional)
##   - "count": int (optional, shown as formatted number badge if > 0)
##   - "subtitle": String (optional, muted secondary text)
##   - "color": Color (optional, accent/rarity tint on the icon border)

## Opens the item picker modal.
## config keys:
##   - "title": String (default "Select Item")
##   - "items": Array[Dictionary] or Callable returning Array[Dictionary]
##   - "selected_id": String (optional, highlights current selection)
##   - "allow_clear": bool (default false, shows a "Clear Selection" button)
##   - "clear_label": String (default "Clear Selection")
##   - "search_placeholder": String (default "Search items...")
##   - "empty_text": String (default "No items found.")
##   - "size": Vector2 (default Vector2(380, 540))
##   - "on_selected": Callable(item_id: String, item_data: Dictionary)
##   - "on_cleared": Callable()
static func show(parent: Node, config: Dictionary) -> CanvasLayer:
	var title: String = str(config.get("title", "Select Item"))
	var raw_items = config.get("items", [])
	var items: Array = raw_items.call() if raw_items is Callable else raw_items
	var selected_id: String = str(config.get("selected_id", ""))
	var allow_clear: bool = bool(config.get("allow_clear", false))
	var clear_label: String = str(config.get("clear_label", "Clear Selection"))
	var search_placeholder: String = str(config.get("search_placeholder", "Search items..."))
	var empty_text: String = str(config.get("empty_text", "No items found."))
	var modal_size: Vector2 = config.get("size", Vector2(380, 540))
	var on_selected: Callable = config.get("on_selected", Callable())
	var on_cleared: Callable = config.get("on_cleared", Callable())

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL

	# --- Embedded search bar (top) ---
	var search_row := HBoxContainer.new()
	search_row.add_theme_constant_override("separation", 6)
	root.add_child(search_row)

	var search_input := LineEdit.new()
	search_input.placeholder_text = search_placeholder
	search_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_input.custom_minimum_size = Vector2(0, 40)
	search_input.clear_button_enabled = true
	search_row.add_child(search_input)

	# --- Scrollable item list ---
	var scroll := TouchScrollContainer.new()
	var reserved_h: float = 210.0 if allow_clear else 160.0
	scroll.custom_minimum_size = Vector2(0, maxf(180.0, modal_size.y - reserved_h))
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)

	var list_vbox := VBoxContainer.new()
	list_vbox.add_theme_constant_override("separation", 6)
	list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list_vbox)

	var layer := ModalHelper.show_modal(parent, title, root, modal_size, true)

	# Optional Clear button at the bottom
	if allow_clear:
		var clear_btn := Button.new()
		clear_btn.text = clear_label
		clear_btn.custom_minimum_size = Vector2(0, 40)
		clear_btn.pressed.connect(func() -> void:
			ModalHelper.close_modal(layer)
			if on_cleared.is_valid():
				on_cleared.call()
		)
		root.add_child(clear_btn)

	# Populate / filter helper
	var rebuild_list := func(query: String) -> void:
		for child in list_vbox.get_children():
			child.queue_free()

		var q := query.strip_edges().to_lower()
		var matched := 0

		for entry in items:
			if not (entry is Dictionary):
				continue
			var item_id: String = str(entry.get("id", ""))
			var item_name: String = str(entry.get("name", item_id))
			var subtitle: String = str(entry.get("subtitle", ""))

			if not q.is_empty():
				if not item_name.to_lower().contains(q) and not subtitle.to_lower().contains(q):
					continue

			matched += 1
			var row_btn := _build_item_row(entry, item_id == selected_id)
			row_btn.pressed.connect(func() -> void:
				ModalHelper.close_modal(layer)
				if on_selected.is_valid():
					on_selected.call(item_id, entry)
			)
			list_vbox.add_child(row_btn)

		if matched == 0:
			var empty_lbl := Label.new()
			empty_lbl.text = empty_text
			empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			empty_lbl.add_theme_color_override("font_color", Color(0.68, 0.70, 0.76, 1.0))
			empty_lbl.custom_minimum_size = Vector2(0, 60)
			empty_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			list_vbox.add_child(empty_lbl)

	rebuild_list.call("")
	search_input.text_changed.connect(rebuild_list)

	return layer


static func _build_item_row(entry: Dictionary, is_selected: bool) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 52)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT

	if is_selected:
		var sel_style := StyleBoxFlat.new()
		sel_style.bg_color = Color(0.24, 0.36, 0.54, 1.0)
		sel_style.border_color = Color(0.45, 0.72, 1.0, 1.0)
		sel_style.set_border_width_all(2)
		sel_style.set_corner_radius_all(8)
		sel_style.set_content_margin_all(8)
		btn.add_theme_stylebox_override("normal", sel_style)
		btn.add_theme_stylebox_override("hover", sel_style)

	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	hbox.add_theme_constant_override("separation", 10)
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.offset_left = 10
	hbox.offset_right = -10
	btn.add_child(hbox)

	# Optional icon
	var icon_tex: Texture2D = trim_icon(entry.get("icon", null) as Texture2D)
	if icon_tex != null:
		var icon_rect := TextureRect.new()
		icon_rect.texture = icon_tex
		icon_rect.custom_minimum_size = Vector2(34, 34)
		icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hbox.add_child(icon_rect)

	# Name + optional subtitle (direct child of hbox for reliable layout inside Button)
	var item_name: String = str(entry.get("name", entry.get("id", "")))
	var subtitle: String = str(entry.get("subtitle", ""))
	var name_lbl := Label.new()
	name_lbl.text = item_name if subtitle.is_empty() else "%s\n%s" % [item_name, subtitle]
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.add_theme_font_size_override("font_size", 14)
	name_lbl.add_theme_color_override("font_color", UIColors.TEXT_LIGHT)
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(name_lbl)

	# Optional count badge
	var count: int = int(entry.get("count", 0))
	if count > 0:
		var count_lbl := Label.new()
		count_lbl.text = FormatUtils.format_number(count)
		count_lbl.add_theme_font_size_override("font_size", 14)
		count_lbl.add_theme_color_override("font_color", UIColors.TEXT_GOLD)
		count_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hbox.add_child(count_lbl)

	return btn


## Crops transparent padding around a Texture2D (or AtlasTexture) so small
## sprites inside large cells fill their icon box cleanly.
static func trim_icon(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		return tex
	var used: Rect2i = img.get_used_rect()
	if used.size.x <= 0 or used.size.y <= 0:
		return tex
	if used.position == Vector2i.ZERO and used.size == img.get_size():
		return tex
	var trimmed := AtlasTexture.new()
	if tex is AtlasTexture:
		var src_atlas := tex as AtlasTexture
		trimmed.atlas = src_atlas.atlas
		trimmed.region = Rect2(
			src_atlas.region.position + Vector2(used.position),
			Vector2(used.size)
		)
	else:
		trimmed.atlas = tex
		trimmed.region = Rect2(Vector2(used.position), Vector2(used.size))
	return trimmed
