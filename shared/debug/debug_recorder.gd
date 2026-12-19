extends Node
## Always-on, signal-only Flight Recorder for diagnosing post-update and
## in-game issues (currency drops, save fallbacks, network failures, script errors).
## Persists a compressed, size-capped ring buffer to a hidden user:// directory.

const STORAGE_DIR := "user://.sys_diag"
const STORAGE_PATH := "user://.sys_diag/fr.dat"
const MAX_ENTRIES := 250
const MAX_DISK_BYTES := 65536  # 64 KB hard cap

const LOG_CATEGORIES := [
	{"key": "lifecycle", "label": "LIFECYCLE", "desc": "Scene & screen changes, modals, session start"},
	{"key": "economy", "label": "ECONOMY", "desc": "Coin changes & anomalies"},
	{"key": "save", "label": "SAVE", "desc": "Save loads, backups & corruption"},
	{"key": "net", "label": "NET", "desc": "Network & subsystem errors"},
	{"key": "error", "label": "ERROR", "desc": "Engine errors & warnings"},
	{"key": "action", "label": "ACTION", "desc": "Cheat codes & debug actions"},
]

var entries: Array[Dictionary] = []
var hidden_categories: Dictionary = {}
var _last_version: String = ""
var _mutex := Mutex.new()
var _logger: _FlightLogger = null
var _dirty: bool = false
var _saving: bool = false
var _storage_disabled: bool = false
var _current_screen_name: String = ""


class _FlightLogger extends Logger:
	var _owner: Node

	func _init(owner: Node) -> void:
		_owner = owner

	func _log_error(
		function: String,
		file: String,
		line: int,
		code: String,
		rationale: String,
		editor_notify: bool,
		error_type: int,
		script_backtraces: Array[ScriptBacktrace]
	) -> void:
		if not is_instance_valid(_owner) or _owner.get("_saving"):
			return
		var sev := "warn" if error_type == ERROR_TYPE_WARNING else "error"
		var msg := rationale if not rationale.is_empty() else code
		var caller := _extract_caller_from_backtraces(script_backtraces)
		if caller.is_empty():
			caller = _extract_caller_from_backtraces(Engine.capture_script_backtraces(false))
		if caller.is_empty():
			caller = "%s:%d (%s)" % [file.get_file(), line, function]
		_owner.call_deferred("_record_engine_error", sev, msg, caller)

	func _extract_caller_from_backtraces(backtraces: Array[ScriptBacktrace]) -> String:
		for bt in backtraces:
			if bt == null or bt.is_empty():
				continue
			for i in range(bt.get_frame_count()):
				var f_file := bt.get_frame_file(i)
				if f_file.is_empty() or "debug_recorder.gd" in f_file:
					continue
				var f_fn := bt.get_frame_function(i)
				return "%s:%d (%s)" % [f_file.get_file(), bt.get_frame_line(i), f_fn if not f_fn.is_empty() else "?"]
		return ""

	func _log_message(_message: String, _error: bool) -> void:
		# Intentionally ignore normal print() output so console spam never
		# pollutes the flight recorder.
		pass


func _ready() -> void:
	_load_persisted_log()

	var cur_ver := _get_app_version()
	if not _last_version.is_empty() and _last_version != cur_ver:
		record_event(
			"lifecycle",
			"App updated: %s -> %s" % [_last_version, cur_ver],
			{"from": _last_version, "to": cur_ver},
			"warn"
		)
	_last_version = cur_ver

	record_event("lifecycle", "Session started (%s, %s)" % [cur_ver, OS.get_name()], {
		"os": OS.get_name(),
		"model": OS.get_model_name(),
		"version": cur_ver,
	})

	_logger = _FlightLogger.new(self)
	OS.add_logger(_logger)

	get_tree().node_added.connect(_on_tree_node_added)


func _exit_tree() -> void:
	if _logger != null:
		OS.remove_logger(_logger)
		_logger = null
	save_log()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED \
		or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
		or what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_log()


func _on_tree_node_added(node: Node) -> void:
	# Record top-level scene changes without spamming for every UI child node.
	if node == get_tree().current_scene:
		_current_screen_name = ""
		record_event("lifecycle", "Scene -> %s" % node.name, {"scene": node.scene_file_path.get_file()})


