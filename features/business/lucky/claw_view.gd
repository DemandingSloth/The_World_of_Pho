extends VBoxContainer
## Claw Machine view (Lucky's Lucky Loot). Drawn in code (no art yet).
## In-stock prizes ride a conveyor belt left -> right under a fixed claw. Tap
## DROP: the claw descends, and if a prize is under it when it reaches the belt
## it's a hit. The client reports the hit + which prize; the server charges the
## token and hands out that prize if it still has stock (a miss still costs the
## token). Stock is limited and reloaded by the admin.

signal status(text: String, color: Color)

var _canvas: _ClawCanvas
var _drop_btn: Button
var _busy := false


func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 10)

	var center := CenterContainer.new()
	add_child(center)
	_canvas = _ClawCanvas.new()
	_canvas.custom_minimum_size = Vector2(340, 300)
	center.add_child(_canvas)

	_drop_btn = Button.new()
	_drop_btn.custom_minimum_size = Vector2(0, 44)
	_drop_btn.add_theme_font_size_override("font_size", 13)
	_drop_btn.pressed.connect(_on_drop)
	add_child(_drop_btn)

	Business.lucky_loot.prizes_changed.connect(_on_prizes_changed)
	Business.lucky_loot.refresh_prizes("claw")
	_refresh()


func _exit_tree() -> void:
	if Business.lucky_loot.prizes_changed.is_connected(_on_prizes_changed):
		Business.lucky_loot.prizes_changed.disconnect(_on_prizes_changed)


func _on_prizes_changed(machine: String) -> void:
	if machine == "claw":
		_refresh()


func _refresh() -> void:
	var stocked: Array = Business.lucky_loot.stocked_prizes("claw")
	_canvas.set_prizes(stocked)
	if not _busy:
		_drop_btn.disabled = stocked.is_empty()
		_drop_btn.text = "Empty — waiting for a restock" if stocked.is_empty() \
			else "🦾 DROP (1 Play Token)"


func _on_drop() -> void:
	if _busy:
		return
	_busy = true
	_drop_btn.disabled = true
	status.emit("", Color.WHITE)

	## Descend; whatever is under the claw at the bottom is the target.
	var target: Dictionary = await _canvas.drop()
	if not is_inside_tree():
		return
	var hit := not target.is_empty()
	var res: Dictionary = await Business.lucky_loot.play("claw", str(target.get("id", "")), hit)
	if not is_inside_tree():
		return
	var won: bool = bool(res.get("ok", false)) and bool(res.get("won", false))
	## High score: consecutive claw wins (only plays that actually went through).
	if bool(res.get("ok", false)):
		Social.profiles.streak_result("claw_streak", won)
	await _canvas.lift(won)
	if not is_inside_tree():
		return

	if not res.get("ok", false):
		status.emit(str(res.get("message", "Something went wrong.")), Color(0.95, 0.45, 0.35))
	elif won:
		status.emit("🎉 You grabbed %s!" % Business.lucky_loot.prize_label(str(res["item_key"]), int(res["qty"])),
			Color(0.5, 1.0, 0.5))
	elif hit:
		status.emit("It slipped! Try again.", Color(0.9, 0.8, 0.5))
	else:
		status.emit("Missed — time the drop when a prize is under the claw.", Color(0.9, 0.8, 0.5))
	_busy = false
	_refresh()


## ── The drawn machine ────────────────────────────────────────────

