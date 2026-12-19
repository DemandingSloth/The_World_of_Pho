extends BaseScreen
## Bank of Pho — Investments (Business Extras).
## Start a locked coin / token investment for 1, 3 or 6 months, watch it mature,
## then collect principal + interest. Rules + numbers live in BusinessDistrict
## (bank_*), storage in the BankInvest autoload.

var _content: VBoxContainer
var _info: Label
var _status: Label
var _currency_dd: OptionButton
var _amount_edit: LineEdit
var _term_btns: Dictionary = {}     ## months -> Button
var _months := 1
var _preview: Label
var _invest_btn: Button
var _list_box: VBoxContainer
var _tick: Timer
var _busy := false


func get_screen_name() -> String:
	return "bank_investments"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()
	Business.bank_invest.investments_changed.connect(_refresh)
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.autostart = true
	_tick.timeout.connect(_refresh_list)
	add_child(_tick)
	_refresh()
	Business.bank_invest.refresh_tokens()


func exit() -> void:
	if Business.bank_invest.investments_changed.is_connected(_refresh):
		Business.bank_invest.investments_changed.disconnect(_refresh)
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
	## Dark panel: give labels / inputs light text (game theme labels are dark).
	var th := Theme.new()
	th.set_color("font_color", "Label", Color(0.92, 0.92, 0.92))
	th.set_color("font_color", "LineEdit", Color(0.95, 0.95, 0.95))
	th.set_color("font_placeholder_color", "LineEdit", Color(0.6, 0.6, 0.65))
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
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🏦 Bank Investments"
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

	## ── New investment ──
	var new_hdr := Label.new()
	new_hdr.text = "New investment"
	new_hdr.add_theme_font_size_override("font_size", 13)
	new_hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(new_hdr)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_currency_dd = OptionButton.new()
	_currency_dd.custom_minimum_size = Vector2(110, 40)
	_currency_dd.item_selected.connect(func(_i): _update_preview())
	row.add_child(_currency_dd)
	_amount_edit = LineEdit.new()
	_amount_edit.placeholder_text = "Amount (e.g. 50k, 5.5m)"
	_amount_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_amount_edit.custom_minimum_size = Vector2(0, 40)
	_amount_edit.text_changed.connect(func(_t): _update_preview())
	row.add_child(_amount_edit)
	var max_btn := Button.new()
	max_btn.text = "Max"
	max_btn.custom_minimum_size = Vector2(56, 40)
	max_btn.pressed.connect(_on_max)
	row.add_child(max_btn)
	_content.add_child(row)

	var terms := HBoxContainer.new()
	terms.add_theme_constant_override("separation", 6)
	for m in Business.district.BANK_TERMS:
		var b := Button.new()
		b.text = "%d month%s" % [m, "" if m == 1 else "s"]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 40)
		b.pressed.connect(func():
			_months = m
			_update_preview())
		terms.add_child(b)
		_term_btns[m] = b
	_content.add_child(terms)

	_preview = Label.new()
	_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview.add_theme_font_size_override("font_size", 12)
	_preview.add_theme_color_override("font_color", Color(0.6, 1.0, 0.7))
	_content.add_child(_preview)

	_invest_btn = Button.new()
	_invest_btn.text = "🏦 Invest (locked until it matures)"
	_invest_btn.custom_minimum_size = Vector2(0, 46)
	_invest_btn.pressed.connect(_on_invest)
	_content.add_child(_invest_btn)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 12)
	_content.add_child(_status)

	_content.add_child(HSeparator.new())

	## ── Running investments ──
	var run_hdr := Label.new()
	run_hdr.text = "Your investments"
	run_hdr.add_theme_font_size_override("font_size", 13)
	run_hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(run_hdr)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 6)
	_content.add_child(_list_box)


## ── State → UI ───────────────────────────────────────────────────

func _refresh() -> void:
	if not is_instance_valid(_info):
		return
	var lvl: int = Business.district.get_level("bank")
	var lines: Array[String] = []
	if not Business.district.bank_investments_unlocked():
		lines.append("Deposit gold ingots into The Bank of Pho to reach Level 1 and unlock investments.")
	else:
		lines.append("Bank Level %d  •  Interest: %.2f%% per month (from your Luck + Bank level)" % [
			lvl, Business.district.bank_monthly_rate()])
		lines.append("Running: %d / %d  •  Coin max %s%s" % [
			Business.bank_invest.running_count(), Business.district.bank_max_investments(),
			PlayerData.format_number(Business.district.bank_coin_cap()),
			("  •  Token max %s" % PlayerData.format_number(Business.district.bank_token_cap())) \
				if Business.district.bank_tokens_unlocked() else "  •  Tokens unlock at Level 5"])
		if not Business.district.bank_usable():
			lines.append("⚠ The Bank isn't in a district slot: investments keep growing, but you must slot it again (or max it) to collect or invest.")
	_info.text = "\n".join(lines)

	## Currency choices.
	var prev := _currency()
	_currency_dd.clear()
	_currency_dd.add_item("🪙 Coins")
	_currency_dd.set_item_metadata(0, Business.bank_invest.CURRENCY_COINS)
	if Business.district.bank_tokens_unlocked():
		_currency_dd.add_item("🎫 Tokens")
		_currency_dd.set_item_metadata(1, Business.bank_invest.CURRENCY_TOKENS)
	if prev == Business.bank_invest.CURRENCY_TOKENS and _currency_dd.item_count > 1:
		_currency_dd.select(1)

	_update_preview()
	_refresh_list()


