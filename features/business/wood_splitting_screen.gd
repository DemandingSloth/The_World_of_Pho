extends BaseScreen
## Carpenter's Shop — Wood Splitting (Business Extras).
## Excess deposited wood (above the player's lock level) rides a conveyor.
## SWIPE DOWN across a log to chop it with the axe: a straight swipe (within
## SPLIT_MAX_ANGLE of vertical) through the middle of the log splits it into
## Timber; a crooked or off-centre swipe shatters it and the wood is lost.
## Employees (Level 5+) split wood automatically. Everything only works while
## the shop is slotted, unless it's maxed. Rules/data live in BusinessDistrict.

const AXE_PATH := "res://Assets/business_district/axe.png"

var _info: Label
var _wood_lbl: Label
var _lock_dd: OptionButton
var _status: Label
var _canvas: _SplitCanvas
var _emp_box: VBoxContainer
var _session_timber := 0
var _session_splits := 0
var _session_misses := 0


func get_screen_name() -> String:
	return "wood_splitting"


func show_top_bar() -> bool:
	return true


## The canvas uses vertical swipes; don't let an edge swipe trigger "back".
func allows_edge_swipe_back() -> bool:
	return false


func enter(_params: Dictionary = {}) -> void:
	Business.district.accrue_carpenter_employees()
	_build_ui()
	Business.district.carpenter_updated.connect(_refresh)
	_refresh()
	## Report employee output since the last visit, then clear it.
	var unseen: int = Business.district.carpenter_emp_unseen_timber
	if unseen > 0:
		_set_status("🪓 Your employees split %s Timber while you were away." % PlayerData.format_number(unseen),
			Color(0.6, 1.0, 0.7))
		Business.district.carpenter_emp_unseen_timber = 0
		Business.district.save_data()


func exit() -> void:
	if Business.district.carpenter_updated.is_connected(_refresh):
		Business.district.carpenter_updated.disconnect(_refresh)
	for child in get_children():
		child.queue_free()


## ── Scaffold (no ScrollContainer: it would steal the vertical swipes) ────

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
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🪓 Wood Splitting"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	root.add_child(top)

	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.add_theme_font_size_override("font_size", 11)
	root.add_child(_info)

	## Lock level: only wood deposited above this level's threshold is splittable.
	var lock_row := HBoxContainer.new()
	lock_row.add_theme_constant_override("separation", 6)
	var lock_lbl := Label.new()
	lock_lbl.text = "🔒 Keep shop at:"
	lock_lbl.add_theme_font_size_override("font_size", 12)
	lock_row.add_child(lock_lbl)
	_lock_dd = OptionButton.new()
	_lock_dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lock_dd.custom_minimum_size = Vector2(0, 40)
	_lock_dd.item_selected.connect(func(i: int):
		Business.district.set_carpenter_lock_level(_lock_dd.get_item_id(i)))
	lock_row.add_child(_lock_dd)
	root.add_child(lock_row)

	_wood_lbl = Label.new()
	_wood_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_wood_lbl.add_theme_font_size_override("font_size", 12)
	_wood_lbl.add_theme_color_override("font_color", Color(0.95, 0.8, 0.55))
	root.add_child(_wood_lbl)

	_canvas = _SplitCanvas.new()
	_canvas.custom_minimum_size = Vector2(0, 280)
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.axe_texture = load(AXE_PATH) if ResourceLoader.exists(AXE_PATH) else null
	_canvas.chopped.connect(_on_chopped)
	root.add_child(_canvas)

	var hint := Label.new()
	hint.text = "Swipe straight down through the middle of a log to split it. Crooked swings shatter the wood!"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8))
	root.add_child(hint)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 12)
	root.add_child(_status)

	_emp_box = VBoxContainer.new()
	_emp_box.add_theme_constant_override("separation", 4)
	root.add_child(_emp_box)


## ── State → UI ───────────────────────────────────────────────────

