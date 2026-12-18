extends BaseScreen
## The Black Pearl — Clam Market (Business Extras). Rules: ClamMarket /
## migration 122. Opening the screen settles any finished months, so dividends
## that are due get paid here.

var _content: VBoxContainer
var _info: Label
var _status: Label
var _body: VBoxContainer
var _busy := false


func get_screen_name() -> String:
	return "clam_market"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	_load()


func exit() -> void:
	for child in get_children():
		child.queue_free()


func _build_ui() -> void:
	var bg := PanelContainer.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.clip_contents = true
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

	var scroll := TouchScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	## Drag deadzone + PASS on cards/controls lets touch swipes scroll anywhere
	## on the page rather than getting eaten by stock cards or buttons.
	scroll.drag_deadzone = 16
	bg.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 6)
	_content.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(_content)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.mouse_filter = Control.MOUSE_FILTER_PASS
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🦪 Clam Market"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	_content.add_child(top)

	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.add_theme_font_size_override("font_size", 11)
	_content.add_child(_info)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 12)
	_content.add_child(_status)

	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 8)
	_body.mouse_filter = Control.MOUSE_FILTER_PASS
	_content.add_child(_body)


func _load() -> void:
	_set_status("Loading…", Color(0.8, 0.85, 0.9))
	var res: Dictionary = await ClamMarket.status()
	if not is_inside_tree():
		return
	_show(res)
	if res.get("ok", false) and int(res.get("paid", 0)) > 0:
		GameNotification.show_message("🦪 Clam Market dividends",
			"+%s tokens paid for last month." % PlayerData.format_number(int(res["paid"])))


func _show(res: Dictionary) -> void:
	for c in _body.get_children():
		c.queue_free()
	var lines: Array[String] = ["Black Pearl Level %d  •  🎟 %s tokens" % [ClamMarket.shop_level(),
		PlayerData.format_number(MarketplaceAccount.token_balance)]]
	if not ClamMarket.unlocked():
		lines.append("Deposit polished black pearls into The Black Pearl to reach Level 1 and open the Clam Market.")
	elif not ClamMarket.can_invest_now():
		lines.append("⚠ Put The Black Pearl in a district slot (or max it) to invest. Withdrawing and dividends work any time.")
	lines.append("Dividends pay on the 1st of each month: %s%% of what you had invested (your Black Pearl level's rate), scaled by how much the stock grew (index 0.5×–2×). Part of a month earns part of a dividend. Withdraw any time." % \
		str(ClamMarket.base_rate_pct(maxi(1, ClamMarket.shop_level()))))
	lines.append("Base rate: 1% (L1) • 1.5% (L5) • 2% (L10) • 3% (L15). Horses + Market Inventory open at L5, Guild Stockpile at L10.")
	_info.text = "\n".join(lines)
	if not res.get("ok", false):
		_set_status(str(res.get("message", "")), Color(0.95, 0.45, 0.35))
		return
	var paid := int(res.get("paid", 0))
	_set_status(("💰 Dividends paid: +%s tokens" % PlayerData.format_number(paid)) if paid > 0 else "",
		Color(0.5, 1.0, 0.5))

	## Global bonus.
	var total := int(res.get("total_invested", 0))
	var bonus := int(res.get("bonus_pct", 0))
	var g := Label.new()
	g.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	g.add_theme_font_size_override("font_size", 12)
	g.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	var nxt = res.get("next_threshold", null)
	g.text = "🌐 Invested by everyone: %s tokens\nGlobal bonus: %s to horse cup prizes and Benjamin printing%s" % [
		PlayerData.format_number(total),
		("+%d%%" % bonus) if bonus > 0 else "none yet",
		("\nNext: +%d%% at %s" % [_bonus_for(int(nxt)), PlayerData.format_number(int(nxt))]) if nxt != null else "\nTop bonus reached!"]
	_body.add_child(g)
	if nxt != null:
		var bar := ProgressBar.new()
		bar.min_value = 0
		bar.max_value = float(int(nxt))
		bar.value = float(total)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 14)
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
		_body.add_child(bar)

	var next_at := float(res.get("next_payout_at", 0.0))
	if next_at > 0.0:
		_body.add_child(_small("Next payout: %s (UTC)" % Time.get_datetime_string_from_unix_time(int(next_at)).substr(0, 10)))

	var stocks = res.get("stocks", [])
	if stocks is Array:
		for s in stocks:
			if s is Dictionary:
				_body.add_child(_stock_card(s))

	var recent = res.get("recent_dividends", [])
	if recent is Array and not recent.is_empty():
		var h := Label.new()
		h.text = "Recent dividends"
		h.add_theme_font_size_override("font_size", 14)
		h.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
		_body.add_child(h)
		for d in recent:
			if d is Dictionary:
				_body.add_child(_small("%s  %s: +%s tokens (index %.2f×)" % [
					Time.get_datetime_string_from_unix_time(int(float(d.get("month_end", 0)))).substr(0, 7),
					ClamMarket.stock_name(str(d.get("stock", ""))),
					PlayerData.format_number(int(d.get("amount", 0))), float(d.get("idx", 1.0))]))


