extends Node
## Main scene script — thin shell that wires persistent elements together.
## Handles initial navigation, TopBar refresh on screen changes, and edge-swipe back gesture.
##
## Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 4.4, 4.5, 4.7, 11.2, 11.3, 11.4, 11.5

@onready var background: TextureRect = $Background
@onready var top_bar: TopBar = $TopBar
@onready var screen_container: Control = $ScreenContainer
@onready var navigator: ScreenNavigator = $ScreenNavigator

## How close to the screen edge (in pixels) a swipe must start to count as an edge swipe.
const EDGE_SWIPE_ZONE: float = 32.0
## Minimum inward horizontal travel (in pixels) to register as a back swipe.
const EDGE_SWIPE_MIN_DIST: float = 100.0
## Maximum vertical drift allowed — keeps accidental scrolls from triggering back.
const EDGE_SWIPE_MAX_VERTICAL: float = 36.0
## Maximum vertical-to-horizontal ratio once movement begins (rejects diagonal scrolls).
const EDGE_SWIPE_MAX_SLOPE: float = 0.4
## Movement (in pixels) before checking direction/slope, to tolerate initial touch jitter.
const EDGE_SWIPE_JITTER_PX: float = 12.0
## Maximum duration (in ms) for a swipe-back gesture — slow drags/pans won't trigger.
const EDGE_SWIPE_MAX_TIME_MS: int = 500

var _swipe_start: Vector2 = Vector2.ZERO
var _swipe_active: bool = false
var _swipe_from_left: bool = false
var _swipe_index: int = -1
var _swipe_start_ms: int = 0
var _popstate_cb: JavaScriptObject


func _ready() -> void:
	# Prevent Android system back gesture from immediately quitting the app
	get_tree().set_quit_on_go_back(false)

	# Store default background texture for restoration when screens don't override (Req 11.3)
	background.set_meta("default_texture", background.texture)

	# Wire navigator screen_changed to refresh top bar (Req 4.3, 4.4, 4.5, 4.7)
	navigator.screen_changed.connect(_on_screen_changed)
	top_bar.resized.connect(_sync_screen_container_top)
	call_deferred("_sync_screen_container_top")

	# Show the prospector report when returning from a long background idle
	# (>= 15 min), reusing the same popup as a cold start.
	if AndroidLifecycleManager.has_signal("resumed_after_idle"):
		AndroidLifecycleManager.resumed_after_idle.connect(_show_offline_prospector_popup)

	# Always start on the home screen when the app launches.
	call_deferred("_navigate_initial", "home")
	# Defer promo admin modal prefetch so it doesn't compete with initial home load.
	get_tree().create_timer(2.5).timeout.connect(func() -> void:
		var promo_admin: GDScript = load("uid://dkgbruccuy1nd") as GDScript
		if promo_admin != null:
			promo_admin.prefetch(self)
	)

	if OS.has_feature("web"):
		_setup_web_back_navigation()


func _sync_screen_container_top() -> void:
	if top_bar and screen_container:
		screen_container.offset_top = top_bar.size.y


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_try_navigate_back()


func _reset_swipe() -> void:
	_swipe_active = false
	_swipe_index = -1


func _input(event: InputEvent) -> void:
	# Edge-swipe back gesture — left or right edge swipe navigates back,
	# except on the home screen where there is nowhere to go back to.
	var current := navigator.get_current_screen()
	if current == null or current.get_screen_name() == "home":
		_reset_swipe()
		return
	## Screens with drag gameplay near the edges (e.g. the hare chase, where cuts
	## start at the side walls) opt out so a stroke isn't read as "back".
	if not current.allows_edge_swipe_back():
		_reset_swipe()
		return

	var viewport_w: float = get_viewport().get_visible_rect().size.x

	if event is InputEventScreenTouch:
		if event.pressed:
			# Cancel if a second finger touches down (multi-touch / pinch)
			if _swipe_active:
				_reset_swipe()
				return
			var x: float = event.position.x
			# Start tracking if touch begins within the edge zone on either side
			if x <= EDGE_SWIPE_ZONE or x >= viewport_w - EDGE_SWIPE_ZONE:
				_swipe_start = event.position
				_swipe_active = true
				_swipe_from_left = x <= EDGE_SWIPE_ZONE
				_swipe_index = event.index
				_swipe_start_ms = Time.get_ticks_msec()
			else:
				_reset_swipe()
		elif event.index == _swipe_index:
			_reset_swipe()

	elif event is InputEventScreenDrag and _swipe_active and event.index == _swipe_index:
		if Time.get_ticks_msec() - _swipe_start_ms > EDGE_SWIPE_MAX_TIME_MS:
			_reset_swipe()
			return

		var delta: Vector2 = event.position - _swipe_start
		var inward_dx: float = delta.x if _swipe_from_left else -delta.x
		var v_dist: float = absf(delta.y)

		# Cancel if vertical drift exceeds limit — it's a scroll, not a swipe
		if v_dist > EDGE_SWIPE_MAX_VERTICAL:
			_reset_swipe()
			return

		# Cancel if moving outward toward the screen edge
		if inward_dx < -EDGE_SWIPE_JITTER_PX:
			_reset_swipe()
			return

		# Cancel if the gesture is diagonal rather than predominantly horizontal
		if maxf(inward_dx, v_dist) > EDGE_SWIPE_JITTER_PX and v_dist > maxf(inward_dx, 0.0) * EDGE_SWIPE_MAX_SLOPE:
			_reset_swipe()
			return

		if inward_dx >= EDGE_SWIPE_MIN_DIST:
			_reset_swipe()
			get_viewport().set_input_as_handled()
			_try_navigate_back()


