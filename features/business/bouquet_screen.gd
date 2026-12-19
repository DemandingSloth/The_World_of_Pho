extends BaseScreen
## Flower Shop — Bouquets (Business Extras).
## Pick a vase (bought at the Marketplace) and a flower for each of the 5 slots,
## see a live preview, then make the bouquet. Each slot uses 10 of its flower.
## Needs the Flower Shop at Level 1+ and slotted, unless it's maxed.
## Rules/data: Bouquets.

var _content: VBoxContainer
var _info: Label
var _status: Label
var _vase_dd: OptionButton
var _slot_dds: Array[OptionButton] = []
var _preview: TextureRect
var _needs: Label
var _make_btn: Button
var _owned_box: VBoxContainer
var _vase := 1
var _code: Array[int] = [-1, -1, -1, -1, -1]


func get_screen_name() -> String:
	return "bouquets"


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

	## PcScrollContainer: no mouse-drag scrolling on PC (it fought with the
	## dropdowns); mouse wheel still scrolls. Touch devices scroll as before.
	var scroll := PcScrollContainer.new()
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
	title.text = "💐 Bouquets"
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

	## ── Maker: preview on the left, pickers on the right ──
	var maker := HBoxContainer.new()
	maker.add_theme_constant_override("separation", 8)
	_content.add_child(maker)

	_preview = TextureRect.new()
	_preview.custom_minimum_size = Vector2(Bouquets.ART_W * 1.25, Bouquets.ART_H * 1.25)
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	maker.add_child(_preview)

	var pickers := VBoxContainer.new()
	pickers.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pickers.add_theme_constant_override("separation", 4)
	maker.add_child(pickers)

	_vase_dd = OptionButton.new()
	_vase_dd.custom_minimum_size = Vector2(0, 40)
	_vase_dd.add_theme_font_size_override("font_size", 11)
	_fit_dropdown(_vase_dd)
	_vase_dd.item_selected.connect(func(i: int):
		_vase = int(_vase_dd.get_item_metadata(i))
		_update_preview())
	pickers.add_child(_vase_dd)

	for s in range(Bouquets.SLOTS):
		var dd := OptionButton.new()
		dd.custom_minimum_size = Vector2(0, 36)
		dd.add_theme_font_size_override("font_size", 11)
		_fit_dropdown(dd)
		var slot := s
		dd.item_selected.connect(func(i: int):
			_code[slot] = int(dd.get_item_metadata(i))
			_update_preview())
		pickers.add_child(dd)
		_slot_dds.append(dd)

	var rnd := Button.new()
	rnd.text = "🎲 Random flowers"
	rnd.custom_minimum_size = Vector2(0, 36)
	rnd.add_theme_font_size_override("font_size", 11)
	rnd.pressed.connect(_on_random)
	pickers.add_child(rnd)

	_needs = Label.new()
	_needs.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_needs.add_theme_font_size_override("font_size", 11)
	_content.add_child(_needs)

	_make_btn = Button.new()
	_make_btn.custom_minimum_size = Vector2(0, 46)
	_make_btn.add_theme_font_size_override("font_size", 13)
	_make_btn.pressed.connect(_on_make)
	_content.add_child(_make_btn)

	var hdr := Label.new()
	hdr.text = "Your bouquets"
	hdr.add_theme_font_size_override("font_size", 14)
	hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(hdr)

	_owned_box = VBoxContainer.new()
	_owned_box.add_theme_constant_override("separation", 6)
	_content.add_child(_owned_box)


## Keeps a dropdown inside its column: it no longer grows to fit its longest
## item (long names are trimmed with "…"), and item icons are capped so a big
## flower sprite can't widen the whole screen.
const DROPDOWN_ICON_PX := 28

func _fit_dropdown(dd: OptionButton) -> void:
	dd.fit_to_longest_item = false
	dd.clip_text = true
	dd.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dd.add_theme_constant_override("icon_max_width", DROPDOWN_ICON_PX)
	dd.get_popup().add_theme_constant_override("icon_max_width", DROPDOWN_ICON_PX)


## ── Refresh ──────────────────────────────────────────────────────

func _refresh() -> void:
	if not is_instance_valid(_content):
		return
	var lines: Array[String] = ["Flower Shop Level %d" % Bouquets.shop_level()]
	if not Bouquets.unlocked():
		lines.append("Deposit flowers into the Flower Shop to reach Level 1 and unlock bouquets.")
	elif not Bouquets.can_make_now():
		lines.append("⚠ Put the Flower Shop in a district slot (or max it) to make bouquets.")
	lines.append("Each slot uses %d of its flower. Vases are bought at the Marketplace. A bouquet sells for its flowers' value × %d plus the vase's price." % [
		Bouquets.FLOWERS_PER_SLOT, Bouquets.SELL_MULT])
	_info.text = "\n".join(lines)
	_fill_vases()
	_fill_slots()
	_update_preview()
	_fill_owned()


func _fill_vases() -> void:
	_vase_dd.clear()
	for t in range(1, Bouquets.MAX_VASE + 1):
		_vase_dd.add_item("%s (have %s)" % [Bouquets.VASE_NAMES[t], PlayerData.format_number(Bouquets.vase_count(t))])
		var idx := _vase_dd.item_count - 1
		_vase_dd.set_item_metadata(idx, t)
		_vase_dd.set_item_icon(idx, Bouquets.vase_icon(t))
		if t == _vase:
			_vase_dd.select(idx)