func record_screen_change(screen_name: String, is_back: bool = false) -> void:
	_current_screen_name = screen_name
	var data := {"screen": screen_name}
	if is_back:
		data["back"] = true
	record_event("lifecycle", "Screen -> %s" % screen_name, data)


func _record_engine_error(severity: String, message: String, caller: String) -> void:
	record_event("error", message, {}, severity, caller)


func record_coin_change(old_val: int, new_val: int, reason: String = "") -> void:
	var delta := new_val - old_val
	if delta == 0 and reason.is_empty():
		return

	var anomaly_reason := _get_coin_anomaly_reason(old_val, new_val, reason)
	var anomaly := not anomaly_reason.is_empty()
	var severity := "anomaly" if anomaly else "info"
	var tag_str := " [%s]" % reason if not reason.is_empty() else ""
	var sign_str := "+" if delta >= 0 else ""
	var msg := "Coins %s%d (%d -> %d)%s" % [sign_str, delta, old_val, new_val, tag_str]
	if anomaly:
		msg += " — ANOMALY: %s" % anomaly_reason

	var data := {
		"old": old_val,
		"new": new_val,
		"delta": delta,
		"reason": reason,
	}
	if anomaly:
		data["anomaly_reason"] = anomaly_reason

	record_event("economy", msg, data, severity)


func record_subsystem_error(
	subsystem: String,
	operation: String,
	error_msg: String,
	data: Dictionary = {},
	severity: String = "error"
) -> void:
	var payload := data.duplicate()
	payload["subsystem"] = subsystem
	payload["op"] = operation
	record_event("net", "[%s] %s: %s" % [subsystem, operation, error_msg], payload, severity)


func record_event(
	category: String,
	message: String,
	data: Dictionary = {},
	severity: String = "info",
	explicit_caller: String = ""
) -> void:
	var caller := explicit_caller if not explicit_caller.is_empty() else _get_caller_string()
	var scene_name := _get_current_scene_name()

	var entry := {
		"t": Time.get_datetime_string_from_system(true),
		"cat": category,
		"sev": severity,
		"msg": message,
		"caller": caller,
		"scene": scene_name,
	}
	if not data.is_empty():
		entry["data"] = data

	_mutex.lock()
	entries.append(entry)
	while entries.size() > MAX_ENTRIES:
		entries.pop_front()
	_dirty = true
	_mutex.unlock()

	# Flush immediately on critical events (unless we're already inside save_log
	# or the error came from DebugRecorder itself, which would recurse).
	if not _saving and not ("debug_recorder.gd" in caller):
		if severity == "error" or severity == "anomaly" or severity == "warn":
			call_deferred("save_log")


func _get_coin_anomaly_reason(old_val: int, new_val: int, reason: String) -> String:
	if new_val < 0:
		return "Balance went negative (%d)" % new_val
	if old_val > 1000 and new_val < int(old_val * 0.5):
		var drop_pct := int(round((1.0 - (float(new_val) / float(old_val))) * 100.0))
		return "Sudden %d%% drop (%d -> %d)" % [drop_pct, old_val, new_val]
	var r := reason.to_lower()
	if "fallback" in r or "reset" in r or "corrupt" in r:
		return "Save fallback/reset (%s)" % reason
	return ""


func _get_caller_string() -> String:
	var stack := get_stack()
	for frame in stack:
		var src: String = frame.get("source", "")
		var fn: String = frame.get("function", "")
		if src.is_empty() or "debug_recorder.gd" in src or fn == "@coins_setter":
			continue
		return "%s:%d (%s)" % [src.get_file(), frame.get("line", 0), fn if not fn.is_empty() else "?"]
	return "unknown"


func _get_current_scene_name() -> String:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return _current_screen_name
	var nav := tree.current_scene.get_node_or_null("ScreenNavigator")
	if nav != null and nav.has_method("get_current_screen_name"):
		var screen_name: String = nav.get_current_screen_name()
		if not screen_name.is_empty():
			return screen_name
	if not _current_screen_name.is_empty():
		return _current_screen_name
	return tree.current_scene.name


