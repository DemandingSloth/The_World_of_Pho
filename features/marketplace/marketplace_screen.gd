extends BaseScreen
## Marketplace screen — browse and buy/sell tiles, seeds, and tools.
## Reads from PlayerData shop pool & Garden seed shop; writes immediately on purchase.
##
## Requirements: 1.2, 1.3, 1.5, 1.6, 9.1, 9.4

signal purchase_completed

## Sentinel quantity id meaning "buy as many as possible" (clamped by coins,
## stock, and storage). Uses a large positive value because OptionButton.add_item
## treats a negative id as "unset" and auto-assigns one instead — which broke the
## Max option. This value is far above any real quantity so checks stay unambiguous.
const QTY_MAX := 1_000_000
const VALID_TABS := ["tiles", "seeds", "tools", "items", "food", "gems"]


## ── Dynamic UI references (built in enter()) ─────────────────────
var _coins_label: Label = null
var _tokens_label: Label = null  ## Online marketplace token balance (server-authoritative)
var _feedback_label: Label = null
var _feedback_tween: Tween = null
var _actions_row: HBoxContainer = null
var _storage_btn: Button = null
var _refresh_btn: Button = null
var _market_grid: VBoxContainer = null
var _tab_bar: HBoxContainer = null
var _seeds_content: VBoxContainer = null
## Bumped on every _rebuild_seed_shop() call. The rebuild awaits between rows,
## so an older call checks this after each await and stops if a newer rebuild
## has started (otherwise its leftover rows got appended after the newer
## rebuild's sapling section — duplicated seeds under Saplings).
var _seed_shop_gen: int = 0
var _tools_content: VBoxContainer = null
var _tool_shop_gen: int = 0
var _items_content: VBoxContainer = null
var _items_tab_gen: int = 0
var _food_content: VBoxContainer = null
var _food_tab_gen: int = 0
var _gems_content: VBoxContainer = null
var _gems_tab_gen: int = 0
var _tiles_scroll: ScrollContainer = null
## Tracks pre-rebuild scroll offsets per ScrollContainer so back-to-back or
## async rebuilds restore the user's scroll position instead of jumping to 0.
var _pending_scroll: Dictionary = {}  ## ScrollContainer -> int
var _scroll_tokens: Dictionary = {}   ## ScrollContainer -> int
## Per-tab row-update callbacks so buy/sell/qty changes update rows in-place.
var _row_refreshers: Dictionary = {}  ## String (tab_name) -> Array[Callable]
var _suppress_signal_refresh: bool = false
var _qty_dropdown: OptionButton = null
var _sort_dropdown: OptionButton = null
var _seed_qty_dropdown: OptionButton = null
var _items_qty_dropdown: OptionButton = null  ## Shared sell-quantity for the Items tab
var _gems_qty_dropdown: OptionButton = null  ## Shared sell-quantity for the Gems tab

## ── Sort modes ──────────────────────────────────────────────────
## Shared sort option ids. Shop tabs (tiles/tools/seeds) use Name/Cost/Stock/
## Owned; sell-only tabs (items/gems) use Name/Value/Owned (Value reuses COST).
enum SortMode { NAME = 0, COST = 1, STOCK = 2, OWNED = 3 }

## Remembered sort selection per tab so it persists across rebuilds. Defaults
## to COST (matching the original tiles default of "Cost").
var _sort_mode_seeds: int = SortMode.COST
var _sort_mode_items: int = SortMode.COST
var _sort_mode_gems: int = SortMode.COST

## Live references to each tab's sort dropdown (rebuilt each time) so the change
## handlers can read the selected SortMode id directly.
var _seeds_sort_dropdown: OptionButton = null
var _items_sort_dropdown: OptionButton = null
var _gems_sort_dropdown: OptionButton = null
var _current_tab: String = "tiles"
var _refresh_timer: Timer = null
var _row_card_style: StyleBoxFlat = null
var _sort_label: Label = null


func enter(params: Dictionary = {}) -> void:
	## Restore persisted shared sort selection (qty dropdowns restore at build).
	var shared_sort: int = PlayerData.get_market_pref("market_sort", SortMode.COST)
	_sort_mode_seeds = shared_sort
	_sort_mode_items = SortMode.COST if shared_sort == SortMode.STOCK else shared_sort
	_sort_mode_gems = SortMode.COST if shared_sort == SortMode.STOCK else shared_sort

	# Refresh shop pools before display
	PlayerData._check_shop_pool_refresh()
	PlayerData._check_tool_shop_refresh()
	World.garden._check_seed_shop_refresh()
	if get_node_or_null("/root/World") != null:
		World.orchard._check_sapling_shop_refresh()

	# Connect to PlayerData for live coin/inventory updates (Req 9.1)
	PlayerData.data_changed.connect(_on_data_changed)
	# Live-refresh the seed shop when a restock happens (e.g. Workshop hourglass
	# wraps the timer and regenerates the pool while this screen is open).
	if not World.garden.garden_updated.is_connected(_on_garden_updated):
		World.garden.garden_updated.connect(_on_garden_updated)
	if get_node_or_null("/root/World") != null \
			and World.orchard.has_signal("orchard_updated") \
			and not World.orchard.orchard_updated.is_connected(_on_garden_updated):
		World.orchard.orchard_updated.connect(_on_garden_updated)

	# Build the full marketplace UI
	_build_ui()
	var tab_idx: int = PlayerData.get_market_pref("last_tab", 0)
	var initial_tab: String = VALID_TABS[tab_idx] if (tab_idx >= 0 and tab_idx < VALID_TABS.size()) else "tiles"
	_show_tab(initial_tab)

	# Tick once per second so the top-right restock countdown updates live.
	_refresh_timer = Timer.new()
	_refresh_timer.wait_time = 1.0
	_refresh_timer.one_shot = false
	_refresh_timer.timeout.connect(_on_refresh_tick)
	add_child(_refresh_timer)
	_refresh_timer.start()


func exit() -> void:
	if _refresh_timer != null:
		_refresh_timer.stop()
		_refresh_timer = null
	# Disconnect signals (Req 1.6)
	if PlayerData.data_changed.is_connected(_on_data_changed):
		PlayerData.data_changed.disconnect(_on_data_changed)
	if World.garden.garden_updated.is_connected(_on_garden_updated):
		World.garden.garden_updated.disconnect(_on_garden_updated)
	if get_node_or_null("/root/World") != null \
			and World.orchard.has_signal("orchard_updated") \
			and World.orchard.orchard_updated.is_connected(_on_garden_updated):
		World.orchard.orchard_updated.disconnect(_on_garden_updated)
	if get_node_or_null("/root/MarketplaceAccount") != null \
			and MarketplaceAccount.token_balance_changed.is_connected(_on_token_balance_changed):
		MarketplaceAccount.token_balance_changed.disconnect(_on_token_balance_changed)
	# Clear dynamically built children
	for child in get_children():
		child.queue_free()


func get_screen_name() -> String:
	return "marketplace"


## ── Private: Build UI ────────────────────────────────────────────


func _build_ui() -> void:
	# Dark semi-transparent panel for readability
	var panel := PanelContainer.new()
	panel.name = "BgPanel"
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.08, 0.08, 0.12, 0.88)
	panel_style.corner_radius_top_left = 6
	panel_style.corner_radius_top_right = 6
	panel_style.corner_radius_bottom_left = 6
	panel_style.corner_radius_bottom_right = 6
	panel_style.content_margin_left = 8
	panel_style.content_margin_right = 8
	panel_style.content_margin_top = 6
	panel_style.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", panel_style)
	add_child(panel)

	# Create a light-text theme so all labels inside are readable on dark bg
	var light_theme := Theme.new()
	light_theme.set_color("font_color", "Label", Color(0.9, 0.9, 0.85))
	light_theme.set_color("font_color", "Button", Color(0.1, 0.2, 0.1))

	var content := VBoxContainer.new()
	content.name = "Content"
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 6)
	content.theme = light_theme
	panel.add_child(content)

	# Top bar row: title + coins
	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 12)

	var title := Label.new()
	title.text = "Marketplace"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top_bar.add_child(title)

	_coins_label = Label.new()
	_coins_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_coins_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_coins_label.add_theme_font_size_override("font_size", 12)
	_coins_label.add_theme_color_override("font_color", Color(0.85, 0.85, 0.8))
	top_bar.add_child(_coins_label)
	content.add_child(top_bar)

	## Online marketplace token balance (server-authoritative). Shown on its own
	## row so it never collides with the coins/status label.
	_tokens_label = Label.new()
	_tokens_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tokens_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_tokens_label.add_theme_font_size_override("font_size", 12)
	_tokens_label.add_theme_color_override("font_color", Color(0.6, 0.85, 1.0))
	content.add_child(_tokens_label)

	_refresh_coins_label()
	_refresh_tokens_label()
	## Pull the authoritative balance from the server if we have an account.
	if get_node_or_null("/root/MarketplaceAccount") != null and MarketplaceAccount.has_account():
		if not MarketplaceAccount.token_balance_changed.is_connected(_on_token_balance_changed):
			MarketplaceAccount.token_balance_changed.connect(_on_token_balance_changed)
		_reconcile_tokens()

	## Online Market button — lives in the top-level content (not per-tab), so it
	## stays visible from every tab. Opens the dedicated online marketplace screen.
	var online_btn := Button.new()
	online_btn.name = "OnlineMarketBtn"
	online_btn.text = "🌐 Online Player Market"
	online_btn.add_theme_font_size_override("font_size", 13)
	online_btn.custom_minimum_size = Vector2(0, 44)
	online_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	online_btn.modulate = Color(0.6, 0.85, 1.0)
	online_btn.pressed.connect(_on_open_online_market)
	content.add_child(online_btn)

	# Storage upgrade + Refresh stock on one compact row
	_actions_row = HBoxContainer.new()
	_actions_row.name = "ActionsRow"
	_actions_row.add_theme_constant_override("separation", 6)
	_actions_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_storage_btn = Button.new()
	_storage_btn.name = "StorageBtn"
	_storage_btn.add_theme_font_size_override("font_size", 11)
	_storage_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_storage_btn.clip_text = true
	_storage_btn.custom_minimum_size.y = 40
	_storage_btn.pressed.connect(_on_buy_storage)
	_update_storage_btn(_storage_btn)
	_actions_row.add_child(_storage_btn)

	_refresh_btn = Button.new()
	_refresh_btn.name = "RefreshBtn"
	_refresh_btn.add_theme_font_size_override("font_size", 11)
	_refresh_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refresh_btn.clip_text = true
	_refresh_btn.custom_minimum_size.y = 40
	_refresh_btn.pressed.connect(_on_buy_refresh)
	_actions_row.add_child(_refresh_btn)
	content.add_child(_actions_row)
	_update_refresh_btn()

	# Transient purchase/sale/error feedback banner overlaid without taking layout space
	_feedback_label = Label.new()
	_feedback_label.name = "FeedbackLabel"
	_feedback_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_feedback_label.offset_top = -76
	_feedback_label.offset_bottom = -56
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback_label.add_theme_font_size_override("font_size", 11)
	_feedback_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_feedback_label.modulate.a = 0.0
	add_child(_feedback_label)

	# Tab bar — fill the full width and let the 5 tabs share it equally so the
	# rightmost ("Gems") never clips off-screen on narrow devices.
	_tab_bar = HBoxContainer.new()
	_tab_bar.add_theme_constant_override("separation", 4)
	_tab_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var tab_tiles := Button.new()
	tab_tiles.name = "TabTiles"
	tab_tiles.text = "Pho Tiles"
	tab_tiles.add_theme_font_size_override("font_size", 12)
	tab_tiles.clip_text = true
	tab_tiles.custom_minimum_size = Vector2(0, 48)
	tab_tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_tiles.pressed.connect(_on_tab.bind("tiles"))
	_tab_bar.add_child(tab_tiles)

	var tab_seeds := Button.new()
	tab_seeds.name = "TabSeeds"
	tab_seeds.text = "Seeds"
	tab_seeds.add_theme_font_size_override("font_size", 12)
	tab_seeds.clip_text = true
	tab_seeds.custom_minimum_size = Vector2(0, 48)
	tab_seeds.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_seeds.pressed.connect(_on_tab.bind("seeds"))
	_tab_bar.add_child(tab_seeds)

	var tab_tools := Button.new()
	tab_tools.name = "TabTools"
	tab_tools.text = "Tools"
	tab_tools.add_theme_font_size_override("font_size", 12)
	tab_tools.clip_text = true
	tab_tools.custom_minimum_size = Vector2(0, 48)
	tab_tools.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_tools.pressed.connect(_on_tab.bind("tools"))
	_tab_bar.add_child(tab_tools)

	var tab_items := Button.new()
	tab_items.name = "TabItems"
	tab_items.text = "Items"
	tab_items.add_theme_font_size_override("font_size", 12)
	tab_items.clip_text = true
	tab_items.custom_minimum_size = Vector2(0, 48)
	tab_items.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_items.pressed.connect(_on_tab.bind("items"))
	_tab_bar.add_child(tab_items)

	var tab_food := Button.new()
	tab_food.name = "TabFood"
	tab_food.text = "Food"
	tab_food.add_theme_font_size_override("font_size", 12)
	tab_food.clip_text = true
	tab_food.custom_minimum_size = Vector2(0, 48)
	tab_food.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_food.pressed.connect(_on_tab.bind("food"))
	_tab_bar.add_child(tab_food)

	var tab_gems := Button.new()
	tab_gems.name = "TabGems"
	tab_gems.text = "Gems"
	tab_gems.add_theme_font_size_override("font_size", 12)
	tab_gems.clip_text = true
	tab_gems.custom_minimum_size = Vector2(0, 48)
	tab_gems.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_gems.pressed.connect(_on_tab.bind("gems"))
	_tab_bar.add_child(tab_gems)

	content.add_child(_tab_bar)

	# Unified Qty/Sort row above Confirm before selling so switching tabs never jumps.
	var qty_row := HBoxContainer.new()
	qty_row.name = "QtyRow"
	qty_row.add_theme_constant_override("separation", 8)
	var qty_label := Label.new()
	qty_label.text = "   Qty:"
	qty_label.add_theme_font_size_override("font_size", 12)
	qty_row.add_child(qty_label)

	_qty_dropdown = _make_qty_dropdown("market_qty", func(_i):
		_sync_qty_dropdowns(_qty_dropdown.get_selected_id())
		if _current_tab in ["tiles", "tools"]:
			if not _refresh_tab_in_place(_current_tab):
				if _current_tab == "tiles":
					_rebuild_tiles_grid()
				else:
					_rebuild_tool_shop())
	qty_row.add_child(_qty_dropdown)

	_seed_qty_dropdown = _make_qty_dropdown("market_qty", func(_i):
		_sync_qty_dropdowns(_seed_qty_dropdown.get_selected_id())
		if not _refresh_tab_in_place("seeds"):
			_rebuild_seed_shop())
	qty_row.add_child(_seed_qty_dropdown)

	_items_qty_dropdown = _make_qty_dropdown("market_qty", func(_i):
		_sync_qty_dropdowns(_items_qty_dropdown.get_selected_id())
		if _current_tab == "food":
			_rebuild_food_tab()
		else:
			_rebuild_items_tab())
	qty_row.add_child(_items_qty_dropdown)

	_gems_qty_dropdown = _make_qty_dropdown("market_qty", func(_i):
		_sync_qty_dropdowns(_gems_qty_dropdown.get_selected_id())
		_rebuild_gems_tab())
	qty_row.add_child(_gems_qty_dropdown)

	_sort_label = Label.new()
	_sort_label.text = "  Sort:"
	_sort_label.add_theme_font_size_override("font_size", 12)
	qty_row.add_child(_sort_label)

	_sort_dropdown = _make_sort_dropdown(true, "Cost",
		PlayerData.get_market_pref("market_sort", SortMode.COST), _on_sort_changed)
	qty_row.add_child(_sort_dropdown)

	_seeds_sort_dropdown = _make_sort_dropdown(true, "Cost", _sort_mode_seeds, _on_seeds_sort_changed)
	qty_row.add_child(_seeds_sort_dropdown)

	_items_sort_dropdown = _make_sort_dropdown(false, "Value", _sort_mode_items, _on_items_sort_changed)
	qty_row.add_child(_items_sort_dropdown)

	_gems_sort_dropdown = _make_sort_dropdown(false, "Value", _sort_mode_gems, _on_gems_sort_changed)
	qty_row.add_child(_gems_sort_dropdown)

	content.add_child(qty_row)

	# Confirm-sell toggle (persisted across sessions)
	var confirm_row := HBoxContainer.new()
	confirm_row.name = "ConfirmSellRow"
	var confirm_cb := CheckBox.new()
	confirm_cb.name = "ConfirmSellCheck"
	confirm_cb.text = "Confirm before selling"
	confirm_cb.add_theme_font_size_override("font_size", 12)
	confirm_cb.button_pressed = bool(PlayerData.get_market_pref("confirm_sell", true))
	confirm_cb.toggled.connect(func(pressed: bool):
		PlayerData.set_market_pref("confirm_sell", pressed))
	confirm_row.add_child(confirm_cb)
	content.add_child(confirm_row)

	# Tiles scroll + grid
	_tiles_scroll = _make_scroll()
	_market_grid = VBoxContainer.new()
	_market_grid.name = "MarketGrid"
	_market_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_market_grid.add_theme_constant_override("separation", 6)
	_tiles_scroll.add_child(_market_grid)
	content.add_child(_tiles_scroll)

	# Seeds content area
	_seeds_content = VBoxContainer.new()
	_seeds_content.name = "SeedsContent"
	_seeds_content.visible = false
	_seeds_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_seeds_content.add_theme_constant_override("separation", 6)

	var seed_info := Label.new()
	seed_info.name = "SeedInfoLabel"
	seed_info.add_theme_font_size_override("font_size", 11)
	seed_info.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	seed_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seeds_content.add_child(seed_info)

	# Seed storage upgrade button — only when seeds/saplings are capped.
	# Seeds/saplings are uncapped now, so this is retired (no button shown).
	if World.garden.has_seed_cap():
		var seed_storage_btn := Button.new()
		seed_storage_btn.name = "SeedStorageBtn"
		seed_storage_btn.add_theme_font_size_override("font_size", 11)
		seed_storage_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		seed_storage_btn.custom_minimum_size.y = 36
		seed_storage_btn.pressed.connect(_on_buy_seed_storage)
		_update_seed_storage_btn(seed_storage_btn)
		_seeds_content.add_child(seed_storage_btn)

	var seed_scroll := _make_scroll()
	var seed_grid := VBoxContainer.new()
	seed_grid.name = "SeedShopGrid"
	seed_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_grid.add_theme_constant_override("separation", 6)
	seed_scroll.add_child(seed_grid)
	_seeds_content.add_child(seed_scroll)
	content.add_child(_seeds_content)

	# Tools content area
	_tools_content = VBoxContainer.new()
	_tools_content.name = "ToolsContent"
	_tools_content.visible = false
	_tools_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tools_content.add_theme_constant_override("separation", 6)

	var tool_info := Label.new()
	tool_info.name = "ToolInfoLabel"
	tool_info.add_theme_font_size_override("font_size", 11)
	tool_info.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	tool_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tools_content.add_child(tool_info)

	var tool_scroll := _make_scroll()
	var tool_grid := VBoxContainer.new()
	tool_grid.name = "ToolShopGrid"
	tool_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tool_grid.add_theme_constant_override("separation", 6)
	tool_scroll.add_child(tool_grid)
	_tools_content.add_child(tool_scroll)
	content.add_child(_tools_content)

	# Items content area
	_items_content = VBoxContainer.new()
	_items_content.name = "ItemsContent"
	_items_content.visible = false
	_items_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_items_content.add_theme_constant_override("separation", 6)

	var items_scroll := _make_scroll()
	var items_grid := VBoxContainer.new()
	items_grid.name = "ItemsGrid"
	items_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	items_grid.add_theme_constant_override("separation", 6)
	items_scroll.add_child(items_grid)
	_items_content.add_child(items_scroll)
	content.add_child(_items_content)

	# Food content area (recipes — Use to activate a boost, or sell)
	_food_content = VBoxContainer.new()
	_food_content.name = "FoodContent"
	_food_content.visible = false
	_food_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_food_content.add_theme_constant_override("separation", 6)

	var food_scroll := _make_scroll()
	var food_grid := VBoxContainer.new()
	food_grid.name = "FoodGrid"
	food_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	food_grid.add_theme_constant_override("separation", 6)
	food_scroll.add_child(food_grid)
	_food_content.add_child(food_scroll)
	content.add_child(_food_content)

	# Gems content area (sell gemstones from gold panning)
	_gems_content = VBoxContainer.new()
	_gems_content.name = "GemsContent"
	_gems_content.visible = false
	_gems_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_gems_content.add_theme_constant_override("separation", 6)

	var gems_scroll := _make_scroll()
	var gems_grid := VBoxContainer.new()
	gems_grid.name = "GemsGrid"
	gems_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gems_grid.add_theme_constant_override("separation", 6)
	gems_scroll.add_child(gems_grid)
	_gems_content.add_child(gems_scroll)
	content.add_child(_gems_content)

	# Back button at bottom
	var back_btn := Button.new()
	back_btn.text = "Back"
	back_btn.add_theme_font_size_override("font_size", 14)
	back_btn.custom_minimum_size = Vector2(0, 48)
	back_btn.pressed.connect(_on_back_pressed)
	content.add_child(back_btn)


