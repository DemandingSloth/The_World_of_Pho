class_name DebugOverlay
extends RefCounted
## Mobile-friendly in-game debugger modal powered by DebugRecorder.
## Opened via 7 taps on the "Settings" modal header.

const _COLOR_ERROR := "#FF5555"
const _COLOR_WARN := "#FFB84D"
const _COLOR_GREEN := "#50FA7B"
const _COLOR_CYAN := "#8BE9FD"
const _COLOR_MUTED := "#9AA0B4"
const _COLOR_DETAIL := "#C8CDD8"
const _PASTEBIN_ENDPOINT := "https://pastebin.com/api/api_post.php"
## Injected at CI build time from GitHub secret PASTEBIN_API_KEY.
## While empty, Copy Bug Report falls back to copying raw JSON.
const _PASTEBIN_API_KEY := ""


static func open(host: Node) -> void:
	if host == null:
		return

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# ── Action bar: Copy Bug Report + Clear ─────────────────────────
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	root.add_child(actions)

	var copy_btn := Button.new()
	copy_btn.text = "Export to Pastebin"
	copy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy_btn.custom_minimum_size.y = 36
	copy_btn.add_theme_font_size_override("font_size", 13)
	actions.add_child(copy_btn)

	# Future: add a "Send to Support" button here that calls
	# SupabaseClient.request_json("POST", "/rest/v1/bug_reports", DebugRecorder.build_report_payload())

	var clear_btn := Button.new()
	clear_btn.text = "Clear"
	clear_btn.custom_minimum_size = Vector2(72, 36)
	clear_btn.add_theme_font_size_override("font_size", 12)
	actions.add_child(clear_btn)

	# ── Tabs: Timeline + Snapshot + Settings ────────────────────────
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.custom_minimum_size.y = 480
	root.add_child(tabs)

	# Tab 1: Timeline (with filter chips scoped inside it so Snapshot is independent)
	var timeline_tab := VBoxContainer.new()
	timeline_tab.name = "Timeline"
	timeline_tab.add_theme_constant_override("separation", 6)
	timeline_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_child(timeline_tab)

	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 4)
	timeline_tab.add_child(filter_row)

	var active_filter := ["all"]
	var filter_defs := [
		["all", "All"],
		["errors", "Errors"],
		["economy", "Coins"],
		["save", "Saves"],
		["net", "Net"],
	]
	var filter_buttons: Array[Button] = []

	var timeline_rtl := RichTextLabel.new()
	timeline_rtl.bbcode_enabled = true
	timeline_rtl.selection_enabled = true
	timeline_rtl.scroll_active = true
	timeline_rtl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline_rtl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	timeline_rtl.add_theme_font_size_override("normal_font_size", 11)
	timeline_tab.add_child(timeline_rtl)

	# Tab 2: Snapshot (always works regardless of active Timeline filter)
	var snapshot_rtl := RichTextLabel.new()
	snapshot_rtl.name = "Snapshot"
	snapshot_rtl.bbcode_enabled = true
	snapshot_rtl.selection_enabled = true
	snapshot_rtl.scroll_active = true
	snapshot_rtl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	snapshot_rtl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	snapshot_rtl.add_theme_font_size_override("normal_font_size", 12)
	tabs.add_child(snapshot_rtl)

	# Tab 3: Settings (toggle visibility of log categories in Timeline & export)
	var settings_tab := ScrollContainer.new()
	settings_tab.name = "Settings"
	settings_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_child(settings_tab)

	var settings_vbox := VBoxContainer.new()
	settings_vbox.add_theme_constant_override("separation", 10)
	settings_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_tab.add_child(settings_vbox)

	var settings_intro := Label.new()
	settings_intro.text = "Toggle log types on or off. Hidden types are excluded from the Timeline and copied bug reports."
	settings_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_intro.add_theme_font_size_override("font_size", 12)
	settings_intro.add_theme_color_override("font_color", Color(_COLOR_MUTED))
	settings_vbox.add_child(settings_intro)

	var refresh_fn := func() -> void:
		_populate_timeline(timeline_rtl, active_filter[0])
		_populate_snapshot(snapshot_rtl)

	var rec_node: Node = host.get_node_or_null("/root/DebugRecorder")
	if rec_node != null:
		for cat_def in rec_node.LOG_CATEGORIES:
			var cat_key: String = str(cat_def.get("key", ""))
			var cat_label: String = str(cat_def.get("label", cat_key.to_upper()))
			var cat_desc: String = str(cat_def.get("desc", ""))

			var row := VBoxContainer.new()
			row.add_theme_constant_override("separation", 2)
			row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			settings_vbox.add_child(row)

			var toggle := CheckButton.new()
			toggle.text = cat_label
			toggle.button_pressed = not rec_node.is_category_hidden(cat_key)
			toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			toggle.add_theme_font_size_override("font_size", 13)
			row.add_child(toggle)

			if not cat_desc.is_empty():
				var desc_lbl := Label.new()
				desc_lbl.text = "  " + cat_desc
				desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				desc_lbl.add_theme_font_size_override("font_size", 11)
				desc_lbl.add_theme_color_override("font_color", Color(_COLOR_MUTED))
				row.add_child(desc_lbl)

			toggle.toggled.connect(func(is_visible: bool) -> void:
				rec_node.set_category_hidden(cat_key, not is_visible)
				refresh_fn.call()
			)

	for fdef in filter_defs:
		var btn := Button.new()
		btn.text = fdef[1]
		btn.toggle_mode = true
		btn.button_pressed = (fdef[0] == "all")
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size.y = 30
		btn.add_theme_font_size_override("font_size", 11)
		filter_row.add_child(btn)
		filter_buttons.append(btn)

		var fkey: String = fdef[0]
		btn.pressed.connect(func() -> void:
			active_filter[0] = fkey
			for b in filter_buttons:
				b.button_pressed = (b == btn)
			_populate_timeline(timeline_rtl, active_filter[0])
		)

	tabs.tab_changed.connect(func(tab_idx: int) -> void:
		if tab_idx == 1:
			_populate_snapshot(snapshot_rtl)
		elif tab_idx == 0:
			_populate_timeline(timeline_rtl, active_filter[0])
	)

	copy_btn.pressed.connect(func() -> void:
		var dr := host.get_node_or_null("/root/DebugRecorder")
		if dr == null:
			return
		var json_text: String = dr.export_report_json()
		_upload_report_to_pastebin(host, copy_btn, json_text)
	)

	clear_btn.pressed.connect(func() -> void:
		var dr := host.get_node_or_null("/root/DebugRecorder")
		if dr != null:
			dr.clear_log()
			refresh_fn.call()
	)

	refresh_fn.call()
	ModalHelper.show_modal(host, "Flight Recorder", root, Vector2(390, 660))


