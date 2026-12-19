extends PanelContainer
## Hidden prize manager for Lucky's Lucky Loot. Only shown to the admin account
## (LuckyLoot.is_admin), and every action is re-checked on the server against
## the admin's ACCOUNT ID (migration 114). Prizes are CREATED by the server —
## nothing is taken from the admin's inventory.
##
##   Wheel   — 6 prize slots; set what each gives (unlimited).
##   Claw    — limited stock; add entries, edit stock to reload.
##   Gumball — limited stock; add entries, edit stock to reload.

signal closed

const MAX_SEARCH_RESULTS := 40

var _machine := "gumball"
var _machine_dd: OptionButton
var _list_box: VBoxContainer
var _status: Label
var _search: LineEdit
var _results: VBoxContainer
var _picked_lbl: Label
var _picked_key := ""
var _qty_edit: LineEdit
var _stock_edit: LineEdit
var _stock_row: HBoxContainer
var _slot_dd: OptionButton
var _slot_row: HBoxContainer
var _all_keys: Array[String] = []


func _ready() -> void:
	## Fill the whole viewport (anchors AND offsets, so it isn't a tiny box).
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	## The game theme's labels use dark text; this panel is dark, so give its
	## labels / inputs light text. Anything not set here falls back to the
	## project theme (buttons keep their normal look).
	var th := Theme.new()
	th.set_color("font_color", "Label", Color(0.93, 0.93, 0.93))
	th.set_color("font_color", "LineEdit", Color(0.95, 0.95, 0.95))
	th.set_color("font_placeholder_color", "LineEdit", Color(0.6, 0.6, 0.65))
	theme = th
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.06, 0.1, 0.97)
	style.content_margin_left = 10; style.content_margin_right = 10
	style.content_margin_top = 8; style.content_margin_bottom = 8
	add_theme_stylebox_override("panel", style)

	_all_keys = Business.lucky_loot.prize_item_keys()

	var scroll := TouchScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)
	scroll.add_child(root)

	## Header.
	var top := HBoxContainer.new()
	var title := Label.new()
	title.text = "🔧 Prize Manager"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.custom_minimum_size = Vector2(80, 40)
	close_btn.pressed.connect(func():
		closed.emit()
		queue_free())
	top.add_child(close_btn)
	root.add_child(top)

	_machine_dd = OptionButton.new()
	for m in Business.lucky_loot.MACHINES:
		_machine_dd.add_item("%s %s" % [Business.lucky_loot.MACHINE_ICONS[m], Business.lucky_loot.MACHINE_NAMES[m]])
		_machine_dd.set_item_metadata(_machine_dd.item_count - 1, m)
	_machine_dd.select(Business.lucky_loot.MACHINES.find(_machine))
	_machine_dd.custom_minimum_size = Vector2(0, 40)
	_machine_dd.item_selected.connect(func(i: int):
		_machine = str(_machine_dd.get_item_metadata(i))
		_update_mode_rows()
		_reload())
	root.add_child(_machine_dd)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	root.add_child(_status)

	## Current prizes.
	var cur_hdr := Label.new()
	cur_hdr.text = "Current prizes"
	cur_hdr.add_theme_font_size_override("font_size", 13)
	root.add_child(cur_hdr)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 4)
	root.add_child(_list_box)

	root.add_child(HSeparator.new())

	## Add a prize.
	var add_hdr := Label.new()
	add_hdr.text = "Add a prize"
	add_hdr.add_theme_font_size_override("font_size", 13)
	root.add_child(add_hdr)

	_search = LineEdit.new()
	_search.placeholder_text = "Search any item (e.g. coconut, necklace, coins)…"
	_search.custom_minimum_size = Vector2(0, 40)
	_search.text_changed.connect(func(_t): _rebuild_results())
	root.add_child(_search)
	_results = VBoxContainer.new()
	_results.add_theme_constant_override("separation", 2)
	root.add_child(_results)

	_picked_lbl = Label.new()
	_picked_lbl.text = "Picked: (none)"
	_picked_lbl.add_theme_font_size_override("font_size", 12)
	_picked_lbl.add_theme_color_override("font_color", Color(0.6, 0.9, 1.0))
	root.add_child(_picked_lbl)

	var qty_row := HBoxContainer.new()
	var qty_lbl := Label.new()
	qty_lbl.text = "Amount per win:"
	qty_lbl.custom_minimum_size = Vector2(130, 0)
	qty_row.add_child(qty_lbl)
	_qty_edit = LineEdit.new()
	_qty_edit.text = "1"
	_qty_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_qty_edit.custom_minimum_size = Vector2(0, 38)
	qty_row.add_child(_qty_edit)
	root.add_child(qty_row)

	_stock_row = HBoxContainer.new()
	var stock_lbl := Label.new()
	stock_lbl.text = "Stock (wins):"
	stock_lbl.custom_minimum_size = Vector2(130, 0)
	_stock_row.add_child(stock_lbl)
	_stock_edit = LineEdit.new()
	_stock_edit.text = "1"
	_stock_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stock_edit.custom_minimum_size = Vector2(0, 38)
	_stock_row.add_child(_stock_edit)
	root.add_child(_stock_row)

	_slot_row = HBoxContainer.new()
	var slot_lbl := Label.new()
	slot_lbl.text = "Wheel slot:"
	slot_lbl.custom_minimum_size = Vector2(130, 0)
	_slot_row.add_child(slot_lbl)
	_slot_dd = OptionButton.new()
	for i in range(Business.lucky_loot.WHEEL_PRIZE_SLOTS):
		_slot_dd.add_item("Slot %d" % (i + 1), i)
	_slot_dd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slot_dd.custom_minimum_size = Vector2(0, 38)
	_slot_row.add_child(_slot_dd)
	root.add_child(_slot_row)

	var add_btn := Button.new()
	add_btn.text = "➕ Add Prize"
	add_btn.custom_minimum_size = Vector2(0, 44)
	add_btn.pressed.connect(_on_add)
	root.add_child(add_btn)

	_update_mode_rows()
	_reload()


