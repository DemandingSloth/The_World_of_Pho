class_name ModalHelper
extends RefCounted
## Reusable, touch-friendly modal overlay helper.
## Replaces Window.new() popups with a styled CanvasLayer + dimmed backdrop
## that scales cleanly on mobile, supports tap-outside-to-close, and animates smoothly.

static var _open_modals: Array[CanvasLayer] = []


## Shows a modal dialog with the given title and content Control.
## Returns the CanvasLayer hosting the modal (call queue_free() or close_modal() to dismiss).
static func show_modal(
	parent: Node,
	title: String,
	content: Control,
	size: Vector2 = Vector2(380, 540),
	close_on_backdrop: bool = true
) -> CanvasLayer:
	var layer := CanvasLayer.new()
	layer.layer = 100 + _open_modals.size()
	if title != "Flight Recorder" and parent != null and parent.has_node("/root/DebugRecorder"):
		parent.get_node("/root/DebugRecorder").record_event("lifecycle", "Opened modal: %s" % title)

	# Dimmed backdrop
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.0, 0.0, 0.0, 0.0)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(backdrop)

	# Centering wrapper
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(center)

	# Styled modal card
	var panel := PanelContainer.new()
	panel.custom_minimum_size = size
	panel.pivot_offset = size * 0.5
	panel.modulate.a = 0.0
	panel.scale = Vector2(0.94, 0.94)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.14, 0.18, 0.98)
	style.border_color = Color(0.32, 0.35, 0.44, 0.9)
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	style.shadow_size = 14
	panel.add_theme_stylebox_override("panel", style)

	var modal_theme := Theme.new()
	var light_text := Color(0.94, 0.94, 0.96, 1.0)
	var muted_text := Color(0.68, 0.70, 0.76, 1.0)
	for ctrl_type in ["Label", "Button", "CheckBox", "LineEdit", "TextEdit"]:
		modal_theme.set_color("font_color", ctrl_type, light_text)
	modal_theme.set_color("font_hover_color", "Button", Color.WHITE)
	modal_theme.set_color("font_pressed_color", "Button", Color(0.85, 0.88, 0.95, 1.0))
	modal_theme.set_color("font_disabled_color", "Button", muted_text)
	modal_theme.set_color("font_placeholder_color", "LineEdit", muted_text)
	modal_theme.set_color("font_placeholder_color", "TextEdit", muted_text)
	modal_theme.set_color("caret_color", "LineEdit", Color.WHITE)
	modal_theme.set_color("caret_color", "TextEdit", Color.WHITE)
	modal_theme.set_color("default_color", "RichTextLabel", light_text)

	var line_focus := StyleBoxFlat.new()
	line_focus.bg_color = Color(0.09, 0.10, 0.13, 1.0)
	line_focus.border_color = Color(0.45, 0.72, 1.0, 1.0)
	line_focus.set_border_width_all(2)
	line_focus.set_corner_radius_all(6)
	line_focus.set_content_margin_all(8)
	modal_theme.set_stylebox("focus", "LineEdit", line_focus)

	var btn_normal := StyleBoxFlat.new()
	btn_normal.bg_color = Color(0.22, 0.25, 0.32, 1.0)
	btn_normal.border_color = Color(0.36, 0.40, 0.50, 1.0)
	btn_normal.set_border_width_all(1)
	btn_normal.set_corner_radius_all(8)
	btn_normal.set_content_margin_all(8)

	var btn_hover := btn_normal.duplicate()
	btn_hover.bg_color = Color(0.28, 0.32, 0.40, 1.0)

	var btn_pressed := btn_normal.duplicate()
	btn_pressed.bg_color = Color(0.17, 0.19, 0.25, 1.0)

	var btn_disabled := btn_normal.duplicate()
	btn_disabled.bg_color = Color(0.16, 0.18, 0.22, 0.7)
	btn_disabled.border_color = Color(0.25, 0.27, 0.33, 0.6)

	modal_theme.set_stylebox("normal", "Button", btn_normal)
	modal_theme.set_stylebox("hover", "Button", btn_hover)
	modal_theme.set_stylebox("pressed", "Button", btn_pressed)
	modal_theme.set_stylebox("disabled", "Button", btn_disabled)
	panel.theme = modal_theme
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 10)
	margin.add_child(root_vbox)

	# Header row: Title + Close button
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	root_vbox.add_child(header)

	var title_lbl := Label.new()
	title_lbl.name = "ModalTitleLabel"
	title_lbl.text = title
	title_lbl.add_theme_font_size_override("font_size", 18)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title_lbl)

	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.custom_minimum_size = Vector2(40, 40)
	close_btn.add_theme_font_size_override("font_size", 16)
	close_btn.flat = true
	header.add_child(close_btn)

	var sep := HSeparator.new()
	root_vbox.add_child(sep)

	# Scrollable content area
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(scroll)

	var scroll_margin := MarginContainer.new()
	scroll_margin.add_theme_constant_override("margin_right", 6)
	scroll_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(scroll_margin)

	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_margin.add_child(content)

	# Close logic
	var close_fn := func() -> void:
		close_modal(layer)

	close_btn.pressed.connect(close_fn)
	if close_on_backdrop:
		backdrop.gui_input.connect(func(event: InputEvent) -> void:
			var tapped := (event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed) \
				or (event is InputEventMouseButton and (event as InputEventMouseButton).pressed \
					and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT)
			if tapped:
				close_fn.call()
		)

	layer.tree_exited.connect(func() -> void:
		_open_modals.erase(layer)
	)

	_open_modals.append(layer)
	parent.add_child(layer)

	# Smooth open animation
	var tween := layer.create_tween()
	tween.set_parallel(true)
	tween.tween_property(backdrop, "color:a", 0.55, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(panel, "modulate:a", 1.0, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(panel, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	return layer


## Closes a specific modal with a quick fade-out.
static func close_modal(layer: CanvasLayer) -> void:
	if not is_instance_valid(layer) or layer.is_queued_for_deletion():
		return
	_open_modals.erase(layer)
	layer.queue_free()


## Closes the top-most open modal. Returns true if one was closed.
static func close_top() -> bool:
	while not _open_modals.is_empty():
		var top: CanvasLayer = _open_modals.pop_back()
		if is_instance_valid(top):
			top.queue_free()
			return true
	return false


## Returns true if at least one modal is currently open.
static func has_open_modal() -> bool:
	_open_modals = _open_modals.filter(func(m: CanvasLayer) -> bool: return is_instance_valid(m))
	return not _open_modals.is_empty()