## Flowers you can pick: unlocked ones, plus any you own (e.g. from a trade).
func _flower_available(digit: int) -> bool:
	if PlayerData.get_crop_count(Bouquets.flower_crop_id(digit)) > 0:
		return true
	if get_node_or_null("/root/World") == null:
		return digit <= 1
	return World.garden.is_plant_unlocked(Bouquets.flower_plant_type(digit))


func _fill_slots() -> void:
	for s in range(_slot_dds.size()):
		var dd := _slot_dds[s]
		dd.clear()
		dd.add_item("Slot %d: pick a flower" % (s + 1))
		dd.set_item_metadata(0, -1)
		for d in range(Bouquets.flower_count()):
			if not _flower_available(d):
				continue
			dd.add_item("%s (have %s)" % [Bouquets.flower_name(d),
				PlayerData.format_number(PlayerData.get_crop_count(Bouquets.flower_crop_id(d)))])
			var idx := dd.item_count - 1
			dd.set_item_metadata(idx, d)
			var ic := ItemKeyRegistry.get_texture(ItemKeyRegistry.crop_key(Bouquets.flower_crop_id(d)))
			if ic != null:
				dd.set_item_icon(idx, ic)
			if d == _code[s]:
				dd.select(idx)
		## A flower that's no longer available drops back to "pick".
		if int(dd.get_item_metadata(dd.selected)) != _code[s]:
			_code[s] = -1
			dd.select(0)


func _code_text() -> String:
	var out := ""
	for d in _code:
		if d >= 0:
			out += str(d)
	return out

func _code_complete() -> bool:
	for d in _code:
		if d < 0:
			return false
	return true


func _update_preview() -> void:
	if not is_instance_valid(_preview):
		return
	var code := _code_text()
	_preview.texture = ImageTexture.create_from_image(Bouquets.render(_vase, code))
	var lines: Array[String] = []
	var ok := Bouquets.can_make_now()
	if Bouquets.vase_count(_vase) <= 0:
		lines.append("✗ %s: you have none (buy at the Marketplace)" % Bouquets.VASE_NAMES[_vase])
		ok = false
	else:
		lines.append("✓ %s (have %s)" % [Bouquets.VASE_NAMES[_vase], PlayerData.format_number(Bouquets.vase_count(_vase))])
	var need := Bouquets.requirements(code)
	for cid in need:
		var have := PlayerData.get_crop_count(str(cid))
		var n := int(need[cid])
		var nm := str(PlayerData.get_crop_def(str(cid)).get("name", cid))
		lines.append("%s %s: need %d, have %s" % ["✓" if have >= n else "✗", nm, n, PlayerData.format_number(have)])
		if have < n:
			ok = false
	if _code_complete():
		lines.append("Sells for %s" % PlayerData.format_coins(Bouquets.sell_value(Bouquets.make_id(_vase, code))))
	else:
		lines.append("Pick a flower for all %d slots." % Bouquets.SLOTS)
		ok = false
	_needs.text = "\n".join(lines)
	_make_btn.text = "💐 Make bouquet"
	_make_btn.disabled = not ok


func _on_random() -> void:
	var pool: Array[int] = []
	for d in range(Bouquets.flower_count()):
		if _flower_available(d):
			pool.append(d)
	if pool.is_empty():
		return
	for s in range(Bouquets.SLOTS):
		_code[s] = pool[randi() % pool.size()]
	_fill_slots()
	_update_preview()


func _on_make() -> void:
	var res: Dictionary = Bouquets.make(_vase, _code_text())
	if res.get("ok", false):
		_set_status("💐 Made a %s." % Bouquets.display_name_for_id(str(res["id"])).to_lower(), Color(0.5, 1.0, 0.5))
	else:
		_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
	_refresh()


## ── Owned bouquets ───────────────────────────────────────────────

func _fill_owned() -> void:
	for c in _owned_box.get_children():
		c.queue_free()
	var ids := Bouquets.owned_ids()
	if ids.is_empty():
		var none := Label.new()
		none.text = "None yet. Show them off on your profile, trade them, or sell them back."
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		none.add_theme_font_size_override("font_size", 11)
		_owned_box.add_child(none)
		return
	ids.sort_custom(func(a, b): return Bouquets.sell_value(a) > Bouquets.sell_value(b))
	for id in ids:
		_owned_box.add_child(_owned_row(id))


func _owned_row(id: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var art := TextureRect.new()
	art.custom_minimum_size = Vector2(56, 70)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	art.texture = Bouquets.texture(id)
	row.add_child(art)
	var p := Bouquets.parse_id(id)
	var price := Bouquets.sell_value(id)
	var lbl := Label.new()
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.text = "%s ×%s\n%s\nSells for %s" % [Bouquets.display_name_for_id(id),
		PlayerData.format_number(Bouquets.count(id)), Bouquets.flowers_text(str(p[1])), PlayerData.format_coins(price)]
	row.add_child(lbl)
	var sell := Button.new()
	sell.text = "Sell 1"
	sell.custom_minimum_size = Vector2(70, 40)
	sell.add_theme_font_size_override("font_size", 11)
	sell.pressed.connect(func():
		## Re-read the price at tap time so it matches the bonuses active now.
		var now_price := Bouquets.sell_value(id)
		if not await SellConfirm.ask(self, SellConfirm.text_for(1, Bouquets.display_name_for_id(id), now_price)):
			return
		if Bouquets.sell(id, 1) > 0:
			_set_status("Sold a bouquet for %s." % PlayerData.format_coins(now_price), Color(0.9, 0.9, 0.6))
		_refresh())
	row.add_child(sell)
	return row


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
