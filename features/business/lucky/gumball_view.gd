extends VBoxContainer
## Gumball Machine view (Lucky's Lucky Loot). Uses the hand-drawn art:
##   gumball.png (idle), gumball_frame_1..3.png (crank animation),
##   prize container.png (the jar the prize pops out in).
## Every play wins: the server picks one in-stock prize entry at random.

signal status(text: String, color: Color)

const IDLE_PATH := "res://Assets/business_district/gumball.png"
const FRAME_PATHS: Array[String] = [
	"res://Assets/business_district/gumball_frame_1.png",
	"res://Assets/business_district/gumball_frame_2.png",
	"res://Assets/business_district/gumball_frame_3.png",
]
const JAR_PATH := "res://Assets/business_district/prize container.png"
const FRAME_TIME := 0.16
const MACHINE_SIZE := Vector2(215, 300)   ## 468x654 art scaled down
## Each bauble is a mini prize container (jar art is 468x364) with the prize
## icon inside its body.
const BAUBLE_SIZE := Vector2(34, 27)
const BAUBLE_ICON_SIZE := 15.0
## Bauble spots inside the globe, normalized to the machine art (0..1).
const BAUBLE_SPOTS: Array[Vector2] = [
	Vector2(0.35, 0.24), Vector2(0.50, 0.21), Vector2(0.65, 0.24),
	Vector2(0.27, 0.34), Vector2(0.42, 0.33), Vector2(0.58, 0.33), Vector2(0.73, 0.34),
	Vector2(0.36, 0.44), Vector2(0.50, 0.45), Vector2(0.64, 0.44),
]

var _idle_tex: Texture2D
var _frames: Array[Texture2D] = []
var _machine: TextureRect
var _baubles: Control
var _play_btn: Button
var _jar_box: VBoxContainer
var _jar_icon: TextureRect
var _jar_label: Label
var _busy := false


func _ready() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 8)
	_idle_tex = _load(IDLE_PATH)
	for p in FRAME_PATHS:
		var t := _load(p)
		if t != null:
			_frames.append(t)

	var center := CenterContainer.new()
	add_child(center)
	_machine = TextureRect.new()
	_machine.texture = _idle_tex
	_machine.custom_minimum_size = MACHINE_SIZE
	_machine.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_machine.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	center.add_child(_machine)

	## Bauble overlay sits exactly on top of the machine art.
	_baubles = Control.new()
	_baubles.set_anchors_preset(Control.PRESET_FULL_RECT)
	_baubles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_machine.add_child(_baubles)

	_play_btn = Button.new()
	_play_btn.text = "🍬 Turn the Crank (1 Play Token)"
	_play_btn.custom_minimum_size = Vector2(0, 44)
	_play_btn.add_theme_font_size_override("font_size", 13)
	_play_btn.pressed.connect(_on_play)
	add_child(_play_btn)

	## Prize jar (hidden until a win).
	_jar_box = VBoxContainer.new()
	_jar_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_jar_box.visible = false
	add_child(_jar_box)
	var jar_center := CenterContainer.new()
	_jar_box.add_child(jar_center)
	var jar := TextureRect.new()
	jar.texture = _load(JAR_PATH)
	jar.custom_minimum_size = Vector2(180, 140)   ## 468x364 art scaled down
	jar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	jar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	jar_center.add_child(jar)
	_jar_icon = TextureRect.new()
	_jar_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_jar_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_jar_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	## Centered in the jar body (below the lid).
	_jar_icon.anchor_left = 0.5; _jar_icon.anchor_right = 0.5
	_jar_icon.anchor_top = 0.62; _jar_icon.anchor_bottom = 0.62
	_jar_icon.offset_left = -26; _jar_icon.offset_right = 26
	_jar_icon.offset_top = -26; _jar_icon.offset_bottom = 26
	jar.add_child(_jar_icon)
	_jar_label = Label.new()
	_jar_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_jar_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_jar_label.add_theme_font_size_override("font_size", 14)
	_jar_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	_jar_box.add_child(_jar_label)

	Business.lucky_loot.prizes_changed.connect(_on_prizes_changed)
	Business.lucky_loot.refresh_prizes("gumball")
	refresh()


func _exit_tree() -> void:
	if Business.lucky_loot.prizes_changed.is_connected(_on_prizes_changed):
		Business.lucky_loot.prizes_changed.disconnect(_on_prizes_changed)


