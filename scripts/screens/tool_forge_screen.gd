extends BaseScreen
## Miner's Source — Tool Forge (Business Extras).
## Exchange standard tools for Bronze (2:1), Silver (5:1) or Gold (10:1) tools.
## Bronze unlocks at Miner's Source Level 1, Silver at 5, Gold at 10. The Forge
## works while the shop is slotted, or any time once it's maxed (Level 15).
## Rules/data: TieredTools.

var _content: VBoxContainer
var _info: Label
var _status: Label


func get_screen_name() -> String:
	return "tool_forge"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	_refresh()


func exit() -> void:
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
	title.text = "⛏ Tool Forge"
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


func _clear_body() -> void:
	for i in range(_content.get_child_count() - 1, 2, -1):
		_content.get_child(i).queue_free()


func _refresh() -> void:
	if not is_instance_valid(_content):
		return
	_clear_body()
	var lines: Array[String] = ["Miner's Source Level %d" % TieredTools.shop_level()]
	if not TieredTools.tier_unlocked(1):
		lines.append("Deposit tools into the Miner's Source to reach Level 1 and unlock the Forge.")
	elif not TieredTools.forge_usable():
		lines.append("⚠ Put the Miner's Source in a district slot (or max it) to forge tools.")
	lines.append("Bronze 2:1 (L1) • Silver 5:1 (L5) • Gold 10:1 (L10). Tiered tools are used up like normal tools — pick the tier beside each tool button.")
	_info.text = "\n".join(lines)

	for tid in TieredTools.TIERED_TOOL_IDS:
		_build_tool_block(tid)


func _build_tool_block(tool_id: int) -> void:
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	var ic := TextureRect.new()
	ic.custom_minimum_size = Vector2(36, 36)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.texture = TieredTools.base_texture(tool_id)
	hdr.add_child(ic)
	var hl := Label.new()
	hl.text = "%s — you have %s standard" % [TieredTools.tool_name(tool_id),
		PlayerData.format_number(PlayerData.get_tool_count(tool_id))]
	hl.add_theme_font_size_override("font_size", 14)
	hl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	hdr.add_child(hl)
	_content.add_child(hdr)

	for tier in range(1, TieredTools.MAX_TIER + 1):
		_content.add_child(_tier_row(tool_id, tier))


func _tier_row(tool_id: int, tier: int) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var ic := TextureRect.new()
	ic.custom_minimum_size = Vector2(32, 32)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.texture = TieredTools.icon(tool_id, tier)
	row.add_child(ic)
	var lbl := Label.new()
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 11)
	var owned := TieredTools.count(tool_id, tier)
	lbl.text = "%s ×%s\n%s" % [TieredTools.display_name(tool_id, tier),
		PlayerData.format_number(owned), TieredTools.effect_text(tool_id, tier)]
	row.add_child(lbl)
	box.add_child(row)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	if not TieredTools.tier_unlocked(tier):
		var lock := Label.new()
		lock.text = "🔒 Unlocks at Miner's Source Level %d" % TieredTools.UNLOCK_LEVEL[tier]
		lock.add_theme_font_size_override("font_size", 11)
		lock.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
		actions.add_child(lock)
	else:
		var cost := TieredTools.COST[tier]
		var can_make := PlayerData.get_tool_count(tool_id) / cost
		var amt := SpinBox.new()
		amt.min_value = 1
		amt.max_value = maxi(1, can_make)
		amt.value = 1
		amt.custom_minimum_size = Vector2(96, 38)
		actions.add_child(amt)
		var forge := Button.new()
		forge.text = "Forge (%d each)" % cost
		forge.custom_minimum_size = Vector2(0, 38)
		forge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		forge.disabled = can_make <= 0 or not TieredTools.forge_usable()
		forge.pressed.connect(func():
			var res: Dictionary = TieredTools.exchange(tool_id, tier, int(amt.value))
			if res.get("ok", false):
				_set_status("⛏ Forged %d × %s." % [int(res["made"]), TieredTools.display_name(tool_id, tier)], Color(0.5, 1.0, 0.5))
			else:
				_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
			_refresh())
		actions.add_child(forge)
	## Sell back (always allowed for tools you own).
	if owned > 0:
		var sell := Button.new()
		sell.text = "Sell 1 (%s)" % PlayerData.format_coins(TieredTools.sell_value(tool_id, tier))
		sell.custom_minimum_size = Vector2(0, 38)
		sell.add_theme_font_size_override("font_size", 11)
		sell.pressed.connect(func():
			var price := TieredTools.sell_value(tool_id, tier)
			if not await SellConfirm.ask(self, SellConfirm.text_for(1, TieredTools.display_name(tool_id, tier), price)):
				return
			if TieredTools.sell(tool_id, tier, 1) > 0:
				_set_status("Sold 1 × %s for %s." % [TieredTools.display_name(tool_id, tier), PlayerData.format_coins(price)],
					Color(0.9, 0.9, 0.6))
			_refresh())
		actions.add_child(sell)
	box.add_child(actions)
	return box


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
