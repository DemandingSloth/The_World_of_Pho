extends BaseScreen
## The Crowd — Trades.
##   • No params          → list of your open trades (up to 5).
##   • {trade_id: id}     → one trade: both sides' items, their base coin value
##                          at the top, add / take back items, Accept, Cancel.
## While a trade is open on screen it refreshes every few seconds so the other
## player's changes show up.

const LIVE_REFRESH := 5.0

var _content: VBoxContainer
var _status: Label
var _trade_id: String = ""
var _timer: Timer
var _busy := false


func get_screen_name() -> String:
	return "trades"


func show_top_bar() -> bool:
	return true


func enter(params: Dictionary = {}) -> void:
	_trade_id = str(params.get("trade_id", ""))
	_build_scaffold()
	Social.trades.trades_changed.connect(_render)
	_timer = Timer.new()
	_timer.wait_time = LIVE_REFRESH
	_timer.autostart = true
	_timer.timeout.connect(func():
		if not _busy:
			Social.trades.refresh())
	add_child(_timer)
	_set_status("Loading trades…")
	await Social.trades.refresh()
	_render()


func exit() -> void:
	if Social.trades.trades_changed.is_connected(_render):
		Social.trades.trades_changed.disconnect(_render)
	for child in get_children():
		child.queue_free()


## ── Scaffold ─────────────────────────────────────────────────────

func _build_scaffold() -> void:
	var bg := PanelContainer.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg_style := StyleBoxFlat.new()
	bg_style.bg_color = Color(0.08, 0.08, 0.12, 0.92)
	bg_style.set_corner_radius_all(6)
	bg_style.content_margin_left = 8; bg_style.content_margin_right = 8
	bg_style.content_margin_top = 6; bg_style.content_margin_bottom = 6
	bg.add_theme_stylebox_override("panel", bg_style)
	var th := Theme.new()
	th.set_color("font_color", "Label", Color(0.92, 0.92, 0.92))
	bg.theme = th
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
	back_btn.custom_minimum_size = Vector2(90, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(_on_back)
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🤝 Trades"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	_content.add_child(top)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", Color(0.85, 0.85, 0.9))
	_content.add_child(_status)


func _on_back() -> void:
	## From a single trade, Back returns to the trade list first.
	if _trade_id != "":
		_trade_id = ""
		_set_status("")
		_render()
	else:
		_get_navigator().navigate_back()


func _clear_body() -> void:
	for i in range(_content.get_child_count() - 1, 1, -1):
		_content.get_child(i).queue_free()


## ── Rendering ────────────────────────────────────────────────────

func _render() -> void:
	if not is_instance_valid(_content):
		return
	_clear_body()
	if not Social.trades.available():
		_set_status("You need an online account to trade.")
		return
	if _trade_id == "":
		_render_list()
		return
	var t: Dictionary = Social.trades.get_trade(_trade_id)
	if t.is_empty():
		_set_status("This trade is finished. Any items you received are in your inventory.")
		_trade_id = ""
		_render_list()
		return
	_render_trade(t)


func _render_list() -> void:
	var n: int = Social.trades.open_count()
	_line("Open trades: %d / %d" % [n, Social.trades.MAX_OPEN], 13)
	if n == 0:
		_small("No open trades. Open a player's profile in View Crowd and tap 🤝 Trade to start one.")
	for t in Social.trades.open_trades:
		var b := Button.new()
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(0, 52)
		b.add_theme_font_size_override("font_size", 12)
		var flag := ""
		if bool(t.get("their_accepted", false)) and not bool(t.get("my_accepted", false)):
			flag = "  •  ✅ They accepted — your turn"
		elif bool(t.get("my_accepted", false)):
			flag = "  •  Waiting for them"
		b.text = "%s %s\nYou give %d item type(s) • You get %d%s" % [
			"➡" if bool(t.get("i_started", false)) else "⬅", str(t.get("partner_name", "Player")),
			(t.get("my_items", []) as Array).size(), (t.get("their_items", []) as Array).size(), flag]
		var id := str(t.get("id", ""))
		b.pressed.connect(func():
			_trade_id = id
			_set_status("")
			_render())
		_content.add_child(b)


