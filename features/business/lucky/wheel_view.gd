extends VBoxContainer
## Wheel Spin view (Lucky's Lucky Loot). Drawn in code (no art yet):
## 12 wedges alternating prize / empty, a fixed pointer at the top. The SERVER
## picks the landing space (each equally likely); the wheel animates to it.
## Space s even -> prize slot s/2; odd -> empty. Prizes are unlimited.

signal status(text: String, color: Color)

const SPIN_TIME := 3.6
const EXTRA_TURNS := 5

var _wheel: _WheelCanvas
var _spin_btn: Button
var _busy := false
## True while waiting on the server: the wheel turns freely.
var _free_spin := false


func _process(delta: float) -> void:
	if _free_spin:
		_wheel.angle += TAU * 1.5 * delta


func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 10)

	var center := CenterContainer.new()
	add_child(center)
	_wheel = _WheelCanvas.new()
	_wheel.custom_minimum_size = Vector2(300, 300)
	center.add_child(_wheel)

	_spin_btn = Button.new()
	_spin_btn.text = "🎡 Spin (1 Play Token)"
	_spin_btn.custom_minimum_size = Vector2(0, 44)
	_spin_btn.add_theme_font_size_override("font_size", 13)
	_spin_btn.pressed.connect(_on_spin)
	add_child(_spin_btn)

	Business.lucky_loot.prizes_changed.connect(_on_prizes_changed)
	Business.lucky_loot.refresh_prizes("wheel")


func _exit_tree() -> void:
	if Business.lucky_loot.prizes_changed.is_connected(_on_prizes_changed):
		Business.lucky_loot.prizes_changed.disconnect(_on_prizes_changed)


func _on_prizes_changed(machine: String) -> void:
	if machine == "wheel":
		_wheel.refresh_icons()


func _on_spin() -> void:
	if _busy:
		return
	_busy = true
	_spin_btn.disabled = true
	status.emit("Spinning…", Color(0.85, 0.85, 0.8))

	## Spin freely (in _process) while waiting for the server's result.
	_free_spin = true
	var res: Dictionary = await Business.lucky_loot.play("wheel")
	_free_spin = false
	if not is_inside_tree():
		return
	if not res.get("ok", false):
		status.emit(str(res.get("message", "Something went wrong.")), Color(0.95, 0.45, 0.35))
		_busy = false
		_spin_btn.disabled = false
		return

	## Ease out onto the landing space (its center under the top pointer).
	var space := int(res.get("space", 0))
	var target := _wheel.angle_for_space(space)
	var cur := fposmod(_wheel.angle, TAU)
	var delta := fposmod(target - cur, TAU)
	var final_angle := _wheel.angle + delta + TAU * EXTRA_TURNS
	var tw := create_tween()
	tw.tween_property(_wheel, "angle", final_angle, SPIN_TIME) \
		.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	await tw.finished
	if not is_inside_tree():
		return
	_wheel.highlight = space
	if res.get("won", false):
		status.emit("🎉 You won %s!" % Business.lucky_loot.prize_label(str(res["item_key"]), int(res["qty"])),
			Color(0.5, 1.0, 0.5))
	else:
		status.emit("No prize this time — spin again!", Color(0.9, 0.8, 0.5))
	_busy = false
	_spin_btn.disabled = false


## ── The drawn wheel ──────────────────────────────────────────────

