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
	Profiles.publish(true)   ## make sure you're in the list with fresh numbers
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
	for s in Profiles.SORTS:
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
	_list.add_theme_constant_override("separation", 4)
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
	var res: Dictionary = await Profiles.list_crowd(_search.text, sort, _offset)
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
	for r in rows:
		if r is Dictionary:
			_list.add_child(_row(r))
	_offset += rows.size()
	if rows.size() >= 50:
		var more := Button.new()
		more.text = "Load more"
		more.set_meta("more", true)
		more.custom_minimum_size = Vector2(0, 40)
		more.pressed.connect(_load_page)
		_list.add_child(more)


func _row(r: Dictionary) -> Control:
	var b := Button.new()
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, 48)
	b.add_theme_font_size_override("font_size", 12)
	var parts: Array[String] = [str(r.get("username", "Player"))]
	if r.get("level", null) != null:
		parts.append("Lv %s" % PlayerData.format_number(int(r["level"])))
	if r.get("net_worth", null) != null:
		parts.append("💰 %s" % PlayerData.format_number(int(r["net_worth"])))
	if r.get("account_id", "") == MarketplaceAccount.account_id:
		parts.append("(you)")
	b.text = "   ".join(parts)
	var id := str(r.get("account_id", ""))
	b.pressed.connect(func(): _get_navigator().navigate_to("profile", {"account_id": id}))
	return b