func _navigate_initial(start_screen: String) -> void:
	await navigator.navigate_to(start_screen)
	# Show offline prospector popup if gems were collected while away
	_show_offline_prospector_popup()


func _show_offline_prospector_popup() -> void:
	var haul: Dictionary = PlayerData.offline_prospector_haul
	if haul.is_empty():
		return

	## Build popup text
	var lines: Array = ["While you were away, your prospectors produced:"]
	var total := 0
	for gem_type in haul:
		var count: int = haul[gem_type]
		total += count
		lines.append("  • %s × %s" % [gem_type.replace("_", " ").capitalize(), PlayerData.format_number(count)])
	lines.append("\n%s gems added to inventory!" % PlayerData.format_number(total))

	## Build a custom window so we can fully control text colour
	var popup := Window.new()
	popup.title = "Prospector Report"
	popup.size = Vector2i(320, 300)
	popup.unresizable = true
	popup.always_on_top = true

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.12, 0.12, 0.18, 0.97)
	panel_style.content_margin_left = 12
	panel_style.content_margin_right = 12
	panel_style.content_margin_top = 12
	panel_style.content_margin_bottom = 16
	panel.add_theme_stylebox_override("panel", panel_style)
	popup.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)

	## Scroll the (potentially long) gem list so a big haul can't push the
	## "Nice!" button off the bottom of the fixed-size window. The scroll takes
	## all remaining height; the button stays pinned below it.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	## Deadzone lets a touch swipe anywhere on the text pan the list on mobile.
	scroll.scroll_deadzone = 16
	vbox.add_child(scroll)

	var body_lbl := Label.new()
	body_lbl.text = "\n".join(lines)
	body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_lbl.add_theme_font_size_override("font_size", 13)
	body_lbl.add_theme_color_override("font_color", Color.WHITE)
	scroll.add_child(body_lbl)

	var nice_btn := Button.new()
	nice_btn.text = "Nice!"
	nice_btn.custom_minimum_size = Vector2(120, 40)
	nice_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	nice_btn.add_theme_font_size_override("font_size", 14)
	vbox.add_child(nice_btn)

	nice_btn.pressed.connect(popup.queue_free)
	popup.close_requested.connect(popup.queue_free)

	add_child(popup)
	popup.popup_centered()
	# Already applied to inventory at startup; don't treat this haul as a new collect later
	PlayerData.offline_prospector_haul = {}


func _on_screen_changed(_screen_name: String) -> void:
	# TopBar refresh is handled by ScreenNavigator._update_top_bar() already,
	# but we ensure it's called here as well for the signal-driven path (Req 4.3)
	top_bar.refresh()


func _try_navigate_back() -> void:
	var current := navigator.get_current_screen()
	if current == null or current.get_screen_name() == "home":
		return
	if AndroidLifecycleManager.can_go_back():
		navigator.navigate_back()


func _setup_web_back_navigation() -> void:
	_popstate_cb = JavaScriptBridge.create_callback(_on_browser_back)
	var window := JavaScriptBridge.get_interface("window")
	if window != null:
		window.addEventListener("popstate", _popstate_cb)
	JavaScriptBridge.eval("history.pushState(null, '', location.href);")


func _on_browser_back(_args: Array) -> void:
	_try_navigate_back()
	if AndroidLifecycleManager.can_go_back():
		JavaScriptBridge.eval("history.pushState(null, '', location.href);")
