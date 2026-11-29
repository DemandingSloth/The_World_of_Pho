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

	LuckyLoot.prizes_changed.connect(_on_prizes_changed)
	LuckyLoot.refresh_prizes("claw")
	_refresh()


func _exit_tree() -> void:
	if LuckyLoot.prizes_changed.is_connected(_on_prizes_changed):
		LuckyLoot.prizes_changed.disconnect(_on_prizes_changed)


func _on_prizes_changed(machine: String) -> void:
	if machine == "claw":
		_refresh()


func _refresh() -> void:
	var stocked := LuckyLoot.stocked_prizes("claw")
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
	var res: Dictionary = await LuckyLoot.play("claw", str(target.get("id", "")), hit)
	if not is_inside_tree():
		return
	var won: bool = bool(res.get("ok", false)) and bool(res.get("won", false))
	await _canvas.lift(won)
	if not is_inside_tree():
		return

	if not res.get("ok", false):
		status.emit(str(res.get("message", "Something went wrong.")), Color(0.95, 0.45, 0.35))
	elif won:
		status.emit("🎉 You grabbed %s!" % LuckyLoot.prize_label(str(res["item_key"]), int(res["qty"])),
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
	var _belt_offset: float = 0.0
	## Claw state: cable length (0 = up), arm opening (1 open .. 0 closed).
	var _cable: float = 0.0
	var _open: float = 1.0
	var _moving := true
	## Prize currently held by the claw (shown at the claw tip).
	var _held: Dictionary = {}

	func set_prizes(list: Array) -> void:
		_prizes = list.duplicate()
		queue_redraw()

	func _process(delta: float) -> void:
		if _moving:
			_belt_offset = fposmod(_belt_offset + BELT_SPEED * delta, _cycle_len())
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

		## Prizes riding the belt.
		for i in range(_prizes.size()):
			var p: Dictionary = _prizes[i]
			if not _held.is_empty() and str(_held.get("id", "")) == str(p.get("id", "")) \
					and absf(_item_x(i) - _claw_x()) <= HIT_TOLERANCE:
				continue
			var cx := _item_x(i)
			if cx < -ITEM_SIZE or cx > w + ITEM_SIZE:
				continue
			_draw_prize(p, Vector2(cx, belt_top - ITEM_SIZE / 2.0 - 2.0))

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
		if not _held.is_empty():
			_draw_prize(_held, head + Vector2(0, 30))

	func _draw_prize(p: Dictionary, at: Vector2) -> void:
		var tex := LuckyLoot.item_texture(str(p.get("item_key", "")))
		var r := Rect2(at - Vector2(ITEM_SIZE, ITEM_SIZE) / 2.0, Vector2(ITEM_SIZE, ITEM_SIZE))
		if tex != null:
			draw_texture_rect(tex, r, false)
		else:
			draw_circle(at, ITEM_SIZE / 2.5, Color(1.0, 0.85, 0.3))
			draw_arc(at, ITEM_SIZE / 2.5, 0.0, TAU, 20, OUTLINE, 2.0)
