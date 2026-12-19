extends BaseScreen
## Lemonaid Stand extra — Fruit Catch (Business Extras).
## Lemons and watermelons fall from the top; move the basket (swipe / drag, or
## the ← → / A D keys on PC) to catch them. Miss too many in total and the game
## ends. Every N lemons + N watermelons caught make 1 Citrus Melon Lemonade
## recipe. Leftover fruit doesn't carry over.
## Needs the Lemonaid Stand at Level 1+ and slotted (or maxed).
##
## Lemonaid Stand level perks (scattered across the 15 levels):
##   Fruit per recipe (of each): 10 · L4 9 · L7 8 · L10 7 · L13 6 · L15 5
##   Misses allowed (total):     3 · L5 4 · L10 5 · L15 6
##   Basket width:               normal · L3 +15% · L8 +30% · L12 +50%
##   Golden lemon (worth 5 lemons + 5 watermelons): L6 3% · L11 5% · L14 8% of fruit

const SHOP_ID := "lemonaid"
const RECIPE_ID := "citrus_melon_lemonade"
const GOLDEN_WORTH := 5


static func level() -> int:
	return Business.district.get_level(SHOP_ID)

## Lemons (and watermelons) needed per recipe at a level.
static func per_recipe(lvl: int = -1) -> int:
	if lvl < 0: lvl = level()
	if lvl >= 15: return 5
	if lvl >= 13: return 6
	if lvl >= 10: return 7
	if lvl >= 7: return 8
	if lvl >= 4: return 9
	return 10

static func misses_allowed(lvl: int = -1) -> int:
	if lvl < 0: lvl = level()
	return 3 + (1 if lvl >= 5 else 0) + (1 if lvl >= 10 else 0) + (1 if lvl >= 15 else 0)

static func basket_mult(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	if lvl >= 12: return 1.5
	if lvl >= 8: return 1.3
	if lvl >= 3: return 1.15
	return 1.0

## Chance each falling fruit is a golden lemon.
static func golden_chance(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	if lvl >= 14: return 0.08
	if lvl >= 11: return 0.05
	if lvl >= 6: return 0.03
	return 0.0

var _canvas: _CatchCanvas
var _hud: Label
var _status: Label
var _start_btn: Button
var _info: Label


func get_screen_name() -> String:
	return "fruit_catch"


func show_top_bar() -> bool:
	return true


## Fruit Catch uses horizontal swipes to move the basket; don't let an edge
## swipe trigger "back".
func allows_edge_swipe_back() -> bool:
	return false


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	_show_ready()


func exit() -> void:
	for child in get_children():
		child.queue_free()


static func unlocked() -> bool:
	return Business.district.get_level(SHOP_ID) >= 1

static func playable() -> bool:
	return unlocked() and Business.district.is_bonus_active(SHOP_ID)


func _build_ui() -> void:
	var bg := PanelContainer.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.08, 0.08, 0.12, 0.92)
	bs.set_corner_radius_all(6)
	bs.content_margin_left = 8; bs.content_margin_right = 8
	bs.content_margin_top = 6; bs.content_margin_bottom = 6
	bg.add_theme_stylebox_override("panel", bs)
	var th := Theme.new()
	th.set_color("font_color", "Label", Color(0.92, 0.92, 0.92))
	bg.theme = th
	add_child(bg)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	bg.add_child(col)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🍋 Fruit Catch"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	col.add_child(top)

	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.add_theme_font_size_override("font_size", 11)
	col.add_child(_info)

	_hud = Label.new()
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hud.add_theme_font_size_override("font_size", 13)
	_hud.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	col.add_child(_hud)

	_canvas = _CatchCanvas.new()
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.custom_minimum_size = Vector2(0, 300)
	_canvas.changed.connect(_update_hud)
	_canvas.game_over.connect(_on_game_over)
	col.add_child(_canvas)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 12)
	col.add_child(_status)

	_start_btn = Button.new()
	_start_btn.custom_minimum_size = Vector2(0, 48)
	_start_btn.add_theme_font_size_override("font_size", 14)
	_start_btn.pressed.connect(_on_start)
	col.add_child(_start_btn)