class _WheelCanvas extends Control:
	const PRIZE_COLORS: Array[Color] = [
		Color(0.95, 0.30, 0.30), Color(0.98, 0.70, 0.20), Color(0.35, 0.75, 0.35),
		Color(0.25, 0.55, 0.95), Color(0.70, 0.40, 0.90), Color(0.95, 0.45, 0.70),
	]
	const EMPTY_COLOR := Color(0.85, 0.85, 0.85)
	const OUTLINE := Color(0.05, 0.05, 0.05)
	const STEP := TAU / 12.0

	const ICON_SIZE := 30.0

	## Prize icons for the 6 prize slots, as TextureRect children positioned over
	## the drawn wedges (textures drawn from _draw rendered as white squares).
	var _icons: Array[TextureRect] = []

	## Wheel rotation in radians. Space 0 is centered under the pointer at 0.
	var angle: float = 0.0:
		set(v):
			angle = v
			_layout_icons()
			queue_redraw()
	## Space to outline after landing (-1 = none).
	var highlight: int = -1:
		set(v):
			highlight = v
			queue_redraw()

	## Rotation that puts space `s` under the top pointer.
	func angle_for_space(s: int) -> float:
		return fposmod(-float(s) * STEP, TAU)

	func _ready() -> void:
		for i in range(6):
			var ic := TextureRect.new()
			ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			ic.size = Vector2(ICON_SIZE, ICON_SIZE)
			add_child(ic)
			_icons.append(ic)
		resized.connect(_layout_icons)
		refresh_icons()

	## Re-reads the wheel prizes into the 6 icon nodes (call when prizes change).
	func refresh_icons() -> void:
		for slot in range(_icons.size()):
			var p: Dictionary = Business.lucky_loot.wheel_prize_for_slot(slot)
			_icons[slot].texture = null if p.is_empty() \
				else Business.lucky_loot.item_texture(str(p["item_key"]))
		_layout_icons()
		queue_redraw()

	## Center of a wedge's icon/label area.
	func _wedge_point(s: int) -> Vector2:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0 - 14.0
		var mid := angle + float(s) * STEP - PI / 2.0
		return c + Vector2(cos(mid), sin(mid)) * r * 0.66

	func _layout_icons() -> void:
		for slot in range(_icons.size()):
			var at := _wedge_point(slot * 2)   ## prize slot n sits on space 2n
			_icons[slot].position = at - Vector2(ICON_SIZE / 2.0, 18.0)

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0 - 14.0
		var font := ThemeDB.fallback_font
		for s in range(12):
			## Wedge s is centered at (angle + s*STEP), measured from straight up.
			var mid := angle + float(s) * STEP - PI / 2.0
			var a0 := mid - STEP / 2.0
			var pts := PackedVector2Array([c])
			for k in range(13):
				var a := a0 + STEP * float(k) / 12.0
				pts.append(c + Vector2(cos(a), sin(a)) * r)
			var is_prize := s % 2 == 0
			var col: Color = PRIZE_COLORS[(s / 2) % PRIZE_COLORS.size()] if is_prize else EMPTY_COLOR
			draw_colored_polygon(pts, col)
			pts.append(c)
			draw_polyline(pts, OUTLINE, 2.0, true)

			var at := c + Vector2(cos(mid), sin(mid)) * r * 0.66
			if is_prize:
				var p: Dictionary = Business.lucky_loot.wheel_prize_for_slot(s / 2)
				if p.is_empty():
					_draw_center_text(font, at, "?", 18, OUTLINE)
				else:
					## The icon itself is a TextureRect child (see _layout_icons).
					_draw_center_text(font, at + Vector2(0, 22),
						PlayerData.format_number(int(p["qty_per_win"])), 10, OUTLINE)
			else:
				## Plain "X": the built-in fallback font may not have the "✕" glyph.
				_draw_center_text(font, at, "X", 18, Color(0.45, 0.45, 0.45))

		## Rim, hub, and the fixed pointer at the top.
		draw_arc(c, r, 0.0, TAU, 96, OUTLINE, 3.0, true)
		draw_circle(c, 16.0, Color(1.0, 0.85, 0.3))
		draw_arc(c, 16.0, 0.0, TAU, 32, OUTLINE, 2.0, true)
		if highlight >= 0:
			var hm := angle + float(highlight) * STEP - PI / 2.0
			draw_arc(c, r - 3.0, hm - STEP / 2.0, hm + STEP / 2.0, 16, Color.WHITE, 5.0, true)
		var tip := Vector2(c.x, c.y - r + 10.0)
		var ptr := PackedVector2Array([tip, Vector2(c.x - 12, c.y - r - 12), Vector2(c.x + 12, c.y - r - 12)])
		draw_colored_polygon(ptr, Color(0.95, 0.2, 0.2))
		ptr.append(tip)
		draw_polyline(ptr, OUTLINE, 2.0, true)

	func _draw_center_text(font: Font, at: Vector2, text: String, fsize: int, col: Color) -> void:
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		draw_string(font, at + Vector2(-w / 2.0, fsize / 2.5), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