class _ClawCanvas extends Control:
	const BELT_SPEED := 75.0       ## px / sec
	const ITEM_GAP := 85.0         ## px between items on the belt
	const ITEM_SIZE := 38.0
	const HIT_TOLERANCE := 20.0    ## |item center - claw x| to count as a hit
	const DROP_TIME := 0.7
	const LIFT_TIME := 0.8
	const RAIL_Y := 18.0
	const OUTLINE := Color(0.05, 0.05, 0.05)

	var _prizes: Array = []
	## One TextureRect per prize (index-aligned with _prizes) + one for the held
	## prize. Icons are real nodes (not draw_texture_rect in _draw), because
	## textures drawn from _draw rendered as blank white squares.
	var _icons: Array[TextureRect] = []
	var _held_icon: TextureRect = null
	var _belt_offset: float = 0.0
	## Claw state: cable length (0 = up), arm opening (1 open .. 0 closed).
	var _cable: float = 0.0
	var _open: float = 1.0
	var _moving := true
	## Prize currently held by the claw (shown at the claw tip).
	var _held: Dictionary = {}

	func set_prizes(list: Array) -> void:
		_prizes = list.duplicate()
		## Random belt order (the pool arrives sorted by how prizes were added).
		_prizes.shuffle()
		clip_contents = true
		for ic in _icons:
			ic.queue_free()
		_icons.clear()
		for p in _prizes:
			var ic := _make_icon(Business.lucky_loot.item_texture(str(p.get("item_key", ""))))
			add_child(ic)
			_icons.append(ic)
		if _held_icon == null:
			_held_icon = _make_icon(null)
			_held_icon.visible = false
			add_child(_held_icon)
		_layout_icons()
		queue_redraw()

	func _make_icon(tex: Texture2D) -> TextureRect:
		var ic := TextureRect.new()
		ic.texture = tex
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ic.size = Vector2(ITEM_SIZE, ITEM_SIZE)
		return ic

	## Moves the icon nodes to match the belt / claw positions.
	func _layout_icons() -> void:
		var belt_y := _belt_top() - ITEM_SIZE - 2.0
		for i in range(_icons.size()):
			var ic := _icons[i]
			var cx := _item_x(i)
			ic.position = Vector2(cx - ITEM_SIZE / 2.0, belt_y)
			var p: Dictionary = _prizes[i]
			var is_held: bool = not _held.is_empty() and str(_held.get("id", "")) == str(p.get("id", "")) \
				and absf(cx - _claw_x()) <= HIT_TOLERANCE
			ic.visible = not is_held
		if _held_icon != null:
			_held_icon.visible = not _held.is_empty()
			if _held_icon.visible:
				_held_icon.texture = Business.lucky_loot.item_texture(str(_held.get("item_key", "")))
				var head := Vector2(_claw_x(), RAIL_Y + 8 + _cable)
				_held_icon.position = head + Vector2(-ITEM_SIZE / 2.0, 30.0 - ITEM_SIZE / 2.0)

	func _process(delta: float) -> void:
		if _moving:
			_belt_offset = fposmod(_belt_offset + BELT_SPEED * delta, _cycle_len())
		_layout_icons()
		queue_redraw()

	func _belt_top() -> float:
		return size.y - 52.0

	func _claw_x() -> float:
		return size.x / 2.0

	## Distance the belt pattern repeats over: one gap per prize, at least the width.
	func _cycle_len() -> float:
		return maxf(ITEM_GAP * maxf(float(_prizes.size()), 1.0), size.x + ITEM_GAP)

	## Item i's center x on the belt right now (wraps around).
	func _item_x(i: int) -> float:
		return fposmod(float(i) * ITEM_GAP + _belt_offset, _cycle_len()) - ITEM_GAP / 2.0

	## Animates the drop. Returns the prize under the claw at the bottom ({} = miss).
	func drop() -> Dictionary:
		var full := _belt_top() - RAIL_Y - 40.0
		var tw := create_tween()
		tw.tween_property(self, "_cable", full, DROP_TIME).set_ease(Tween.EASE_IN)
		await tw.finished
		_moving = false                ## belt pauses while the claw grabs
		var target: Dictionary = {}
		for i in range(_prizes.size()):
			if absf(_item_x(i) - _claw_x()) <= HIT_TOLERANCE:
				target = _prizes[i]
				break
		var close := create_tween()
		close.tween_property(self, "_open", 0.0, 0.25)
		await close.finished
		return target

	## Lifts back up, carrying the prize if `won`, then drops it in the chute.
	func lift(won: bool) -> void:
		if won:
			## Take the grabbed item off the belt visually.
			for i in range(_prizes.size()):
				if absf(_item_x(i) - _claw_x()) <= HIT_TOLERANCE:
					_held = _prizes[i]
					break
		_moving = true
		var tw := create_tween()
		tw.tween_property(self, "_cable", 0.0, LIFT_TIME).set_ease(Tween.EASE_OUT)
		await tw.finished
		var open := create_tween()
		open.tween_property(self, "_open", 1.0, 0.25)
		await open.finished
		_held = {}

	func _draw() -> void:
		var w := size.x
		var belt_top := _belt_top()
		## Cabinet background + glass.
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.16, 0.12, 0.25))
		draw_rect(Rect2(Vector2(6, 6), size - Vector2(12, 12)), Color(0.55, 0.75, 0.95, 0.18))
		draw_rect(Rect2(Vector2.ZERO, size), OUTLINE, false, 3.0)

		## Rail.
		draw_rect(Rect2(10, RAIL_Y - 4, w - 20, 8), Color(0.6, 0.6, 0.65))
		draw_rect(Rect2(10, RAIL_Y - 4, w - 20, 8), OUTLINE, false, 2.0)

		## Conveyor belt with moving stripes + rollers.
		var belt := Rect2(8, belt_top, w - 16, 26)
		draw_rect(belt, Color(0.18, 0.18, 0.2))
		var stripe := 22.0
		var off := fposmod(_belt_offset, stripe)
		var x := belt.position.x - stripe + off
		while x < belt.end.x:
			var x0 := maxf(x, belt.position.x)
			var x1 := minf(x + 6.0, belt.end.x)
			if x1 > x0:
				draw_rect(Rect2(x0, belt_top + 3, x1 - x0, 20), Color(0.32, 0.32, 0.36))
			x += stripe
		draw_rect(belt, OUTLINE, false, 2.0)
		for rx in [belt.position.x + 12.0, belt.end.x - 12.0]:
			draw_circle(Vector2(rx, belt_top + 13), 9.0, Color(0.45, 0.45, 0.5))
			draw_arc(Vector2(rx, belt_top + 13), 9.0, 0.0, TAU, 20, OUTLINE, 2.0)

		## Prizes riding the belt are TextureRect children (see _layout_icons);
		## only draw a placeholder bauble for prizes that have no icon.
		for i in range(_prizes.size()):
			if i < _icons.size() and _icons[i].texture != null:
				continue
			var p: Dictionary = _prizes[i]
			if not _held.is_empty() and str(_held.get("id", "")) == str(p.get("id", "")) \
					and absf(_item_x(i) - _claw_x()) <= HIT_TOLERANCE:
				continue
			var cx := _item_x(i)
			if cx < -ITEM_SIZE or cx > w + ITEM_SIZE:
				continue
			_draw_placeholder(Vector2(cx, belt_top - ITEM_SIZE / 2.0 - 2.0))

		## Claw: trolley on the rail, cable, head, two arms.
		var cx2 := _claw_x()
		draw_rect(Rect2(cx2 - 16, RAIL_Y - 10, 32, 14), Color(0.95, 0.75, 0.2))
		draw_rect(Rect2(cx2 - 16, RAIL_Y - 10, 32, 14), OUTLINE, false, 2.0)
		var head := Vector2(cx2, RAIL_Y + 8 + _cable)
		draw_line(Vector2(cx2, RAIL_Y + 4), head, Color(0.75, 0.75, 0.75), 3.0)
		draw_circle(head, 9.0, Color(0.85, 0.2, 0.2))
		draw_arc(head, 9.0, 0.0, TAU, 20, OUTLINE, 2.0)
		var spread := 8.0 + 14.0 * _open
		for side in [-1.0, 1.0]:
			var elbow := head + Vector2(side * spread, 14)
			var tip := elbow + Vector2(-side * (4.0 + 6.0 * (1.0 - _open)), 16)
			draw_line(head, elbow, OUTLINE, 4.0)
			draw_line(elbow, tip, OUTLINE, 4.0)
		if not _held.is_empty() and (_held_icon == null or _held_icon.texture == null):
			_draw_placeholder(head + Vector2(0, 30))

	## Yellow bauble for a prize with no icon art.
	func _draw_placeholder(at: Vector2) -> void:
		draw_circle(at, ITEM_SIZE / 2.5, Color(1.0, 0.85, 0.3))
		draw_arc(at, ITEM_SIZE / 2.5, 0.0, TAU, 20, OUTLINE, 2.0)
