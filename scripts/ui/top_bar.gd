class_name TopBar
extends PanelContainer
## Persistent top bar displaying player info (coins, level, XP)
## and a quick-access hotbar (Home, Town, Marketplace, Missions, Garden, Mines).
## Stays visible on EVERY screen, displayed over top.

@onready var coin_label: Label = get_node_or_null("VBox/StatsHBox/CoinLabel")
@onready var level_label: Label = get_node_or_null("VBox/StatsHBox/LevelLabel")
@onready var xp_bar: ProgressBar = get_node_or_null("VBox/StatsHBox/XPBar")

# TopBar Buttons (order: Home, Town, Marketplace, Missions, Garden, Mines)
@onready var home_btn: Button = get_node_or_null("VBox/HotbarHBox/Home")
@onready var marketplace_btn: Button = get_node_or_null("VBox/HotbarHBox/Marketplace")
@onready var mission_board_btn: Button = get_node_or_null("VBox/HotbarHBox/MissionBoardBtn")
@onready var garden_btn: Button = get_node_or_null("VBox/HotbarHBox/GardenBtn")
@onready var mines_btn: Button = get_node_or_null("VBox/HotbarHBox/MinesBtn")
@onready var guilds_btn: Button = get_node_or_null("VBox/HotbarHBox/GuildsBtn")

var _current_active_screen: String = ""
var _bell_btn: Button = null
var _bell_badge: Label = null
## The 5 player-chosen hotbar buttons after Home (see HotbarConfig). The scene
## nodes keep their old names; their screen comes from the "screen" meta.
var _slot_btns: Array[Button] = []


func _ready() -> void:
	add_to_group("top_bar")
	PlayerData.data_changed.connect(refresh)
	PlayerData.leveled_up.connect(_on_player_leveled_up)
	_connect_hotbar_buttons()
	apply_hotbar()
	_build_bell()
	refresh()


## 🔔 Notifications button with a red unread-count badge (top-right corner).
func _build_bell() -> void:
	var stats := get_node_or_null("VBox/StatsHBox")
	if stats == null or get_node_or_null("/root/GameNotification") == null:
		return
	_bell_btn = Button.new()
	_bell_btn.name = "BellBtn"
	_bell_btn.text = "🔔"
	_bell_btn.custom_minimum_size = Vector2(40, 32)
	_bell_btn.focus_mode = Control.FOCUS_NONE
	_bell_btn.tooltip_text = "Notifications"
	_bell_btn.pressed.connect(_on_hotbar_pressed.bind("notifications"))
	stats.add_child(_bell_btn)

	_bell_badge = Label.new()
	_bell_badge.add_theme_font_size_override("font_size", 9)
	_bell_badge.add_theme_color_override("font_color", Color.WHITE)
	_bell_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bell_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.85, 0.15, 0.15)
	bs.set_corner_radius_all(8)
	bs.content_margin_left = 3; bs.content_margin_right = 3
	_bell_badge.add_theme_stylebox_override("normal", bs)
	_bell_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bell_badge.position = Vector2(24, -4)   ## over the bell's top-right corner
	_bell_badge.custom_minimum_size = Vector2(16, 16)
	_bell_btn.add_child(_bell_badge)

	GameNotification.log_changed.connect(_update_bell)
	_update_bell()


func _update_bell() -> void:
	if _bell_badge == null or not is_instance_valid(_bell_badge):
		return
	var n: int = GameNotification.unread_count()
	_bell_badge.visible = n > 0
	_bell_badge.text = "99+" if n > 99 else str(n)


func _on_player_leveled_up(_new_level: int, _rewards: Array) -> void:
	refresh()


func _connect_hotbar_buttons() -> void:
	if home_btn:
		home_btn.pressed.connect(_on_hotbar_pressed.bind("home"))
	_slot_btns.clear()
	for btn in [guilds_btn, marketplace_btn, mission_board_btn, garden_btn, mines_btn]:
		if btn == null:
			continue
		_slot_btns.append(btn)
		btn.pressed.connect(_on_slot_pressed.bind(btn))


func _on_slot_pressed(btn: Button) -> void:
	var id := str(btn.get_meta("screen", ""))
	if id != "":
		_on_hotbar_pressed(id)


## Fills the 5 slot buttons from HotbarConfig. Locked screens show 🔒 and are
## disabled. Called on ready, on refresh, and by the Customise Hotbar picker.
func apply_hotbar() -> void:
	var ids: Array = HotbarConfig.selected()
	for i in _slot_btns.size():
		var btn: Button = _slot_btns[i]
		if i >= ids.size():
			btn.visible = false
			btn.set_meta("screen", "")
			continue
		var id: String = ids[i]
		var e := HotbarConfig.entry(id)
		var locked := HotbarConfig.lock_reason(id) != ""
		btn.visible = true
		btn.set_meta("screen", id)
		btn.custom_minimum_size.x = 60
		btn.text = ("🔒 " if locked else "") + str(e.get("short", id))
		btn.tooltip_text = HotbarConfig.lock_reason(id) if locked else str(e.get("name", id))
		btn.disabled = locked
	_update_button_highlights()


func _on_hotbar_pressed(target_screen: String) -> void:
	print("--- Hotbar Pressed: ", target_screen)
	var nav := _get_navigator()
	if nav == null:
		print("ERROR: ScreenNavigator not found!")
		return
	var current := nav.get_current_screen()
	print("Current screen name: ", current.get_screen_name() if current else "null")
	if current != null and current.get_screen_name() == target_screen:
		print("Already on target screen. Aborting.")
		return
	nav.navigate_to(target_screen)


func set_active_screen(screen_name: String) -> void:
	## Treat guild_detail as belonging to the guilds button for highlighting.
	var mapped := "guilds" if screen_name == "guild_detail" else screen_name
	_current_active_screen = mapped
	_update_button_highlights()


func _update_button_highlights() -> void:
	var all: Array = [home_btn]
	all.append_array(_slot_btns)
	for btn in all:
		if btn == null:
			continue
		var s_name := "home" if btn == home_btn else str(btn.get_meta("screen", ""))
		if s_name != "" and s_name == _current_active_screen:
			btn.modulate = Color(1.3, 1.3, 0.7)  ## Highlight active screen
		else:
			btn.modulate = Color(1.0, 1.0, 1.0)


func _get_navigator() -> ScreenNavigator:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return null
	return tree.current_scene.get_node_or_null("ScreenNavigator") as ScreenNavigator


## Updates all displayed values from PlayerData.
func refresh() -> void:
	if coin_label:
		coin_label.text = "🪙 %s" % PlayerData.format_number(PlayerData.coins)
		coin_label.add_theme_color_override("font_color", Color.WHITE)
	if level_label:
		level_label.text = "Lv.%d" % PlayerData.level
		level_label.add_theme_color_override("font_color", Color.WHITE)
	if xp_bar:
		var current_lvl_start: int = PlayerData.cumulative_xp_for_level(PlayerData.level)
		var next_lvl_start: int = PlayerData.cumulative_xp_for_level(PlayerData.level + 1)
		if PlayerData.level >= PlayerData.MAX_LEVEL:
			## Level capped: show a full bar.
			xp_bar.min_value = 0
			xp_bar.max_value = 1
			xp_bar.value = 1
		else:
			xp_bar.min_value = current_lvl_start
			xp_bar.max_value = next_lvl_start
			xp_bar.value = PlayerData.xp
	apply_hotbar()
