extends BaseScreen
## Farmer's Stand — Hired Farmers (Business Extras).
## One farmer slot per Farmer's Stand level. Each farmer grows one crop into a
## stockpile you buy from at half the crop's base sell value. Rate: 1 crop per
## grow time (with your growth bonuses) at L1, up to 50 at L15. Hiring,
## changing crops and production need the shop slotted (or maxed). Each farmer
## uses 1 population (Carl's Construction houses).
## Rules/data: Population.

var _content: VBoxContainer
var _info: Label
var _status: Label
var _farmers_box: VBoxContainer
var _stock_box: VBoxContainer


func get_screen_name() -> String:
	return "farmers"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	Population.accrue_farmers()
	_build_ui()
	_refresh()
	Population.population_changed.connect(_on_population_changed)


func exit() -> void:
	if Population.population_changed.is_connected(_on_population_changed):
		Population.population_changed.disconnect(_on_population_changed)
	for child in get_children():
		child.queue_free()


func _build_ui() -> void:
	var bg := PanelContainer.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.08, 0.08, 0.12, 0.92)
	bg_style.set_corner_radius_all(6)
	bg_style.content_margin_left = 8; bg_style.content_margin_right = 8
	bg_style.content_margin_top = 6; bg_style.content_margin_bottom = 6
	bg.add_theme_stylebox_override("panel", bg_style)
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
	title.text = "🌾 Farmers"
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

	_content.add_child(_header("Your farmers"))
	_farmers_box = VBoxContainer.new()
	_farmers_box.add_theme_constant_override("separation", 6)
	_content.add_child(_farmers_box)

	_content.add_child(_header("Farm stand (buy at ½ base value)"))
	_stock_box = VBoxContainer.new()
	_stock_box.add_theme_constant_override("separation", 6)
	_content.add_child(_stock_box)


func _header(text: String) -> Label:
	var hdr := Label.new()
	hdr.text = text
	hdr.add_theme_font_size_override("font_size", 14)
	hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	return hdr


func _on_population_changed() -> void:
	## New crops came in: refresh just the stand (keeps open dropdowns intact).
	_update_info()
	_fill_stock()


func _refresh() -> void:
	if not is_instance_valid(_content):
		return
	_update_info()
	_fill_farmers()
	_fill_stock()


func _update_info() -> void:
	if not is_instance_valid(_info):
		return
	var lines: Array[String] = [
		"Farmer's Stand Level %d  •  Farmers %d/%d  •  👥 Population %s" % [Population.farm_level(),
			Population.farmers.size(), Population.farmer_slots(), Population.display_text()],
	]
	if Population.farm_level() < 1:
		lines.append("Deposit vegetables into the Farmer's Stand to reach Level 1 and hire your first farmer.")
	elif not Population.farm_active():
		lines.append("⚠ Put the Farmer's Stand in a district slot (or max it). Until then farmers don't work and you can't hire.")
	else:
		lines.append("Each farmer makes %s crop%s per grow time (your growth bonuses count). Up to 24 hours of work is kept while you're away." % [
			_fmt_rate(Population.farmer_rate()), "" if is_equal_approx(Population.farmer_rate(), 1.0) else "s"])
	_info.text = "\n".join(lines)


func _fmt_rate(r: float) -> String:
	return str(int(r)) if is_equal_approx(r, round(r)) else "%.1f" % r


func _crop_name(cid: String) -> String:
	return str(PlayerData.get_crop_def(cid).get("name", cid))


func _crop_picker(selected: String) -> OptionButton:
	var dd := OptionButton.new()
	dd.custom_minimum_size = Vector2(0, 38)
	dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dd.add_theme_font_size_override("font_size", 11)
	for cid in Population.hireable_crops():
		dd.add_item(_crop_name(cid))
		var idx := dd.item_count - 1
		dd.set_item_metadata(idx, cid)
		var ic := ItemKeyRegistry.get_texture(ItemKeyRegistry.crop_key(cid))
		if ic != null:
			dd.set_item_icon(idx, ic)
		if cid == selected:
			dd.select(idx)
	return dd