func _update_mode_rows() -> void:
	var wheel := _machine == "wheel"
	_slot_row.visible = wheel
	_stock_row.visible = not wheel


func _reload() -> void:
	_set_status("Loading…", Color(0.8, 0.8, 0.8))
	var res: Dictionary = await Business.lucky_loot.refresh_prizes(_machine)
	if not is_inside_tree():
		return
	if not res.get("ok", false):
		_set_status(str(res.get("message", "Couldn't load prizes.")), Color(0.95, 0.45, 0.35))
		return
	_set_status("", Color.WHITE)
	_rebuild_list()


func _rebuild_list() -> void:
	for c in _list_box.get_children():
		c.queue_free()
	var list: Array = Business.lucky_loot.prizes.get(_machine, [])
	if _machine == "wheel":
		## Show all 6 slots, set or not.
		for slot in range(Business.lucky_loot.WHEEL_PRIZE_SLOTS):
			_list_box.add_child(_make_row(Business.lucky_loot.wheel_prize_for_slot(slot), slot))
		return
	if list.is_empty():
		var none := Label.new()
		none.text = "No prizes loaded."
		none.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
		_list_box.add_child(none)
		return
	for p in list:
		_list_box.add_child(_make_row(p, -1))


## One prize row: icon, label, (stock edit + Save for claw/gumball), Remove.
func _make_row(p: Dictionary, wheel_slot: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	if p.is_empty():
		var empty := Label.new()
		empty.text = "Slot %d: (empty — lands as no prize)" % (wheel_slot + 1)
		empty.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
		row.add_child(empty)
		return row

	var key := str(p["item_key"])
	var icon := TextureRect.new()
	icon.texture = Business.lucky_loot.item_texture(key)
	icon.custom_minimum_size = Vector2(28, 28)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)

	var lbl := Label.new()
	var prefix := "Slot %d: " % (wheel_slot + 1) if wheel_slot >= 0 else ""
	lbl.text = prefix + Business.lucky_loot.prize_label(key, int(p["qty_per_win"]))
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.clip_text = true
	lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lbl.add_theme_font_size_override("font_size", 11)
	row.add_child(lbl)

	if _machine != "wheel":
		var stock_edit := LineEdit.new()
		stock_edit.text = str(int(p["stock"]))
		stock_edit.custom_minimum_size = Vector2(60, 34)
		stock_edit.tooltip_text = "Wins left"
		row.add_child(stock_edit)
		var save_btn := Button.new()
		save_btn.text = "Save"
		save_btn.custom_minimum_size = Vector2(56, 34)
		save_btn.pressed.connect(func():
			if not stock_edit.text.strip_edges().is_valid_int():
				_set_status("Stock must be a whole number.", Color(0.95, 0.45, 0.35))
				return
			_do_upsert(str(p["id"]), key, int(p["qty_per_win"]),
				int(stock_edit.text.strip_edges()), -1))
		row.add_child(save_btn)

	var rm_btn := Button.new()
	rm_btn.text = "✕"
	rm_btn.custom_minimum_size = Vector2(40, 34)
	rm_btn.pressed.connect(func(): _do_remove(str(p["id"])))
	row.add_child(rm_btn)
	return row