## ── Private: Tab switching ───────────────────────────────────────


func _on_tab(tab_name: String) -> void:
	_show_tab(tab_name)


func _show_tab(tab_name: String) -> void:
	_current_tab = tab_name
	var tab_idx := VALID_TABS.find(tab_name)
	if tab_idx >= 0:
		PlayerData.set_market_pref("last_tab", tab_idx)
	# Show the active tab's Qty + Sort dropdowns inside the shared QtyRow
	var is_tiles_or_tools := (tab_name == "tiles" or tab_name == "tools")
	var is_items_or_food := (tab_name == "items" or tab_name == "food")
	if _qty_dropdown:
		_qty_dropdown.visible = is_tiles_or_tools
	if _seed_qty_dropdown:
		_seed_qty_dropdown.visible = (tab_name == "seeds")
	if _items_qty_dropdown:
		_items_qty_dropdown.visible = is_items_or_food
	if _gems_qty_dropdown:
		_gems_qty_dropdown.visible = (tab_name == "gems")
	if _sort_label:
		_sort_label.visible = (tab_name != "food")
	if _sort_dropdown:
		_sort_dropdown.visible = is_tiles_or_tools
	if _seeds_sort_dropdown:
		_seeds_sort_dropdown.visible = (tab_name == "seeds")
	if _items_sort_dropdown:
		_items_sort_dropdown.visible = (tab_name == "items")
	if _gems_sort_dropdown:
		_gems_sort_dropdown.visible = (tab_name == "gems")
	var show_storage := (tab_name == "tiles")
	var show_refresh := (tab_name != "items" and tab_name != "food")
	if _storage_btn != null and is_instance_valid(_storage_btn):
		_storage_btn.visible = show_storage
	if _refresh_btn != null and is_instance_valid(_refresh_btn):
		_refresh_btn.visible = true
		_refresh_btn.modulate.a = 1.0 if show_refresh else 0.0
		_refresh_btn.mouse_filter = Control.MOUSE_FILTER_STOP if show_refresh else Control.MOUSE_FILTER_IGNORE
		_refresh_btn.disabled = (not show_refresh) or (not PlayerData.can_refresh_market())
	if _actions_row != null and is_instance_valid(_actions_row):
		_actions_row.visible = true
	_tiles_scroll.visible = (tab_name == "tiles")
	_seeds_content.visible = (tab_name == "seeds")
	_tools_content.visible = (tab_name == "tools")
	_items_content.visible = (tab_name == "items")
	_food_content.visible = (tab_name == "food")
	_gems_content.visible = (tab_name == "gems")

	# Highlight active tab
	if _tab_bar:
		_tab_bar.get_node("TabTiles").modulate = Color(1.0, 0.85, 0.2) if tab_name == "tiles" else Color.WHITE
		_tab_bar.get_node("TabSeeds").modulate = Color(1.0, 0.85, 0.2) if tab_name == "seeds" else Color.WHITE
		_tab_bar.get_node("TabTools").modulate = Color(1.0, 0.85, 0.2) if tab_name == "tools" else Color.WHITE
		_tab_bar.get_node("TabItems").modulate = Color(1.0, 0.85, 0.2) if tab_name == "items" else Color.WHITE
		_tab_bar.get_node("TabFood").modulate = Color(1.0, 0.85, 0.2) if tab_name == "food" else Color.WHITE
		_tab_bar.get_node("TabGems").modulate = Color(1.0, 0.85, 0.2) if tab_name == "gems" else Color.WHITE

	# Rebuild active tab content
	match tab_name:
		"tiles":
			_rebuild_tiles_grid()
		"seeds":
			_rebuild_seed_shop()
		"tools":
			_rebuild_tool_shop()
		"items":
			_rebuild_items_tab()
		"food":
			_rebuild_food_tab()
		"gems":
			_rebuild_gems_tab()


## ── Private: Tiles Grid ──────────────────────────────────────────


func _make_scroll() -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.scroll_deadzone = 16
	return scroll


func _get_row_card_style() -> StyleBoxFlat:
	if _row_card_style == null:
		_row_card_style = StyleBoxFlat.new()
		_row_card_style.bg_color = Color(0.14, 0.14, 0.2, 0.65)
		_row_card_style.corner_radius_top_left = 4
		_row_card_style.corner_radius_top_right = 4
		_row_card_style.corner_radius_bottom_left = 4
		_row_card_style.corner_radius_bottom_right = 4
		_row_card_style.border_width_left = 1
		_row_card_style.border_width_right = 1
		_row_card_style.border_width_top = 1
		_row_card_style.border_width_bottom = 1
		_row_card_style.border_color = Color(0.26, 0.26, 0.36, 0.5)
		_row_card_style.content_margin_left = 8
		_row_card_style.content_margin_right = 8
		_row_card_style.content_margin_top = 6
		_row_card_style.content_margin_bottom = 6
	return _row_card_style


## Wraps a marketplace list row in a subtle card PanelContainer matching Inventory.
func _wrap_row_card(row: Control) -> PanelContainer:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", _get_row_card_style())
	card.add_child(row)
	return card


func _show_feedback(msg: String, is_error: bool = false) -> void:
	if _feedback_label == null or not is_instance_valid(_feedback_label):
		return
	_feedback_label.text = msg
	_feedback_label.modulate = Color(1.0, 0.45, 0.4, 1.0) if is_error else Color(0.45, 1.0, 0.55, 1.0)
	if _feedback_tween != null and _feedback_tween.is_valid():
		_feedback_tween.kill()
	if not is_inside_tree():
		return
	_feedback_tween = create_tween()
	_feedback_tween.tween_interval(1.4)
	_feedback_tween.tween_property(_feedback_label, "modulate:a", 0.0, 0.4)


func _buy_btn_text(qty: int, total_cost: int) -> String:
	if total_cost <= 0:
		return "Buy\nFREE" if qty <= 1 else "Buy ×%d\nFREE" % qty
	if qty <= 1:
		return "Buy\n%s" % PlayerData.format_number(total_cost)
	return "Buy ×%d\n%s" % [qty, PlayerData.format_number(total_cost)]


func _style_buy_row(icon_ctrl: Control, info_ctrl: Control, buy_btn: Button, can_buy: bool, out_of_stock: bool = false) -> void:
	var dim := Color.WHITE if can_buy else Color(0.6, 0.6, 0.65, 0.85)
	if icon_ctrl != null and is_instance_valid(icon_ctrl):
		icon_ctrl.modulate = dim
	if info_ctrl != null and is_instance_valid(info_ctrl):
		info_ctrl.modulate = dim
	if buy_btn != null and is_instance_valid(buy_btn):
		if out_of_stock:
			buy_btn.text = "Out of\nStock"
			buy_btn.modulate = Color(0.95, 0.6, 0.6, 0.9)
		else:
			buy_btn.modulate = Color.WHITE if can_buy else Color(0.65, 0.65, 0.7)


func _refresh_tab_in_place(tab_name: String) -> bool:
	var refreshers: Array = _row_refreshers.get(tab_name, [])
	if refreshers.is_empty():
		return false
	_refresh_coins_label()
	if _storage_btn != null and is_instance_valid(_storage_btn):
		_update_storage_btn(_storage_btn)
	_update_refresh_btn()
	if tab_name == "seeds":
		_refresh_seed_info_label()
	elif tab_name == "tools":
		_refresh_tool_info_label()
	for fn in refreshers:
		if fn is Callable and fn.is_valid():
			fn.call()
	return true


func _capture_scroll(grid: Control) -> Array:
	if grid == null or not is_instance_valid(grid):
		return [null, 0]
	var scroll := grid.get_parent() as ScrollContainer
	if scroll == null:
		return [null, 0]
	if not _pending_scroll.has(scroll):
		_pending_scroll[scroll] = scroll.scroll_vertical
	var token: int = int(_scroll_tokens.get(scroll, 0)) + 1
	_scroll_tokens[scroll] = token
	return [scroll, token]


func _restore_scroll(scroll_state: Array) -> void:
	var scroll := scroll_state[0] as ScrollContainer
	var token: int = int(scroll_state[1])
	if scroll == null or not is_instance_valid(scroll):
		return
	if int(_scroll_tokens.get(scroll, 0)) != token:
		return
	if not _pending_scroll.has(scroll):
		return
	var target: int = int(_pending_scroll[scroll])
	if target <= 0 or not is_inside_tree():
		_pending_scroll.erase(scroll)
		return
	## Wait one frame so queue_free() on old rows finishes and ScrollContainer
	## recalculates its content height before we apply scroll_vertical.
	await get_tree().process_frame
	if not is_instance_valid(scroll) or not is_inside_tree():
		return
	if int(_scroll_tokens.get(scroll, 0)) != token:
		return  ## a newer rebuild started; let it restore _pending_scroll[scroll]
	_pending_scroll.erase(scroll)
	scroll.scroll_vertical = target


func _swap_grid_children(grid: Control, staging: Control) -> void:
	for child in grid.get_children():
		child.queue_free()
	for child in staging.get_children():
		staging.remove_child(child)
		grid.add_child(child)
	staging.queue_free()
	_fit_labels_to_width(grid)


## Prevents long one-line labels inside item info columns or section headers from
## stretching ScrollContainers (which have horizontal scrolling disabled) wider
## than the screen.
func _fit_labels_to_width(node: Node) -> void:
	for child in node.get_children():
		if child is Label and node is VBoxContainer:
			var lbl := child as Label
			if lbl.autowrap_mode == TextServer.AUTOWRAP_OFF:
				lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_fit_labels_to_width(child)


func _rebuild_tiles_grid() -> void:
	var scroll_state := _capture_scroll(_market_grid)
	for child in _market_grid.get_children():
		child.queue_free()

	_refresh_coins_label()

	# Get piece definitions — skip enemy-only types
	var all_defs := PieceRegistry.get_all()
	var defs: Array = []
	for d in all_defs:
		if d != null and d.display_name != null and d.display_name != "":
			if d.piece_type == Piece.Type.CLAW or d.piece_type == Piece.Type.BITE:
				continue
			defs.append(d)

	# Sort based on dropdown (shared with the tools tab).
	var sort_mode: int = SortMode.COST
	if _sort_dropdown != null and is_instance_valid(_sort_dropdown):
		sort_mode = _sort_dropdown.get_selected_id()
	_apply_sort(defs, sort_mode,
		func(d): return d.display_name,
		func(d): return PlayerData.get_piece_price(d.piece_type),
		func(d): return PlayerData.get_shop_stock(d.piece_type),
		func(d): return PlayerData.count_in_inventory(d.piece_type))

	_row_refreshers["tiles"] = []
	var tile_refreshers: Array = _row_refreshers["tiles"]

	for def in defs:
		var pt: Piece.Type = def.piece_type
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row.mouse_filter = Control.MOUSE_FILTER_PASS

		# Icon
		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(48, 48)
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.tooltip_text = "%s\n%s" % [def.display_name, def.description]
		var icon := PieceSprites.get_icon(def.sprite_index)
		if icon:
			icon_btn.icon = icon
			icon_btn.expand_icon = true
		var icon_style := StyleBoxFlat.new()
		icon_style.bg_color = Color(0.18, 0.18, 0.28)
		icon_style.border_width_left = 1; icon_style.border_width_right = 1
		icon_style.border_width_top = 1; icon_style.border_width_bottom = 1
		icon_style.border_color = Color(0.35, 0.35, 0.5)
		icon_btn.add_theme_stylebox_override("normal", icon_style)
		row.add_child(icon_btn)

		# Info column
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = "%s  (%d pt)" % [def.display_name, def.base_points]
		name_lbl.add_theme_font_size_override("font_size", 12)
		name_lbl.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
		info.add_child(name_lbl)
		var price_lbl := Label.new()
		price_lbl.add_theme_font_size_override("font_size", 11)
		price_lbl.add_theme_color_override("font_color", Color(0.85, 0.85, 0.8))
		info.add_child(price_lbl)
		row.add_child(info)

		# Buy button (stays clickable so blocked taps can show a clear message)
		var buy_btn := Button.new()
		buy_btn.add_theme_font_size_override("font_size", 11)
		buy_btn.custom_minimum_size = Vector2(64, 48)
		buy_btn.pressed.connect(_on_buy_piece.bind(pt))
		row.add_child(buy_btn)

		# Sell button — shows the coin payout for the current quantity selection.
		var sell_btn := Button.new()
		sell_btn.add_theme_font_size_override("font_size", 11)
		sell_btn.custom_minimum_size = Vector2(60, 48)
		sell_btn.pressed.connect(_on_sell_piece.bind(pt))
		row.add_child(sell_btn)

		var refresh_row := func() -> void:
			if not is_instance_valid(row):
				return
			var price := PlayerData.get_piece_price(pt)
			var owned := PlayerData.count_in_inventory(pt)
			var stock: int = PlayerData.get_shop_stock(pt) if pt != Piece.Type.PAWN else 99
			var price_text := "FREE" if price == 0 else "%s coins" % PlayerData.format_number(price)
			price_lbl.text = "Buy: %s : Sell: %s\nIn Stock: %d : In Inventory: %d" % [
				price_text, PlayerData.format_number(price / 2), stock, owned]

			var sel_qty := _get_qty()
			var space: int = maxi(PlayerData.MAX_INVENTORY - PlayerData.get_inventory_size(), 0)
			var display_qty := sel_qty
			if sel_qty == QTY_MAX:
				var unit_p: int = maxi(price, 1)
				var max_q := mini(int(PlayerData.coins / unit_p), space)
				if pt != Piece.Type.PAWN:
					max_q = mini(max_q, stock)
				display_qty = maxi(max_q, 1)
			var total_cost := price * display_qty
			buy_btn.text = _buy_btn_text(display_qty, total_cost)
			var out_of_stock := (stock <= 0 and pt != Piece.Type.PAWN)
			var can_buy := (not out_of_stock) and space > 0 and PlayerData.coins >= price
			_style_buy_row(icon_btn, info, buy_btn, can_buy, out_of_stock)

			sell_btn.text = _sell_btn_text(_resolve_sell_qty(_qty_dropdown, owned), price / 2)
			sell_btn.disabled = (owned <= 0)

		refresh_row.call()
		tile_refreshers.append(refresh_row)

		_market_grid.add_child(_wrap_row_card(row))
	_fit_labels_to_width(_market_grid)
	_restore_scroll(scroll_state)


