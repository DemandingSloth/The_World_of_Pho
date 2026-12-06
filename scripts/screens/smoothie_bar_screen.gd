extends BaseScreen
## Smoothie Shop — Smoothie Bar (Business Extras). Pick up to 3 fruits; their
## point total (001–300) picks and strengthens the boost. Rules: Smoothies.
## Made smoothies are food recipes: use or sell them from the Food tab.

var _content: VBoxContainer
var _info: Label
var _status: Label
var _slot_dds: Array[OptionButton] = []
var _picked: Array[int] = [0, 0, 0]
var _preview_icon: TextureRect
var _preview: Label
var _amt: SpinBox
var _make_btn: Button
var _owned_box: VBoxContainer


func get_screen_name() -> String:
	return "smoothie_bar"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	_refresh()


func exit() -> void:
	for child in get_children():
		child.queue_free()
	_slot_dds.clear()


func _build_ui() -> void:
	var bg := PanelContainer.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.08, 0.08, 0.12, 0.92)
	bs.set_corner_radius_all(6)
	bs.content_margin_left = 8; bs.content_margin_right = 8
	bs.content_margin_top = 6; bs.content_margin_bottom = 6
	bg.add_theme_stylebox_override("panel", bs)
	var th := Theme.new()
	th.set_color("font_color", "Label", Color(0.92, 0.92, 0.92))
	bg.theme = th
	add_child(bg)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bg.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 6)
	scroll.add_child(_content)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🥤 Smoothie Bar"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	_content.add_child(top)

	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.add_theme_font_size_override("font_size", 11)
	_content.add_child(_info)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 12)
	_content.add_child(_status)

	for s in range(Smoothies.SLOTS):
		var dd := OptionButton.new()
		dd.custom_minimum_size = Vector2(0, 40)
		dd.add_theme_font_size_override("font_size", 12)
		var slot := s
		dd.item_selected.connect(func(i: int):
			_picked[slot] = int(dd.get_item_metadata(i))
			_update_preview())
		_content.add_child(dd)
		_slot_dds.append(dd)

	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 10)
	_preview_icon = TextureRect.new()
	_preview_icon.custom_minimum_size = Vector2(64, 72)
	_preview_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	prow.add_child(_preview_icon)
	_preview = Label.new()
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview.add_theme_font_size_override("font_size", 12)
	prow.add_child(_preview)
	_content.add_child(prow)

	var mrow := HBoxContainer.new()
	mrow.add_theme_constant_override("separation", 6)
	_amt = SpinBox.new()
	_amt.min_value = 1
	_amt.max_value = 1
	_amt.value = 1
	_amt.custom_minimum_size = Vector2(110, 40)
	mrow.add_child(_amt)
	_make_btn = Button.new()
	_make_btn.text = "🥤 Blend"
	_make_btn.custom_minimum_size = Vector2(0, 44)
	_make_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_make_btn.add_theme_font_size_override("font_size", 13)
	_make_btn.pressed.connect(_on_make)
	mrow.add_child(_make_btn)
	_content.add_child(mrow)

	var hdr := Label.new()
	hdr.text = "Your smoothies (use or sell them from the Food tab)"
	hdr.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr.add_theme_font_size_override("font_size", 13)
	hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(hdr)
	_owned_box = VBoxContainer.new()
	_owned_box.add_theme_constant_override("separation", 4)
	_content.add_child(_owned_box)


func _refresh() -> void:
	if not is_instance_valid(_content):
		return
	var lvl := Smoothies.level()
	var lines: Array[String] = ["Smoothie Shop Level %d" % lvl]
	if not Smoothies.unlocked():
		lines.append("Deposit fruit into the Smoothie Shop to reach Level 1 and open the bar.")
	elif not Smoothies.can_make_now():
		lines.append("⚠ Put the Smoothie Shop in a district slot (or max it) to blend.")
	lines.append("Up to 3 fruits, %d of each per slot. Their points add up to the smoothie's number:" % Smoothies.PER_SLOT)
	lines.append("001–099 Smoothie Rush (+XP) • 100–199 Warm Incubator (faster egg hatching) • 200–300 Kindred Code (eggs open for neighbour tags). Higher totals = stronger.")
	var perks: Array[String] = ["boosts last +%d%%" % int(round((Smoothies.duration_mult() - 1.0) * 100.0))]
	if Smoothies.extra_chance() > 0.0:
		perks.append("%d%% chance of a free extra smoothie" % int(round(Smoothies.extra_chance() * 100.0)))
	if lvl >= 1:
		lines.append("Level perks: " + ", ".join(perks) + ".")
	_info.text = "\n".join(lines)
	_fill_slots()
	_update_preview()
	_fill_owned()