static func _upload_report_to_pastebin(host: Node, copy_btn: Button, json_text: String) -> void:
	if _PASTEBIN_API_KEY.is_empty():
		DisplayServer.clipboard_set(json_text)
		_flash_copy_label(host, copy_btn, "Copied JSON (no API key)")
		return

	copy_btn.disabled = true
	copy_btn.text = "Uploading..."

	var http := HTTPRequest.new()
	http.timeout = 10.0
	host.add_child(http)

	var paste_name := "WorldOfPho Debug #%06x" % (randi() & 0xFFFFFF)
	var body := "api_dev_key=%s&api_option=paste&api_paste_private=1&api_paste_format=json&api_paste_expire_date=1M&api_paste_name=%s&api_paste_code=%s" % [
		_PASTEBIN_API_KEY.uri_encode(),
		paste_name.uri_encode(),
		json_text.uri_encode(),
	]
	var headers := PackedStringArray(["Content-Type: application/x-www-form-urlencoded"])

	http.request_completed.connect(func(result: int, response_code: int, _resp_headers: PackedStringArray, resp_body: PackedByteArray) -> void:
		http.queue_free()
		if not is_instance_valid(copy_btn):
			return
		copy_btn.disabled = false
		var resp := resp_body.get_string_from_utf8().strip_edges()
		if result == HTTPRequest.RESULT_SUCCESS and response_code == 200 and resp.begins_with("https://"):
			DisplayServer.clipboard_set(resp)
			_flash_copy_label(host, copy_btn, "Link Copied!")
		else:
			DisplayServer.clipboard_set(json_text)
			_flash_copy_label(host, copy_btn, "Copied JSON (upload failed)")
	)

	var err := http.request(_PASTEBIN_ENDPOINT, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		http.queue_free()
		copy_btn.disabled = false
		DisplayServer.clipboard_set(json_text)
		_flash_copy_label(host, copy_btn, "Copied JSON (upload failed)")


static func _flash_copy_label(host: Node, copy_btn: Button, temp_text: String) -> void:
	if not is_instance_valid(copy_btn):
		return
	copy_btn.text = temp_text
	host.get_tree().create_timer(2.0).timeout.connect(func() -> void:
		if is_instance_valid(copy_btn):
			copy_btn.text = "Copy Bug Report"
	)


static func _populate_timeline(rtl: RichTextLabel, filter_key: String) -> void:
	if not Engine.get_main_loop() or not (Engine.get_main_loop() as SceneTree).root.has_node("DebugRecorder"):
		rtl.parse_bbcode("DebugRecorder not active.")
		return

	var rec: Node = (Engine.get_main_loop() as SceneTree).root.get_node("DebugRecorder")
	var entries: Array = rec.entries
	if entries.is_empty():
		rtl.parse_bbcode("[color=%s]No events recorded yet.[/color]" % _COLOR_MUTED)
		return

	var lines: PackedStringArray = []
	# Reverse chronological: newest at the top
	for i in range(entries.size() - 1, -1, -1):
		var e: Dictionary = entries[i]
		var cat := str(e.get("cat", "info"))
		var sev := str(e.get("sev", "info"))

		if rec.is_category_hidden(cat):
			continue
		if not _matches_filter(cat, sev, filter_key):
			continue

		var color := _pick_color(e, cat, sev)
		var ts := str(e.get("t", ""))
		if "T" in ts:
			ts = ts.split("T")[1]

		var sev_badge := ""
		if sev == "error" or sev == "anomaly" or sev == "warn":
			sev_badge = "[%s] " % sev.to_upper()

		var msg := _escape_bbcode(str(e.get("msg", "")))
		var caller := _escape_bbcode(str(e.get("caller", "")))
		var scene := _escape_bbcode(str(e.get("scene", "")))

		lines.append("[color=%s][b][%s][/b] %s%s — %s[/color]" % [color, cat.to_upper(), sev_badge, ts, msg])

		var data: Variant = e.get("data", null)
		if data is Dictionary and not (data as Dictionary).is_empty():
			var details := _format_data_summary(data as Dictionary)
			if not details.is_empty():
				lines.append("[color=%s]   Detail: %s[/color]" % [_COLOR_DETAIL, _escape_bbcode(details)])

		lines.append("[color=%s]   Where: %s  |  Scene: %s[/color]" % [_COLOR_MUTED, caller, scene if not scene.is_empty() else "-"])

	if lines.is_empty():
		if not rec.hidden_categories.is_empty():
			rtl.parse_bbcode("[color=%s]No visible events match filter '%s' (some types hidden in Settings).[/color]" % [_COLOR_MUTED, filter_key])
		else:
			rtl.parse_bbcode("[color=%s]No events match filter '%s'.[/color]" % [_COLOR_MUTED, filter_key])
	else:
		rtl.parse_bbcode("\n".join(lines))


static func _format_data_summary(data: Dictionary) -> String:
	var parts: PackedStringArray = []
	for k in data.keys():
		var val: Variant = data[k]
		if str(val).is_empty():
			continue
		parts.append("%s=%s" % [str(k), str(val)])
	return ", ".join(parts)


static func _escape_bbcode(text: String) -> String:
	return text.replace("[", "(").replace("]", ")")


static func _matches_filter(cat: String, sev: String, filter_key: String) -> bool:
	match filter_key:
		"all":
			return true
		"errors":
			return sev == "error" or sev == "anomaly" or sev == "warn"
		"economy":
			return cat == "economy"
		"save":
			return cat == "save"
		"net":
			return cat == "net"
	return true


static func _pick_color(entry: Dictionary, cat: String, sev: String) -> String:
	if sev == "error" or sev == "anomaly":
		return _COLOR_ERROR
	if sev == "warn":
		return _COLOR_WARN
	if cat == "economy":
		var data: Dictionary = entry.get("data", {})
		return _COLOR_GREEN if int(data.get("delta", 0)) >= 0 else _COLOR_WARN
	if cat == "save":
		return _COLOR_GREEN
	if cat == "lifecycle":
		return _COLOR_CYAN
	return "#E8EAF0"


static func _populate_snapshot(rtl: RichTextLabel) -> void:
	if not Engine.get_main_loop() or not (Engine.get_main_loop() as SceneTree).root.has_node("DebugRecorder"):
		rtl.parse_bbcode("DebugRecorder not active.")
		return
	var rec: Node = (Engine.get_main_loop() as SceneTree).root.get_node("DebugRecorder")
	var payload: Dictionary = rec.build_report_payload()
	var state: Dictionary = payload.get("state_snapshot", {})
	var entries: Array = payload.get("entries", [])

	var err_count := 0
	var warn_count := 0
	var anomaly_count := 0
	for e in entries:
		if not (e is Dictionary):
			continue
		match str(e.get("sev", "info")):
			"error":
				err_count += 1
			"warn":
				warn_count += 1
			"anomaly":
				anomaly_count += 1

	var log_bytes := 0
	if FileAccess.file_exists(rec.STORAGE_PATH):
		log_bytes = FileAccess.get_size(rec.STORAGE_PATH)

	var lines: PackedStringArray = [
		"[b]── App & Device ──[/b]",
		"[b]App Version:[/b] %s" % _escape_bbcode(str(payload.get("app_version", ""))),
		"[b]Godot:[/b] %s" % _escape_bbcode(str(payload.get("godot_version", ""))),
		"[b]OS / Device:[/b] %s / %s" % [_escape_bbcode(str(payload.get("os", ""))), _escape_bbcode(str(payload.get("device_model", "")))],
		"[b]Current Scene:[/b] %s" % _escape_bbcode(str(payload.get("current_scene", ""))),
		"",
		"[b]── Flight Log Health ──[/b]",
		"[b]Buffered Events:[/b] %d / %d" % [int(payload.get("entry_count", 0)), int(rec.MAX_ENTRIES)],
		"[b]Disk Usage:[/b] %.1f KB / %.0f KB" % [float(log_bytes) / 1024.0, float(rec.MAX_DISK_BYTES) / 1024.0],
		"[color=%s][b]Errors:[/b] %d[/color]  |  [color=%s][b]Anomalies:[/b] %d[/color]  |  [color=%s][b]Warnings:[/b] %d[/color]" % [
			_COLOR_ERROR, err_count, _COLOR_ERROR, anomaly_count, _COLOR_WARN, warn_count
		],
		"",
		"[b]── PlayerData Snapshot ──[/b]",
		"[b]Name:[/b] %s" % _escape_bbcode(str(state.get("player_name", "-"))),
		"[b]Coins:[/b] %s" % str(state.get("coins", "-")),
		"[b]Level / Peak:[/b] %s / %s" % [str(state.get("level", "-")), str(state.get("peak_level", "-"))],
		"[b]Save File Exists:[/b] %s" % str(state.get("has_save_file", false)),
		"[b]Corruption Flag:[/b] %s" % str(state.get("corruption_detected", false)),
	]
	rtl.parse_bbcode("\n".join(lines))