## ── Private: Buy/Sell tiles (Req 9.4 — immediate write) ──────────


func _on_buy_piece(piece_type: Piece.Type) -> void:
	var piece_def := PieceRegistry.get_def(piece_type)
	var piece_name: String = piece_def.display_name if piece_def != null else "Tile"
	var price := PlayerData.get_piece_price(piece_type)
	if piece_type != Piece.Type.PAWN and PlayerData.get_shop_stock(piece_type) <= 0:
		_show_feedback("%s is out of stock!" % piece_name, true)
		return
	if PlayerData.get_inventory_size() >= PlayerData.MAX_INVENTORY:
		var msg := "Inventory full (%d/%d)!" % [
			PlayerData.get_inventory_size(), PlayerData.MAX_INVENTORY]
		if PlayerData.can_buy_storage():
			msg += " Upgrade storage above."
			_pulse_storage_btn()
		_show_feedback(msg, true)
		return
	var qty := _get_qty()
	## "Max" — buy as many as coins, stock, and inventory space allow.
	if qty == QTY_MAX:
		var unit_p: int = maxi(price, 1)
		var affordable: int = int(PlayerData.coins / unit_p)
		var space: int = PlayerData.MAX_INVENTORY - PlayerData.get_inventory_size()
		qty = mini(affordable, space)
		if piece_type != Piece.Type.PAWN:
			qty = mini(qty, PlayerData.get_shop_stock(piece_type))
		if qty <= 0:
			_show_feedback("Not enough coins! Need %s" % PlayerData.format_coins(price), true)
			return
		## purchase_tiles clamps each call to MAX_PURCHASE_QTY, so buy in batches
		## until the whole "Max" amount is purchased.
		var bought := 0
		_suppress_signal_refresh = true
		while bought < qty and PlayerData.purchase_tiles(piece_type, qty - bought):
			var step: int = mini(qty - bought, PlayerData.MAX_PURCHASE_QTY)
			bought += step
		_suppress_signal_refresh = false
		if bought > 0:
			_refresh_tab_in_place("tiles")
			_show_feedback("Bought %d× %s (-%s)" % [bought, piece_name, PlayerData.format_coins(price * bought)])
			purchase_completed.emit()
		else:
			_show_feedback("Can't buy %s right now." % piece_name, true)
		return
	if PlayerData.coins < price * qty:
		var need := price * qty - PlayerData.coins
		_show_feedback("Not enough coins! Need %s more" % PlayerData.format_coins(need), true)
		return
	_suppress_signal_refresh = true
	var success := PlayerData.purchase_tiles(piece_type, qty)
	_suppress_signal_refresh = false
	if success:
		_refresh_tab_in_place("tiles")
		_show_feedback("Bought %d× %s (-%s)" % [qty, piece_name, PlayerData.format_coins(price * qty)])
		purchase_completed.emit()
	else:
		_show_feedback("Not enough stock or space for %s!" % piece_name, true)


func _on_sell_piece(piece_type: Piece.Type) -> void:
	var qty := _get_qty()
	var owned := PlayerData.count_in_inventory(piece_type)
	if owned <= 0:
		_show_feedback("None to sell!", true)
		return
	## "Max" sells everything owned of this piece. sell_tiles already handles the
	## full quantity in ONE pass (single inventory scan + single save), so call
	## it once rather than looping per-tile — looping is O(n²) on the inventory
	## array plus one save per tile, which froze the app on large stacks.
	var to_sell := owned if qty == QTY_MAX else mini(qty, owned)
	if to_sell > 0:
		if not await _confirm_sale(ItemKeyRegistry.tile_key(piece_type), to_sell):
			return
		var piece_def := PieceRegistry.get_def(piece_type)
		var piece_name: String = piece_def.display_name if piece_def != null else "Tile"
		var payout := (PlayerData.get_piece_price(piece_type) / 2) * to_sell
		_suppress_signal_refresh = true
		PlayerData.sell_tiles(piece_type, to_sell)
		_suppress_signal_refresh = false
		_refresh_tab_in_place("tiles")
		_show_feedback("Sold %d× %s (+%s)" % [to_sell, piece_name, PlayerData.format_coins(payout)])


## Asks "Sell N × Item for X coins?" before any sale back to the game.
## Returns true if the player confirmed.
func _confirm_sale(key: String, qty: int) -> bool:
	if not bool(PlayerData.get_market_pref("confirm_sell", true)):
		return true
	var coins := -1
	if get_node_or_null("/root/Social") != null:
		coins = Social.profiles.sell_value(key) * qty
	return await SellConfirm.ask(self, SellConfirm.text_for(qty, ItemKeyRegistry.display_name(key), coins))


func _get_qty() -> int:
	if _qty_dropdown == null or not is_instance_valid(_qty_dropdown):
		return 1
	return _qty_dropdown.get_selected_id()


## ── Private: Seed Shop ───────────────────────────────────────────


func _rebuild_seed_shop() -> void:
	_seed_shop_gen += 1
	var gen := _seed_shop_gen
	World.garden._check_seed_shop_refresh()
	if get_node_or_null("/root/World") != null:
		World.orchard._check_sapling_shop_refresh()

	var shop_grid = _seeds_content.find_child("SeedShopGrid", true, false)
	if shop_grid == null:
		return

	var scroll_state := _capture_scroll(shop_grid)

	# Update info label
	_refresh_seed_info_label()

	## Build into an off-tree staging container so shop_grid keeps its existing
	## rows (and height) during async icon/frame awaits instead of collapsing
	## and jumping the ScrollContainer to 0 mid-rebuild.
	var staging := VBoxContainer.new()
	_row_refreshers["seeds"] = []
	var seed_refreshers: Array = _row_refreshers["seeds"]

	## Build a sorted list of seed indices per the selected sort mode.
	## Locked Flower Shop flowers are hidden until the shop reaches their level
	## (still listed if you already own some of those seeds, so you can sell them).
	var seed_indices: Array = []
	for si in range(GardenData.PLANT_DEFS.size()):
		if World.garden.is_plant_unlocked(si) or World.garden.get_seed_count(si) > 0:
			seed_indices.append(si)
	_apply_sort(seed_indices, _sort_mode_seeds,
		func(idx): return str(GardenData.PLANT_DEFS[idx].get("name", "")),
		func(idx): return int(GardenData.PLANT_DEFS[idx].get("seed_cost", 0)),
		func(idx): return World.garden.get_seed_shop_stock(idx),
		func(idx): return World.garden.get_seed_count(idx))

	var _seed_batch := 0
	for i in seed_indices:
		_seed_batch += 1
		if _seed_batch % 10 == 0:
			await get_tree().process_frame
			if gen != _seed_shop_gen or not is_instance_valid(shop_grid):
				staging.queue_free()
				return  ## a newer rebuild took over
		var def: Dictionary = GardenData.PLANT_DEFS[i]
		var stock: int = World.garden.get_seed_shop_stock(i)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_PASS

		# Seed icon (first frame of spritesheet)
		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(42, 42)
		icon_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_btn.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var tex: Texture2D = await LazyLoader.fetch(def["sprite"]) as Texture2D
		if gen != _seed_shop_gen or not is_instance_valid(shop_grid):
			row.queue_free()
			icon_btn.queue_free()
			staging.queue_free()
			return  ## a newer rebuild took over
		if tex:
			var frame_w: float = tex.get_width() / 4.0
			var atlas := AtlasTexture.new()
			atlas.atlas = tex
			atlas.region = Rect2(0, 0, frame_w, tex.get_height())
			icon_btn.icon = _crop_atlas_to_used(atlas, 24)
			icon_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			icon_btn.expand_icon = true
		var icon_style := StyleBoxFlat.new()
		icon_style.bg_color = Color(0.18, 0.28, 0.18)
		icon_style.set_content_margin_all(4)
		icon_style.border_width_left = 1; icon_style.border_width_right = 1
		icon_style.border_width_top = 1; icon_style.border_width_bottom = 1
		icon_style.border_color = Color(0.35, 0.5, 0.35)
		icon_btn.add_theme_stylebox_override("normal", icon_style)
		row.add_child(icon_btn)

		# Name + cost + harvest info
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = "%s — %s" % [def["name"], PlayerData.format_number(def["seed_cost"])]
		name_lbl.add_theme_font_size_override("font_size", 12)
		name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
		info.add_child(name_lbl)
		var detail_lbl := Label.new()
		var effective_secs: float = World.garden.get_effective_harvest_time(i)
		var time_text := FormatUtils.format_duration(effective_secs)
		## Crops are sold (not auto-harvested) — show the per-crop MARKETPLACE sell
		## value including the garden-profit prestige, so players see what one
		## harvested crop will fetch.
		var crop_id: String = PlayerData.get_crop_id_for_plant_type(i)
		var sell_value: int = PlayerData.get_crop_sell_price(crop_id) if crop_id != "" \
				else int(def["reward"] * PlayerData.get_garden_profit_multiplier())
		detail_lbl.add_theme_font_size_override("font_size", 9)
		detail_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
		detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
		info.add_child(detail_lbl)
		row.add_child(info)

		# Buy button (stays clickable so blocked taps can show a clear message)
		var buy_btn := Button.new()
		buy_btn.add_theme_font_size_override("font_size", 11)
		buy_btn.custom_minimum_size = Vector2(62, 48)
		buy_btn.pressed.connect(_on_buy_seed.bind(i))
		row.add_child(buy_btn)

		# Sell button — sells owned seeds at half their buy price (uses the seed
		# qty dropdown). Disabled when none are owned.
		var sell_btn := Button.new()
		sell_btn.add_theme_font_size_override("font_size", 11)
		sell_btn.custom_minimum_size = Vector2(56, 48)
		sell_btn.pressed.connect(_on_sell_seed.bind(i))
		row.add_child(sell_btn)

		var plant_idx: int = i
		var seed_cost: int = int(def["seed_cost"])
		var refresh_seed_row := func() -> void:
			if not is_instance_valid(row):
				return
			var cur_stock: int = World.garden.get_seed_shop_stock(plant_idx)
			var cur_owned: int = World.garden.get_seed_count(plant_idx)
			detail_lbl.text = "%s | Crop:%s | Sellback:%s | Stk:%d | Own:%d" % [
				time_text, PlayerData.format_coins(sell_value),
				PlayerData.format_coins(PlayerData.get_seed_sell_value(plant_idx)),
				cur_stock, cur_owned]

			var sel_qty := _get_seed_qty()
			var space: int = maxi(World.garden.MAX_SEED_STORAGE - World.garden.get_total_seeds_and_saplings(), 0)
			var display_qty := sel_qty
			if sel_qty == QTY_MAX:
				var max_q := mini(int(PlayerData.coins / maxi(seed_cost, 1)), mini(cur_stock, space))
				display_qty = maxi(max_q, 1)
			var total_cost := seed_cost * display_qty
			buy_btn.text = _buy_btn_text(display_qty, total_cost)
			var out_of_stock: bool = cur_stock <= 0
			var can_buy: bool = (not out_of_stock) and PlayerData.coins >= seed_cost and space > 0
			_style_buy_row(icon_btn, info, buy_btn, can_buy, out_of_stock)

			sell_btn.text = _sell_btn_text(_seed_sell_qty(cur_owned), PlayerData.get_seed_sell_value(plant_idx))
			sell_btn.disabled = cur_owned <= 0

		refresh_seed_row.call()
		seed_refreshers.append(refresh_seed_row)

		staging.add_child(_wrap_row_card(row))

	# Tree Saplings section in Seed Shop
	if get_node_or_null("/root/World") != null:
		var sep := HSeparator.new()
		staging.add_child(sep)

		var sapling_header := Label.new()
		sapling_header.text = "── Tree Saplings ──"
		sapling_header.add_theme_font_size_override("font_size", 13)
		sapling_header.add_theme_color_override("font_color", Color(0.5, 0.9, 0.5))
		sapling_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		staging.add_child(sapling_header)

		## Sort saplings by the same mode as seeds (within their own section).
		var sapling_indices: Array = []
		for ti in range(World.orchard.TREE_DEFS.size()):
			sapling_indices.append(ti)
		_apply_sort(sapling_indices, _sort_mode_seeds,
			func(idx): return str(World.orchard.TREE_DEFS[idx].get("fruit_name", "")),
			func(idx): return int(World.orchard.TREE_DEFS[idx].get("sapling_cost", 0)),
			func(idx): return World.orchard.get_sapling_shop_stock(idx),
			func(idx): return World.orchard.get_sapling_count(idx))

		for t in sapling_indices:
			var t_def: Dictionary = World.orchard.TREE_DEFS[t]
			var stock: int = World.orchard.get_sapling_shop_stock(t)
			var t_row := HBoxContainer.new()
			t_row.add_theme_constant_override("separation", 8)
			t_row.mouse_filter = Control.MOUSE_FILTER_PASS

			var t_icon := Button.new()
			t_icon.custom_minimum_size = Vector2(42, 42)
			t_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			t_icon.focus_mode = Control.FOCUS_NONE
			t_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			t_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			## Show the stage-0 sapling sprite (first frame in each tree's row),
			## cropped with a minimum 24px box so small saplings stay legible
			## without blowing up to fill the frame.
			var atlas := _crop_atlas_to_used(World.orchard.get_tree_texture(t, 0), 24)
			if atlas:
				t_icon.icon = atlas
				t_icon.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
				t_icon.expand_icon = true
			var icon_style := StyleBoxFlat.new()
			icon_style.bg_color = Color(0.2, 0.3, 0.2)
			icon_style.set_content_margin_all(4)
			icon_style.border_width_left = 1; icon_style.border_width_right = 1
			icon_style.border_width_top = 1; icon_style.border_width_bottom = 1
			icon_style.border_color = Color(0.4, 0.7, 0.4)
			t_icon.add_theme_stylebox_override("normal", icon_style)
			t_row.add_child(t_icon)

			var t_info := VBoxContainer.new()
			t_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var t_name := Label.new()
			t_name.text = "%s Sapling — %s" % [t_def["fruit_name"], PlayerData.format_number(t_def["sapling_cost"])]
			t_name.add_theme_font_size_override("font_size", 12)
			t_name.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
			t_info.add_child(t_name)

			var t_detail := Label.new()
			t_detail.add_theme_font_size_override("font_size", 9)
			t_detail.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
			t_info.add_child(t_detail)
			t_row.add_child(t_info)

			var t_buy_btn := Button.new()
			t_buy_btn.add_theme_font_size_override("font_size", 11)
			t_buy_btn.custom_minimum_size = Vector2(62, 48)
			t_buy_btn.pressed.connect(_on_buy_sapling.bind(t))
			t_row.add_child(t_buy_btn)

			# Sell button — sells owned saplings at half buy price (seed qty
			# dropdown). Disabled when none are owned.
			var t_sell_btn := Button.new()
			t_sell_btn.add_theme_font_size_override("font_size", 11)
			t_sell_btn.custom_minimum_size = Vector2(56, 48)
			t_sell_btn.pressed.connect(_on_sell_sapling.bind(t))
			t_row.add_child(t_sell_btn)

			var tree_idx: int = t
			var sap_cost: int = int(t_def["sapling_cost"])
			var fruit_name: String = str(t_def["fruit_name"])
			var fruit_price: int = int(t_def["fruit_sell_price"])
			var refresh_sap_row := func() -> void:
				if not is_instance_valid(t_row):
					return
				var cur_stock: int = World.orchard.get_sapling_shop_stock(tree_idx)
				var cur_owned: int = World.orchard.get_sapling_count(tree_idx)
				t_detail.text = "Stk:%d | Own:%d | Sellback:%s | %s fruit:%s" % [
					cur_stock, cur_owned,
					PlayerData.format_coins(World.orchard.get_sapling_sell_value(tree_idx)),
					fruit_name, PlayerData.format_coins(fruit_price)]

				var sel_qty := _get_seed_qty()
				var space: int = maxi(World.garden.MAX_SEED_STORAGE - World.garden.get_total_seeds_and_saplings(), 0)
				var display_qty := sel_qty
				if sel_qty == QTY_MAX:
					var max_q := mini(int(PlayerData.coins / maxi(sap_cost, 1)), mini(cur_stock, space))
					display_qty = maxi(max_q, 1)
				var total_cost := sap_cost * display_qty
				t_buy_btn.text = _buy_btn_text(display_qty, total_cost)
				var out_of_stock: bool = cur_stock <= 0
				var can_buy: bool = (not out_of_stock) and PlayerData.coins >= sap_cost and space > 0
				_style_buy_row(t_icon, t_info, t_buy_btn, can_buy, out_of_stock)

				t_sell_btn.text = _sell_btn_text(_seed_sell_qty(cur_owned), World.orchard.get_sapling_sell_value(tree_idx))
				t_sell_btn.disabled = cur_owned <= 0

			refresh_sap_row.call()
			seed_refreshers.append(refresh_sap_row)

			staging.add_child(_wrap_row_card(t_row))
	_swap_grid_children(shop_grid, staging)
	_restore_scroll(scroll_state)