func _refresh() -> void:
	if not is_instance_valid(_info):
		return
	var lvl: int = Business.district.carpenter_level()
	var usable: bool = Business.district.carpenter_usable()
	var lines: Array[String] = []
	if not Business.district.carpenter_splitting_unlocked():
		lines.append("Deposit wood or sticks into the Carpenter's Shop to reach Level 1 and unlock wood splitting.")
	else:
		lines.append("Carpenter's Shop Level %d  •  %d Timber per clean split" % [
			lvl, Business.district.carpenter_timber_per_wood()])
		if not usable:
			lines.append("⚠ Put the Carpenter's Shop in a district slot (or max it) to split wood.")
	_info.text = "\n".join(lines)

	## Lock choices: 0 (no lock) .. current level.
	_lock_dd.clear()
	_lock_dd.add_item("No lock (split all deposited wood)", 0)
	for l in range(1, lvl + 1):
		_lock_dd.add_item("Level %d" % l, l)
	var cur: int = Business.district.carpenter_lock_level()
	for i in range(_lock_dd.item_count):
		if _lock_dd.get_item_id(i) == cur:
			_lock_dd.select(i)

	var wood: int = Business.district.carpenter_splittable_wood()
	_wood_lbl.text = "🪵 Wood ready to split: %s   •   This session: %s Timber (%s split / %s shattered)" % [
		PlayerData.format_number(wood), PlayerData.format_number(_session_timber),
		PlayerData.format_number(_session_splits), PlayerData.format_number(_session_misses)]
	_canvas.active = usable and Business.district.carpenter_splitting_unlocked()
	_canvas.speed = 45.0 + 5.0 * float(lvl)   ## conveyor speeds up with level
	_rebuild_employees()


func _rebuild_employees() -> void:
	for c in _emp_box.get_children():
		c.queue_free()
	var hdr := Label.new()
	hdr.add_theme_font_size_override("font_size", 13)
	hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_emp_box.add_child(hdr)
	if not Business.district.carpenter_employees_unlocked():
		hdr.text = "👷 Employees unlock at Level 5"
		return
	var n: int = Business.district.carpenter_employees
	hdr.text = "👷 Employees: %d / %d" % [n, Business.district.CARPENTER_EMPLOYEE_MAX]
	var rate := Label.new()
	rate.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rate.add_theme_font_size_override("font_size", 11)
	rate.text = "Each splits %d wood/hour (never misses, up to 24h while you're away) at %d Timber per wood. Crew total: %s wood/hour." % [
		int(Business.district.CARPENTER_EMPLOYEE_WOOD_PER_HOUR), Business.district.carpenter_timber_per_wood(),
		PlayerData.format_number(int(n * Business.district.CARPENTER_EMPLOYEE_WOOD_PER_HOUR))]
	_emp_box.add_child(rate)
	if n < Business.district.CARPENTER_EMPLOYEE_MAX:
		var hire := Button.new()
		hire.text = "Hire an employee (%s coins)" % PlayerData.format_number(Business.district.carpenter_employee_cost())
		hire.custom_minimum_size = Vector2(0, 42)
		hire.disabled = PlayerData.coins < Business.district.carpenter_employee_cost()
		hire.pressed.connect(func():
			var res: Dictionary = Business.district.hire_carpenter_employee()
			if res.get("ok", false):
				_set_status("👷 Hired! They'll start splitting right away.", Color(0.5, 1.0, 0.5))
			else:
				_set_status(str(res.get("message", "Couldn't hire.")), Color(0.95, 0.45, 0.35))
			_refresh())
		_emp_box.add_child(hire)


## ── Chop result (from the canvas) ────────────────────────────────

