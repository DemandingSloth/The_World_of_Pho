class_name TouchScrollContainer
extends ScrollContainer

enum ScrollAxis { VERTICAL, HORIZONTAL }

@export var scroll_axis: ScrollAxis = ScrollAxis.VERTICAL
@export var drag_deadzone: int = 12
@export_range(1.0, 20.0, 0.5) var friction: float = 7.0
@export var max_flick_speed: float = 4000.0
@export var stop_threshold: float = 15.0

var _velocity: float = 0.0
var _is_dragging: bool = false
var _last_drag_time: float = 0.0

func _ready() -> void:
	# 1. Hide scrollbars while keeping scrolling functional
	if scroll_axis == ScrollAxis.VERTICAL:
		vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	else:
		horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	# 2. Prevent keyboard/gamepad focus navigation on the container
	focus_mode = Control.FOCUS_NONE
	follow_focus = false
	scroll_deadzone = drag_deadzone

	# 3. Automatically configure existing and newly added descendant controls
	_configure_children(self)


func _enter_tree() -> void:
	if get_tree() and not get_tree().node_added.is_connected(_on_tree_node_added):
		get_tree().node_added.connect(_on_tree_node_added)


func _exit_tree() -> void:
	if get_tree() and get_tree().node_added.is_connected(_on_tree_node_added):
		get_tree().node_added.disconnect(_on_tree_node_added)

func _process(delta: float) -> void:
	if _is_dragging or absf(_velocity) < stop_threshold:
		if not _is_dragging:
			_velocity = 0.0
		return

	# Apply momentum glide after finger release
	if scroll_axis == ScrollAxis.VERTICAL:
		var prev_scroll: int = scroll_vertical
		scroll_vertical += roundi(_velocity * delta)
		# Stop velocity if we hit the top or bottom edge
		if scroll_vertical == prev_scroll and absf(_velocity * delta) >= 1.0:
			_velocity = 0.0
	else:
		var prev_scroll: int = scroll_horizontal
		scroll_horizontal += roundi(_velocity * delta)
		# Stop velocity if we hit the left or right edge
		if scroll_horizontal == prev_scroll and absf(_velocity * delta) >= 1.0:
			_velocity = 0.0

	# Smoothly decay velocity over time
	_velocity = lerpf(_velocity, 0.0, clampf(friction * delta, 0.0, 1.0))

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			# Stop any active glide immediately when a finger touches down
			_velocity = 0.0
			_is_dragging = false
		else:
			# Zero out velocity if the player paused their finger before lifting
			var time_since_drag: float = (Time.get_ticks_msec() / 1000.0) - _last_drag_time
			if time_since_drag > 0.08:
				_velocity = 0.0
			_is_dragging = false

	elif event is InputEventScreenDrag:
		# Track drag speed only when the gesture starts inside this container
		if get_global_rect().has_point(event.position) or _is_dragging:
			_is_dragging = true
			var delta_pos: float = -event.relative.y if scroll_axis == ScrollAxis.VERTICAL else -event.relative.x
			var dt: float = maxf(get_process_delta_time(), 0.001)
			var instant_velocity: float = clampf(delta_pos / dt, -max_flick_speed, max_flick_speed)
			# Blend recent drag frames for a consistent flick speed
			_velocity = lerpf(_velocity, instant_velocity, 0.6)
			_last_drag_time = Time.get_ticks_msec() / 1000.0

func _gui_input(event: InputEvent) -> void:
	# Block mouse wheel scrolling so only touch/drag gestures move the list
	if event is InputEventMouseButton:
		if event.button_index in [
			MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN,
			MOUSE_BUTTON_WHEEL_LEFT,
			MOUSE_BUTTON_WHEEL_RIGHT
		]:
			accept_event()

func _on_tree_node_added(node: Node) -> void:
	if is_ancestor_of(node):
		_configure_control(node)


func _configure_control(node: Node) -> void:
	if node is Control:
		var ctrl := node as Control
		if ctrl is ScrollBar or ctrl is Slider:
			return
		if not (ctrl is LineEdit or ctrl is TextEdit):
			ctrl.focus_mode = Control.FOCUS_NONE
		if ctrl.mouse_filter == Control.MOUSE_FILTER_STOP:
			ctrl.mouse_filter = Control.MOUSE_FILTER_PASS


func _configure_children(node: Node) -> void:
	for child in node.get_children():
		_configure_control(child)
		_configure_children(child)
