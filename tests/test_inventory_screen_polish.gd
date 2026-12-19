extends SceneTree

## Headless verification test for inventory_screen.gd and inventory_screen.tscn:
## 1. scroll_deadzone == 16 on all 5 tab ScrollContainers.
## 2. MOUSE_FILTER_PASS on rows in seeds, tools, items, and gems tabs.
## 3. Off-tree staging in _rebuild_seeds_list, _rebuild_tools_list, _rebuild_gems_list
##    preserves scroll_vertical without jumping to 0.
## 4. Last active tab and per-tab SortMode selections persist via PlayerData.get_market_pref
##    / set_market_pref and restore on re-enter.
##
##   godot --headless --script tests/test_inventory_screen_polish.gd

var _done := false
var _run := 0
var _passed := 0
var _failed := 0


func _process(_delta: float) -> bool:
	if _done:
		return false
	_done = true
	_run_tests()
	return false


func _run_tests() -> void:
	print("\n========================================")
	print(" Inventory Screen Polish Tests")
	print("========================================\n")

	var pd = root.get_node_or_null("PlayerData")
	var garden = (World.garden if root.get_node_or_null("World") != null else null)
	if pd == null or garden == null:
		printerr("[FAIL] PlayerData or Garden autoload not found!")
		quit(1)
		return

	var scene: PackedScene = load("res://scenes/screens/inventory_screen.tscn")
	_ok(scene != null, "inventory_screen.tscn loads")
	if scene == null:
		_finish()
		return

	var inst = scene.instantiate()
	_ok(inst != null, "inventory_screen instantiates")
	if inst == null:
		_finish()
		return

	# Give the root/screen a realistic viewport size so ScrollContainers have scrollable height.
	root.add_child(inst)
	inst.size = Vector2(400, 300)

	# Seed some data so seeds, tools, items, and gems tabs have rows.
	for i in range(12):
		garden.seeds[i] = 5
	for def in pd.TOOL_DEFS:
		pd.tools[int(def["id"])] = 3
	for gem_def in pd.PROSPECTOR_GEM_ORDER:
		pd.gemstones[gem_def["gem_type"]] = 2
	for crop_def in pd.CROP_DEFS:
		pd.crops[crop_def["id"]] = 4

	# 1. Verify scroll_deadzone == 16 on all 5 ScrollContainers.
	print("ScrollContainer scroll_deadzone:")
	for scroll_name in ["TilesScroll", "SeedsScroll", "ToolsScroll", "ItemsScroll", "GemsScroll"]:
		var sc = inst.get_node_or_null("VBox/" + scroll_name) as ScrollContainer
		_ok(sc != null, "%s exists" % scroll_name)
		if sc != null:
			_eq(sc.scroll_deadzone, 16, "%s.scroll_deadzone == 16" % scroll_name)

	# 2. Verify persistence of last active tab and shared SortMode preference.
	print("\nTab & SortMode persistence:")
	pd.set_market_pref("inv_last_tab", 2)  # "tools"
	pd.set_market_pref("inv_sort", inst.SortMode.OWNED)

	inst.enter()
	await process_frame
	await process_frame

	_eq(inst._active_tab, "tools", "enter() restores last active tab ('tools')")
	_eq(inst._sort_mode_seeds, inst.SortMode.OWNED, "enter() restores shared _sort_mode_seeds")
	_eq(inst._sort_mode_tools, inst.SortMode.OWNED, "enter() restores shared _sort_mode_tools")
	_eq(inst._sort_mode_items, inst.SortMode.OWNED, "enter() restores shared _sort_mode_items")
	_eq(inst._sort_mode_gems, inst.SortMode.OWNED, "enter() restores shared _sort_mode_gems")

	# Switch tabs and verify inv_last_tab updates.
	inst._show_tab("gems")
	await process_frame
	await process_frame
	_eq(pd.get_market_pref("inv_last_tab", -1), 4, "_show_tab('gems') persists inv_last_tab = 4")

	# Changing sort on one tab updates shared inv_sort and all other tabs.
	inst._show_tab("seeds")
	await process_frame
	await process_frame
	if inst._seeds_sort_dropdown != null:
		inst._seeds_sort_dropdown.selected = 1  # SortMode.VALUE
		inst._on_seeds_sort_changed(1)
		_eq(pd.get_market_pref("inv_sort", -1), inst.SortMode.VALUE, "_on_seeds_sort_changed persists shared VALUE")
		_eq(inst._sort_mode_tools, inst.SortMode.VALUE, "Tools sort mode synced to VALUE")
		_eq(inst._sort_mode_items, inst.SortMode.VALUE, "Items sort mode synced to VALUE")
		_eq(inst._sort_mode_gems, inst.SortMode.VALUE, "Gems sort mode synced to VALUE")

	inst._show_tab("gems")
	await process_frame
	await process_frame
	if inst._gems_sort_dropdown != null:
		inst._gems_sort_dropdown.selected = 0  # SortMode.NAME
		inst._on_gems_sort_changed(0)
		_eq(pd.get_market_pref("inv_sort", -1), inst.SortMode.NAME, "_on_gems_sort_changed persists shared NAME")

	# 3. Verify PanelContainer cards + MOUSE_FILTER_PASS on rows in seeds, tools, items, and gems.
	print("\nRow cards & mouse_filter == MOUSE_FILTER_PASS:")
	inst._show_tab("seeds")
	for _f in range(30):
		await process_frame
		if inst.seeds_grid.get_child_count() > 1:
			break
	_check_rows_mouse_filter(inst.seeds_grid, "SeedsGrid")

	inst._show_tab("tools")
	await process_frame
	await process_frame
	_check_rows_mouse_filter(inst.tools_grid, "ToolsGrid")

	inst._show_tab("items")
	for _f in range(30):
		await process_frame
		if inst.items_grid.get_child_count() > 2:
			break
	_check_rows_mouse_filter(inst.items_grid, "ItemsGrid")

	inst._show_tab("gems")
	await process_frame
	await process_frame
	_check_rows_mouse_filter(inst.gems_grid, "GemsGrid")

	# 3b. Verify layout polish: VBox padding, TabBar narrow-screen fit, TopRow pills, SummaryLabel (FULL).
	print("\nVisual layout polish:")
	_eq(inst.vbox.offset_left, 8.0, "VBox.offset_left == 8")
	_eq(inst.vbox.offset_top, 6.0, "VBox.offset_top == 6")
	_eq(inst.vbox.offset_right, -8.0, "VBox.offset_right == -8")
	_eq(inst.vbox.offset_bottom, -6.0, "VBox.offset_bottom == -6")

	inst.set_anchors_preset(Control.PRESET_TOP_LEFT)
	inst.size = Vector2(320, 480)
	await process_frame
	for btn_name in ["TabTilesBtn", "TabSeedsBtn", "TabToolsBtn", "TabItemsBtn", "TabGemsBtn"]:
		var btn := inst.tab_bar.get_node_or_null(btn_name) as Button
		_ok(btn != null, "%s exists" % btn_name)
		if btn != null:
			_eq(btn.size_flags_horizontal, Control.SIZE_EXPAND_FILL, "%s uses SIZE_EXPAND_FILL" % btn_name)
			_ok(btn.clip_text, "%s has clip_text = true" % btn_name)
			_eq(btn.custom_minimum_size.x, 0.0, "%s min width == 0" % btn_name)
			_ok(btn.position.x + btn.size.x <= inst.tab_bar.size.x + 0.5,
				"%s fits within 320px TabBar (right=%.1f <= %.1f)" % [btn_name, btn.position.x + btn.size.x, inst.tab_bar.size.x])

	_ok(inst.vbox.get_node_or_null("FeatureRow") == null, "No separate FeatureRow taking vertical space")
	var gun_btn := inst.top_row.get_node_or_null("MoneyGunBtn") as Button
	var jwl_btn := inst.top_row.get_node_or_null("JewelryBtn") as Button
	_ok(gun_btn != null and jwl_btn != null, "MoneyGunBtn and JewelryBtn live in TopRow")
	if gun_btn != null and jwl_btn != null:
		_ok(gun_btn.get_index() < inst.back_btn.get_index() and jwl_btn.get_index() < inst.back_btn.get_index(),
			"Shortcut pills sit before BackBtn in TopRow")

	# SummaryLabel (FULL) highlight when Pho Tile storage is full vs not full.
	var prev_inv: Array = pd.inventory.duplicate()
	pd.inventory.clear()
	inst._do_refresh_display()
	_ok(not inst.summary_label.text.contains("(FULL)"), "SummaryLabel omits (FULL) when under cap")
	_ok(not inst.summary_label.has_theme_color_override("font_color"), "SummaryLabel has no alert color when under cap")

	for _k in range(pd.MAX_INVENTORY):
		pd.inventory.append(0)
	inst._do_refresh_display()
	_ok(inst.summary_label.text.contains("(FULL)"), "SummaryLabel shows (FULL) at MAX_INVENTORY")
	_ok(inst.summary_label.has_theme_color_override("font_color"), "SummaryLabel highlighted when full")
	pd.inventory = prev_inv
	inst._do_refresh_display()

	# Tools tab must not stretch VBox wider than a 320px screen.
	inst._show_tab("tools")
	await process_frame
	await process_frame
	_ok(inst.vbox.size.x <= 320.0 + 0.5,
		"Tools tab does not overflow 320px screen (vbox.size.x=%.1f)" % inst.vbox.size.x)

	# 4. Verify scroll preservation across rebuilds in seeds, tools, and gems.
	print("\nScroll preservation during rebuilds:")
	inst.size = Vector2(400, 260)
	await process_frame
	await _test_scroll_preserved(inst, "seeds", inst.seeds_scroll, Callable(inst, "_rebuild_seeds_list"))
	await _test_scroll_preserved(inst, "tools", inst.tools_scroll, Callable(inst, "_rebuild_tools_list"))
	await _test_scroll_preserved(inst, "gems", inst.gems_scroll, Callable(inst, "_rebuild_gems_list"))

	# 5. Re-open a fresh instance and confirm tab + sort modes restore.
	print("\nRe-open fresh InventoryScreen instance:")
	inst.exit()
	inst.queue_free()
	await process_frame

	var inst2 = scene.instantiate()
	root.add_child(inst2)
	inst2.enter()
	await process_frame
	await process_frame
	_eq(inst2._active_tab, "gems", "Fresh instance restores last tab ('gems')")
	_eq(inst2._sort_mode_seeds, inst2.SortMode.NAME, "Fresh instance restores shared seeds sort mode")
	_eq(inst2._sort_mode_tools, inst2.SortMode.NAME, "Fresh instance restores shared tools sort mode")
	_eq(inst2._sort_mode_items, inst2.SortMode.NAME, "Fresh instance restores shared items sort mode")
	_eq(inst2._sort_mode_gems, inst2.SortMode.NAME, "Fresh instance restores shared gems sort mode")

	inst2.exit()
	inst2.queue_free()

	# 6. Verify Marketplace uses the same PanelContainer card style & grid separation.
	print("\nMarketplace card style parity:")
	var mkt_scene: PackedScene = load("res://scenes/screens/marketplace_screen.tscn")
	_ok(mkt_scene != null, "marketplace_screen.tscn loads")
	if mkt_scene != null:
		var mkt = mkt_scene.instantiate()
		root.add_child(mkt)
		mkt.enter()
		await process_frame
		await process_frame
		_eq(mkt._market_grid.get_theme_constant("separation"), 6, "MarketGrid separation == 6")
		mkt.set_anchors_preset(Control.PRESET_TOP_LEFT)
		mkt.size = Vector2(320, 480)
		mkt._show_tab("tiles")
		await process_frame
		await process_frame
		_check_rows_mouse_filter(mkt._market_grid, "Marketplace MarketGrid")
		mkt._show_tab("seeds")
		for _f in range(30):
			await process_frame
			var sg: Node = null
			for ch in mkt._seeds_content.get_children():
				if ch is ScrollContainer:
					sg = ch.get_node_or_null("SeedShopGrid")
					break
			if sg != null and sg.get_child_count() > 1:
				break
		await process_frame
		var bg := mkt.get_node_or_null("BgPanel") as Control
		_ok(bg != null and bg.size.x <= 320.0 + 0.5,
			"Marketplace Seeds tab does not overflow 320px screen (BgPanel.size.x=%.1f)" % (bg.size.x if bg != null else -1.0))

		# Verify QtyRow sits above ConfirmSellRow and nothing jumps across all 6 tabs.
		var content := mkt.get_node_or_null("BgPanel/Content")
		_ok(content != null and content.get_node_or_null("FeedbackLabel") == null,
			"FeedbackLabel is overlaid (not adding gap inside Content)")
		var qty_row := content.get_node_or_null("QtyRow") as Control if content != null else null
		var confirm_row := content.get_node_or_null("ConfirmSellRow") as Control if content != null else null
		_ok(qty_row != null and confirm_row != null, "QtyRow and ConfirmSellRow exist in Marketplace")
		if qty_row != null and confirm_row != null:
			_ok(qty_row.get_index() < confirm_row.get_index(), "QtyRow sits above ConfirmSellRow")
			var base_confirm_y := -1.0
			var base_tab_y := -1.0
			for tab_name in ["tiles", "seeds", "tools", "items", "food", "gems"]:
				mkt._show_tab(tab_name)
				await process_frame
				_ok(qty_row.visible, "QtyRow visible on '%s' tab" % tab_name)
				if base_confirm_y < 0.0:
					base_confirm_y = confirm_row.position.y
					base_tab_y = mkt._tab_bar.position.y
				else:
					_eq(mkt._tab_bar.position.y, base_tab_y, "TabBar Y unchanged on '%s' tab" % tab_name)
					_eq(confirm_row.position.y, base_confirm_y, "ConfirmSellRow Y unchanged on '%s' tab" % tab_name)
			_ok(mkt._gems_qty_dropdown.visible and mkt._gems_sort_dropdown.visible,
				"Gems tab shows gems qty & sort dropdowns")
			_ok(not mkt._qty_dropdown.visible and not mkt._seed_qty_dropdown.visible,
				"Gems tab hides other tabs' qty dropdowns")

		# Verify shared Qty and Sort sync across tabs and persist across reopen.
		mkt._show_tab("tiles")
		await process_frame
		mkt._qty_dropdown.selected = 3  # 25
		mkt._qty_dropdown.item_selected.emit(3)
		_eq(mkt._seed_qty_dropdown.get_selected_id(), 25, "Changing tiles qty syncs seeds qty to 25")
		_eq(mkt._items_qty_dropdown.get_selected_id(), 25, "Changing tiles qty syncs items qty to 25")
		_eq(mkt._gems_qty_dropdown.get_selected_id(), 25, "Changing tiles qty syncs gems qty to 25")
		_eq(pd.get_market_pref("market_qty", -1), 25, "market_qty persisted as 25")

		mkt._sort_dropdown.selected = 3  # SortMode.OWNED (3)
		mkt._on_sort_changed(3)
		_eq(mkt._seeds_sort_dropdown.get_selected_id(), mkt.SortMode.OWNED, "Changing tiles sort syncs seeds sort to OWNED")
		_eq(mkt._items_sort_dropdown.get_selected_id(), mkt.SortMode.OWNED, "Changing tiles sort syncs items sort to OWNED")
		_eq(mkt._gems_sort_dropdown.get_selected_id(), mkt.SortMode.OWNED, "Changing tiles sort syncs gems sort to OWNED")
		_eq(pd.get_market_pref("market_sort", -1), mkt.SortMode.OWNED, "market_sort persisted as OWNED")

		mkt.exit()
		mkt.queue_free()
		await process_frame

		var mkt2 = mkt_scene.instantiate()
		root.add_child(mkt2)
		mkt2.enter()
		await process_frame
		_eq(mkt2._qty_dropdown.get_selected_id(), 25, "Fresh Marketplace restores shared qty = 25")
		_eq(mkt2._gems_qty_dropdown.get_selected_id(), 25, "Fresh Marketplace restores gems qty = 25")
		_eq(mkt2._sort_dropdown.get_selected_id(), mkt2.SortMode.OWNED, "Fresh Marketplace restores shared sort = OWNED")
		_eq(mkt2._gems_sort_dropdown.get_selected_id(), mkt2.SortMode.OWNED, "Fresh Marketplace restores gems sort = OWNED")
		mkt2.exit()
		mkt2.queue_free()

	_finish()