func _show_ready() -> void:
	var lines: Array[String] = ["Lemonaid Stand Level %d" % Business.district.get_level(SHOP_ID)]
	if not unlocked():
		lines.append("Deposit lemons into the Lemonaid Stand to reach Level 1 and unlock Fruit Catch.")
	elif not playable():
		lines.append("⚠ Put the Lemonaid Stand in a district slot (or max it) to play.")
	lines.append("Swipe (or ← → on PC) to move the basket. Miss %d in total and it's over. Every %d lemons + %d watermelons = 1 Citrus Melon Lemonade recipe." % [
		misses_allowed(), per_recipe(), per_recipe()])
	var perks: Array[String] = []
	if basket_mult() > 1.0:
		perks.append("basket +%d%%" % int(round((basket_mult() - 1.0) * 100.0)))
	if golden_chance() > 0.0:
		perks.append("✨ golden lemons (%d%%, worth %d of each)" % [int(round(golden_chance() * 100.0)), GOLDEN_WORTH])
	if not perks.is_empty():
		lines.append("Level perks: " + ", ".join(perks) + ".")
	_info.text = "\n".join(lines)
	_start_btn.text = "▶ Start"
	_start_btn.disabled = not playable()
	_update_hud()


func _on_start() -> void:
	if not playable():
		return
	_status.text = ""
	_start_btn.disabled = true
	_start_btn.text = "Catch!"
	_canvas.start(misses_allowed(), basket_mult(), golden_chance(), GOLDEN_WORTH)


func _update_hud() -> void:
	if not is_instance_valid(_hud):
		return
	var l := _canvas.lemons
	var w := _canvas.melons
	_hud.text = "🍋 %s   🍉 %s   →   %d recipe%s   •   Misses: %d/%d" % [
		PlayerData.format_number(l), PlayerData.format_number(w), _recipes_for(l, w),
		"" if _recipes_for(l, w) == 1 else "s", _canvas.misses, misses_allowed()]


static func _recipes_for(lemons: int, melons: int) -> int:
	return mini(lemons, melons) / per_recipe()


func _on_game_over() -> void:
	var l := _canvas.lemons
	var w := _canvas.melons
	var n := _recipes_for(l, w)
	if get_node_or_null("/root/Social") != null:
		Social.profiles.record_best("fruit_catch", l + w)
	if n > 0:
		PlayerData.add_recipe(RECIPE_ID, n)
		_status.text = "🍹 Game over! You caught %s lemons and %s watermelons%s: +%d Citrus Melon Lemonade recipe%s." % [
			PlayerData.format_number(l), PlayerData.format_number(w),
			(" (incl. %d ✨ golden)" % _canvas.golden_caught) if _canvas.golden_caught > 0 else "",
			n, "" if n == 1 else "s"]
		_status.add_theme_color_override("font_color", Color(0.5, 1.0, 0.5))
	else:
		_status.text = "Game over! You caught %s lemons and %s watermelons. Catch %d of each for a recipe." % [
			PlayerData.format_number(l), PlayerData.format_number(w), per_recipe()]
		_status.add_theme_color_override("font_color", Color(0.9, 0.8, 0.5))
	_start_btn.text = "▶ Play again"
	_start_btn.disabled = not playable()


## ── The play field ───────────────────────────────────────────────