## Crops an AtlasTexture's region to its non-transparent pixels (padded to at
## least `min_box` px within the cell) so small sprites inside tall cells
## (e.g. stage-0 tree saplings) are legible without over-zooming.
func _crop_atlas_to_used(tex: Texture2D, min_box: int = 24) -> Texture2D:
	if not (tex is AtlasTexture):
		return tex
	var atlas_tex := tex as AtlasTexture
	if atlas_tex.atlas == null:
		return tex
	var img := atlas_tex.atlas.get_image()
	if img == null:
		return tex
	var region_i := Rect2i(atlas_tex.region)
	if region_i.size.x <= 0 or region_i.size.y <= 0:
		return tex
	var sub := img.get_region(region_i)
	var used := sub.get_used_rect()
	if not used.has_area():
		return tex
	var target_w := mini(maxi(used.size.x, min_box), region_i.size.x)
	var target_h := mini(maxi(used.size.y, min_box), region_i.size.y)
	var cx := used.position.x + used.size.x / 2
	var cy := used.position.y + used.size.y / 2
	var x0 := clampi(cx - target_w / 2, 0, region_i.size.x - target_w)
	var y0 := clampi(cy - target_h / 2, 0, region_i.size.y - target_h)
	var cropped := AtlasTexture.new()
	cropped.atlas = atlas_tex.atlas
	cropped.region = Rect2(atlas_tex.region.position + Vector2(x0, y0), Vector2(target_w, target_h))
	return cropped


func _get_seed_qty() -> int:
	if _seed_qty_dropdown != null and is_instance_valid(_seed_qty_dropdown):
		return _seed_qty_dropdown.get_item_id(_seed_qty_dropdown.selected)
	return 1


func _on_buy_seed(plant_type: int) -> void:
	var def: Dictionary = GardenData.PLANT_DEFS[plant_type]
	var seed_name: String = str(def["name"])
	var cost: int = int(def["seed_cost"])
	var stock: int = World.garden.get_seed_shop_stock(plant_type)
	if stock <= 0:
		_show_feedback("%s is out of stock!" % seed_name, true)
		return
	var space: int = World.garden.MAX_SEED_STORAGE - World.garden.get_total_seeds_and_saplings()
	if space <= 0:
		_show_feedback("Seed/Sapling storage full!", true)
		return
	var qty: int = _get_seed_qty()
	var affordable_qty := int(PlayerData.coins / maxi(cost, 1))
	if qty != QTY_MAX and PlayerData.coins < cost * qty:
		var need := cost * qty - PlayerData.coins
		_show_feedback("Not enough coins! Need %s more" % PlayerData.format_coins(need), true)
		return
	## "Max" — the affordability/stock/space clamps below determine the amount.
	if qty == QTY_MAX:
		qty = maxi(affordable_qty, maxi(stock, space))
	qty = mini(qty, mini(affordable_qty, mini(stock, space)))
	if qty <= 0:
		_show_feedback("Not enough coins! Need %s" % PlayerData.format_coins(cost), true)
		return
	_suppress_signal_refresh = true
	if not World.garden.consume_seed_shop_stock(plant_type, qty):
		_suppress_signal_refresh = false
		_show_feedback("%s is out of stock!" % seed_name, true)
		return
	PlayerData.coins -= cost * qty
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	World.garden.add_seeds(plant_type, qty)
	_suppress_signal_refresh = false
	if not _refresh_tab_in_place("seeds"):
		_rebuild_seed_shop()
	_show_feedback("Bought %d× %s (-%s)" % [qty, seed_name, PlayerData.format_coins(cost * qty)])


func _on_buy_sapling(tree_type: int) -> void:
	if get_node_or_null("/root/World") == null:
		return
	var def: Dictionary = World.orchard.get_tree_def(tree_type)
	var sap_name: String = "%s Sapling" % str(def.get("fruit_name", "Tree"))
	var cost: int = int(def.get("sapling_cost", 0))
	var stock: int = World.orchard.get_sapling_shop_stock(tree_type)
	if stock <= 0:
		_show_feedback("%s is out of stock!" % sap_name, true)
		return
	var space: int = World.garden.MAX_SEED_STORAGE - World.garden.get_total_seeds_and_saplings()
	if space <= 0:
		_show_feedback("Seed/Sapling storage full!", true)
		return

	## Honor the seed-tab quantity selector (saplings live in the seeds tab).
	var qty: int = _get_seed_qty()
	var affordable: int = int(PlayerData.coins / maxi(cost, 1))
	if qty != QTY_MAX and PlayerData.coins < cost * qty:
		var need := cost * qty - PlayerData.coins
		_show_feedback("Not enough coins! Need %s more" % PlayerData.format_coins(need), true)
		return
	if qty == QTY_MAX:
		qty = maxi(affordable, maxi(stock, space))
	## Clamp by affordability, shop stock, and shared seed/sapling storage space.
	qty = mini(qty, mini(affordable, mini(stock, space)))
	if qty <= 0:
		_show_feedback("Not enough coins! Need %s" % PlayerData.format_coins(cost), true)
		return

	_suppress_signal_refresh = true
	if not World.orchard.consume_sapling_shop_stock(tree_type, qty):
		_suppress_signal_refresh = false
		_show_feedback("%s is out of stock!" % sap_name, true)
		return
	PlayerData.coins -= cost * qty
	World.orchard.add_saplings(tree_type, qty)
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	_suppress_signal_refresh = false
	if not _refresh_tab_in_place("seeds"):
		_rebuild_seed_shop()
	_show_feedback("Bought %d× %s (-%s)" % [qty, sap_name, PlayerData.format_coins(cost * qty)])


## Returns the seed-tab quantity selection (from _seed_qty_dropdown), resolving
## "Max"/QTY_MAX to `owned` and clamping to it. Defaults to 1 if unavailable.
func _seed_sell_qty(owned: int) -> int:
	var sel := _get_seed_qty()
	if sel == QTY_MAX:
		return owned
	return mini(sel, owned)


func _on_sell_seed(plant_type: int) -> void:
	var qty := _seed_sell_qty(World.garden.get_seed_count(plant_type))
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.seed_key(plant_type), qty):
		return
	_suppress_signal_refresh = true
	var gained := PlayerData.sell_seed(plant_type, qty)
	_suppress_signal_refresh = false
	if gained > 0:
		if not _refresh_tab_in_place("seeds"):
			_rebuild_seed_shop()
		var seed_name := str(GardenData.PLANT_DEFS[plant_type].get("name", "Seed"))
		_show_feedback("Sold %d× %s (+%s)" % [qty, seed_name, PlayerData.format_coins(gained)])


func _on_sell_sapling(tree_type: int) -> void:
	if get_node_or_null("/root/World") == null:
		return
	var qty := _seed_sell_qty(World.orchard.get_sapling_count(tree_type))
	var skey := ItemKeyRegistry.sapling_key(str(World.orchard.get_tree_def(tree_type).get("id", "")))
	if qty <= 0 or not await _confirm_sale(skey, qty):
		return
	_suppress_signal_refresh = true
	var gained: int = World.orchard.sell_sapling(tree_type, qty)
	_suppress_signal_refresh = false
	if gained > 0:
		if not _refresh_tab_in_place("seeds"):
			_rebuild_seed_shop()
		var sap_name := "%s Sapling" % str(World.orchard.get_tree_def(tree_type).get("fruit_name", "Tree"))
		_show_feedback("Sold %d× %s (+%s)" % [qty, sap_name, PlayerData.format_coins(gained)])


## ── Private: Tool Shop ───────────────────────────────────────────


func _rebuild_tool_shop() -> void:
	_tool_shop_gen += 1
	var gen := _tool_shop_gen
	PlayerData._check_tool_shop_refresh()

	var tool_grid = _tools_content.find_child("ToolShopGrid", true, false)
	if tool_grid == null:
		return

	var scroll_state := _capture_scroll(tool_grid)

	# Update info label
	_refresh_tool_info_label()

	var staging := VBoxContainer.new()
	_row_refreshers["tools"] = []
	var tool_refreshers: Array = _row_refreshers["tools"]

	## Deep Mine Excavator — one-time 5,000,000c unlock (shown once Deep Mine is
	## unlocked). Always pinned at the top, above the sorted tool rows.
	_add_excavator_row(staging, tool_refreshers)

	## Sort the tool list by the shared Qty/Sort dropdown (same as the tiles tab).
	var tool_defs: Array = PlayerData.TOOL_DEFS.duplicate()
	var tool_sort_mode: int = SortMode.COST
	if _sort_dropdown != null and is_instance_valid(_sort_dropdown):
		tool_sort_mode = _sort_dropdown.get_selected_id()
	_apply_sort(tool_defs, tool_sort_mode,
		func(d): return str(d.get("name", "")),
		func(d): return int(d.get("price", 0)),
		func(d): return PlayerData.get_tool_shop_stock(int(d.get("id", 0))),
		func(d): return PlayerData.get_tool_count(int(d.get("id", 0))))

	var _tool_batch := 0
	for def in tool_defs:
		_tool_batch += 1
		if _tool_batch % 10 == 0:
			await get_tree().process_frame
			if gen != _tool_shop_gen or not is_instance_valid(tool_grid):
				staging.queue_free()
				return
		var tid: int = int(def["id"])
		var stock: int = PlayerData.get_tool_shop_stock(tid)
		var owned: int = PlayerData.get_tool_count(tid)
		var price: int = PlayerData.get_tool_buy_price(tid)
		var is_permanent: bool = bool(def.get("permanent", false))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_PASS

		# Tool icon
		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(40, 40)
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tool_tex: Texture2D = await LazyLoader.fetch(def.get("sprite", "")) as Texture2D
		if gen != _tool_shop_gen or not is_instance_valid(tool_grid):
			row.queue_free()
			icon_btn.queue_free()
			staging.queue_free()
			return
		if tool_tex:
			var sprite := TextureRect.new()
			sprite.texture = tool_tex
			sprite.custom_minimum_size = Vector2(32, 32)
			sprite.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			sprite.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			sprite.set_anchors_preset(Control.PRESET_FULL_RECT)
			sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
			icon_btn.add_child(sprite)
		row.add_child(icon_btn)

		# Name + description + info
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.add_theme_font_size_override("font_size", 12)
		name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
		info.add_child(name_lbl)
		var desc_lbl := Label.new()
		desc_lbl.add_theme_font_size_override("font_size", 9)
		desc_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
		info.add_child(desc_lbl)
		row.add_child(info)

		# Buy button (stays clickable when unowned so blocked taps show feedback)
		var buy_btn := Button.new()
		buy_btn.add_theme_font_size_override("font_size", 11)
		buy_btn.custom_minimum_size = Vector2(64, 48)
		buy_btn.pressed.connect(_on_buy_tool.bind(tid))
		row.add_child(buy_btn)

		# Sell button — non-permanent tools only (Tractor is permanent and never
		# sellable). Sells at half buy price using the top Qty dropdown.
		var sell_btn: Button = null
		if not is_permanent:
			sell_btn = Button.new()
			sell_btn.add_theme_font_size_override("font_size", 11)
			sell_btn.custom_minimum_size = Vector2(60, 48)
			sell_btn.pressed.connect(_on_sell_tool.bind(tid))
			row.add_child(sell_btn)

		var tool_name: String = str(def["name"])
		var tool_desc: String = str(def["description"])
		var refresh_tool_row := func() -> void:
			if not is_instance_valid(row):
				return
			var cur_stock: int = PlayerData.get_tool_shop_stock(tid)
			var cur_owned: int = PlayerData.get_tool_count(tid)
			var cur_price: int = PlayerData.get_tool_buy_price(tid)
			if is_permanent and cur_owned > 0:
				name_lbl.text = "%s — ✓ Owned" % tool_name
				name_lbl.modulate = Color(0.4, 1.0, 0.4)
				desc_lbl.text = tool_desc
				buy_btn.text = "Owned"
				buy_btn.disabled = true
				_style_buy_row(icon_btn, info, buy_btn, true, false)
			else:
				name_lbl.text = "%s — %s" % [tool_name, PlayerData.format_number(cur_price)]
				name_lbl.modulate = Color.WHITE
				if is_permanent:
					desc_lbl.text = tool_desc
					buy_btn.text = _buy_btn_text(1, cur_price)
					var can_buy := PlayerData.coins >= cur_price
					buy_btn.disabled = false
					_style_buy_row(icon_btn, info, buy_btn, can_buy, false)
				else:
					desc_lbl.text = "%s  |  Stock: %s  |  Owned: %s" % [
						tool_desc, PlayerData.format_number(cur_stock), PlayerData.format_number(cur_owned)]
					var sel_qty := _get_qty()
					var display_qty := sel_qty
					if sel_qty == QTY_MAX:
						var max_q := mini(int(PlayerData.coins / maxi(cur_price, 1)), cur_stock)
						display_qty = maxi(max_q, 1)
					buy_btn.text = _buy_btn_text(display_qty, cur_price * display_qty)
					var out_of_stock := cur_stock <= 0
					var can_buy := (not out_of_stock) and PlayerData.coins >= cur_price
					buy_btn.disabled = false
					_style_buy_row(icon_btn, info, buy_btn, can_buy, out_of_stock)
			if sell_btn != null:
				sell_btn.text = _sell_btn_text(_resolve_sell_qty(_qty_dropdown, cur_owned), cur_price / 2)
				sell_btn.disabled = cur_owned <= 0

		refresh_tool_row.call()
		tool_refreshers.append(refresh_tool_row)

		staging.add_child(_wrap_row_card(row))

	## Bronze / Silver / Gold tools you own (made at the Tool Forge). Sell-only
	## here; they're made from standard tools at the Miner's Source.
	_add_tiered_tool_rows(staging)
	_swap_grid_children(tool_grid, staging)
	_restore_scroll(scroll_state)


## Sell rows for owned tiered tools (uses the top Qty dropdown, like tools).
func _add_tiered_tool_rows(tool_grid: Control) -> void:
	var any := false
	for tid in TieredTools.TIERED_TOOL_IDS:
		for tier in range(TieredTools.MAX_TIER, 0, -1):
			var owned := TieredTools.count(tid, tier)
			if owned <= 0:
				continue
			if not any:
				var hdr := Label.new()
				hdr.text = "⛏ Forged tools (Bronze / Silver / Gold)"
				hdr.add_theme_font_size_override("font_size", 12)
				hdr.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
				tool_grid.add_child(hdr)
				any = true
			var unit := TieredTools.sell_value(tid, tier)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 8)
			var icon_btn := Button.new()
			icon_btn.custom_minimum_size = Vector2(40, 40)
			icon_btn.focus_mode = Control.FOCUS_NONE
			icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var tex := TieredTools.icon(tid, tier)
			if tex:
				var sprite := TextureRect.new()
				sprite.texture = tex
				sprite.custom_minimum_size = Vector2(32, 32)
				sprite.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				sprite.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				sprite.set_anchors_preset(Control.PRESET_FULL_RECT)
				sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
				icon_btn.add_child(sprite)
			row.add_child(icon_btn)
			var info := VBoxContainer.new()
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var name_lbl := Label.new()
			name_lbl.text = TieredTools.display_name(tid, tier)
			name_lbl.add_theme_font_size_override("font_size", 12)
			name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
			info.add_child(name_lbl)
			var desc_lbl := Label.new()
			desc_lbl.text = "%s  |  Owned: %s  |  Sells for %s each" % [
				TieredTools.effect_text(tid, tier), PlayerData.format_number(owned), PlayerData.format_number(unit)]
			desc_lbl.add_theme_font_size_override("font_size", 9)
			desc_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
			desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
			info.add_child(desc_lbl)
			row.add_child(info)
			var sell_btn := Button.new()
			sell_btn.text = _sell_btn_text(_resolve_sell_qty(_qty_dropdown, owned), unit)
			sell_btn.add_theme_font_size_override("font_size", 11)
			sell_btn.custom_minimum_size = Vector2(60, 48)
			sell_btn.pressed.connect(_on_sell_tiered_tool.bind(tid, tier))
			row.add_child(sell_btn)
			tool_grid.add_child(_wrap_row_card(row))


