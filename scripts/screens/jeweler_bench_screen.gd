extends BaseScreen
## Jewelers — Jeweler's Bench (Business Extras). Craft jewelry and horseshoes
## yourself. Rules/data: JewelerBench.

var _content: VBoxContainer
var _info: Label
var _status: Label
var _jobs_box: VBoxContainer
var _pieces_box: VBoxContainer
var _tick: Timer


func get_screen_name() -> String:
	return "jeweler_bench"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	_collect(true)
	_refresh()
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.autostart = true
	_tick.timeout.connect(_refresh_jobs)
	add_child(_tick)


func exit() -> void:
	for child in get_children():
		child.queue_free()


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
	title.text = "💍 Jeweler's Bench"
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

	_content.add_child(_header("Crafting"))
	_jobs_box = VBoxContainer.new()
	_jobs_box.add_theme_constant_override("separation", 6)
	_content.add_child(_jobs_box)

	_content.add_child(_header("Recipes"))
	_pieces_box = VBoxContainer.new()
	_pieces_box.add_theme_constant_override("separation", 8)
	_content.add_child(_pieces_box)


func _header(text: String) -> Label:
	var h := Label.new()
	h.text = text
	h.add_theme_font_size_override("font_size", 14)
	h.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	return h


func _small(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color(0.75, 0.77, 0.82))
	return l


func _refresh() -> void:
	if not is_instance_valid(_content):
		return
	var lvl := JewelerBench.level()
	var lines: Array[String] = ["Jewelers Level %d  •  Slots %d/%d busy" % [lvl,
		JewelerBench.jobs().size(), JewelerBench.slots()]]
	if not JewelerBench.unlocked():
		lines.append("Deposit polished gems into the Jewelers to reach Level 1 and open the bench.")
	elif not JewelerBench.can_start_now():
		lines.append("⚠ Put the Jewelers in a district slot (or max it) to start crafting. Running crafts keep going.")
	var perks: Array[String] = ["%d%% faster" % int(round((1.0 - JewelerBench.time_mult()) * 100.0))]
	if JewelerBench.ingredient_mult() < 1.0:
		perks.append("%d%% fewer ingredients" % int(round((1.0 - JewelerBench.ingredient_mult()) * 100.0)))
	if JewelerBench.extra_chance() > 0.0:
		perks.append("%d%% chance of a free extra piece" % int(round(JewelerBench.extra_chance() * 100.0)))
	if lvl >= 1:
		lines.append("Level perks: " + ", ".join(perks) + ".")
	_info.text = "\n".join(lines)
	_refresh_jobs()
	_fill_pieces()


func _refresh_jobs() -> void:
	if not is_instance_valid(_jobs_box):
		return
	for c in _jobs_box.get_children():
		c.queue_free()
	var js := JewelerBench.jobs()
	if js.is_empty():
		_jobs_box.add_child(_small("Nothing crafting. Pick a recipe below."))
		return
	var n_ready := JewelerBench.ready_total()
	if n_ready > 0:
		var col := Button.new()
		col.text = "✨ Collect %d finished piece%s" % [n_ready, "" if n_ready == 1 else "s"]
		col.custom_minimum_size = Vector2(0, 44)
		col.add_theme_font_size_override("font_size", 13)
		col.pressed.connect(func(): _collect(false))
		_jobs_box.add_child(col)
	for j in js:
		var fin := JewelerBench.job_finished(j)
		var qty := int(j.get("qty", 0))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var ic := TextureRect.new()
		ic.custom_minimum_size = Vector2(32, 32)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture = ItemKeyRegistry.get_texture("item:" + str(j["id"]))
		row.add_child(ic)
		var lbl := Label.new()
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.add_theme_font_size_override("font_size", 11)
		var next := JewelerBench.job_next_in(j)
		lbl.text = "%s — %d/%d done%s" % [JewelerBench.piece_name(str(j["id"])), fin, qty,
			("  •  next in %s" % FormatUtils.format_duration(next)) if next > 0.0 else "  •  complete"]
		row.add_child(lbl)
		_jobs_box.add_child(row)


func _fill_pieces() -> void:
	for c in _pieces_box.get_children():
		c.queue_free()
	for id in JewelerBench.piece_ids():
		_pieces_box.add_child(_piece_card(id))


func _piece_card(id: String) -> Control:
	var panel := PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.12, 0.12, 0.18)
	ps.set_corner_radius_all(6)
	ps.content_margin_left = 10; ps.content_margin_right = 10
	ps.content_margin_top = 6; ps.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", ps)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	panel.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	var ic := TextureRect.new()
	ic.custom_minimum_size = Vector2(36, 36)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.texture = ItemKeyRegistry.get_texture("item:" + id)
	head.add_child(ic)
	var t := Label.new()
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_theme_font_size_override("font_size", 13)
	t.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	t.text = "%s  (own %s)" % [JewelerBench.piece_name(id),
		PlayerData.format_number(PlayerData.market_count_owned("item:" + id))]
	head.add_child(t)
	box.add_child(head)

	if not JewelerBench.piece_unlocked(id):
		var lock := Label.new()
		lock.text = "🔒 Unlocks at Jewelers Level %d" % int(JewelerBench.UNLOCK_LEVEL.get(id, 99))
		lock.add_theme_font_size_override("font_size", 11)
		lock.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
		box.add_child(lock)
		return panel

	var ing := JewelerBench.ingredients(id)
	var parts: Array[String] = []
	for k in ing:
		parts.append("%s %s (have %s)" % [PlayerData.format_number(int(ing[k])), ItemKeyRegistry.display_name(str(k)),
			PlayerData.format_number(PlayerData.market_count_owned(str(k)))])
	box.add_child(_small("Each: " + ", ".join(parts) + "  •  %s per piece" % FormatUtils.format_duration(JewelerBench.piece_seconds(id))))

	var can := JewelerBench.max_affordable(id)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var amt := SpinBox.new()
	amt.min_value = 1
	amt.max_value = maxi(1, can)
	amt.value = 1
	amt.custom_minimum_size = Vector2(110, 38)
	row.add_child(amt)
	var craft := Button.new()
	craft.text = "Craft"
	craft.custom_minimum_size = Vector2(0, 38)
	craft.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	craft.disabled = can <= 0 or not JewelerBench.can_start_now() or JewelerBench.free_slots() <= 0
	craft.pressed.connect(func():
		var n := int(amt.value)
		var res: Dictionary = JewelerBench.start_job(id, n)
		if res.get("ok", false):
			_set_status("💍 Crafting %d × %s." % [n, JewelerBench.piece_name(id)], Color(0.5, 1.0, 0.5))
		else:
			_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
		_refresh())
	row.add_child(craft)
	box.add_child(row)
	return panel


func _collect(quiet: bool) -> void:
	if JewelerBench.ready_total() <= 0:
		return
	var res := JewelerBench.collect_all()
	var made := int(res.get("made", 0))
	var extra := int(res.get("extra", 0))
	if made > 0:
		_set_status("✨ Collected %d piece%s%s." % [made + extra, "" if made + extra == 1 else "s",
			(" (%d lucky extra!)" % extra) if extra > 0 else ""], Color(0.5, 1.0, 0.5))
	if not quiet:
		_refresh()


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