func _fill_slots() -> void:
	for s in range(_slot_dds.size()):
		var dd := _slot_dds[s]
		dd.clear()
		dd.add_item("Slot %d: empty" % (s + 1))
		dd.set_item_metadata(0, 0)
		for i in range(1, Smoothies.FRUITS.size()):
			var f: Dictionary = Smoothies.FRUITS[i]
			var key := str(f["key"])
			var have := PlayerData.market_count_owned(key)
			if Smoothies.fruit_unlocked(i):
				dd.add_item("%s (%d pts) — have %s" % [f["name"], int(f["points"]), PlayerData.format_number(have)])
			else:
				dd.add_item("🔒 %s (%d pts) — Level %d" % [f["name"], int(f["points"]), int(f["unlock"])])
			var idx := dd.item_count - 1
			dd.set_item_metadata(idx, i)
			dd.set_item_disabled(idx, not Smoothies.fruit_unlocked(i))
			var ic := ItemKeyRegistry.get_texture(key)
			if ic != null:
				dd.set_item_icon(idx, ic)
			if i == _picked[s]:
				dd.select(idx)
		if int(dd.get_item_metadata(dd.selected)) != _picked[s]:
			_picked[s] = 0
			dd.select(0)


func _update_preview() -> void:
	var chosen: Array[int] = []
	for p in _picked:
		if p > 0:
			chosen.append(p)
	if chosen.is_empty():
		_preview.text = "Pick at least one fruit."
		_preview_icon.texture = null
		_make_btn.disabled = true
		_amt.max_value = 1
		return
	var total := Smoothies.total_points(chosen)
	var b := Smoothies.band(total)
	var id := Smoothies.make_id(chosen)
	var need := Smoothies.requirements(chosen)
	var parts: Array[String] = []
	var ok := true
	for k in need:
		var have := PlayerData.market_count_owned(str(k))
		parts.append("%s %d (have %s)" % [ItemKeyRegistry.display_name(str(k)), int(need[k]), PlayerData.format_number(have)])
		if have < int(need[k]):
			ok = false
	var can := Smoothies.max_affordable(chosen)
	_preview.text = "#%03d — %s ×%.2f\n%s\nNeeds: %s\nSells for %s" % [total, Smoothies.BAND_NAMES[b],
		Smoothies.strength(total), Smoothies.boost_text(chosen), ", ".join(parts),
		PlayerData.format_coins(Smoothies.sell_value(chosen))]
	var tex_path := str(Smoothies.def_for(id).get("sprite", ""))
	_preview_icon.texture = load(tex_path) as Texture2D if ResourceLoader.exists(tex_path) else null
	_amt.max_value = maxi(1, can)
	_make_btn.disabled = not ok or not Smoothies.can_make_now()


func _on_make() -> void:
	var chosen: Array[int] = []
	for p in _picked:
		if p > 0:
			chosen.append(p)
	var res: Dictionary = Smoothies.make(chosen, int(_amt.value))
	if res.get("ok", false):
		var extra := int(res.get("extra", 0))
		_set_status("🥤 Blended %d × %s%s" % [int(res["made"]) + extra,
			str(Smoothies.def_for(str(res["id"])).get("name", "Smoothie")),
			(" (%d lucky extra!)" % extra) if extra > 0 else "."], Color(0.5, 1.0, 0.5))
	else:
		_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
	_refresh()


func _fill_owned() -> void:
	for c in _owned_box.get_children():
		c.queue_free()
	var ids := Smoothies.owned_ids()
	if ids.is_empty():
		var l := Label.new()
		l.text = "None yet."
		l.add_theme_font_size_override("font_size", 11)
		_owned_box.add_child(l)
		return
	for id in ids:
		var d := Smoothies.def_for(id)
		var l2 := Label.new()
		l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l2.add_theme_font_size_override("font_size", 11)
		l2.text = "%s ×%s — %s" % [str(d.get("name", id)),
			PlayerData.format_number(PlayerData.get_recipe_count(id)), str(d.get("description", ""))]
		_owned_box.add_child(l2)


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