func _on_sell_tiered_tool(tool_id: int, tier: int) -> void:
	var owned := TieredTools.count(tool_id, tier)
	var qty := _resolve_sell_qty(_qty_dropdown, owned)
	if qty <= 0 or not await _confirm_sale(TieredTools.key(tool_id, tier), qty):
		return
	if TieredTools.sell(tool_id, tier, qty) > 0:
		_rebuild_tool_shop()
		_refresh_coins_label()


func _on_buy_tool(tool_id: int) -> void:
	var def: Dictionary = PlayerData.TOOL_DEFS[tool_id]
	var tool_name: String = str(def.get("name", "Tool"))
	var price: int = PlayerData.get_tool_buy_price(tool_id)
	var is_permanent: bool = bool(def.get("permanent", false))

	if is_permanent:
		if PlayerData.get_tool_count(tool_id) > 0:
			return
		if PlayerData.coins < price:
			_show_feedback("Not enough coins! Need %s more" % PlayerData.format_coins(price - PlayerData.coins), true)
			return
		# Permanent tools: buy once, no stock check needed
		_suppress_signal_refresh = true
		PlayerData.coins -= price
		PlayerData.add_tool(tool_id, 1)
		PlayerData.save_data()
		PlayerData.data_changed.emit()
		_suppress_signal_refresh = false
		if not _refresh_tab_in_place("tools"):
			_rebuild_tool_shop()
		_show_feedback("Bought %s (-%s)" % [tool_name, PlayerData.format_coins(price)])
		return

	var stock: int = PlayerData.get_tool_shop_stock(tool_id)
	if stock <= 0:
		_show_feedback("%s is out of stock!" % tool_name, true)
		return
	var qty: int = _get_qty()
	var affordable: int = int(PlayerData.coins / maxi(price, 1))
	if qty != QTY_MAX and PlayerData.coins < price * qty:
		_show_feedback("Not enough coins! Need %s more" % PlayerData.format_coins(price * qty - PlayerData.coins), true)
		return
	## "Max" — buy as many as coins and stock allow.
	if qty == QTY_MAX:
		qty = maxi(affordable, stock)
	qty = mini(qty, mini(affordable, stock))
	if qty <= 0:
		_show_feedback("Not enough coins! Need %s" % PlayerData.format_coins(price), true)
		return
	_suppress_signal_refresh = true
	if not PlayerData.consume_tool_shop_stock(tool_id, qty):
		_suppress_signal_refresh = false
		_show_feedback("%s is out of stock!" % tool_name, true)
		return
	PlayerData.coins -= price * qty
	PlayerData.add_tool(tool_id, qty)
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	_suppress_signal_refresh = false
	if not _refresh_tab_in_place("tools"):
		_rebuild_tool_shop()
	_show_feedback("Bought %d× %s (-%s)" % [qty, tool_name, PlayerData.format_coins(price * qty)])


## Sells a non-permanent tool at half its buy price, honoring the top Qty
## dropdown ("Max"/QTY_MAX sells all owned). Permanent tools (Tractor) are
## rejected by PlayerData.sell_tool, so this is a no-op for them.
func _on_sell_tool(tool_id: int) -> void:
	var owned := PlayerData.get_tool_count(tool_id)
	if owned <= 0:
		return
	var qty: int = _get_qty()
	if qty == QTY_MAX:
		qty = owned
	qty = mini(qty, owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.tool_key(tool_id), qty):
		return
	_suppress_signal_refresh = true
	var gained := PlayerData.sell_tool(tool_id, qty)
	_suppress_signal_refresh = false
	if gained > 0:
		if not _refresh_tab_in_place("tools"):
			_rebuild_tool_shop()
		var tool_name := str(PlayerData.TOOL_DEFS[tool_id].get("name", "Tool"))
		_show_feedback("Sold %d× %s (+%s)" % [qty, tool_name, PlayerData.format_coins(gained)])


## Adds the one-time Deep Mine Excavator purchase row (5,000,000c). Only appears
## once the Deep Mine is unlocked; shows "Owned" state after purchase.
func _add_excavator_row(tool_grid: Control, refreshers: Array = []) -> void:
	if get_node_or_null("/root/World") == null:
		return
	if not World.deep_mine.is_unlocked():
		return

	var price := DeepMineData.EXCAVATOR_COST

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_PASS

	# Icon
	var icon_btn := Button.new()
	icon_btn.custom_minimum_size = Vector2(40, 40)
	icon_btn.focus_mode = Control.FOCUS_NONE
	icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tex: Texture2D = World.deep_mine.get_excavator_texture()
	if tex:
		var sprite := TextureRect.new()
		sprite.texture = tex
		sprite.custom_minimum_size = Vector2(32, 32)
		sprite.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sprite.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		sprite.set_anchors_preset(Control.PRESET_FULL_RECT)
		sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_btn.add_child(sprite)
	row.add_child(icon_btn)

	# Name + description
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_lbl := Label.new()
	name_lbl.add_theme_font_size_override("font_size", 12)
	name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
	info.add_child(name_lbl)
	var desc_lbl := Label.new()
	desc_lbl.text = "Deep Mine: dig a full row without using shovels. Harvests faster than by hand, but risks damaging some of your treasures."
	desc_lbl.add_theme_font_size_override("font_size", 9)
	desc_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	info.add_child(desc_lbl)
	row.add_child(info)

	# Buy button
	var buy_btn := Button.new()
	buy_btn.add_theme_font_size_override("font_size", 11)
	buy_btn.custom_minimum_size = Vector2(64, 48)
	buy_btn.pressed.connect(_on_buy_excavator)
	row.add_child(buy_btn)

	var refresh_excavator := func() -> void:
		if not is_instance_valid(row):
			return
		var is_owned: bool = World.deep_mine.has_excavator()
		if is_owned:
			name_lbl.text = "Excavator — ✓ Owned"
			name_lbl.modulate = Color(0.4, 1.0, 0.4)
			buy_btn.text = "Owned"
			buy_btn.disabled = true
			_style_buy_row(icon_btn, info, buy_btn, true, false)
		else:
			name_lbl.text = "Excavator — %s" % PlayerData.format_number(price)
			name_lbl.modulate = Color.WHITE
			buy_btn.text = _buy_btn_text(1, price)
			var can_buy := PlayerData.coins >= price
			buy_btn.disabled = false
			_style_buy_row(icon_btn, info, buy_btn, can_buy, false)

	refresh_excavator.call()
	refreshers.append(refresh_excavator)

	tool_grid.add_child(_wrap_row_card(row))


func _on_buy_excavator() -> void:
	if World.deep_mine.has_excavator():
		return
	var price := DeepMineData.EXCAVATOR_COST
	if PlayerData.coins < price:
		_show_feedback("Not enough coins! Need %s more" % PlayerData.format_coins(price - PlayerData.coins), true)
		return
	_suppress_signal_refresh = true
	var ok: bool = World.deep_mine.buy_excavator()
	_suppress_signal_refresh = false
	if ok:
		if not _refresh_tab_in_place("tools"):
			_rebuild_tool_shop()
		_show_feedback("Bought Excavator (-%s)" % PlayerData.format_coins(price))
	else:
		_show_feedback("Can't buy Excavator right now.", true)


## ── Private: Items Tab ───────────────────────────────────────────


func _rebuild_items_tab() -> void:
	_items_tab_gen += 1
	var gen := _items_tab_gen
	var items_grid = _items_content.find_child("ItemsGrid", true, false)
	if items_grid == null:
		return

	var scroll_state := _capture_scroll(items_grid)

	var staging := VBoxContainer.new()

	_refresh_coins_label()

	## Render categories in a fixed order, each with a header (shown only when the
	## category has owned items). Sorting applies WITHIN each category.
	var has_any := false
	if await _render_crops_section(staging):
		has_any = true
	if gen != _items_tab_gen or not is_instance_valid(items_grid):
		staging.queue_free()
		return
	if await _render_fruit_section(staging):
		has_any = true
	if gen != _items_tab_gen or not is_instance_valid(items_grid):
		staging.queue_free()
		return
	if await _render_resources_section(staging):
		has_any = true
	if gen != _items_tab_gen or not is_instance_valid(items_grid):
		staging.queue_free()
		return
	if _render_presents_section(staging):
		has_any = true
	if await _render_jewelry_section(staging):
		has_any = true
	if gen != _items_tab_gen or not is_instance_valid(items_grid):
		staging.queue_free()
		return
	if _render_wonder_sell_section(staging):
		has_any = true
	if _render_bouquet_section(staging):
		has_any = true
	if _render_fertilizer_section(staging):
		has_any = true

	if not has_any:
		var empty_label := Label.new()
		empty_label.text = "No items available to sell.\nHarvest crops from your Garden, fruit from your Orchard, or find Diamond Rings!"
		empty_label.add_theme_font_size_override("font_size", 13)
		empty_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.65))
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		staging.add_child(empty_label)
	_swap_grid_children(items_grid, staging)
	_restore_scroll(scroll_state)


## ── Items tab: category renderers ───────────────────────────────
## Each returns true if it rendered at least one row (i.e. the player owns
## something in that category). A category header is shown only when non-empty.


## Wearable jewelry the player owns (rings/necklaces/misc — includes the Diamond
## Ring). Each row has a Sell button driven by the shared qty selector. Excludes
## horseshoes (slot "horse") and food recipes. Returns true if any were shown.
func _render_jewelry_section(items_grid: Control) -> bool:
	var jewelry_defs: Array = []
	for jid in PlayerData.jewelry_ids():
		var def := PlayerData.get_jewelry_def(jid)
		var slot := str(def.get("slot", ""))
		if slot == "horse":
			continue  ## horseshoes equip to a horse, not personal jewelry
		jewelry_defs.append(def)
	_apply_sort(jewelry_defs, _sort_mode_items,
		func(d): return str(d.get("name", "")),
		func(d): return PlayerData.get_jewelry_sell_value(str(d.get("id", ""))),
		func(_d): return 0,
		func(d): return PlayerData.get_jewelry_count(str(d.get("id", ""))))

	var rendered := false
	for def in jewelry_defs:
		var jid: String = str(def["id"])
		var count: int = PlayerData.get_jewelry_count(jid)
		if count <= 0:
			continue
		if not rendered:
			_add_category_header(items_grid, "Jewelry")
			rendered = true

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_PASS

		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(48, 48)
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tex: Texture2D = await LazyLoader.fetch(str(def.get("sprite", ""))) as Texture2D
		_add_icon_sprite(icon_btn, tex)
		row.add_child(icon_btn)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = str(def.get("name", jid))
		name_lbl.add_theme_font_size_override("font_size", 12)
		name_lbl.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
		info.add_child(name_lbl)
		var unit := PlayerData.get_jewelry_sell_value(jid)
		var detail_lbl := Label.new()
		detail_lbl.text = "Owned: %s  |  Sell: %s each" % [PlayerData.format_number(count), PlayerData.format_coins(unit)]
		detail_lbl.add_theme_font_size_override("font_size", 10)
		detail_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
		info.add_child(detail_lbl)
		row.add_child(info)

		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(count), unit)
		sell_btn.add_theme_font_size_override("font_size", 12)
		sell_btn.custom_minimum_size = Vector2(54, 48)
		sell_btn.pressed.connect(_on_sell_jewelry.bind(jid))
		row.add_child(sell_btn)

		items_grid.add_child(_wrap_row_card(row))
	return rendered


## Sells the selected qty of a jewelry item (shared Items-tab qty selector).
func _on_sell_jewelry(jid: String) -> void:
	var owned := PlayerData.get_jewelry_count(jid)
	var qty := _items_sell_qty(owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.item_key(jid), qty):
		return
	if PlayerData.sell_jewelry(jid, qty):
		_rebuild_items_tab()
		_refresh_coins_label()


## Orchard fruit, sorted by the selected mode. Returns true if any were shown.
func _render_fruit_section(items_grid: Control) -> bool:
	var fruit_defs: Array = []
	for fi in range(1, PlayerData.ITEM_DEFS.size()):
		fruit_defs.append(PlayerData.ITEM_DEFS[fi])
	_apply_sort(fruit_defs, _sort_mode_items,
		func(d): return str(d.get("name", "")),
		func(d): return PlayerData.get_fruit_sell_price(str(d.get("id", ""))),
		func(_d): return 0,
		func(d): return PlayerData.get_fruit_count(str(d.get("id", ""))))
	var rendered := false
	var _fruit_batch := 0
	for f_def in fruit_defs:
		var f_id: String = f_def["id"]
		var count: int = PlayerData.get_fruit_count(f_id)
		## Effective per-fruit PRICE (orchard prestige + Business District + jewelry).
		var value: int = PlayerData.get_fruit_sell_price(f_id)
		if count > 0:
			_fruit_batch += 1
			if _fruit_batch % 10 == 0:
				await get_tree().process_frame
			if not rendered:
				_add_category_header(items_grid, "Fruit")
				rendered = true
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 8)

			var icon_btn := Button.new()
			icon_btn.custom_minimum_size = Vector2(48, 48)
			icon_btn.focus_mode = Control.FOCUS_NONE
			icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var fruit_idx: int = f_def.get("fruit_index", 0)
			if get_node_or_null("/root/World") != null:
				var atlas = World.orchard.get_fruit_texture(fruit_idx)
				_add_icon_sprite(icon_btn, _crop_atlas_to_used(atlas, 16))
			var icon_style := StyleBoxFlat.new()
			icon_style.bg_color = Color(0.18, 0.25, 0.18)
			icon_style.border_width_left = 1; icon_style.border_width_right = 1
			icon_style.border_width_top = 1; icon_style.border_width_bottom = 1
			icon_style.border_color = Color(0.4, 0.6, 0.3)
			icon_btn.add_theme_stylebox_override("normal", icon_style)
			row.add_child(icon_btn)

			var info := VBoxContainer.new()
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var name_lbl := Label.new()
			name_lbl.text = f_def["name"]
			name_lbl.add_theme_font_size_override("font_size", 12)
			name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
			info.add_child(name_lbl)
			var detail_lbl := Label.new()
			detail_lbl.text = "Sell: %s  |  Owned: %s" % [PlayerData.format_coins(value), PlayerData.format_number(count)]
			detail_lbl.add_theme_font_size_override("font_size", 10)
			detail_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
			info.add_child(detail_lbl)
			row.add_child(info)

			var sell_btn := Button.new()
			sell_btn.text = _sell_btn_text(_items_sell_qty(count), value)
			sell_btn.add_theme_font_size_override("font_size", 11)
			sell_btn.custom_minimum_size = Vector2(60, 48)
			sell_btn.pressed.connect(_on_sell_fruit.bind(f_id))
			row.add_child(sell_btn)

			items_grid.add_child(_wrap_row_card(row))
	return rendered


