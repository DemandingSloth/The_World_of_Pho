extends BaseScreen
## Notifications — every banner the game has shown, newest first (up to
## GameNotification.LOG_MAX). Opened from the 🔔 in the top bar. New ones are
## marked, and opening the screen marks them all read. Tap an entry that links
## somewhere to go there.

var _list: VBoxContainer
var _status: Label
var _push_list: VBoxContainer
var _push_status: Label


func get_screen_name() -> String:
	return "notifications"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	if not PlayerData.can_claim_daily():
		GameNotification.remove_matching("🎁 Daily Bonus Ready", "home")
	## Remember which were new BEFORE marking them read, to highlight them.
	var unread: Array[bool] = []
	for e in GameNotification.log_entries:
		unread.append(not bool(e.get("read", false)))
	_build_ui()
	_fill(unread)
	GameNotification.mark_all_read()
	if not GameNotification.log_changed.is_connected(_on_log_changed):
		GameNotification.log_changed.connect(_on_log_changed)


func exit() -> void:
	if GameNotification.log_changed.is_connected(_on_log_changed):
		GameNotification.log_changed.disconnect(_on_log_changed)
	for child in get_children():
		child.queue_free()


func _on_log_changed() -> void:
	if _list != null and is_instance_valid(_list):
		_fill()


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
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 6)
	scroll.add_child(content)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🔔 Notifications"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	var clear := Button.new()
	clear.text = "Clear all"
	clear.custom_minimum_size = Vector2(90, 44)
	clear.add_theme_font_size_override("font_size", 12)
	clear.pressed.connect(_on_clear)
	top.add_child(clear)
	content.add_child(top)

	var push_hdr := Label.new()
	push_hdr.text = "📲 Upcoming Push Notifications"
	push_hdr.add_theme_font_size_override("font_size", 13)
	push_hdr.add_theme_color_override("font_color", Color(0.7, 0.9, 1.0))
	content.add_child(push_hdr)

	_push_status = Label.new()
	_push_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_push_status.add_theme_font_size_override("font_size", 11)
	_push_status.add_theme_color_override("font_color", Color(0.75, 0.8, 0.85))
	content.add_child(_push_status)

	_push_list = VBoxContainer.new()
	_push_list.add_theme_constant_override("separation", 6)
	content.add_child(_push_list)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", Color(0.8, 0.85, 0.9))
	content.add_child(_status)

	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	content.add_child(_list)


func _fill(unread: Array[bool] = []) -> void:
	_fill_upcoming_push()
	for c in _list.get_children():
		c.queue_free()
	var entries: Array = GameNotification.log_entries
	_status.text = "No notifications yet." if entries.is_empty() else \
		"Your last %d notifications (newest first, up to %d are kept)." % [entries.size(), GameNotification.LOG_MAX]
	for i in range(entries.size()):
		var is_new := i < unread.size() and unread[i]
		_list.add_child(_entry_row(entries[i], is_new))


func _fill_upcoming_push() -> void:
	for c in _push_list.get_children():
		c.queue_free()
	var mgr := get_node_or_null("/root/LocalNotificationManager")
	if mgr == null:
		_push_status.text = "Push notification manager unavailable."
		return
	var upcoming: Array[Dictionary] = mgr.get_upcoming_notifications()
	if not mgr.is_available():
		_push_status.text = "Mobile push notifications are inactive on desktop/editor."
	elif not mgr.is_permission_granted():
		_push_status.text = "OS notification permission not granted."
	elif upcoming.is_empty():
		_push_status.text = "No upcoming push notifications scheduled."
	else:
		_push_status.text = "%d push notification(s) will schedule when backgrounded:" % upcoming.size()
	for item in upcoming:
		_push_list.add_child(_push_row(item))


