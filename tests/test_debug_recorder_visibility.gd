extends SceneTree

## Headless unit tests for DebugRecorder category visibility filtering,
## persistence, and DebugOverlay Settings tab integration.

const _DebugOverlay := preload("res://scripts/debug/debug_overlay.gd")

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _assert(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("  ✓ %s" % label)
	else:
		_failed += 1
		printerr("  ✗ %s" % label)


func _find_by_type(node: Node, type_name: String) -> Node:
	if node.get_class() == type_name:
		return node
	for child in node.get_children():
		var found := _find_by_type(child, type_name)
		if found != null:
			return found
	return null


func _find_check_buttons(node: Node, out: Array[CheckButton]) -> void:
	if node is CheckButton:
		out.append(node as CheckButton)
	for child in node.get_children():
		_find_check_buttons(child, out)


func _run() -> void:
	print("\n========================================")
	print(" DebugRecorder Visibility & Settings Tests")
	print("========================================")

	var rec: Node = root.get_node("DebugRecorder")
	var orig_hidden: Dictionary = rec.hidden_categories.duplicate()
	rec.clear_log()
	rec.hidden_categories.clear()

	# 1. Record mixed categories
	rec.record_event("lifecycle", "Scene -> MainMenu")
	rec.record_event("economy", "Coins +50 (100 -> 150)", {"delta": 50})
	rec.record_event("save", "Loaded save")
	rec.record_event("net", "Request failed", {}, "warn")

	_assert(rec.entries.size() == 4, "All 4 entries recorded initially")
	_assert(rec.get_visible_entries().size() == 4, "All 4 entries visible by default")

	# 2. Hide lifecycle
	rec.set_category_hidden("lifecycle", true)
	_assert(rec.is_category_hidden("lifecycle"), "lifecycle is marked hidden")

	var visible: Array = rec.get_visible_entries()
	_assert(visible.size() == 3, "get_visible_entries excludes lifecycle (3 left)")
	var has_lifecycle := false
	for e in visible:
		if str(e.get("cat", "")) == "lifecycle":
			has_lifecycle = true
	_assert(not has_lifecycle, "No lifecycle entry in get_visible_entries")

	# 3. Export payload & JSON exclude lifecycle
	var payload: Dictionary = rec.build_report_payload()
	_assert(int(payload.get("entry_count", -1)) == 3, "build_report_payload entry_count is 3")
	var exported_entries: Array = payload.get("entries", [])
	_assert(exported_entries.size() == 3 and str(exported_entries[0].get("cat", "")) == "net", "build_report_payload entries are newest-first")
	var json_str: String = rec.export_report_json()
	_assert(not ("Scene -> MainMenu" in json_str), "export_report_json excludes hidden lifecycle message")
	_assert("Coins +50" in json_str, "export_report_json includes visible economy message")

	# 4. Persistence round-trip (only when user:// is writable)
	rec.save_log()
	if FileAccess.file_exists(rec.STORAGE_PATH):
		rec.hidden_categories.clear()
		rec.entries.clear()
		rec._load_persisted_log()
		_assert(rec.is_category_hidden("lifecycle"), "hidden_categories persisted and reloaded")
		_assert(rec.entries.size() == 4, "raw entries still preserved on disk when hidden")
		_assert(rec.get_visible_entries().size() == 3, "lifecycle remains filtered after reload")
	else:
		print("  (skipped disk persistence check: user:// not writable in sandbox)")

	# 5. DebugOverlay Settings tab integration
	var host := Node.new()
	root.add_child(host)
	_DebugOverlay.open(host)
	await process_frame

	var tabs := _find_by_type(root, "TabContainer") as TabContainer
	_assert(tabs != null, "DebugOverlay creates a TabContainer")
	if tabs != null:
		_assert(tabs.get_tab_count() == 3, "TabContainer has 3 tabs (Timeline, Snapshot, Settings)")
		_assert(tabs.get_tab_title(2) == "Settings", "3rd tab is named Settings")

		var settings_node := tabs.get_tab_control(2)
		var buttons: Array[CheckButton] = []
		_find_check_buttons(settings_node, buttons)
		_assert(buttons.size() == rec.LOG_CATEGORIES.size(), "Settings tab has one CheckButton per category")

		var lifecycle_btn: CheckButton = null
		for b in buttons:
			if b.text == "LIFECYCLE":
				lifecycle_btn = b
				break
		_assert(lifecycle_btn != null, "LIFECYCLE toggle exists in Settings tab")
		if lifecycle_btn != null:
			_assert(not lifecycle_btn.button_pressed, "LIFECYCLE toggle reflects hidden state (unchecked)")
			lifecycle_btn.button_pressed = true
			await process_frame
			_assert(not rec.is_category_hidden("lifecycle"), "Toggling LIFECYCLE on unhides lifecycle in DebugRecorder")
			var has_lifecycle_again := false
			for e in rec.get_visible_entries():
				if str(e.get("cat", "")) == "lifecycle" and str(e.get("msg", "")) == "Scene -> MainMenu":
					has_lifecycle_again = true
					break
			_assert(has_lifecycle_again, "Lifecycle entry visible again after toggling on")

	# 6. Engine push_error caller uses GDScript backtrace instead of variant_utility.cpp
	push_error("Test error location check")
	await process_frame
	var found_caller := ""
	for e in rec.entries:
		if str(e.get("cat", "")) == "error" and str(e.get("msg", "")) == "Test error location check":
			found_caller = str(e.get("caller", ""))
			break
	_assert("test_debug_recorder_visibility.gd:" in found_caller, "push_error caller points to GDScript file (%s)" % found_caller)
	_assert(not ("variant_utility.cpp" in found_caller), "push_error caller does not report variant_utility.cpp")

	# Cleanup
	rec.hidden_categories = orig_hidden
	rec.clear_log()
	host.queue_free()

	print("\n----------------------------------------")
	print(" Passed: %d   Failed: %d" % [_passed, _failed])
	print("----------------------------------------")
	quit(0 if _failed == 0 else 1)
