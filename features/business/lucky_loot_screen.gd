extends BaseScreen
## Lucky's Lucky Loot — prize machines (Wheel Spin, Claw Machine, Gumball).
## Reached from the Lucky's Lucky Loot shop card in the Business District.
##   • Machines unlock by Lucky's level: pick 1 at L1, a 2nd at L5, all 3 at L10.
##   • Playing needs the shop active (slotted) or maxed, and 1 Play Token.
##   • The admin (server-checked) also gets a hidden Prize Manager button.

const GUMBALL_VIEW_PATH := "res://features/business/lucky/gumball_view.gd"
const WHEEL_VIEW_PATH := "res://features/business/lucky/wheel_view.gd"
const CLAW_VIEW_PATH := "res://features/business/lucky/claw_view.gd"
const ADMIN_PANEL_PATH := "res://features/business/lucky/lucky_admin_panel.gd"

var _content: VBoxContainer
var _tokens_lbl: Label
var _info_lbl: Label
var _status: Label
var _tabs: HBoxContainer
var _pick_box: VBoxContainer
var _machine_holder: VBoxContainer
var _admin_btn: Button
var _current := ""


func get_screen_name() -> String:
	return "lucky_loot"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	## Games screen opens a specific machine: {"machine": "wheel"/"claw"/"gumball"}.
	## _rebuild() shows it if unlocked, otherwise the first unlocked machine.
	_current = str(_params.get("machine", ""))
	_build_ui()
	Business.lucky_loot.tokens_changed.connect(_on_tokens_changed)
	Business.lucky_loot.admin_changed.connect(_on_admin_changed)
	Business.district.business_updated.connect(_on_business_updated)
	_rebuild()
	## Refresh server state (balance, any unclaimed wins, admin flag).
	Business.lucky_loot.sync_tokens()
	Business.lucky_loot.claim_pending()
	Business.lucky_loot.refresh_admin()


func exit() -> void:
	if Business.lucky_loot.tokens_changed.is_connected(_on_tokens_changed):
		Business.lucky_loot.tokens_changed.disconnect(_on_tokens_changed)
	if Business.lucky_loot.admin_changed.is_connected(_on_admin_changed):
		Business.lucky_loot.admin_changed.disconnect(_on_admin_changed)
	if Business.district.business_updated.is_connected(_on_business_updated):
		Business.district.business_updated.disconnect(_on_business_updated)
	for child in get_children():
		child.queue_free()


## ── Scaffold ─────────────────────────────────────────────────────

func _build_ui() -> void:
	var bg := PanelContainer.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.08, 0.08, 0.12, 0.9)
	bg_style.set_corner_radius_all(6)
	bg_style.content_margin_left = 8; bg_style.content_margin_right = 8
	bg_style.content_margin_top = 6; bg_style.content_margin_bottom = 6
	bg.add_theme_stylebox_override("panel", bg_style)
	add_child(bg)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bg.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 8)
	scroll.add_child(_content)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🎮 Mini-Games"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	_admin_btn = Button.new()
	_admin_btn.text = "🔧"
	_admin_btn.tooltip_text = "Prize Manager"
	_admin_btn.custom_minimum_size = Vector2(44, 44)
	_admin_btn.visible = Business.lucky_loot.is_admin
	_admin_btn.pressed.connect(_open_admin)
	top.add_child(_admin_btn)
	_content.add_child(top)

	## Section for this business's games (more businesses' games will be added
	## to the Mini-Games hub later).
	var section := Label.new()
	section.text = "🍀 Lucky's Lucky Loot"
	section.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	section.add_theme_font_size_override("font_size", 14)
	section.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(section)

	_tokens_lbl = Label.new()
	_tokens_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tokens_lbl.add_theme_font_size_override("font_size", 14)
	_tokens_lbl.add_theme_color_override("font_color", Color(0.6, 1.0, 0.7))
	_content.add_child(_tokens_lbl)

	_info_lbl = Label.new()
	_info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info_lbl.add_theme_font_size_override("font_size", 11)
	_info_lbl.add_theme_color_override("font_color", Color(0.8, 0.85, 0.9))
	_content.add_child(_info_lbl)

	_pick_box = VBoxContainer.new()
	_pick_box.add_theme_constant_override("separation", 6)
	_content.add_child(_pick_box)

	_tabs = HBoxContainer.new()
	_tabs.add_theme_constant_override("separation", 6)
	_content.add_child(_tabs)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 12)
	_content.add_child(_status)

	_machine_holder = VBoxContainer.new()
	_machine_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(_machine_holder)


## ── State → UI ───────────────────────────────────────────────────