func _render_trade(t: Dictionary) -> void:
	var mine: Array = t.get("my_items", [])
	var theirs: Array = t.get("their_items", [])
	var partner := str(t.get("partner_name", "Player"))

	## Fairness header: base coin value of each side (no bonuses).
	var vbox := PanelContainer.new()
	var vs := StyleBoxFlat.new()
	vs.bg_color = Color(0.14, 0.14, 0.2)
	vs.set_corner_radius_all(6)
	vs.content_margin_left = 8; vs.content_margin_right = 8
	vs.content_margin_top = 6; vs.content_margin_bottom = 6
	vbox.add_theme_stylebox_override("panel", vs)
	var vl := Label.new()
	vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vl.add_theme_font_size_override("font_size", 13)
	vl.text = "You give: %s coins   •   You get: %s coins\n(base value, no bonuses)" % [
		PlayerData.format_number(Social.trades.side_value(mine)), PlayerData.format_number(Social.trades.side_value(theirs))]
	vbox.add_child(vl)
	_content.add_child(vbox)

	_line("Trade with %s" % partner, 15)

	## Your side.
	_header("You give%s" % ("  ✅ accepted" if bool(t.get("my_accepted", false)) else ""))
	if mine.is_empty():
		_small("Nothing yet.")
	for e in mine:
		if e is Dictionary:
			_content.add_child(_item_row(str(e.get("key", "")), int(e.get("qty", 0)), true))
	var add := Button.new()
	add.text = "+ Add items"
	add.custom_minimum_size = Vector2(0, 40)
	add.pressed.connect(_open_add_items)
	_content.add_child(add)

	## Their side.
	_header("%s gives%s" % [partner, "  ✅ accepted" if bool(t.get("their_accepted", false)) else ""])
	if theirs.is_empty():
		_small("Nothing yet.")
	for e in theirs:
		if e is Dictionary:
			_content.add_child(_item_row(str(e.get("key", "")), int(e.get("qty", 0)), false))

	_small("Any change to the items clears both accepts. The trade completes when you both accept.")

	## Actions.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var accept := Button.new()
	accept.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	accept.custom_minimum_size = Vector2(0, 48)
	var accepted := bool(t.get("my_accepted", false))
	accept.text = "Undo accept" if accepted else "✅ Accept trade"
	accept.pressed.connect(func(): _on_accept(t, not accepted))
	row.add_child(accept)
	var cancel := Button.new()
	cancel.text = "Cancel trade"
	cancel.custom_minimum_size = Vector2(120, 48)
	cancel.pressed.connect(func(): _on_cancel(t))
	row.add_child(cancel)
	_content.add_child(row)