## Called once per swipe that hit a log. Takes 1 wood; a clean split pays timber.
## Returns true if wood was available (so the canvas plays the split/shatter).
func _on_chopped(clean: bool, ok_holder: Array) -> void:
	var took: int = Business.district.carpenter_take_wood(1)
	ok_holder[0] = took > 0
	if took <= 0:
		_set_status("No more wood above your lock level.", Color(0.9, 0.8, 0.5))
		_refresh()
		return
	if clean:
		var t: int = Business.district.carpenter_timber_per_wood()
		PlayerData.add_item("timber", t)
		_session_timber += t
		_session_splits += 1
		Social.profiles.record_best("timber_session", _session_timber)
		Social.profiles.streak_result("clean_split_streak", true)
		_set_status("🪓 Clean split! +%s Timber" % PlayerData.format_number(t), Color(0.5, 1.0, 0.5))
	else:
		_session_misses += 1
		Social.profiles.streak_result("clean_split_streak", false)
		_set_status("💥 Too crooked — the log shattered.", Color(0.95, 0.55, 0.35))
	_refresh()


func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)


## ── The conveyor + swipe canvas ──────────────────────────────────

class _SplitCanvas extends Control:
	## (clean: bool, ok_holder: Array) — the screen sets ok_holder[0] = true if
	## wood was taken; otherwise the log just vanishes.
	signal chopped(clean: bool, ok_holder: Array)

	const LOG_W := 62.0
	const LOG_H := 68.0                ## art aspect 500x554
	const LOG_GAP := 150.0
	const SPLIT_MAX_ANGLE := 8.0       ## degrees from vertical
	const SPLIT_CENTER_TOL := 0.18     ## |offset| / LOG_W
	const MIN_SWIPE := 45.0
	const OUTLINE := Color(0.05, 0.05, 0.05)

	var active := false
	var speed := 60.0
	var axe_texture: Texture2D = null

	## Each: { node: TextureRect, x: float (centre), state: "whole"|"split"|"shattered", t: float }
	var _logs: Array = []
	var _belt_offset := 0.0
	var _press := Vector2.ZERO
	var _pressing := false
	var _axe: TextureRect = null

	func _ready() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_STOP
		_axe = TextureRect.new()
		_axe.texture = axe_texture
		_axe.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_axe.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_axe.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_axe.size = Vector2(44, 78)
		_axe.pivot_offset = Vector2(22, 39)
		_axe.visible = false
		add_child(_axe)

	func _belt_top() -> float:
		return size.y - 58.0

	func _log_top() -> float:
		return _belt_top() - LOG_H + 6.0

	func _whole_on_belt() -> int:
		var n := 0
		for l in _logs:
			if str(l["state"]) == "whole":
				n += 1
		return n

	func _process(delta: float) -> void:
		if active:
			_belt_offset = fposmod(_belt_offset + speed * delta, 24.0)
		## Move / age logs.
		for i in range(_logs.size() - 1, -1, -1):
			var l: Dictionary = _logs[i]
			var node: TextureRect = l["node"]
			if str(l["state"]) == "whole":
				if active:
					l["x"] = float(l["x"]) + speed * delta
				if float(l["x"]) - LOG_W / 2.0 > size.x:
					node.queue_free()          ## rode off unchopped: wood stays deposited
					_logs.remove_at(i)
					continue
			else:
				l["t"] = float(l["t"]) + delta
				node.modulate.a = clampf(1.0 - (float(l["t"]) - 0.5) / 0.4, 0.0, 1.0)
				if float(l["t"]) > 0.9:
					node.queue_free()
					_logs.remove_at(i)
					continue
			node.position = Vector2(float(l["x"]) - LOG_W / 2.0, _log_top())
		## Spawn a new log when there's room and wood to back it.
		if active and _whole_on_belt() < Business.district.carpenter_splittable_wood():
			var leftmost := INF
			for l in _logs:
				leftmost = minf(leftmost, float(l["x"]))
			if _logs.is_empty() or leftmost > LOG_GAP - LOG_W:
				_spawn_log()
		queue_redraw()

	func _spawn_log() -> void:
		var node := TextureRect.new()
		node.texture = OreSprites.get_log_frame(0)
		node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
		node.size = Vector2(LOG_W, LOG_H)
		add_child(node)
		move_child(node, 0)   ## under the axe
		_logs.append({"node": node, "x": -LOG_W / 2.0, "state": "whole", "t": 0.0})

	## ── Swipe input (mouse events; touch is emulated as mouse) ──
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_press = event.position
				_pressing = true
			elif _pressing:
				_pressing = false
				_on_swipe(_press, event.position)
			accept_event()
		elif event is InputEventMouseMotion and _pressing:
			accept_event()

	func _on_swipe(a: Vector2, b: Vector2) -> void:
		if not active:
			return
		var d := b - a
		if d.length() < MIN_SWIPE or d.y <= 0.0:
			return   ## too short, or not a downward swing
		var angle := rad_to_deg(atan2(absf(d.x), d.y))   ## 0 = straight down
		var mid_x := (a.x + b.x) / 2.0
		var top_y := minf(a.y, b.y)
		var bot_y := maxf(a.y, b.y)
		## The log under the swipe (swipe must reach down into it).
		var best := -1
		var best_dist := INF
		for i in range(_logs.size()):
			var l: Dictionary = _logs[i]
			if str(l["state"]) != "whole":
				continue
			var dist := absf(mid_x - float(l["x"]))
			if dist <= LOG_W * 0.75 and bot_y >= _log_top() + 8.0 and top_y <= _belt_top() and dist < best_dist:
				best = i
				best_dist = dist
		_swing_axe(Vector2(mid_x, _log_top()), signf(d.x) * deg_to_rad(angle))
		if best < 0:
			return
		var hit_log: Dictionary = _logs[best]
		var clean: bool = angle <= SPLIT_MAX_ANGLE and best_dist / LOG_W <= SPLIT_CENTER_TOL
		var ok := [false]
		chopped.emit(clean, ok)
		var node: TextureRect = hit_log["node"]
		if not ok[0]:
			node.queue_free()
			_logs.remove_at(best)
			return
		hit_log["state"] = "split" if clean else "shattered"
		hit_log["t"] = 0.0
		node.texture = OreSprites.get_log_frame(1 if clean else 2)

	## Quick downward chop of the axe sprite at the swipe, tilted with the swing.
	func _swing_axe(hit: Vector2, tilt: float) -> void:
		if _axe == null or _axe.texture == null:
			return
		_axe.visible = true
		_axe.modulate.a = 1.0
		## Head-down chop: rotate the axe (head at top in the art) by 180° + tilt.
		_axe.rotation = PI - tilt
		_axe.position = Vector2(hit.x - 22.0, hit.y - 120.0)
		var tw := create_tween()
		tw.tween_property(_axe, "position", Vector2(hit.x - 22.0, hit.y - 30.0), 0.09)
		tw.tween_property(_axe, "modulate:a", 0.0, 0.25)
		tw.tween_callback(func(): _axe.visible = false)

	func _draw() -> void:
		var w := size.x
		var belt_top := _belt_top()
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.16, 0.12, 0.09))
		draw_rect(Rect2(Vector2.ZERO, size), OUTLINE, false, 3.0)
		## Conveyor belt with moving stripes + rollers.
		var belt := Rect2(6, belt_top, w - 12, 26)
		draw_rect(belt, Color(0.2, 0.2, 0.22))
		var x := belt.position.x - 24.0 + _belt_offset
		while x < belt.end.x:
			var x0 := maxf(x, belt.position.x)
			var x1 := minf(x + 8.0, belt.end.x)
			if x1 > x0:
				draw_rect(Rect2(x0, belt_top + 3, x1 - x0, 20), Color(0.34, 0.34, 0.38))
			x += 24.0
		draw_rect(belt, OUTLINE, false, 2.0)
		for rx in [belt.position.x + 12.0, belt.end.x - 12.0]:
			draw_circle(Vector2(rx, belt_top + 13), 9.0, Color(0.45, 0.45, 0.5))
			draw_arc(Vector2(rx, belt_top + 13), 9.0, 0.0, TAU, 20, OUTLINE, 2.0)
		if not active:
			var font := ThemeDB.fallback_font
			var msg := "Conveyor stopped"
			var tw := font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
			draw_string(font, Vector2((w - tw) / 2.0, belt_top / 2.0), msg,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.8, 0.8, 0.8))