func _rebuild() -> void:
	_refresh_tokens()
	var lvl: int = Business.district.get_level("lucky")
	var usable: bool = Business.district.lucky_machines_usable()
	if lvl < 1:
		_info_lbl.text = "Deposit polished emeralds into Lucky's Lucky Loot to reach Level 1 and unlock your first prize machine."
	elif not Business.district.is_bonus_active("lucky"):
		_info_lbl.text = "Your machines stay unlocked. Put Lucky's Lucky Loot back in a district slot (or max it) to keep earning Play Tokens."
	elif not usable:
		_info_lbl.text = "Choose your first prize machine below."
	else:
		_info_lbl.text = "Level %d • machines unlock at Levels 1, 5 and 10." % lvl

	_rebuild_picks()

	## Machine tabs.
	for c in _tabs.get_children():
		c.queue_free()
	var unlocked: Array[String] = Business.district.lucky_unlocked_features()
	if unlocked.is_empty():
		_show_machine("")
		return
	for f in unlocked:
		var b := Button.new()
		b.text = "%s %s" % [Business.lucky_loot.MACHINE_ICONS[f], Business.lucky_loot.MACHINE_NAMES[f]]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 40)
		b.add_theme_font_size_override("font_size", 11)
		b.toggle_mode = true
		b.button_pressed = f == _current
		b.pressed.connect(func(): _show_machine(f))
		_tabs.add_child(b)
	if not unlocked.has(_current):
		_show_machine(unlocked[0])
	elif _machine_holder.get_child_count() == 0:
		_show_machine(_current)


## Pick buttons when the player has an unused machine pick.
func _rebuild_picks() -> void:
	for c in _pick_box.get_children():
		c.queue_free()
	if not Business.district.can_pick_lucky_feature():
		return
	var hdr := Label.new()
	hdr.text = "🎁 Choose a prize machine (this choice is permanent):"
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hdr.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hdr.add_theme_font_size_override("font_size", 12)
	hdr.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	_pick_box.add_child(hdr)
	for f in Business.district.LUCKY_FEATURES:
		if Business.district.has_lucky_feature(f):
			continue
		var b := Button.new()
		b.text = "%s %s" % [Business.lucky_loot.MACHINE_ICONS[f], Business.lucky_loot.MACHINE_NAMES[f]]
		b.custom_minimum_size = Vector2(0, 42)
		b.pressed.connect(func(): _confirm_pick(f))
		_pick_box.add_child(b)


func _confirm_pick(feature: String) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = "Choose %s?" % Business.lucky_loot.MACHINE_NAMES[feature]
	dlg.dialog_text = "Unlock the %s? Picks are permanent — you get another at Level 5, and the last one unlocks at Level 10." \
		% Business.lucky_loot.MACHINE_NAMES[feature]
	dlg.dialog_autowrap = true
	dlg.min_size = Vector2i(300, 0)
	dlg.confirmed.connect(func():
		if Business.district.pick_lucky_feature(feature):
			_current = feature
		dlg.queue_free())
	dlg.canceled.connect(func(): dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()


func _show_machine(feature: String) -> void:
	_current = feature
	for c in _machine_holder.get_children():
		c.queue_free()
	for child in _tabs.get_children():
		var tab := child as Button
		if tab != null:
			tab.button_pressed = tab.text.ends_with(str(Business.lucky_loot.MACHINE_NAMES.get(feature, "")))
	_status.text = ""
	if feature == "":
		return
	var view_path := ""
	match feature:
		"gumball": view_path = GUMBALL_VIEW_PATH
		"wheel":   view_path = WHEEL_VIEW_PATH
		"claw":    view_path = CLAW_VIEW_PATH
	if view_path == "":
		return
	var view_script := await LazyLoader.fetch(view_path) as GDScript
	if view_script == null:
		return
	var view: Control = view_script.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.connect("status", _set_status)
	_machine_holder.add_child(view)


func _refresh_tokens() -> void:
	var rate: int = Business.lucky_loot.tokens_per_day()
	_tokens_lbl.text = "🎟 Play Tokens: %s   (+%d / day)" % [
		PlayerData.format_number(Business.lucky_loot.token_balance), rate]


func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)


## ── Signals ──────────────────────────────────────────────────────

func _on_tokens_changed(_b: int) -> void:
	_refresh_tokens()


func _on_admin_changed(is_admin: bool) -> void:
	if is_instance_valid(_admin_btn):
		_admin_btn.visible = is_admin


func _on_business_updated() -> void:
	_rebuild()


## ── Admin ────────────────────────────────────────────────────────

func _open_admin() -> void:
	if not Business.lucky_loot.is_admin:
		return
	## Own CanvasLayer so the panel draws above everything (incl. the top bar)
	## and fills the whole viewport, independent of this screen's layout.
	var admin_script := await LazyLoader.fetch(ADMIN_PANEL_PATH) as GDScript
	if admin_script == null:
		return
	var layer := CanvasLayer.new()
	layer.layer = 50
	add_child(layer)
	var panel: Control = admin_script.new()
	panel.closed.connect(func():
		## Pick up any prize changes in the open machine.
		if _current != "":
			Business.lucky_loot.refresh_prizes(_current)
		layer.queue_free())
	layer.add_child(panel)