## Resource items (wood, sticks, ores, bars, ingots), sorted. Returns true if any shown.
func _render_resources_section(items_grid: Control) -> bool:
	var resource_defs: Array = PlayerData.RESOURCE_DEFS.duplicate()
	_apply_sort(resource_defs, _sort_mode_items,
		func(d): return str(d.get("name", "")),
		func(d): return PlayerData.get_resource_sell_price(str(d.get("id", ""))),
		func(_d): return 0,
		func(d): return PlayerData.get_item_count(str(d.get("id", ""))))
	var rendered := false
	var _res_batch := 0
	for r_def in resource_defs:
		var r_id: String = r_def["id"]
		var r_count: int = PlayerData.get_item_count(r_id)
		if r_count <= 0:
			continue
		_res_batch += 1
		if _res_batch % 10 == 0:
			await get_tree().process_frame
		if not rendered:
			_add_category_header(items_grid, "Ores & Ingots")
			rendered = true
		var value: int = PlayerData.get_resource_sell_price(r_id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_PASS

		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(48, 48)
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ore_tex := OreSprites.get_item_texture(str(r_def.get("ore_sprite", r_id)))
		_add_icon_sprite(icon_btn, ore_tex)
		var icon_style := StyleBoxFlat.new()
		icon_style.bg_color = Color(0.22, 0.20, 0.16)
		icon_style.border_width_left = 1; icon_style.border_width_right = 1
		icon_style.border_width_top = 1; icon_style.border_width_bottom = 1
		icon_style.border_color = Color(0.55, 0.45, 0.3)
		icon_btn.add_theme_stylebox_override("normal", icon_style)
		row.add_child(icon_btn)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = r_def["name"]
		name_lbl.add_theme_font_size_override("font_size", 12)
		name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
		info.add_child(name_lbl)
		var detail_lbl := Label.new()
		detail_lbl.text = "Sell: %s  |  Owned: %s" % [PlayerData.format_coins(value), PlayerData.format_number(r_count)]
		detail_lbl.add_theme_font_size_override("font_size", 10)
		detail_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
		info.add_child(detail_lbl)
		row.add_child(info)

		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(r_count), value)
		sell_btn.add_theme_font_size_override("font_size", 11)
		sell_btn.custom_minimum_size = Vector2(60, 48)
		sell_btn.pressed.connect(_on_sell_item.bind(r_id))
		row.add_child(sell_btn)

		items_grid.add_child(_wrap_row_card(row))
		## Wood also gets its own craft-to-sticks row with a craft qty picker.
		if r_id == "wood":
			items_grid.add_child(_make_stick_craft_row())
	return rendered


## Harvested crops (garden output — prestige applies on sale), sorted. Returns true if any shown.
func _render_crops_section(items_grid: Control) -> bool:
	var crop_defs: Array = PlayerData.CROP_DEFS.duplicate()
	_apply_sort(crop_defs, _sort_mode_items,
		func(d): return str(d.get("name", "")),
		func(d): return PlayerData.get_crop_sell_price(str(d.get("id", ""))),
		func(_d): return 0,
		func(d): return PlayerData.get_crop_count(str(d.get("id", ""))))
	var rendered := false
	var _crop_batch := 0
	for c_def in crop_defs:
		var c_id: String = c_def["id"]
		var c_count: int = PlayerData.get_crop_count(c_id)
		if c_count <= 0:
			continue
		_crop_batch += 1
		if _crop_batch % 10 == 0:
			await get_tree().process_frame
		if not rendered:
			_add_category_header(items_grid, "Crops")
			rendered = true
		var value: int = PlayerData.get_crop_sell_price(c_id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_PASS

		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(48, 48)
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var crop_tex: Texture2D = await LazyLoader.fetch(c_def["sprite"]) as Texture2D
		_add_icon_sprite(icon_btn, crop_tex)
		var icon_style := StyleBoxFlat.new()
		icon_style.bg_color = Color(0.18, 0.25, 0.18)
		icon_style.border_width_left = 1; icon_style.border_width_right = 1
		icon_style.border_width_top = 1; icon_style.border_width_bottom = 1
		icon_style.border_color = Color(0.4, 0.6, 0.3)
		icon_btn.add_theme_stylebox_override("normal", icon_style)
		row.add_child(icon_btn)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = c_def["name"]
		name_lbl.add_theme_font_size_override("font_size", 12)
		name_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 0.9))
		info.add_child(name_lbl)
		var detail_lbl := Label.new()
		detail_lbl.text = "Sell: %s  |  Owned: %s" % [PlayerData.format_coins(value), PlayerData.format_number(c_count)]
		detail_lbl.add_theme_font_size_override("font_size", 10)
		detail_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
		info.add_child(detail_lbl)
		row.add_child(info)

		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(c_count), value)
		sell_btn.add_theme_font_size_override("font_size", 11)
		sell_btn.custom_minimum_size = Vector2(60, 48)
		sell_btn.pressed.connect(_on_sell_crop.bind(c_id))
		row.add_child(sell_btn)

		items_grid.add_child(_wrap_row_card(row))
	return rendered


func _on_sell_fruit(fruit_id: String) -> void:
	var qty := _items_sell_qty(PlayerData.get_fruit_count(fruit_id))
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.fruit_key(fruit_id), qty):
		return
	if PlayerData.sell_fruit(fruit_id, qty):
		_rebuild_items_tab()
		_refresh_coins_label()


## Presents (Christmas Conifer output) — sellable at a flat 500k each. Only owned
## variants shown. Returns true if any rendered.
func _render_presents_section(items_grid: Control) -> bool:
	var rendered := false
	for v in range(PlayerData.PRESENT_COUNT):
		var count: int = PlayerData.get_present_count(v)
		if count <= 0:
			continue
		if not rendered:
			_add_category_header(items_grid, "Presents")
			rendered = true
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)

		var icon_btn := Button.new()
		icon_btn.custom_minimum_size = Vector2(48, 48)
		icon_btn.focus_mode = Control.FOCUS_NONE
		icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tex := PlayerData.get_present_texture(v)
		_add_icon_sprite(icon_btn, tex)
		row.add_child(icon_btn)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = "Present"
		name_lbl.add_theme_font_size_override("font_size", 14)
		info.add_child(name_lbl)
		var unit := PlayerData.get_present_sell_value()
		var count_lbl := Label.new()
		count_lbl.text = "Owned: %s  |  Total Value: %s" % [PlayerData.format_number(count), PlayerData.format_coins(count * unit)]
		count_lbl.add_theme_font_size_override("font_size", 11)
		count_lbl.modulate = Color(1.0, 0.9, 0.5)
		info.add_child(count_lbl)
		row.add_child(info)

		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(count), unit)
		sell_btn.add_theme_font_size_override("font_size", 12)
		sell_btn.custom_minimum_size = Vector2(64, 48)
		sell_btn.pressed.connect(_on_sell_present.bind(v))
		row.add_child(sell_btn)

		items_grid.add_child(_wrap_row_card(row))
	return rendered


func _on_sell_present(variant: int) -> void:
	var owned := PlayerData.get_present_count(variant)
	var qty := _items_sell_qty(owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.present_key(variant), qty):
		return
	var sold := 0
	if qty >= owned:
		sold = PlayerData.sell_all_present(variant)
	else:
		if PlayerData.sell_present(variant, qty):
			sold = qty
	if sold > 0:
		_rebuild_items_tab()
		_refresh_coins_label()


## WonderStone + WonderVessels sell section (Items tab). Both are view-rich rows
## with a Sell button driven by the shared Items-tab qty selector. Returns true
## if any row rendered.
func _render_wonder_sell_section(items_grid: Control) -> bool:
	var rendered := false

	## WonderStone row.
	var ws_count := PlayerData.get_wonderstone_count()
	if ws_count > 0:
		if not rendered:
			_add_category_header(items_grid, "WonderStones & WonderVessels")
			rendered = true
		var unit := PlayerData.WONDERSTONE_COIN_VALUE
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.add_child(_make_icon_btn(ItemKeyRegistry.get_texture(
			ItemKeyRegistry.material_key("wonderstone"))))
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = "WonderStone"
		name_lbl.add_theme_font_size_override("font_size", 14)
		info.add_child(name_lbl)
		var cl := Label.new()
		cl.text = "Owned: %s  |  Total Value: %s" % [PlayerData.format_number(ws_count), PlayerData.format_coins(ws_count * unit)]
		cl.add_theme_font_size_override("font_size", 11)
		cl.modulate = Color(1.0, 0.9, 0.5)
		info.add_child(cl)
		row.add_child(info)
		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(ws_count), unit)
		sell_btn.add_theme_font_size_override("font_size", 12)
		sell_btn.custom_minimum_size = Vector2(64, 48)
		sell_btn.pressed.connect(_on_sell_wonderstone)
		row.add_child(sell_btn)
		items_grid.add_child(_wrap_row_card(row))

	## One row per owned vessel tier.
	for tier in range(1, PlayerData.WONDERVESSEL_DEFS.size() + 1):
		var vc := PlayerData.get_vessel_count(tier)
		if vc <= 0:
			continue
		if not rendered:
			_add_category_header(items_grid, "WonderStones & WonderVessels")
			rendered = true
		var unit := PlayerData.get_vessel_sell_value(tier)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.add_child(_make_icon_btn(ItemKeyRegistry.get_texture(
			ItemKeyRegistry.vessel_key(tier))))
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = "WonderVessel (Tier %d)" % tier
		name_lbl.add_theme_font_size_override("font_size", 14)
		info.add_child(name_lbl)
		var cl := Label.new()
		cl.text = "Owned: %s  |  Total Value: %s" % [PlayerData.format_number(vc), PlayerData.format_coins(vc * unit)]
		cl.add_theme_font_size_override("font_size", 11)
		cl.modulate = Color(1.0, 0.9, 0.5)
		info.add_child(cl)
		row.add_child(info)
		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(vc), unit)
		sell_btn.add_theme_font_size_override("font_size", 12)
		sell_btn.custom_minimum_size = Vector2(64, 48)
		sell_btn.pressed.connect(_on_sell_vessel.bind(tier))
		row.add_child(sell_btn)
		items_grid.add_child(_wrap_row_card(row))

	return rendered


## Flower Shop: the vase shop (buy) and owned bouquets (sell). The vase shop
## shows once the Flower Shop reaches Level 1, or if you already own vases /
## bouquets (e.g. from a trade).
func _render_bouquet_section(items_grid: Control) -> bool:
	var owned_ids := Bouquets.owned_ids()
	var any_vase := false
	for t in range(1, Bouquets.MAX_VASE + 1):
		if Bouquets.vase_count(t) > 0:
			any_vase = true
	if not Bouquets.unlocked() and not any_vase and owned_ids.is_empty():
		return false
	_add_category_header(items_grid, "Vases & Bouquets")
	for t in range(1, Bouquets.MAX_VASE + 1):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.add_child(_make_icon_btn(Bouquets.vase_icon(t)))
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = Bouquets.VASE_NAMES[t]
		name_lbl.add_theme_font_size_override("font_size", 14)
		info.add_child(name_lbl)
		var cl := Label.new()
		cl.text = "Owned: %s  |  Price: %s" % [PlayerData.format_number(Bouquets.vase_count(t)),
			PlayerData.format_coins(Bouquets.VASE_PRICES[t])]
		cl.add_theme_font_size_override("font_size", 11)
		cl.modulate = Color(1.0, 0.9, 0.5)
		info.add_child(cl)
		row.add_child(info)
		var buy_btn := Button.new()
		buy_btn.text = "Buy 1"
		buy_btn.add_theme_font_size_override("font_size", 12)
		buy_btn.custom_minimum_size = Vector2(64, 48)
		buy_btn.disabled = PlayerData.coins < Bouquets.VASE_PRICES[t]
		buy_btn.pressed.connect(_on_buy_vase.bind(t))
		row.add_child(buy_btn)
		items_grid.add_child(_wrap_row_card(row))

	owned_ids.sort_custom(func(a, b): return Bouquets.sell_value(a) > Bouquets.sell_value(b))
	for id in owned_ids:
		var n := Bouquets.count(id)
		var unit := Bouquets.sell_value(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.add_child(_make_icon_btn(Bouquets.icon(id)))
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = Bouquets.display_name_for_id(id)
		name_lbl.add_theme_font_size_override("font_size", 14)
		info.add_child(name_lbl)
		var fl := Label.new()
		fl.text = Bouquets.flowers_text(str(Bouquets.parse_id(id)[1]))
		fl.add_theme_font_size_override("font_size", 10)
		fl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info.add_child(fl)
		var cl := Label.new()
		cl.text = "Owned: %s  |  Total Value: %s" % [PlayerData.format_number(n), PlayerData.format_coins(n * unit)]
		cl.add_theme_font_size_override("font_size", 11)
		cl.modulate = Color(1.0, 0.9, 0.5)
		info.add_child(cl)
		row.add_child(info)
		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(n), unit)
		sell_btn.add_theme_font_size_override("font_size", 12)
		sell_btn.custom_minimum_size = Vector2(64, 48)
		sell_btn.pressed.connect(_on_sell_bouquet.bind(id))
		row.add_child(sell_btn)
		items_grid.add_child(_wrap_row_card(row))
	return true


## Seed Shop fertilizer bags the player owns, one Sell row per bag (kind + tier).
func _render_fertilizer_section(items_grid: Control) -> bool:
	var ids := PlayerData.owned_fertilizer_ids()
	if ids.is_empty():
		return false
	_add_category_header(items_grid, "🧪 Fertilizer")
	for id in ids:
		var n := PlayerData.get_fertilizer_count(id)
		var unit := PlayerData.get_fertilizer_sell_value(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.add_child(_make_icon_btn(FertilizerData.get_icon_for_id(id)))
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_lbl := Label.new()
		name_lbl.text = FertilizerData.display_name_for_id(id)
		name_lbl.add_theme_font_size_override("font_size", 14)
		name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info.add_child(name_lbl)
		var cl := Label.new()
		cl.text = "Owned: %s  |  Total Value: %s" % [PlayerData.format_number(n), PlayerData.format_coins(n * unit)]
		cl.add_theme_font_size_override("font_size", 11)
		cl.modulate = Color(1.0, 0.9, 0.5)
		info.add_child(cl)
		row.add_child(info)
		var sell_btn := Button.new()
		sell_btn.text = _sell_btn_text(_items_sell_qty(n), unit)
		sell_btn.add_theme_font_size_override("font_size", 12)
		sell_btn.custom_minimum_size = Vector2(64, 48)
		sell_btn.pressed.connect(_on_sell_fertilizer.bind(id))
		row.add_child(sell_btn)
		items_grid.add_child(_wrap_row_card(row))
	return true


func _on_sell_fertilizer(id: String) -> void:
	var qty := _items_sell_qty(PlayerData.get_fertilizer_count(id))
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.fertilizer_key(id), qty):
		return
	if PlayerData.sell_fertilizer(id, qty):
		_rebuild_items_tab()
		_refresh_coins_label()


func _on_buy_vase(tier: int) -> void:
	var res: Dictionary = Bouquets.buy_vase(tier, 1)
	if res.get("ok", false):
		_rebuild_items_tab()
		_refresh_coins_label()


func _on_sell_bouquet(id: String) -> void:
	var qty := _items_sell_qty(Bouquets.count(id))
	if qty <= 0 or not await _confirm_sale(Bouquets.CAT + ":" + id, qty):
		return
	if Bouquets.sell(id, qty) > 0:
		_rebuild_items_tab()
		_refresh_coins_label()


## Attaches a crisp, inset TextureRect icon inside a shop icon button.
func _add_icon_sprite(parent: Control, tex: Texture2D, inset: int = 5) -> void:
	if tex == null:
		return
	var sprite := TextureRect.new()
	sprite.texture = tex
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sprite.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	sprite.set_anchors_preset(Control.PRESET_FULL_RECT)
	sprite.offset_left = inset
	sprite.offset_top = inset
	sprite.offset_right = -inset
	sprite.offset_bottom = -inset
	sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(sprite)


## Builds a 48×48 icon button holding `tex` (centered, non-interactive). Shared
## helper for the wonder rows.
func _make_icon_btn(tex: Texture2D) -> Button:
	var icon_btn := Button.new()
	icon_btn.custom_minimum_size = Vector2(48, 48)
	icon_btn.focus_mode = Control.FOCUS_NONE
	icon_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add_icon_sprite(icon_btn, tex)
	return icon_btn


func _on_sell_wonderstone() -> void:
	var owned := PlayerData.get_wonderstone_count()
	var qty := _items_sell_qty(owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.material_key("wonderstone"), qty):
		return
	if PlayerData.sell_wonderstone(qty):
		_rebuild_items_tab()
		_refresh_coins_label()


func _on_sell_vessel(tier: int) -> void:
	var owned := PlayerData.get_vessel_count(tier)
	var qty := _items_sell_qty(owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.vessel_key(tier), qty):
		return
	if PlayerData.sell_vessel(tier, qty):
		_rebuild_items_tab()
		_refresh_coins_label()


## ── Food tab (recipes) ──────────────────────────────────────────
## Each owned recipe shows its boost + duration, a "Use" button that activates
## the boost (via PlayerData.use_recipe), and a Sell button. A banner at the top
## lists any boosts currently active with their remaining time / uses.
func _rebuild_food_tab() -> void:
	_food_tab_gen += 1
	var gen := _food_tab_gen
	var food_grid = _food_content.find_child("FoodGrid", true, false)
	if food_grid == null:
		return
	var scroll_state := _capture_scroll(food_grid)
	var staging := VBoxContainer.new()

	_refresh_coins_label()

	## Active-boosts banner.
	var active_lines := _active_boost_lines()
	if not active_lines.is_empty():
		var banner := Label.new()
		banner.text = "⚡ Active: " + "   ".join(active_lines)
		banner.add_theme_font_size_override("font_size", 11)
		banner.add_theme_color_override("font_color", Color(0.4, 1.0, 0.5))
		banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		staging.add_child(banner)

	var has_any := false
	for rid in PlayerData.owned_recipe_ids():
		var count := PlayerData.get_recipe_count(rid)
		if count <= 0:
			continue
		has_any = true
		var recipe_row := await _make_recipe_row(rid, count)
		if gen != _food_tab_gen or not is_instance_valid(food_grid):
			recipe_row.queue_free()
			staging.queue_free()
			return
		staging.add_child(recipe_row)

	if not has_any:
		var empty := Label.new()
		empty.text = "No food recipes yet.\nGardening guilds craft these — buy them at a guild storefront."
		empty.add_theme_font_size_override("font_size", 13)
		empty.add_theme_color_override("font_color", Color(0.7, 0.7, 0.65))
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		staging.add_child(empty)
	_swap_grid_children(food_grid, staging)
	_restore_scroll(scroll_state)