func _item_row(key: String, qty: int, mine: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(36, 36)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = ItemKeyRegistry.get_texture(key)
	row.add_child(icon)
	var lbl := Label.new()
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.text = "%s ×%s  (%s coins)" % [ItemKeyRegistry.display_name(key), PlayerData.format_number(qty),
		PlayerData.format_number(qty * Social.profiles.base_value(key))]
	row.add_child(lbl)
	if mine:
		var amt := SpinBox.new()
		amt.min_value = 1
		amt.max_value = maxi(1, qty)
		amt.value = qty
		amt.custom_minimum_size = Vector2(96, 36)
		row.add_child(amt)
		var back := Button.new()
		back.text = "Take back"
		back.custom_minimum_size = Vector2(86, 36)
		back.add_theme_font_size_override("font_size", 11)
		back.pressed.connect(func(): _on_take_back(key, int(amt.value)))
		row.add_child(back)
	return row


## ── Actions ──────────────────────────────────────────────────────

func _on_take_back(key: String, qty: int) -> void:
	if _busy:
		return
	_busy = true
	_set_status("Taking items back…")
	var res: Dictionary = await Social.trades.remove_item(_trade_id, key, qty)
	_busy = false
	_set_status("Returned to your inventory." if res.get("ok", false) else str(res.get("message", "")))
	_render()


func _on_accept(t: Dictionary, accept: bool) -> void:
	if _busy:
		return
	if accept:
		var mine: Array = t.get("my_items", [])
		var theirs: Array = t.get("their_items", [])
		if mine.is_empty() and theirs.is_empty():
			_set_status("This trade is empty. Add items first.")
			return
		if mine.is_empty() or theirs.is_empty():
			var who := "You are giving nothing" if mine.is_empty() else "You will receive nothing"
			if not await SellConfirm.ask(self, "%s in this trade. Accept anyway?" % who, "One-sided trade", "Accept"):
				return
	_busy = true
	_set_status("Saving…")
	var res: Dictionary = await Social.trades.set_accept(_trade_id, int(t.get("version", 0)), accept)
	_busy = false
	if not res.get("ok", false):
		_set_status(str(res.get("message", "")))
	elif bool(res.get("completed", false)):
		_set_status("🎉 Trade complete! Your new items are in your inventory.")
		_trade_id = ""
	else:
		_set_status("Accepted — waiting for the other player." if accept else "Accept undone.")
	_render()


func _on_cancel(t: Dictionary) -> void:
	if _busy:
		return
	if not await SellConfirm.ask(self, "Cancel this trade with %s? Everyone's items go back to them." %
			str(t.get("partner_name", "this player")), "Cancel trade", "Cancel trade"):
		return
	_busy = true
	var res: Dictionary = await Social.trades.cancel(_trade_id)
	_busy = false
	if res.get("ok", false):
		_set_status("Trade cancelled. Your items were returned.")
		_trade_id = ""
	else:
		_set_status(str(res.get("message", "")))
	_render()


## Popup: choose an owned item + amount to put into the trade.
func _open_add_items() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 50
	add_child(layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)
	var panel := PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.12, 0.12, 0.17)
	ps.set_corner_radius_all(8)
	ps.content_margin_left = 10; ps.content_margin_right = 10
	ps.content_margin_top = 10; ps.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", ps)
	panel.custom_minimum_size = Vector2(minf(380.0, get_viewport_rect().size.x - 20.0), 0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var title := Label.new()
	title.text = "Add items to the trade"
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	box.add_child(title)

	var keys: Array[String] = []
	for k in ItemKeyRegistry.all_keys_with_owned():
		if ItemKeyRegistry.is_tradeable(k) and PlayerData.market_count_owned(k) > 0:
			keys.append(k)
	keys.sort_custom(func(a, b): return ItemKeyRegistry.display_name(a) < ItemKeyRegistry.display_name(b))

	var msg := Label.new()
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.add_theme_font_size_override("font_size", 11)
	msg.add_theme_color_override("font_color", Color(0.95, 0.75, 0.45))
	if keys.is_empty():
		msg.text = "You have nothing that can be traded."
		box.add_child(msg)
	else:
		var search := LineEdit.new()
		search.placeholder_text = "Filter (e.g. ruby, seed, gem)"
		search.custom_minimum_size = Vector2(0, 38)
		box.add_child(search)
		var dd := OptionButton.new()
		dd.custom_minimum_size = Vector2(0, 40)
		dd.clip_text = true
		box.add_child(dd)
		var amt := SpinBox.new()
		amt.min_value = 1
		amt.custom_minimum_size = Vector2(0, 38)
		box.add_child(amt)
		var worth := Label.new()
		worth.add_theme_font_size_override("font_size", 11)
		box.add_child(worth)
		var fill := func():
			dd.clear()
			for k in keys:
				if ItemKeyRegistry.matches_search(k, search.text):
					dd.add_item("%s (have %s)" % [ItemKeyRegistry.display_name(k),
						PlayerData.format_number(PlayerData.market_count_owned(k))])
					dd.set_item_metadata(dd.item_count - 1, k)
		var show_worth := func():
			if dd.item_count <= 0 or dd.selected < 0:
				worth.text = ""
				return
			var k := str(dd.get_item_metadata(dd.selected))
			worth.text = "Base value: %s coins" % PlayerData.format_number(int(amt.value) * Social.profiles.base_value(k))
		var set_max := func():
			if dd.item_count <= 0 or dd.selected < 0:
				return
			var k := str(dd.get_item_metadata(dd.selected))
			amt.max_value = maxi(1, PlayerData.market_count_owned(k))
			amt.value = 1
			show_worth.call()
		fill.call()
		set_max.call()
		search.text_changed.connect(func(_t: String):
			fill.call()
			set_max.call())
		dd.item_selected.connect(func(_i: int): set_max.call())
		amt.value_changed.connect(func(_v: float): show_worth.call())
		var put := Button.new()
		put.text = "Put in trade"
		put.custom_minimum_size = Vector2(0, 44)
		put.pressed.connect(func():
			if _busy or dd.item_count <= 0 or dd.selected < 0:
				return
			var k := str(dd.get_item_metadata(dd.selected))
			_busy = true
			msg.text = "Adding…"
			var res: Dictionary = await Social.trades.add_item(_trade_id, k, int(amt.value))
			_busy = false
			if res.get("ok", false):
				layer.queue_free()
				_set_status("Added %s × %s." % [PlayerData.format_number(int(amt.value)), ItemKeyRegistry.display_name(k)])
				_render()
			elif is_instance_valid(msg):
				msg.text = str(res.get("message", "")))
		box.add_child(put)
		box.add_child(msg)
	var close := Button.new()
	close.text = "Close"
	close.custom_minimum_size = Vector2(0, 40)
	close.pressed.connect(func(): layer.queue_free())
	box.add_child(close)


## ── Small UI helpers ─────────────────────────────────────────────

func _header(text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(lbl)


func _line(text: String, font_px: int = 12) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", font_px)
	_content.add_child(lbl)


func _small(text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", Color(0.7, 0.72, 0.78))
	_content.add_child(lbl)


func _set_status(text: String) -> void:
	if is_instance_valid(_status):
		_status.text = text