class _CatchCanvas extends Control:
	signal changed
	signal game_over

	const LEMON_FALLING_PATH := "res://Assets/Plants/lemon_falling.png"
	const FRUIT_PX := 42.0
	const BASKET_W := 96.0
	const BASKET_H := 44.0
	const KEY_SPEED := 520.0        ## px/sec with arrow keys
	const START_FALL := 170.0       ## px/sec
	const MAX_FALL := 620.0
	const FALL_PER_CATCH := 5.0
	const START_SPAWN := 1.15       ## seconds between fruit
	const MIN_SPAWN := 0.38
	const SPAWN_PER_CATCH := 0.012

	var lemons := 0
	var melons := 0
	var misses := 0
	var running := false
	var _misses_allowed := 3
	var _basket_w := BASKET_W
	var _golden_chance := 0.0
	var _golden_worth := 5
	var _catches := 0               ## fruit caught (a golden lemon is 1 catch)
	var golden_caught := 0
	var _basket_x := 0.0
	var _fruits: Array = []         ## [{node: TextureRect, kind: "lemon"/"melon", y: float}]
	var _spawn_left := 0.0
	var _tex_lemon: Texture2D
	var _tex_melon: Texture2D

	func _ready() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_STOP
		focus_mode = Control.FOCUS_ALL
		## Falling lemon has its own sprite (also used, tinted, for golden
		## lemons); fall back to the orchard fruit icon if the file is missing.
		if ResourceLoader.exists(LEMON_FALLING_PATH):
			_tex_lemon = load(LEMON_FALLING_PATH) as Texture2D
		if _tex_lemon == null:
			_tex_lemon = ItemKeyRegistry.get_texture("fruit:lemon")
		_tex_melon = ItemKeyRegistry.get_texture("crop:watermelon")
		resized.connect(func():
			_basket_x = clampf(_basket_x if _basket_x > 0.0 else size.x / 2.0, _basket_w / 2.0, maxf(_basket_w / 2.0, size.x - _basket_w / 2.0))
			queue_redraw())

	func start(misses_allowed: int = 3, basket_mult: float = 1.0, golden_chance: float = 0.0, golden_worth: int = 5) -> void:
		_misses_allowed = maxi(1, misses_allowed)
		_basket_w = BASKET_W * maxf(1.0, basket_mult)
		_golden_chance = clampf(golden_chance, 0.0, 1.0)
		_golden_worth = maxi(1, golden_worth)
		_catches = 0
		golden_caught = 0
		for f in _fruits:
			(f["node"] as Node).queue_free()
		_fruits.clear()
		lemons = 0
		melons = 0
		misses = 0
		_basket_x = size.x / 2.0
		_spawn_left = 0.4
		running = true
		grab_focus()
		changed.emit()
		queue_redraw()

	func _caught() -> int:
		return _catches

	func _fall_speed() -> float:
		return minf(MAX_FALL, START_FALL + FALL_PER_CATCH * _caught())

	func _spawn_gap() -> float:
		return maxf(MIN_SPAWN, START_SPAWN - SPAWN_PER_CATCH * _caught())

	func _basket_top() -> float:
		return size.y - BASKET_H - 6.0

	func _spawn() -> void:
		var kind := "lemon" if randf() < 0.5 else "melon"
		if _golden_chance > 0.0 and randf() < _golden_chance:
			kind = "golden"
		var ic := TextureRect.new()
		ic.texture = _tex_melon if kind == "melon" else _tex_lemon
		if kind == "golden":
			ic.modulate = Color(1.6, 1.35, 0.35)   ## shiny gold lemon
			ic.pivot_offset = Vector2(FRUIT_PX / 2.0, FRUIT_PX / 2.0)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ic.size = Vector2(FRUIT_PX, FRUIT_PX)
		var x := randf_range(FRUIT_PX / 2.0, maxf(FRUIT_PX / 2.0, size.x - FRUIT_PX / 2.0))
		ic.position = Vector2(x - FRUIT_PX / 2.0, -FRUIT_PX)
		add_child(ic)
		_fruits.append({"node": ic, "kind": kind, "y": -FRUIT_PX})

	func _process(delta: float) -> void:
		if not running:
			return
		## Keyboard (PC).
		var dir := 0.0
		if Input.is_physical_key_pressed(KEY_LEFT) or Input.is_physical_key_pressed(KEY_A):
			dir -= 1.0
		if Input.is_physical_key_pressed(KEY_RIGHT) or Input.is_physical_key_pressed(KEY_D):
			dir += 1.0
		if dir != 0.0:
			_move_basket(dir * KEY_SPEED * delta)

		_spawn_left -= delta
		if _spawn_left <= 0.0:
			_spawn()
			_spawn_left = _spawn_gap()

		var speed := _fall_speed()
		var top := _basket_top()
		var bl := _basket_x - _basket_w / 2.0
		var br := _basket_x + _basket_w / 2.0
		for i in range(_fruits.size() - 1, -1, -1):
			var f: Dictionary = _fruits[i]
			var prev_y: float = f["y"]
			var y: float = prev_y + speed * delta
			f["y"] = y
			var node: TextureRect = f["node"]
			node.position.y = y
			if str(f["kind"]) == "golden":
				node.rotation = sin(y * 0.05) * 0.3   ## golden lemons wobble
			var cx := node.position.x + FRUIT_PX / 2.0
			## Caught: the fruit's bottom crosses the basket rim while over it.
			if prev_y + FRUIT_PX < top + 8.0 and y + FRUIT_PX >= top + 8.0 and cx >= bl and cx <= br:
				match str(f["kind"]):
					"lemon":
						lemons += 1
					"melon":
						melons += 1
					"golden":
						lemons += _golden_worth
						melons += _golden_worth
						golden_caught += 1
				_catches += 1
				node.queue_free()
				_fruits.remove_at(i)
				changed.emit()
				continue
			## Missed: hit the ground.
			if y >= size.y:
				misses += 1
				node.queue_free()
				_fruits.remove_at(i)
				changed.emit()
				if misses >= _misses_allowed:
					_end()
					return
		queue_redraw()

	func _end() -> void:
		running = false
		for f in _fruits:
			(f["node"] as Node).queue_free()
		_fruits.clear()
		queue_redraw()
		game_over.emit()

	func _move_basket(dx: float) -> void:
		_basket_x = clampf(_basket_x + dx, _basket_w / 2.0, maxf(_basket_w / 2.0, size.x - _basket_w / 2.0))

	## Swipe / drag moves the basket with your finger (or mouse).
	func _gui_input(event: InputEvent) -> void:
		if not running:
			return
		if event is InputEventScreenDrag:
			_move_basket((event as InputEventScreenDrag).relative.x)
			accept_event()
		elif event is InputEventMouseMotion and ((event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			_move_basket((event as InputEventMouseMotion).relative.x)
			accept_event()

	func _draw() -> void:
		## Sky + ground.
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.45, 0.72, 0.95))
		draw_rect(Rect2(0, size.y - 6.0, size.x, 6.0), Color(0.35, 0.6, 0.25))
		## Basket: trapezoid body, rim and a woven pattern (generated, no sprite).
		var top := _basket_top()
		var l := _basket_x - _basket_w / 2.0
		var r := _basket_x + _basket_w / 2.0
		var inset := 12.0
		var body := PackedVector2Array([Vector2(l, top), Vector2(r, top),
			Vector2(r - inset, top + BASKET_H), Vector2(l + inset, top + BASKET_H)])
		draw_colored_polygon(body, Color(0.62, 0.40, 0.18))
		for k in range(1, 4):
			var yy := top + BASKET_H * k / 4.0
			var t := float(k) / 4.0
			draw_line(Vector2(l + inset * t, yy), Vector2(r - inset * t, yy), Color(0.45, 0.27, 0.10), 2.0)
		for k in range(1, 6):
			var xt := float(k) / 6.0
			draw_line(Vector2(lerpf(l, r, xt), top), Vector2(lerpf(l + inset, r - inset, xt), top + BASKET_H),
				Color(0.45, 0.27, 0.10), 2.0)
		draw_rect(Rect2(l - 3.0, top - 5.0, _basket_w + 6.0, 7.0), Color(0.75, 0.52, 0.26))
		draw_polyline(PackedVector2Array([Vector2(l, top), Vector2(l + inset, top + BASKET_H),
			Vector2(r - inset, top + BASKET_H), Vector2(r, top)]), Color(0.25, 0.14, 0.05), 2.0)
		if not running:
			var font := get_theme_default_font()
			var msg := "Tap ▶ Start below"
			var w := font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
			draw_string(font, Vector2((size.x - w) / 2.0, size.y / 2.0), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.9))
