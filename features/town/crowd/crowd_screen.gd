extends BaseScreen
## The Crowd — list of player profiles with a name search and a sort dropdown.
## Tapping a player opens their full profile.

var _list: VBoxContainer
var _status: Label
var _search: LineEdit
var _sort_dd: OptionButton
var _offset := 0
var _loading := false


func get_screen_name() -> String:
	return "crowd"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	Social.profiles.publish(true)   ## make sure you're in the list with fresh numbers
	_reload()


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

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	bg.add_child(root)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(90, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "👥 View Crowd"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	var edit_profile_btn := Button.new()
	edit_profile_btn.text = "Edit Profile"
	edit_profile_btn.custom_minimum_size = Vector2(90, 44)
	edit_profile_btn.add_theme_font_size_override("font_size", 12)
	edit_profile_btn.pressed.connect(func(): _get_navigator().navigate_to("profile"))
	top.add_child(edit_profile_btn)
	root.add_child(top)

	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 6)
	_search = LineEdit.new()
	_search.placeholder_text = "Search by name"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.custom_minimum_size = Vector2(0, 40)
	_search.text_submitted.connect(func(_t: String): _reload())
	filters.add_child(_search)
	var go := Button.new()
	go.text = "🔍"
	go.custom_minimum_size = Vector2(44, 40)
	go.pressed.connect(_reload)
	filters.add_child(go)
	_sort_dd = OptionButton.new()
	_sort_dd.custom_minimum_size = Vector2(130, 40)
	_sort_dd.add_theme_font_size_override("font_size", 11)
	for s in Social.profiles.SORTS:
		_sort_dd.add_item(str(s[1]))
		_sort_dd.set_item_metadata(_sort_dd.item_count - 1, str(s[0]))
	_sort_dd.item_selected.connect(func(_i: int): _reload())
	filters.add_child(_sort_dd)
	root.add_child(filters)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 11)
	root.add_child(_status)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_list)


func _reload() -> void:
	_offset = 0
	for c in _list.get_children():
		c.queue_free()
	_load_page()


func _load_page() -> void:
	if _loading:
		return
	_loading = true
	_status.text = "Loading…"
	var sort := str(_sort_dd.get_item_metadata(_sort_dd.selected))
	var res: Dictionary = await Social.profiles.list_crowd(_search.text, sort, _offset)
	_loading = false
	if not is_instance_valid(_list):
		return
	## Drop a previous "Load more" button.
	for c in _list.get_children():
		if c.has_meta("more"):
			c.queue_free()
	if not res.get("ok", false):
		_status.text = "Couldn't load the crowd (%s)." % str(res.get("error", "offline"))
		return
	var rows: Array = res["profiles"]
	_status.text = "" if not (rows.is_empty() and _offset == 0) else "No players found."
	for i in rows.size():
		var r = rows[i]
		if r is Dictionary:
			_list.add_child(_row(r, _offset + i + 1))
	_offset += rows.size()
	if rows.size() >= 50:
		var more := Button.new()
		more.text = "Load more"
		more.set_meta("more", true)
		more.custom_minimum_size = Vector2(0, 40)
		more.pressed.connect(_load_page)
		_list.add_child(more)


func _row(r: Dictionary, rank: int) -> Control:
	var is_you := str(r.get("account_id", "")) == MarketplaceAccount.account_id
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 52)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var normal_sb := StyleBoxFlat.new()
	normal_sb.bg_color = Color(0.18, 0.21, 0.32, 0.95) if is_you else Color(0.13, 0.14, 0.20, 0.92)
	normal_sb.border_color = Color(1.0, 0.85, 0.35, 0.75) if is_you else Color(0.30, 0.33, 0.45, 0.55)
	normal_sb.set_border_width_all(1)
	normal_sb.set_corner_radius_all(8)
	normal_sb.content_margin_left = 10; normal_sb.content_margin_right = 10
	normal_sb.content_margin_top = 6; normal_sb.content_margin_bottom = 6

	var hover_sb := normal_sb.duplicate()
	hover_sb.bg_color = normal_sb.bg_color.lightened(0.08)
	hover_sb.border_color = Color(1.0, 0.9, 0.5, 0.9) if is_you else Color(0.50, 0.55, 0.75, 0.85)

	b.add_theme_stylebox_override("normal", normal_sb)
	b.add_theme_stylebox_override("hover", hover_sb)
	b.add_theme_stylebox_override("pressed", hover_sb)
	b.add_theme_stylebox_override("focus", normal_sb)

	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	hbox.offset_left = 12
	hbox.offset_right = -12
	hbox.offset_top = 4
	hbox.offset_bottom = -4
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 8)
	b.add_child(hbox)

	var rank_lbl := Label.new()
	rank_lbl.text = "#%d" % rank
	rank_lbl.custom_minimum_size = Vector2(34, 0)
	rank_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rank_lbl.add_theme_font_size_override("font_size", 12)
	if rank == 1:
		rank_lbl.add_theme_color_override("font_color", Color(1.0, 0.84, 0.25))
	elif rank == 2:
		rank_lbl.add_theme_color_override("font_color", Color(0.82, 0.85, 0.90))
	elif rank == 3:
		rank_lbl.add_theme_color_override("font_color", Color(0.85, 0.55, 0.30))
	else:
		rank_lbl.add_theme_color_override("font_color", Color(0.60, 0.63, 0.72))
	hbox.add_child(rank_lbl)

	var name_lbl := Label.new()
	var uname := str(r.get("username", "Player"))
	name_lbl.text = "%s (you)" % uname if is_you else uname
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.add_theme_font_size_override("font_size", 13)
	if is_you:
		name_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.45))
	hbox.add_child(name_lbl)

	if r.get("level", null) != null:
		var lv_lbl := Label.new()
		lv_lbl.text = "Lv %s" % PlayerData.format_number(int(r["level"]))
		lv_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lv_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lv_lbl.custom_minimum_size = Vector2(56, 0)
		lv_lbl.add_theme_font_size_override("font_size", 12)
		lv_lbl.add_theme_color_override("font_color", Color(0.75, 0.88, 1.0))
		hbox.add_child(lv_lbl)

	if r.get("net_worth", null) != null:
		var nw_lbl := Label.new()
		nw_lbl.text = "💰 %s" % PlayerData.format_number(int(r["net_worth"]))
		nw_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		nw_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		nw_lbl.custom_minimum_size = Vector2(72, 0)
		nw_lbl.add_theme_font_size_override("font_size", 12)
		nw_lbl.add_theme_color_override("font_color", Color(0.95, 0.85, 0.45))
		hbox.add_child(nw_lbl)

	var id := str(r.get("account_id", ""))
	b.pressed.connect(func(): _get_navigator().navigate_to("profile", {"account_id": id}))
	return b