func _check_rows_mouse_filter(grid: Control, label: String) -> void:
	var row_count := 0
	var pass_count := 0
	for child in grid.get_children():
		var card_pass := true
		var row: HBoxContainer = null
		if child is PanelContainer and child.get_child_count() == 1 and child.get_child(0) is HBoxContainer:
			card_pass = (child.mouse_filter == Control.MOUSE_FILTER_PASS)
			row = child.get_child(0) as HBoxContainer
		elif child is HBoxContainer:
			row = child
		if row != null and row.get_child_count() >= 2:
			# Item rows have icon + info VBox (sort/qty rows have Label + OptionButton).
			if row.get_child(0) is Button and row.get_child(1) is VBoxContainer:
				row_count += 1
				if card_pass and row.mouse_filter == Control.MOUSE_FILTER_PASS:
					pass_count += 1
	_ok(row_count > 0 and pass_count == row_count,
		"%s: all %d item rows are cards with MOUSE_FILTER_PASS (got %d)" % [label, row_count, pass_count])


func _test_scroll_preserved(inst: Node, tab_name: String, scroll: ScrollContainer, rebuild_fn: Callable) -> void:
	inst._show_tab(tab_name)
	await process_frame
	await process_frame
	var vbar := scroll.get_v_scroll_bar()
	if vbar != null and vbar.max_value <= scroll.size.y:
		# Ensure there's enough scrollable range even if content is short in headless.
		scroll.custom_minimum_size = Vector2(300, 120)
		await process_frame
	scroll.scroll_vertical = 40
	var before: int = scroll.scroll_vertical
	_ok(before > 0, "%s: scroll_vertical set > 0 before rebuild (got %d)" % [tab_name, before])
	await rebuild_fn.call()
	await process_frame
	await process_frame
	_eq(scroll.scroll_vertical, before, "%s: scroll_vertical preserved after rebuild" % tab_name)


func _ok(cond: bool, desc: String) -> void:
	_run += 1
	if cond:
		_passed += 1
		print("  ✓ %s" % desc)
	else:
		_failed += 1
		print("  ✗ FAIL: %s" % desc)


func _eq(actual, expected, desc: String) -> void:
	_ok(actual == expected, "%s  (got %s, expected %s)" % [desc, str(actual), str(expected)])


func _finish() -> void:
	print("\n----------------------------------------")
	print(" Results: %d passed, %d failed, %d total" % [_passed, _failed, _run])
	print("----------------------------------------\n")
	quit(1 if _failed > 0 else 0)
