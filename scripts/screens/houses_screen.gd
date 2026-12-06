extends BaseScreen
## Carl's Construction — Houses (Business Extras).
## Build houses from timber, iron bars, copper ingots, gold ingots and sticks to
## raise your population. Prospectors and hired farmers each need 1.
## Building needs Carl's slotted (or maxed); built houses keep their population.
## Rules/data: Population.

var _content: VBoxContainer
var _info: Label
var _status: Label


func get_screen_name() -> String:
	return "houses"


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
	title.text = "🏠 Houses"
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
	var lines: Array[String] = [
		"Carl's Construction Level %d" % Population.carl_level(),
		"👥 Population: %s (prospectors + farmers / room)" % Population.display_text(),
		"Empty houses can be sold on the Online Market or traded. Houses with someone living in them can't.",
	]
	if Population.carl_level() < 1:
		lines.append("Deposit iron bars or copper ingots into Carl's Construction to reach Level 1 and start building.")
	elif not Population.can_build_now():
		lines.append("⚠ Put Carl's Construction in a district slot (or max it) to build. Houses you've built keep their population.")
	_info.text = "\n".join(lines)

	## Materials you have.
	var mat := Label.new()
	mat.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mat.add_theme_font_size_override("font_size", 11)
	var parts: Array[String] = []
	for m in Population.HOUSE_MATERIALS:
		parts.append("%s %s" % [Population.material_name(m), PlayerData.format_number(PlayerData.get_item_count(m))])
	mat.text = "You have: " + " • ".join(parts)
	_content.add_child(mat)

	for tier in range(Population.HOUSE_NAMES.size()):
		_content.add_child(_house_row(tier))


func _house_row(tier: int) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var lbl := Label.new()
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	lbl.text = "%s %s — +%d population  (built: %s)" % [Population.HOUSE_ICONS[tier], Population.HOUSE_NAMES[tier],
		Population.HOUSE_POP[tier], PlayerData.format_number(Population.houses[tier])]
	box.add_child(lbl)
	var cost := Label.new()
	cost.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cost.add_theme_font_size_override("font_size", 10)
	cost.text = "Costs %s each of timber, iron bars, copper ingots, gold ingots and sticks." % \
		PlayerData.format_number(Population.HOUSE_COST[tier])
	box.add_child(cost)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	if not Population.house_unlocked(tier):
		var lock := Label.new()
		lock.text = "🔒 Unlocks at Carl's Construction Level %d" % Population.HOUSE_UNLOCK[tier]
		lock.add_theme_font_size_override("font_size", 11)
		lock.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
		actions.add_child(lock)
	else:
		var can := Population.max_affordable(tier)
		var amt := SpinBox.new()
		amt.min_value = 1
		amt.max_value = maxi(1, can)
		amt.value = 1
		amt.custom_minimum_size = Vector2(96, 38)
		actions.add_child(amt)
		var build := Button.new()
		build.text = "Build"
		build.custom_minimum_size = Vector2(0, 38)
		build.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		build.disabled = can <= 0 or not Population.can_build_now()
		build.pressed.connect(func():
			var n := int(amt.value)
			var res: Dictionary = Population.build_house(tier, n)
			if res.get("ok", false):
				_set_status("🏗 Built %d × %s. Population: %s" % [n, Population.HOUSE_NAMES[tier], Population.display_text()],
					Color(0.5, 1.0, 0.5))
			else:
				_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
			_refresh())
		actions.add_child(build)
	box.add_child(actions)
	return box


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