func _on_prizes_changed(machine: String) -> void:
	if machine == "gumball":
		refresh()


## Fills the globe with baubles showing in-stock prizes, and updates the button.
func refresh() -> void:
	for c in _baubles.get_children():
		c.queue_free()
	var stocked: Array = Business.lucky_loot.stocked_prizes("gumball")
	if not _busy:
		_play_btn.disabled = stocked.is_empty()
		_play_btn.text = "Empty — waiting for a restock" if stocked.is_empty() \
			else "🍬 Turn the Crank (1 Play Token)"
	if stocked.is_empty():
		return
	var jar_tex := _jar_texture()
	for i in range(BAUBLE_SPOTS.size()):
		var p: Dictionary = stocked[i % stocked.size()]
		var spot: Vector2 = BAUBLE_SPOTS[i]
		## Mini prize container placed at the bauble spot in the globe.
		var jar := TextureRect.new()
		jar.texture = jar_tex
		jar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		jar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		jar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		jar.anchor_left = spot.x; jar.anchor_right = spot.x
		jar.anchor_top = spot.y; jar.anchor_bottom = spot.y
		var hw := BAUBLE_SIZE.x / 2.0
		var hh := BAUBLE_SIZE.y / 2.0
		jar.offset_left = -hw; jar.offset_right = hw
		jar.offset_top = -hh; jar.offset_bottom = hh
		_baubles.add_child(jar)
		## Prize icon inside the jar's body (below the lid), same spot as the
		## big win jar.
		var icon := TextureRect.new()
		icon.texture = Business.lucky_loot.item_texture(str(p["item_key"]))
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.anchor_left = 0.5; icon.anchor_right = 0.5
		icon.anchor_top = 0.62; icon.anchor_bottom = 0.62
		var ih := BAUBLE_ICON_SIZE / 2.0
		icon.offset_left = -ih; icon.offset_right = ih
		icon.offset_top = -ih; icon.offset_bottom = ih
		jar.add_child(icon)


func _on_play() -> void:
	if _busy:
		return
	_busy = true
	_play_btn.disabled = true
	_jar_box.visible = false
	status.emit("Turning the crank…", Color(0.85, 0.85, 0.8))

	## Run the crank animation while the server call is in flight (at least one
	## full cycle so it always reads as a turn).
	var done := [false]
	var result := [{}]
	_do_play(done, result)
	var cycles := 0
	while cycles < 1 or not done[0]:
		if _frames.is_empty():
			## Art missing: still yield so the loop can't spin forever.
			await get_tree().create_timer(FRAME_TIME).timeout
		for t in _frames:
			_machine.texture = t
			await get_tree().create_timer(FRAME_TIME).timeout
			if not is_inside_tree():
				return
		cycles += 1
	_machine.texture = _idle_tex

	var res: Dictionary = result[0]
	if not res.get("ok", false):
		status.emit(str(res.get("message", "Something went wrong.")), Color(0.95, 0.45, 0.35))
	elif res.get("won", false):
		_show_jar(str(res["item_key"]), int(res["qty"]))
		status.emit("You won %s!" % Business.lucky_loot.prize_label(str(res["item_key"]), int(res["qty"])),
			Color(0.5, 1.0, 0.5))
	_busy = false
	refresh()


func _do_play(done: Array, result: Array) -> void:
	result[0] = await Business.lucky_loot.play("gumball")
	done[0] = true


func _show_jar(item_key: String, qty: int) -> void:
	_jar_icon.texture = Business.lucky_loot.item_texture(item_key)
	_jar_label.text = "🎉 %s" % Business.lucky_loot.prize_label(item_key, qty)
	_jar_box.visible = true
	_jar_box.pivot_offset = _jar_box.size / 2.0
	_jar_box.scale = Vector2(0.4, 0.4)
	var tw := create_tween()
	tw.tween_property(_jar_box, "scale", Vector2.ONE, 0.35) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


var _jar_tex_cache: Texture2D = null

func _jar_texture() -> Texture2D:
	if _jar_tex_cache == null:
		_jar_tex_cache = _load(JAR_PATH)
	return _jar_tex_cache


func _load(path: String) -> Texture2D:
	return load(path) as Texture2D if ResourceLoader.exists(path) else null
