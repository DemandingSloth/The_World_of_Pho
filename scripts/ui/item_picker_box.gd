class_name ItemPickerBox
extends PanelContainer
## Reusable inline item-selector box.
## Displays the currently selected item (icon + name) or a placeholder.
## Tapping it opens ItemPickerModal with an embedded search bar.

signal item_selected(item_id: String, item_data: Dictionary)
signal item_cleared()

@export var placeholder_text: String = "Select an item..."
@export var modal_title: String = "Select Item"
@export var allow_clear: bool = false
@export var search_placeholder: String = "Search items..."

var _selected_id: String = ""
var _selected_data: Dictionary = {}
var _items_source: Variant = [] # Array[Dictionary] or Callable
var _modal_size: Vector2 = Vector2(380, 540)

var _btn: Button
var _icon_rect: TextureRect
var _label: Label
var _chevron: Label


func _init() -> void:
	custom_minimum_size = Vector2(180, 48)
	_build_ui()


func _build_ui() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.16, 0.18, 0.24, 0.96)
	style.border_color = Color(0.36, 0.40, 0.50, 1.0)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	add_theme_stylebox_override("panel", style)

	_btn = Button.new()
	_btn.flat = true
	_btn.set_anchors_preset(Control.PRESET_FULL_RECT)
	_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_btn.pressed.connect(_open_picker)
	add_child(_btn)

	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	hbox.add_theme_constant_override("separation", 8)
	hbox.offset_left = 10
	hbox.offset_right = -10
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_btn.add_child(hbox)

	_icon_rect = TextureRect.new()
	_icon_rect.custom_minimum_size = Vector2(28, 28)
	_icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon_rect.visible = false
	_icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(_icon_rect)

	_label = Label.new()
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_label.add_theme_font_size_override("font_size", 14)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(_label)

	_chevron = Label.new()
	_chevron.text = "▾"
	_chevron.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_chevron.add_theme_font_size_override("font_size", 14)
	_chevron.add_theme_color_override("font_color", UIColors.TEXT_MUTED_LIGHT)
	_chevron.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(_chevron)

	_refresh_display()


## Configures the picker box.
## config keys (all optional):
##   - "items": Array[Dictionary] or Callable returning Array[Dictionary]
##   - "title": String
##   - "placeholder": String
##   - "search_placeholder": String
##   - "allow_clear": bool
##   - "selected_id": String
##   - "size": Vector2
func setup(config: Dictionary) -> void:
	if config.has("items"):
		_items_source = config["items"]
	if config.has("title"):
		modal_title = str(config["title"])
	if config.has("placeholder"):
		placeholder_text = str(config["placeholder"])
	if config.has("search_placeholder"):
		search_placeholder = str(config["search_placeholder"])
	if config.has("allow_clear"):
		allow_clear = bool(config["allow_clear"])
	if config.has("size"):
		_modal_size = config["size"]
	if config.has("selected_id"):
		set_selected(str(config["selected_id"]))
	else:
		_refresh_display()


## Programmatically sets the selected item by id (looks up metadata from items_source if not provided).
func set_selected(item_id: String, item_data: Dictionary = {}) -> void:
	_selected_id = item_id
	if not item_data.is_empty():
		_selected_data = item_data
	elif not item_id.is_empty():
		_selected_data = _find_item_by_id(item_id)
	else:
		_selected_data = {}
	_refresh_display()


func clear_selection() -> void:
	_selected_id = ""
	_selected_data = {}
	_refresh_display()


func get_selected_id() -> String:
	return _selected_id


func get_selected_data() -> Dictionary:
	return _selected_data


func _find_item_by_id(item_id: String) -> Dictionary:
	var items: Array = _items_source.call() if _items_source is Callable else _items_source
	for entry in items:
		if entry is Dictionary and str(entry.get("id", "")) == item_id:
			return entry
	return {"id": item_id, "name": item_id}


func _refresh_display() -> void:
	if _label == null:
		return
	if _selected_id.is_empty():
		_label.text = placeholder_text
		_label.add_theme_color_override("font_color", UIColors.TEXT_MUTED_LIGHT)
		_icon_rect.texture = null
		_icon_rect.visible = false
	else:
		_label.text = str(_selected_data.get("name", _selected_id))
		_label.add_theme_color_override("font_color", UIColors.TEXT_LIGHT)
		var icon_tex: Texture2D = ItemPickerModal.trim_icon(_selected_data.get("icon", null) as Texture2D)
		_icon_rect.texture = icon_tex
		_icon_rect.visible = icon_tex != null


func _open_picker() -> void:
	ItemPickerModal.show(self, {
		"title": modal_title,
		"items": _items_source,
		"selected_id": _selected_id,
		"allow_clear": allow_clear,
		"search_placeholder": search_placeholder,
		"size": _modal_size,
		"on_selected": func(item_id: String, item_data: Dictionary) -> void:
			set_selected(item_id, item_data)
			item_selected.emit(item_id, item_data),
		"on_cleared": func() -> void:
			clear_selection()
			item_cleared.emit()
	})