func _currency() -> String:
	if _currency_dd == null or _currency_dd.selected < 0:
		return Business.bank_invest.CURRENCY_COINS
	return str(_currency_dd.get_item_metadata(_currency_dd.selected))


func _amount() -> int:
	return NumberShorthand.parse(_amount_edit.text, 0)


func _update_preview() -> void:
	for m in _term_btns:
		(_term_btns[m] as Button).button_pressed = int(m) == _months
	var can: bool = Business.district.bank_investments_unlocked() and Business.district.bank_usable() \
		and Business.bank_invest.slots_left() > 0 and not _busy
	_invest_btn.disabled = not can
	var amt := _amount()
	var pct: float = Business.district.bank_total_rate(_months)
	if amt <= 0:
		_preview.text = "%d month%s: %.2f%% total return." % [_months, "" if _months == 1 else "s", pct]
		return
	var payout: int = Business.district.bank_payout(amt, _months)
	var unit := "coins" if _currency() == Business.bank_invest.CURRENCY_COINS else "tokens"
	_preview.text = "%s %s for %d month%s at %.2f%% → you get back %s %s (+%s)." % [
		PlayerData.format_number(amt), unit, _months, "" if _months == 1 else "s", pct,
		PlayerData.format_number(payout), unit, PlayerData.format_number(payout - amt)]


func _refresh_list() -> void:
	if not is_instance_valid(_list_box):
		return
	for c in _list_box.get_children():
		c.queue_free()
	var all: Array = Business.bank_invest.all_investments()
	if all.is_empty():
		var none := Label.new()
		none.text = "No investments running."
		none.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
		_list_box.add_child(none)
		return
	for inv in all:
		_list_box.add_child(_make_row(inv))


func _make_row(inv: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var is_coins: bool = str(inv["currency"]) == Business.bank_invest.CURRENCY_COINS
	var unit := "coins" if is_coins else "tokens"
	var lbl := Label.new()
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 11)
	var months := int(inv["months"])
	lbl.text = "%s %s %s • %d mo @ %.2f%%/mo\n→ %s %s" % [
		"🪙" if is_coins else "🎫", PlayerData.format_number(int(inv["principal"])), unit,
		months, float(inv["rate_pct"]), PlayerData.format_number(int(inv["payout"])), unit]
	row.add_child(lbl)
	if Business.bank_invest.is_matured(inv):
		var b := Button.new()
		b.text = "Collect"
		b.custom_minimum_size = Vector2(90, 40)
		b.disabled = _busy or not Business.district.bank_usable()
		b.pressed.connect(func(): _on_collect(inv))
		row.add_child(b)
	else:
		var left := Label.new()
		left.text = _fmt_left(Business.bank_invest.seconds_left(inv))
		left.custom_minimum_size = Vector2(90, 0)
		left.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		left.add_theme_font_size_override("font_size", 11)
		left.add_theme_color_override("font_color", Color(0.75, 0.8, 0.95))
		row.add_child(left)
	return row


func _fmt_left(secs: float) -> String:
	var s := int(secs)
	var d := s / 86400
	var h := (s % 86400) / 3600
	var m := (s % 3600) / 60
	if d > 0:
		return "%dd %dh" % [d, h]
	if h > 0:
		return "%dh %dm" % [h, m]
	return "%dm %ds" % [m, s % 60]


## ── Actions ──────────────────────────────────────────────────────

func _on_max() -> void:
	var cap: int
	var have: int
	if _currency() == Business.bank_invest.CURRENCY_COINS:
		cap = Business.district.bank_coin_cap()
		have = PlayerData.coins
	else:
		cap = Business.district.bank_token_cap()
		have = MarketplaceAccount.token_balance
	_amount_edit.text = str(maxi(0, mini(cap, have)))
	_update_preview()


func _on_invest() -> void:
	if _busy:
		return
	_busy = true
	_invest_btn.disabled = true
	_set_status("Investing…", Color(0.85, 0.85, 0.8))
	var res: Dictionary = await Business.bank_invest.invest(_currency(), _amount(), _months)
	_busy = false
	if not is_inside_tree():
		return
	if res.get("ok", false):
		_amount_edit.text = ""
		_set_status("✅ Investment started.", Color(0.5, 1.0, 0.5))
	else:
		_set_status(str(res.get("message", "Couldn't invest.")), Color(0.95, 0.45, 0.35))
	_refresh()


func _on_collect(inv: Dictionary) -> void:
	if _busy:
		return
	_busy = true
	_set_status("Collecting…", Color(0.85, 0.85, 0.8))
	var res: Dictionary = await Business.bank_invest.collect(inv)
	_busy = false
	if not is_inside_tree():
		return
	if res.get("ok", false):
		var unit := "coins" if str(inv["currency"]) == Business.bank_invest.CURRENCY_COINS else "tokens"
		_set_status("💰 Collected %s %s!" % [PlayerData.format_number(int(res["payout"])), unit],
			Color(0.5, 1.0, 0.5))
	else:
		_set_status(str(res.get("message", "Couldn't collect.")), Color(0.95, 0.45, 0.35))
	_refresh()


func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)