func _push_row(item: Dictionary) -> Control:
	var panel := PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.11, 0.14, 0.2)
	ps.set_corner_radius_all(6)
	ps.content_margin_left = 10; ps.content_margin_right = 10
	ps.content_margin_top = 6; ps.content_margin_bottom = 6
	ps.border_color = Color(0.45, 0.75, 1.0)
	ps.border_width_left = 3
	panel.add_theme_stylebox_override("panel", ps)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	panel.add_child(box)

	var head := HBoxContainer.new()
	var t := Label.new()
	t.text = str(item.get("title", ""))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_theme_font_size_override("font_size", 13)
	t.add_theme_color_override("font_color", Color(0.75, 0.92, 1.0))
	head.add_child(t)
	var when := Label.new()
	when.text = "in " + _format_duration(int(item.get("delay_seconds", 0)))
	when.add_theme_font_size_override("font_size", 10)
	when.add_theme_color_override("font_color", Color(0.7, 0.78, 0.88))
	head.add_child(when)
	box.add_child(head)

	var msg := str(item.get("message", ""))
	if msg != "":
		var d := Label.new()
		d.text = msg
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.add_theme_font_size_override("font_size", 11)
		box.add_child(d)

	var target := str(item.get("target", ""))
	if target != "":
		var go := Button.new()
		go.text = "Go there →"
		go.custom_minimum_size = Vector2(0, 34)
		go.size_flags_horizontal = Control.SIZE_SHRINK_END
		go.add_theme_font_size_override("font_size", 11)
		go.pressed.connect(func(): GameNotification.open_target(target))
		box.add_child(go)
	return panel


func _format_duration(seconds: int) -> String:
	var s := maxi(0, seconds)
	if s < 60:
		return "%ds" % s
	if s < 3600:
		return "%dm %ds" % [s / 60, s % 60]
	if s < 86400:
		return "%dh %dm" % [s / 3600, (s % 3600) / 60]
	return "%dd %dh" % [s / 86400, (s % 86400) / 3600]


func _entry_row(e: Dictionary, is_new: bool) -> Control:
	var panel := PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.16, 0.16, 0.24) if is_new else Color(0.12, 0.12, 0.17)
	ps.set_corner_radius_all(6)
	ps.content_margin_left = 10; ps.content_margin_right = 10
	ps.content_margin_top = 6; ps.content_margin_bottom = 6
	if is_new:
		ps.border_color = Color(1.0, 0.8, 0.3)
		ps.border_width_left = 3
	panel.add_theme_stylebox_override("panel", ps)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	panel.add_child(box)

	var head := HBoxContainer.new()
	var t := Label.new()
	t.text = str(e.get("title", ""))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_theme_font_size_override("font_size", 13)
	t.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	head.add_child(t)
	var when := Label.new()
	when.text = ("NEW • " if is_new else "") + _ago(float(e.get("ts", 0.0)))
	when.add_theme_font_size_override("font_size", 10)
	when.add_theme_color_override("font_color", Color(0.7, 0.72, 0.78))
	head.add_child(when)
	box.add_child(head)

	var desc := str(e.get("desc", ""))
	if desc != "":
		var d := Label.new()
		d.text = desc
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.add_theme_font_size_override("font_size", 11)
		box.add_child(d)

	var target := str(e.get("target", ""))
	if target != "":
		var go := Button.new()
		go.text = "Go there →"
		go.custom_minimum_size = Vector2(0, 34)
		go.size_flags_horizontal = Control.SIZE_SHRINK_END
		go.add_theme_font_size_override("font_size", 11)
		go.pressed.connect(func(): GameNotification.open_target(target))
		box.add_child(go)
	return panel


## "just now", "5m ago", "3h ago", "2d ago".
func _ago(ts: float) -> String:
	if ts <= 0.0:
		return ""
	var s := maxf(0.0, Time.get_unix_time_from_system() - ts)
	if s < 60.0:
		return "just now"
	if s < 3600.0:
		return "%dm ago" % int(s / 60.0)
	if s < 86400.0:
		return "%dh ago" % int(s / 3600.0)
	return "%dd ago" % int(s / 86400.0)


func _on_clear() -> void:
	if GameNotification.log_entries.is_empty():
		return
	if not await SellConfirm.ask(self, "Delete all saved notifications?", "Clear notifications", "Clear"):
		return
	GameNotification.clear_log()
	_fill()