func _fill_farmers() -> void:
	for c in _farmers_box.get_children():
		c.queue_free()
	var active := Population.farm_active()
	for i in range(Population.farmers.size()):
		var cid := str(Population.farmers[i].get("crop", ""))
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		var lbl := Label.new()
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.text = "Farmer %d — %s, about %s per hour" % [i + 1, _crop_name(cid),
			PlayerData.format_number(int(round(Population.crops_per_hour(cid))))]
		row.add_child(lbl)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 6)
		var dd := _crop_picker(cid)
		dd.disabled = not active
		var idx := i
		dd.item_selected.connect(func(sel: int):
			var res: Dictionary = Population.set_farmer_crop(idx, str(dd.get_item_metadata(sel)))
			if not res.get("ok", false):
				_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
			_refresh())
		line.add_child(dd)
		var rm := Button.new()
		rm.text = "Let go"
		rm.custom_minimum_size = Vector2(80, 38)
		rm.add_theme_font_size_override("font_size", 11)
		rm.pressed.connect(func():
			if not await SellConfirm.ask(self, "Let Farmer %d go? Crops already in the stand stay there." % (idx + 1),
					"Let farmer go", "Let go"):
				return
			Population.dismiss_farmer(idx)
			_set_status("Farmer let go. Population: %s" % Population.display_text(), Color(0.9, 0.9, 0.6))
			_refresh())
		line.add_child(rm)
		row.add_child(line)
		_farmers_box.add_child(row)

	## Hire row.
	if Population.farmers.size() < Population.farmer_slots():
		var hire_row := HBoxContainer.new()
		hire_row.add_theme_constant_override("separation", 6)
		var dd := _crop_picker("")
		hire_row.add_child(dd)
		var hire := Button.new()
		hire.text = "Hire farmer"
		hire.custom_minimum_size = Vector2(110, 40)
		hire.add_theme_font_size_override("font_size", 12)
		hire.disabled = not active or Population.free_space() <= 0 or dd.item_count == 0
		hire.pressed.connect(func():
			if dd.selected < 0:
				return
			var res: Dictionary = Population.hire_farmer(str(dd.get_item_metadata(dd.selected)))
			if res.get("ok", false):
				_set_status("🌾 Hired a farmer. Population: %s" % Population.display_text(), Color(0.5, 1.0, 0.5))
			else:
				_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
			_refresh())
		hire_row.add_child(hire)
		_farmers_box.add_child(hire_row)
		if Population.free_space() <= 0:
			_farmers_box.add_child(_note("No room: every farmer needs a home. Build houses at Carl's Construction."))
	elif Population.farmer_slots() > 0:
		_farmers_box.add_child(_note("All farmer slots are full. Each Farmer's Stand level adds one (up to 15)."))


func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
	return l


func _fill_stock() -> void:
	if not is_instance_valid(_stock_box):
		return
	for c in _stock_box.get_children():
		c.queue_free()
	var ids: Array = Population.farm_stock.keys()
	ids.sort()
	if ids.is_empty():
		_stock_box.add_child(_note("Nothing grown yet."))
		return
	for k in ids:
		var cid := str(k)
		var n := Population.stock(cid)
		var unit := Population.buy_price(cid)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var ic := TextureRect.new()
		ic.custom_minimum_size = Vector2(32, 32)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture = ItemKeyRegistry.get_texture(ItemKeyRegistry.crop_key(cid))
		row.add_child(ic)
		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.text = "%s ×%s\n%s each" % [_crop_name(cid), PlayerData.format_number(n), PlayerData.format_coins(unit)]
		row.add_child(lbl)
		var amt := SpinBox.new()
		amt.min_value = 1
		amt.max_value = maxi(1, n)
		amt.value = maxi(1, n)
		amt.custom_minimum_size = Vector2(110, 38)
		row.add_child(amt)
		var buy := Button.new()
		buy.text = "Buy"
		buy.custom_minimum_size = Vector2(60, 38)
		buy.add_theme_font_size_override("font_size", 11)
		buy.disabled = PlayerData.coins < unit
		buy.pressed.connect(func():
			var res: Dictionary = Population.buy_stock(cid, int(amt.value))
			if res.get("ok", false):
				_set_status("Bought %s %s for %s." % [PlayerData.format_number(int(res["bought"])), _crop_name(cid),
					PlayerData.format_coins(int(res["cost"]))], Color(0.5, 1.0, 0.5))
			else:
				_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
			_fill_stock())
		row.add_child(buy)
		_stock_box.add_child(row)


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