func _bonus_for(threshold: int) -> int:
	for i in range(ClamMarket.THRESHOLDS.size()):
		if ClamMarket.THRESHOLDS[i] == threshold:
			return ClamMarket.BONUS_PCT[i]
	return 0


func _stock_card(s: Dictionary) -> Control:
	var id := str(s.get("stock", ""))
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.12, 0.12, 0.18)
	ps.set_corner_radius_all(6)
	ps.content_margin_left = 10; ps.content_margin_right = 10
	ps.content_margin_top = 6; ps.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", ps)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	panel.add_child(box)

	var principal := int(s.get("principal", 0))
	var idx := float(s.get("index", 1.0))
	var t := Label.new()
	t.text = "%s — in the game: %s" % [ClamMarket.stock_name(id), PlayerData.format_number(int(float(s.get("count", 0))))]
	t.add_theme_font_size_override("font_size", 13)
	t.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	box.add_child(t)
	box.add_child(_small(str(ClamMarket.STOCK_DESC.get(id, ""))))
	var mine := Label.new()
	mine.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mine.add_theme_font_size_override("font_size", 11)
	if principal > 0:
		mine.text = "You invested %s  •  index %.2f×  •  earned this month so far ≈ %s" % [
			PlayerData.format_number(principal), idx, PlayerData.format_number(int(float(s.get("month_so_far", 0))))]
	else:
		mine.text = "You have nothing invested here."
	box.add_child(mine)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var amt := SpinBox.new()
	amt.min_value = 1
	amt.max_value = maxf(1.0, float(maxi(MarketplaceAccount.token_balance, principal)))
	amt.value = 1
	amt.custom_minimum_size = Vector2(130, 38)
	amt.mouse_filter = Control.MOUSE_FILTER_PASS
	amt.get_line_edit().mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(amt)
	if not ClamMarket.stock_unlocked(id):
		var lock := Label.new()
		lock.text = "🔒 Buying unlocks at Black Pearl Level %d" % int(ClamMarket.STOCK_UNLOCK_LEVEL.get(id, 99))
		lock.add_theme_font_size_override("font_size", 11)
		lock.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
		box.add_child(lock)
	var inv := Button.new()
	inv.text = "Invest"
	inv.custom_minimum_size = Vector2(80, 38)
	inv.mouse_filter = Control.MOUSE_FILTER_PASS
	inv.disabled = not ClamMarket.can_invest_now() or MarketplaceAccount.token_balance <= 0 \
		or not ClamMarket.stock_unlocked(id)
	inv.pressed.connect(func(): _do(true, id, int(amt.value)))
	row.add_child(inv)
	var wd := Button.new()
	wd.text = "Withdraw"
	wd.custom_minimum_size = Vector2(90, 38)
	wd.mouse_filter = Control.MOUSE_FILTER_PASS
	wd.disabled = principal <= 0
	wd.pressed.connect(func(): _do(false, id, mini(int(amt.value), principal)))
	row.add_child(wd)
	box.add_child(row)
	return panel


func _do(investing: bool, stock: String, amount: int) -> void:
	if _busy or amount <= 0:
		return
	var verb := "Invest" if investing else "Withdraw"
	var text := ("Invest %s tokens in %s?" if investing else "Withdraw %s tokens from %s?") % [
		PlayerData.format_number(amount), ClamMarket.stock_name(stock)]
	if not await SellConfirm.ask(self, text, "🦪 Clam Market", verb):
		return
	_busy = true
	_set_status("Working…", Color(0.8, 0.85, 0.9))
	var res: Dictionary
	if investing:
		res = await ClamMarket.invest(stock, amount)
	else:
		res = await ClamMarket.withdraw(stock, amount)
	_busy = false
	if not is_inside_tree():
		return
	_show(res)
	if res.get("ok", false):
		_set_status("%s %s tokens: done." % ["Invested" if investing else "Withdrew", PlayerData.format_number(amount)],
			Color(0.5, 1.0, 0.5))


func _small(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color(0.75, 0.77, 0.82))
	return l


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