func _get_app_version() -> String:
	var ver := str(ProjectSettings.get_setting("application/config/version", ""))
	if ver.is_empty():
		return "dev-%s" % Engine.get_version_info().get("string", "godot")
	return ver


func is_category_hidden(category: String) -> bool:
	return bool(hidden_categories.get(category, false))


func set_category_hidden(category: String, hidden: bool) -> void:
	_mutex.lock()
	if hidden:
		hidden_categories[category] = true
	else:
		hidden_categories.erase(category)
	_dirty = true
	_mutex.unlock()
	save_log()


func get_visible_entries() -> Array[Dictionary]:
	_mutex.lock()
	var filtered: Array[Dictionary] = []
	for e in entries:
		var cat := str(e.get("cat", ""))
		if not bool(hidden_categories.get(cat, false)):
			filtered.append(e.duplicate(true))
	_mutex.unlock()
	return filtered


func build_report_payload() -> Dictionary:
	var state := {}
	var pd := get_node_or_null("/root/PlayerData")
	if pd != null:
		state = {
			"player_name": pd.get("player_name"),
			"coins": pd.get("coins"),
			"level": pd.get("level"),
			"peak_level": pd.get("peak_level"),
			"has_save_file": FileAccess.file_exists("user://player_save.cfg"),
			"corruption_detected": pd.get("corruption_detected"),
		}
	var scene_name := _get_current_scene_name()

	var entries_copy := get_visible_entries()
	entries_copy.reverse()  # Newest first, matching DebugOverlay Timeline order.

	return {
		"app_version": _get_app_version(),
		"godot_version": Engine.get_version_info().get("string", ""),
		"os": OS.get_name(),
		"device_model": OS.get_model_name(),
		"exported_at_utc": Time.get_datetime_string_from_system(true),
		"current_scene": scene_name,
		"state_snapshot": state,
		"entry_count": entries_copy.size(),
		"entries": entries_copy,
	}


func export_report_json() -> String:
	return JSON.stringify(build_report_payload(), "\t")


func clear_log() -> void:
	_mutex.lock()
	entries.clear()
	_dirty = true
	_mutex.unlock()
	save_log()


func save_log() -> void:
	if _saving or _storage_disabled:
		return
	_saving = true
	_mutex.lock()
	if not _dirty:
		_mutex.unlock()
		_saving = false
		return
	var entries_copy := entries.duplicate(true)
	var hidden_copy := hidden_categories.duplicate()
	_dirty = false
	_mutex.unlock()

	var user_dir := DirAccess.open("user://")
	if user_dir == null or user_dir.make_dir_recursive(".sys_diag") != OK:
		_storage_disabled = true
		_saving = false
		return
	var cur_ver := _get_app_version()

	# Enforce hard 64 KB disk cap by trimming oldest entries if needed.
	while true:
		var payload := {
			"last_version": cur_ver,
			"hidden_categories": hidden_copy,
			"entries": entries_copy,
		}
		var f := FileAccess.open_compressed(STORAGE_PATH, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
		if f == null:
			_saving = false
			return
		f.store_var(payload, false)
		f.close()

		var size := FileAccess.get_size(STORAGE_PATH)
		if size <= MAX_DISK_BYTES or entries_copy.size() <= 10:
			break
		var trim := maxi(1, entries_copy.size() / 4)
		entries_copy = entries_copy.slice(trim)
	_saving = false


func _load_persisted_log() -> void:
	if not FileAccess.file_exists(STORAGE_PATH):
		return
	var f := FileAccess.open_compressed(STORAGE_PATH, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	var parsed: Variant = f.get_var(false)
	f.close()
	if parsed is Dictionary:
		_last_version = str(parsed.get("last_version", ""))
		var saved_hidden: Variant = parsed.get("hidden_categories", {})
		if saved_hidden is Dictionary:
			hidden_categories.clear()
			for k in (saved_hidden as Dictionary).keys():
				if bool((saved_hidden as Dictionary)[k]):
					hidden_categories[str(k)] = true
		var loaded: Variant = parsed.get("entries", [])
		if loaded is Array:
			for item in loaded:
				if item is Dictionary:
					entries.append(item)
			while entries.size() > MAX_ENTRIES:
				entries.pop_front()