## Builds one recipe row (icon, name/desc, owned+value, Use + Sell buttons).
func _make_recipe_row(rid: String, count: int) -> Control:
	var def := PlayerData.get_recipe_def(rid)
	var unit := PlayerData.get_recipe_sell_value(rid)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var tex: Texture2D = await LazyLoader.fetch(str(def.get("sprite", ""))) as Texture2D
	row.add_child(_make_icon_btn(tex))

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_lbl := Label.new()
	name_lbl.text = str(def.get("name", rid))
	name_lbl.add_theme_font_size_override("font_size", 14)
	info.add_child(name_lbl)
	var desc_lbl := Label.new()
	desc_lbl.text = str(def.get("description", ""))
	desc_lbl.add_theme_font_size_override("font_size", 11)
	desc_lbl.modulate = Color(0.8, 0.8, 0.8)
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_child(desc_lbl)
	var count_lbl := Label.new()
	count_lbl.text = "Owned: %s  |  Total Value: %s" % [PlayerData.format_number(count), PlayerData.format_coins(count * unit)]
	count_lbl.add_theme_font_size_override("font_size", 11)
	count_lbl.modulate = Color(1.0, 0.9, 0.5)
	info.add_child(count_lbl)
	## Show remaining time/uses if this recipe's boost is active.
	var effect := str((def.get("boost", {}) as Dictionary).get("effect", ""))
	if effect != "" and PlayerData.boost_active(effect):
		var active_lbl := Label.new()
		active_lbl.text = "⚡ Active — %s" % _boost_status_text(def.get("boost", {}))
		active_lbl.add_theme_font_size_override("font_size", 11)
		active_lbl.modulate = Color(0.4, 1.0, 0.5)
		info.add_child(active_lbl)
	row.add_child(info)

	var btns := VBoxContainer.new()
	btns.add_theme_constant_override("separation", 4)
	var use_btn := Button.new()
	use_btn.text = "Use"
	use_btn.add_theme_font_size_override("font_size", 11)
	use_btn.custom_minimum_size = Vector2(64, 0)
	use_btn.pressed.connect(_on_use_recipe.bind(rid))
	btns.add_child(use_btn)
	var sell_btn := Button.new()
	sell_btn.text = _sell_btn_text(_items_sell_qty(count), unit)
	sell_btn.add_theme_font_size_override("font_size", 11)
	sell_btn.custom_minimum_size = Vector2(64, 0)
	sell_btn.pressed.connect(_on_sell_recipe.bind(rid))
	btns.add_child(sell_btn)
	row.add_child(btns)
	return _wrap_row_card(row)


## Uses ONE recipe (activates/refreshes its boost), toasts the result, refreshes.
func _on_use_recipe(rid: String) -> void:
	## Checked: Trader's Tongue activates on the server first (needs internet).
	var res: Dictionary = await PlayerData.use_recipe_checked(rid, 1)
	if int(res.get("used", 0)) <= 0:
		if res.has("error") and get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("Recipe not used", str(res["error"]))
		return
	if get_node_or_null("/root/GameNotification") != null:
		GameNotification.show_message("Boost activated", str(res.get("name", "Recipe")))
	if is_instance_valid(_food_content):
		_rebuild_food_tab()


## Sells the selected qty of a recipe for coins, then refreshes.
func _on_sell_recipe(rid: String) -> void:
	var owned := PlayerData.get_recipe_count(rid)
	var qty := _items_sell_qty(owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.item_key(rid), qty):
		return
	if PlayerData.sell_recipe(rid, qty):
		_rebuild_food_tab()
		_refresh_coins_label()


## Builds "Active: <name> (mm:ss)" lines for every currently active recipe boost.
func _active_boost_lines() -> Array:
	var lines: Array = []
	for rid in PlayerData.recipe_ids():
		var def := PlayerData.get_recipe_def(rid)
		var boost: Dictionary = def.get("boost", {})
		var effect := str(boost.get("effect", ""))
		if effect == "" or not PlayerData.boost_active(effect):
			continue
		lines.append("%s (%s)" % [str(def.get("name", rid)), _boost_status_text(boost)])
	## Smoothie boosts (their blends may all be used up, so list by effect).
	for i in range(1, Smoothies.BAND_NAMES.size()):
		var eff := Smoothies.effect_for_band(i)
		if PlayerData.boost_active(eff):
			lines.append("%s (%s)" % [Smoothies.BAND_NAMES[i], _boost_status_text({"effect": eff, "duration": 1})])
	return lines


## Returns "mm:ss" for timed boosts or "N uses" for counted ones.
func _boost_status_text(boost: Dictionary) -> String:
	var effect := str(boost.get("effect", ""))
	if boost.has("uses"):
		var rem := 0
		if PlayerData.active_boosts.has(effect):
			rem = int(PlayerData.active_boosts[effect].get("remaining", 0))
		return "%d use%s left" % [rem, "s" if rem != 1 else ""]
	var secs := PlayerData.boost_seconds_remaining(effect)
	return "%d:%02d left" % [secs / 60, secs % 60]


## Returns the sell quantity selected in the Items-tab dropdown, clamped to the
## amount owned. "Max" (QTY_MAX) and any option larger than owned sell all.
func _items_sell_qty(owned: int) -> int:
	return _resolve_sell_qty(_items_qty_dropdown, owned)


## Builds the Sell button caption showing the coin payout for the CURRENT
## quantity selection: e.g. selling 25 @ 1,000 -> "Sell\n25.0k". Falls back to
## just "Sell" when nothing is owned. `unit_value` is the per-item sell price
## (already prestige/bonus-adjusted by the caller).
func _sell_btn_text(qty: int, unit_value: int) -> String:
	if qty <= 0 or unit_value <= 0:
		return "Sell"
	return "Sell\n%s" % PlayerData.format_coins(qty * unit_value)


## Resolves a sell-quantity dropdown selection against `owned`: "Max"/QTY_MAX and
## any value above owned sell everything; otherwise sells the picked amount.
func _resolve_sell_qty(dropdown: OptionButton, owned: int) -> int:
	var sel := 1
	if dropdown != null and is_instance_valid(dropdown):
		sel = dropdown.get_selected_id()
	if sel == QTY_MAX:
		return owned
	return mini(sel, owned)


## Builds a "Sell qty:" row with a 1/5/10/25/Max OptionButton, restoring the
## previously selected id (via prev_id) so rebuilds don't reset the choice.
## Returns [row: HBoxContainer, dropdown: OptionButton].
## Selects the option in `dd` whose stored item-id equals `id` (no-op if absent).
func _select_by_id(dd: OptionButton, id: int) -> void:
	if dd == null or not is_instance_valid(dd):
		return
	for i in range(dd.item_count):
		if dd.get_item_id(i) == id:
			dd.selected = i
			return


func _make_qty_dropdown(pref_key: String, on_changed: Callable) -> OptionButton:
	var dd := OptionButton.new()
	dd.add_item("1", 1)
	dd.add_item("5", 5)
	dd.add_item("10", 10)
	dd.add_item("25", 25)
	dd.add_item("Max", QTY_MAX)
	dd.add_theme_font_size_override("font_size", 12)
	_select_by_id(dd, PlayerData.get_market_pref(pref_key, 1))
	dd.item_selected.connect(func(idx: int):
		PlayerData.set_market_pref(pref_key, dd.get_selected_id())
		on_changed.call(idx))
	return dd


func _make_sort_dropdown(include_stock: bool, cost_label: String, prev_id: int, on_changed: Callable) -> OptionButton:
	var dd := OptionButton.new()
	dd.add_item("Name", SortMode.NAME)
	dd.add_item(cost_label, SortMode.COST)
	if include_stock:
		dd.add_item("Stock", SortMode.STOCK)
	dd.add_item("Owned", SortMode.OWNED)
	dd.add_theme_font_size_override("font_size", 12)
	_select_by_id(dd, prev_id)
	dd.item_selected.connect(on_changed)
	return dd


func _make_sell_qty_row(prev_id: int) -> Array:
	var qty_row := HBoxContainer.new()
	qty_row.add_theme_constant_override("separation", 8)
	qty_row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var qty_lbl := Label.new()
	qty_lbl.text = "Sell qty:"
	qty_lbl.add_theme_font_size_override("font_size", 12)
	qty_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	qty_row.add_child(qty_lbl)
	var dd := OptionButton.new()
	_fill_qty_options(dd, SELL_QTY_OPTIONS)
	dd.add_theme_font_size_override("font_size", 12)
	for opt_idx in range(dd.item_count):
		if dd.get_item_id(opt_idx) == prev_id:
			dd.selected = opt_idx
			break
	qty_row.add_child(dd)
	return [qty_row, dd]


## Quantity steps. Sell/use: 1 / 10 / 100 / 1000 / 10k / Max. Craft: 1 / 10 /
## 100 / 1000 / 10k / Max. Max is the QTY_MAX sentinel (OptionButton ids can't be <0).
const SELL_QTY_OPTIONS: Array[int] = [1, 10, 100, 1000, 10000]
const CRAFT_QTY_OPTIONS: Array[int] = [1, 10, 100, 1000, 10000]


## Adds the given steps plus "Max" to a dropdown ("10k" for 10,000).
func _fill_qty_options(dd: OptionButton, steps: Array[int]) -> void:
	for q in steps:
		dd.add_item("10k" if q == 10000 else str(q), q)
	dd.add_item("Max", QTY_MAX)


## Wood -> sticks craft row with its OWN quantity picker (1 wood = 1 craft =
## 2 sticks). Previously the Craft button silently used the tab's "Sell qty"
## selector, so it looked like it only ever made 2 sticks.
func _make_stick_craft_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var lbl := Label.new()
	lbl.text = "🪵 → Sticks (1 wood = 2):"
	lbl.add_theme_font_size_override("font_size", 11)
	row.add_child(lbl)
	var dd := OptionButton.new()
	dd.add_theme_font_size_override("font_size", 11)
	_fill_qty_options(dd, CRAFT_QTY_OPTIONS)
	var prev := PlayerData.get_market_pref("qty_craft_sticks", 1)
	for i in range(dd.item_count):
		if dd.get_item_id(i) == prev:
			dd.selected = i
			break
	row.add_child(dd)
	var btn := Button.new()
	btn.add_theme_font_size_override("font_size", 11)
	btn.custom_minimum_size = Vector2(0, 40)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(btn)
	var update := func():
		var n := _resolve_sell_qty(dd, PlayerData.get_item_count("wood"))
		btn.text = "Craft %s → %s sticks" % [
			PlayerData.format_number(n), PlayerData.format_number(n * 2)]
		btn.disabled = n <= 0
	update.call()
	dd.item_selected.connect(func(_i):
		PlayerData.set_market_pref("qty_craft_sticks", dd.get_selected_id())
		update.call())
	btn.pressed.connect(func():
		var n := _resolve_sell_qty(dd, PlayerData.get_item_count("wood"))
		if n > 0 and PlayerData.craft_sticks(n) > 0:
			_rebuild_items_tab()
			_refresh_coins_label())
	return row


## Builds a "Sort:" row with an OptionButton. `include_stock` adds the Stock
## option (shop tabs); sell-only tabs omit it and label COST as "Value".
## `prev_id` restores the current selection; `on_changed` is connected to
## item_selected. Returns [row: HBoxContainer, dropdown: OptionButton].
func _make_sort_row(include_stock: bool, cost_label: String, prev_id: int, on_changed: Callable) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var lbl := Label.new()
	lbl.text = "Sort:"
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	row.add_child(lbl)
	var dd := OptionButton.new()
	dd.add_item("Name", SortMode.NAME)
	dd.add_item(cost_label, SortMode.COST)
	if include_stock:
		dd.add_item("Stock", SortMode.STOCK)
	dd.add_item("Owned", SortMode.OWNED)
	dd.add_theme_font_size_override("font_size", 12)
	for opt_idx in range(dd.item_count):
		if dd.get_item_id(opt_idx) == prev_id:
			dd.selected = opt_idx
			break
	dd.item_selected.connect(on_changed)
	row.add_child(dd)
	return [row, dd]


## Generic sort applier. Sorts `list` in place by the given SortMode using the
## provided extractor callables: name_fn(item)->String, cost_fn(item)->int,
## stock_fn(item)->int, owned_fn(item)->int. Name/Cost/Owned use the natural
## ascending/descending order that reads best (Name A→Z, Cost low→high, Stock
## and Owned high→low). Any extractor may be a no-op for tabs lacking that axis.
func _apply_sort(list: Array, mode: int, name_fn: Callable, cost_fn: Callable, stock_fn: Callable, owned_fn: Callable) -> void:
	match mode:
		SortMode.NAME:
			list.sort_custom(func(a, b): return str(name_fn.call(a)) < str(name_fn.call(b)))
		SortMode.COST:
			list.sort_custom(func(a, b): return int(cost_fn.call(a)) < int(cost_fn.call(b)))
		SortMode.STOCK:
			list.sort_custom(func(a, b): return int(stock_fn.call(a)) > int(stock_fn.call(b)))
		SortMode.OWNED:
			list.sort_custom(func(a, b): return int(owned_fn.call(a)) > int(owned_fn.call(b)))


func _on_sell_crop(crop_id: String) -> void:
	var qty := _items_sell_qty(PlayerData.get_crop_count(crop_id))
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.crop_key(crop_id), qty):
		return
	if PlayerData.sell_crop(crop_id, qty):
		_rebuild_items_tab()
		_refresh_coins_label()


func _on_sell_item(item_id: String) -> void:
	var qty := _items_sell_qty(PlayerData.get_item_count(item_id))
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.resource_key(item_id), qty):
		return
	if PlayerData.sell_item(item_id, qty):
		_rebuild_items_tab()
		_refresh_coins_label()


func _on_craft_sticks() -> void:
	## Craft sticks from wood based on the selected quantity (1 wood -> 2 sticks
	## each; "Max" uses all wood), matching the sell-quantity behavior.
	var wood := PlayerData.get_item_count("wood")
	if wood <= 0:
		return
	var qty := _items_sell_qty(wood)
	if qty > 0 and PlayerData.craft_sticks(qty) > 0:
		_rebuild_items_tab()
		_refresh_coins_label()


func _on_sell_diamond_ring() -> void:
	# Show confirmation dialog before selling (Req 3.1, 3.3)
	var dialog := ConfirmationDialog.new()
	dialog.title = "Sell Item"
	dialog.dialog_text = "Sell Diamond Ring for 500,000 coins?"
	dialog.ok_button_text = "Sell"
	dialog.cancel_button_text = "Cancel"
	dialog.initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN

	# Style the dialog for readability on dark background
	dialog.min_size = Vector2(300, 120)

	dialog.confirmed.connect(_on_sell_diamond_ring_confirmed.bind(dialog))
	dialog.canceled.connect(_on_sell_diamond_ring_canceled.bind(dialog))
	# Also handle close button (X) as cancel
	dialog.close_requested.connect(_on_sell_diamond_ring_canceled.bind(dialog))

	add_child(dialog)
	dialog.popup_centered()


func _on_sell_diamond_ring_confirmed(dialog: ConfirmationDialog) -> void:
	# Execute the sale (Req 3.2)
	var success := PlayerData.sell_diamond_ring()
	if success:
		_rebuild_items_tab()
		_refresh_coins_label()
	# Clean up dialog
	dialog.queue_free()


func _on_sell_diamond_ring_canceled(dialog: ConfirmationDialog) -> void:
	# Dismiss dialog, no state change (Req 3.3)
	dialog.queue_free()


## ── Private: Gems Tab (Sell Gemstones) ────────────────────────────