func _rebuild_results() -> void:
	for c in _results.get_children():
		c.queue_free()
	var q := _search.text.strip_edges().to_lower()
	if q.length() < 2:
		return
	var shown := 0
	for key in _all_keys:
		var match_ok := false
		if key == Business.lucky_loot.COINS_KEY:
			match_ok = "coins".contains(q) or q.contains("coin")
		else:
			match_ok = ItemKeyRegistry.matches_search(key, q)
		if not match_ok:
			continue
		var b := Button.new()
		b.text = Business.lucky_loot.item_name(key)
		b.icon = Business.lucky_loot.item_texture(key)
		b.expand_icon = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(0, 34)
		b.add_theme_constant_override("icon_max_width", 24)
		b.pressed.connect(func():
			_picked_key = key
			_picked_lbl.text = "Picked: %s" % Business.lucky_loot.item_name(key))
		_results.add_child(b)
		shown += 1
		if shown >= MAX_SEARCH_RESULTS:
			break


func _on_add() -> void:
	if _picked_key == "":
		_set_status("Search for an item and tap it first.", Color(0.95, 0.45, 0.35))
		return
	var qty_txt := _qty_edit.text.strip_edges().replace(",", "")
	if not qty_txt.is_valid_int() or int(qty_txt) <= 0:
		_set_status("Amount per win must be a whole number above 0.", Color(0.95, 0.45, 0.35))
		return
	var stock := 0
	var slot := -1
	if _machine == "wheel":
		slot = _slot_dd.get_selected_id()
	else:
		var st_txt := _stock_edit.text.strip_edges().replace(",", "")
		if not st_txt.is_valid_int() or int(st_txt) < 1:
			_set_status("Stock must be a whole number of at least 1.", Color(0.95, 0.45, 0.35))
			return
		stock = int(st_txt)
	_do_upsert("", _picked_key, int(qty_txt), stock, slot)


func _do_upsert(prize_id: String, key: String, qty: int, stock: int, slot: int) -> void:
	_set_status("Saving…", Color(0.8, 0.8, 0.8))
	var res: Dictionary = await Business.lucky_loot.admin_upsert_prize(_machine, prize_id, key, qty, stock, slot)
	if not is_inside_tree():
		return
	if res.get("ok", false):
		_set_status("Saved.", Color(0.5, 1.0, 0.5))
		_rebuild_list()
	else:
		_set_status(str(res.get("message", "Save failed.")), Color(0.95, 0.45, 0.35))


func _do_remove(prize_id: String) -> void:
	_set_status("Removing…", Color(0.8, 0.8, 0.8))
	var res: Dictionary = await Business.lucky_loot.admin_remove_prize(_machine, prize_id)
	if not is_inside_tree():
		return
	if res.get("ok", false):
		_set_status("Removed.", Color(0.5, 1.0, 0.5))
		_rebuild_list()
	else:
		_set_status(str(res.get("message", "Remove failed.")), Color(0.95, 0.45, 0.35))


func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)