func _rebuild_gems_tab() -> void:
	var gems_grid = _gems_content.find_child("GemsGrid", true, false)
	if gems_grid == null:
		return

	var scroll_state := _capture_scroll(gems_grid)

	for child in gems_grid.get_children():
		child.queue_free()

	_gems_tab_gen += 1
	var gen := _gems_tab_gen

	_refresh_coins_label()

	# Count gemstones by type
	var gem_counts: Dictionary = {}  # gem_type -> { "count": int, "value": int }
	for gem_def in PlayerData.PROSPECTOR_GEM_ORDER:
		var gt: String = gem_def["gem_type"]
		var count: int = PlayerData.get_gem_count(gt)
		if count > 0:
			## Use the effective sell PRICE (prestige + guild + jewelry) so the
			## display matches the payout.
			gem_counts[gt] = {"count": count, "value": PlayerData.get_gem_sell_price(gt)}

	# Count polished gems too (Workshop output — sells for 10x, prestige-scaled).
	var polished_counts: Dictionary = {}
	for gem_type in PlayerData.POLISHABLE_GEMS:
		var pc: int = PlayerData.get_polished_gem_count(gem_type)
		if pc > 0:
			polished_counts[gem_type] = pc

	if gem_counts.is_empty() and polished_counts.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "No gemstones to sell.\nFind them through Gold Panning!"
		empty_lbl.add_theme_font_size_override("font_size", 12)
		empty_lbl.add_theme_color_override("font_color", Color(0.7, 0.7, 0.65))
		empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		gems_grid.add_child(empty_lbl)
		_restore_scroll(scroll_state)
		return

	## Uncut gems, sorted by the selected mode.
	var uncut_types: Array = gem_counts.keys()
	_apply_sort(uncut_types, _sort_mode_gems,
		func(gt): return str(gt).replace("_", " ").capitalize(),
		func(gt): return int(gem_counts[gt]["value"]),
		func(_gt): return 0,
		func(gt): return int(gem_counts[gt]["count"]))
	for gem_type in uncut_types:
		var data: Dictionary = gem_counts[gem_type]
		_add_gem_sell_row(gems_grid, gem_type, data["count"], data["value"], false, gen)

	## Polished gems section (sorted the same way).
	if not polished_counts.is_empty():
		var sep := HSeparator.new()
		gems_grid.add_child(sep)
		var polished_header := Label.new()
		polished_header.text = "✨ Polished Gems (10× value)"
		polished_header.add_theme_font_size_override("font_size", 12)
		polished_header.add_theme_color_override("font_color", Color(0.8, 0.95, 1.0))
		polished_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		gems_grid.add_child(polished_header)
		var polished_types: Array = polished_counts.keys()
		_apply_sort(polished_types, _sort_mode_gems,
			func(gt): return str(gt).replace("_", " ").capitalize(),
			func(gt): return PlayerData.get_polished_gem_sell_price(gt),
			func(_gt): return 0,
			func(gt): return int(polished_counts[gt]))
		for gem_type in polished_types:
			_add_gem_sell_row(gems_grid, gem_type, polished_counts[gem_type],
				PlayerData.get_polished_gem_sell_price(gem_type), true, gen)
	_fit_labels_to_width(gems_grid)
	_restore_scroll(scroll_state)


## Adds a centered category header label (e.g. "── Crops ──") to a grid.
func _add_category_header(grid: Control, text: String) -> void:
	var header := Label.new()
	header.text = "── %s ──" % text
	header.add_theme_font_size_override("font_size", 13)
	header.add_theme_color_override("font_color", Color(0.6, 0.9, 0.6))
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	grid.add_child(header)


## Builds one sell row for a gem (uncut or polished). `polished` picks the
## polished sprite/name and routes selling to the polished handlers.
## Adds the row synchronously before awaiting the icon texture so section
## dividers and sort order stay intact even when icons load asynchronously.
func _add_gem_sell_row(gems_grid: Control, gem_type: String, count: int, value: int, polished: bool, gen: int) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var icon_rect := TextureRect.new()
	icon_rect.custom_minimum_size = Vector2(48, 48)
	icon_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon_rect)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_lbl := Label.new()
	var pretty := gem_type.replace("_", " ").capitalize()
	name_lbl.text = ("Polished %s" % pretty) if polished else pretty
	name_lbl.add_theme_font_size_override("font_size", 12)
	name_lbl.add_theme_color_override("font_color", Color(0.7, 0.95, 1.0) if polished else Color(1.0, 0.9, 0.5))
	info.add_child(name_lbl)
	var detail_lbl := Label.new()
	detail_lbl.text = "Owned: %s  |  Sell: %s each" % [PlayerData.format_number(count), PlayerData.format_number(value)]
	detail_lbl.add_theme_font_size_override("font_size", 10)
	detail_lbl.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	info.add_child(detail_lbl)
	row.add_child(info)

	var sell_btn := Button.new()
	sell_btn.text = _sell_btn_text(_resolve_sell_qty(_gems_qty_dropdown, count), value)
	sell_btn.add_theme_font_size_override("font_size", 11)
	sell_btn.custom_minimum_size = Vector2(60, 48)
	if polished:
		sell_btn.pressed.connect(_on_sell_polished_gem.bind(gem_type))
	else:
		sell_btn.pressed.connect(_on_sell_gem.bind(gem_type))
	row.add_child(sell_btn)

	gems_grid.add_child(_wrap_row_card(row))

	var sprite_name := "%s_polished" % gem_type if polished else gem_type
	var tex := await LazyLoader.fetch("res://Assets/GoldPanning/Gemstones/%s.png" % sprite_name) as Texture2D
	if gen == _gems_tab_gen and is_instance_valid(icon_rect):
		icon_rect.texture = tex


## Sells the dropdown-selected quantity of an uncut gem (looping the per-gem
## sell so coins/XP/mission tracking stay correct). "Max" sells all owned.
func _on_sell_gem(gem_type: String) -> void:
	var owned := PlayerData.get_gem_count(gem_type)
	var qty := _resolve_sell_qty(_gems_qty_dropdown, owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.gem_key(gem_type), qty):
		return
	var sold := PlayerData.sell_gems(gem_type, qty)
	if sold > 0:
		_rebuild_gems_tab()


## Sells the dropdown-selected quantity of a polished gem. "Max" sells all owned.
func _on_sell_polished_gem(gem_type: String) -> void:
	var owned := PlayerData.get_polished_gem_count(gem_type)
	var qty := _resolve_sell_qty(_gems_qty_dropdown, owned)
	if qty <= 0 or not await _confirm_sale(ItemKeyRegistry.polished_key(gem_type), qty):
		return
	var sold := PlayerData.sell_polished_gems(gem_type, qty)
	if sold > 0:
		_rebuild_gems_tab()


## ── Private: Storage Upgrade ─────────────────────────────────────


func _on_buy_storage() -> void:
	var success := PlayerData.buy_storage_upgrade()
	if success:
		_show_tab(_current_tab)
		_show_feedback("Upgraded storage (+10 slots)!")
	else:
		_show_feedback("Can't buy storage — not enough coins or maxed out!", true)


func _on_buy_refresh() -> void:
	if PlayerData.coins < PlayerData.MARKET_REFRESH_COST:
		_show_feedback("Not enough coins! Need %s to refresh." % PlayerData.format_coins(PlayerData.MARKET_REFRESH_COST), true)
		return
	if PlayerData.get_market_refreshes_remaining() <= 0:
		_show_feedback("Out of refreshes today (%d/%d used)." % [
			PlayerData.get_market_refresh_limit(), PlayerData.get_market_refresh_limit()], true)
		_update_refresh_btn()
		return
	## Consume a daily refresh allowance, then charge coins.
	if not PlayerData.use_market_refresh():
		_show_feedback("Out of refreshes today. Come back tomorrow.", true)
		_update_refresh_btn()
		return
	PlayerData.coins -= PlayerData.MARKET_REFRESH_COST
	PlayerData._generate_shop_pool()
	PlayerData._generate_tool_shop_pool()
	World.garden._generate_seed_shop_pool()
	if get_node_or_null("/root/World") != null:
		World.orchard._generate_sapling_shop_pool()
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	_show_tab(_current_tab)
	_update_refresh_btn()
	_show_feedback("Restocked all shops!")


## Updates the refresh button's label (with remaining count) and disabled state.
func _update_refresh_btn() -> void:
	if _refresh_btn == null or not is_instance_valid(_refresh_btn):
		return
	var remaining := PlayerData.get_market_refreshes_remaining()
	var limit := PlayerData.get_market_refresh_limit()
	_refresh_btn.text = "🔄 Restock (%s) %d/%d" % [
		PlayerData.format_coins(PlayerData.MARKET_REFRESH_COST), remaining, limit]
	_refresh_btn.disabled = (_current_tab in ["items", "food"]) or (not PlayerData.can_refresh_market())


func _update_storage_btn(btn: Button) -> void:
	btn.disabled = not PlayerData.can_buy_storage()
	var inv_full := PlayerData.get_inventory_size() >= PlayerData.MAX_INVENTORY
	if PlayerData.storage_upgrades >= PlayerData.MAX_STORAGE_UPGRADES:
		btn.text = "Storage Maxed (%d/%d)" % [
			PlayerData.MAX_INVENTORY, PlayerData.MAX_INVENTORY]
		btn.remove_theme_color_override("font_color")
		btn.modulate = Color.WHITE
	else:
		var cost := PlayerData.get_storage_upgrade_cost()
		var prefix := "⚠ " if inv_full else ""
		btn.text = "%s+10 Storage (%s) — %d/%d slots" % [
			prefix, PlayerData.format_number(cost), PlayerData.MAX_INVENTORY,
			PlayerData.BASE_INVENTORY + PlayerData.MAX_STORAGE_UPGRADES * PlayerData.STORAGE_UPGRADE_SLOTS]
		if inv_full:
			btn.add_theme_color_override("font_color", Color(0.85, 0.1, 0.1))
			btn.modulate = Color(1.0, 0.72, 0.72)
		else:
			btn.remove_theme_color_override("font_color")
			btn.modulate = Color.WHITE


func _pulse_storage_btn() -> void:
	if _storage_btn == null or not is_instance_valid(_storage_btn) or not is_inside_tree():
		return
	_storage_btn.pivot_offset = _storage_btn.size * 0.5
	var tw := create_tween()
	tw.tween_property(_storage_btn, "scale", Vector2(1.06, 1.06), 0.12)
	tw.tween_property(_storage_btn, "scale", Vector2.ONE, 0.16)


func _on_buy_seed_storage() -> void:
	var success: bool = World.garden.buy_seed_storage()
	if success:
		_rebuild_seed_shop()
		_refresh_coins_label()
		var btn = _seeds_content.get_node_or_null("SeedStorageBtn")
		if btn:
			_update_seed_storage_btn(btn)
	else:
		_show_feedback("Can't buy seeds/saplings storage — not enough coins or maxed out!", true)


func _update_seed_storage_btn(btn: Button) -> void:
	btn.disabled = not World.garden.can_buy_seed_storage()
	if World.garden.seed_storage_upgrades >= GardenData.MAX_SEED_STORAGE_UPGRADES:
		btn.text = "Seeds/Saplings Storage Maxed (%d/%d)" % [
			World.garden.MAX_SEED_STORAGE, World.garden.MAX_SEED_STORAGE]
	else:
		var cost: int = World.garden.get_seed_storage_cost()
		btn.text = "+10 Seeds/Saplings Storage (%s) — %d/%d slots" % [
			PlayerData.format_number(cost), World.garden.MAX_SEED_STORAGE,
			GardenData.BASE_SEED_STORAGE + GardenData.MAX_SEED_STORAGE_UPGRADES * GardenData.SEED_STORAGE_UPGRADE_SLOTS]


## ── Private: Helpers ─────────────────────────────────────────────


## Updates the online token-balance line. Shows the cached balance, or an
## "offline / not registered" hint when unavailable.
func _refresh_tokens_label() -> void:
	if _tokens_label == null:
		return
	if get_node_or_null("/root/MarketplaceAccount") == null or not MarketplaceAccount.has_account():
		_tokens_label.text = "Market Tokens: — (not registered)"
		return
	_tokens_label.text = "Market Tokens: %s  (%s)" % [
		PlayerData.format_number(MarketplaceAccount.token_balance), MarketplaceAccount.username]


func _on_token_balance_changed(_balance: int) -> void:
	_refresh_tokens_label()


## Async: fetch the authoritative balance from the server, then refresh the label.
func _reconcile_tokens() -> void:
	var res: Dictionary = await MarketplaceAccount.reconcile()
	## Whether it succeeded or not, reflect the current cached value.
	_refresh_tokens_label()
	if not res.get("ok", false):
		## Non-fatal: keep the cached balance. Show the reason so config/migration
		## problems are visible rather than silently "offline".
		if _tokens_label != null:
			_tokens_label.text = "Market Tokens: %s  (%s)" % [
				PlayerData.format_number(MarketplaceAccount.token_balance),
				str(res.get("error", "offline"))]


func _on_refresh_tick() -> void:
	_refresh_coins_label()


func _refresh_seed_info_label() -> void:
	if _seeds_content == null:
		return
	var info_label := _seeds_content.get_node_or_null("SeedInfoLabel") as Label
	if info_label == null:
		return
	if World.garden.has_seed_cap():
		info_label.text = "Seeds/Saplings: %d/%d" % [
			World.garden.get_total_seeds_and_saplings(), World.garden.MAX_SEED_STORAGE]
	else:
		info_label.text = "Seeds/Saplings: %d" % World.garden.get_total_seeds_and_saplings()


func _refresh_tool_info_label() -> void:
	if _tools_content == null:
		return
	var info_label := _tools_content.get_node_or_null("ToolInfoLabel") as Label
	if info_label == null:
		return
	info_label.text = "Tools"


func _refresh_coins_label() -> void:
	if _coins_label == null:
		return
	var refresh_secs := PlayerData.get_shop_refresh_remaining()
	_coins_label.text = "Coins: %s | Inv: %d/%d\nRestock: %s" % [
		PlayerData.format_number(PlayerData.coins), PlayerData.get_inventory_size(), PlayerData.MAX_INVENTORY,
		FormatUtils.format_duration(refresh_secs)]


func _on_data_changed() -> void:
	_refresh_coins_label()
	# Update storage button state
	if _storage_btn != null and is_instance_valid(_storage_btn):
		_update_storage_btn(_storage_btn)
	# Keep the refresh button's remaining-count and enabled state in sync
	_update_refresh_btn()
	if _suppress_signal_refresh:
		return
	# Rebuild the active tab so shop-pool restocks (tile/tool, possibly triggered
	# by the Workshop hourglass) show fresh stock without leaving the screen.
	match _current_tab:
		"items":
			_rebuild_items_tab()
		"food":
			_rebuild_food_tab()
		"tiles":
			_rebuild_tiles_grid()
		"tools":
			_rebuild_tool_shop()


## Fired when Garden (or Orchard) state changes — e.g. a seed/sapling shop
## restock from the Workshop hourglass. Rebuild the seeds tab live if it's the
## one currently shown so the new stock appears immediately.
func _on_garden_updated() -> void:
	if _suppress_signal_refresh:
		return
	if _current_tab == "seeds":
		_rebuild_seed_shop()


func _sync_qty_dropdowns(qty_id: int) -> void:
	PlayerData.set_market_pref("market_qty", qty_id)
	for dd in [_qty_dropdown, _seed_qty_dropdown, _items_qty_dropdown, _gems_qty_dropdown]:
		_select_by_id(dd, qty_id)


func _sync_sort_dropdowns(sort_id: int) -> void:
	PlayerData.set_market_pref("market_sort", sort_id)
	_sort_mode_seeds = sort_id
	var sell_sort := SortMode.COST if sort_id == SortMode.STOCK else sort_id
	_sort_mode_items = sell_sort
	_sort_mode_gems = sell_sort
	_select_by_id(_sort_dropdown, sort_id)
	_select_by_id(_seeds_sort_dropdown, sort_id)
	_select_by_id(_items_sort_dropdown, sell_sort)
	_select_by_id(_gems_sort_dropdown, sell_sort)


func _on_sort_changed(_index: int) -> void:
	## The shared Qty/Sort row is used by both the tiles and tools tabs; rebuild
	## whichever is active so the new sort applies.
	if _sort_dropdown != null and is_instance_valid(_sort_dropdown):
		_sync_sort_dropdowns(_sort_dropdown.get_selected_id())
	if _current_tab == "tools":
		_rebuild_tool_shop()
	else:
		_rebuild_tiles_grid()


## Sort-change handlers read the selected SortMode id from the tab's dropdown
## (item_selected passes an index, but get_selected_id returns our stored id).
func _on_seeds_sort_changed(_index: int) -> void:
	if _seeds_sort_dropdown != null and is_instance_valid(_seeds_sort_dropdown):
		_sync_sort_dropdowns(_seeds_sort_dropdown.get_selected_id())
	_rebuild_seed_shop()


func _on_items_sort_changed(_index: int) -> void:
	if _items_sort_dropdown != null and is_instance_valid(_items_sort_dropdown):
		_sync_sort_dropdowns(_items_sort_dropdown.get_selected_id())
	_rebuild_items_tab()


func _on_gems_sort_changed(_index: int) -> void:
	if _gems_sort_dropdown != null and is_instance_valid(_gems_sort_dropdown):
		_sync_sort_dropdowns(_gems_sort_dropdown.get_selected_id())
	_rebuild_gems_tab()


func _on_back_pressed() -> void:
	_get_navigator().navigate_back()


## Opens the dedicated online player-market screen.
func _on_open_online_market() -> void:
	_get_navigator().navigate_to("online_marketplace")
