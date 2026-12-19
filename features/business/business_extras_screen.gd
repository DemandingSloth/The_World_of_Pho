extends BaseScreen
## Business Extras hub — extra features unlocked by Business District shops,
## on top of each shop's normal bonus. Opened from the Business District page.
##   🎮 Mini-Games  — Lucky's Lucky Loot prize machines
##   🏦 Investments — The Bank of Pho
##   🪓 Wood Splitting — Carpenter's Shop
##   🧪 Fertilizer  — Seed Shop
##   ⛏ Tool Forge  — Miner's Source
##   💐 Bouquets    — Flower Shop
##   🏠 Houses      — Carl's Construction (population)
##   🌾 Farmers     — Farmer's Stand
##   🦪 Clam Market — The Black Pearl (token stocks, migration 122)
##   🍋 Fruit Catch — Lemonaid Stand (mini-game → lemonade recipes)
##   💍 Jeweler's Bench — Jewelers (craft jewelry + horseshoes locally)
##   🥤 Smoothie Bar — Smoothie Shop (3-fruit blends → boost recipes)
## More extras get added here as buttons as they're built.

var _content: VBoxContainer


func get_screen_name() -> String:
	return "business_extras"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	_build_ui()


func exit() -> void:
	for child in get_children():
		child.queue_free()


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
	_content.add_theme_constant_override("separation", 10)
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
	title.text = "🏢 Business Extras"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	_content.add_child(top)

	var blurb := Label.new()
	blurb.text = "Extra features from your businesses, on top of their normal bonuses."
	blurb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	blurb.add_theme_font_size_override("font_size", 11)
	blurb.add_theme_color_override("font_color", Color(0.8, 0.85, 0.9))
	_content.add_child(blurb)

	## ── Mini-Games ──
	_section("🎮 Mini-Games")
	var mg_n: int = Business.district.lucky_unlocked_features().size()
	var mg_text := "🎰 Lucky's Lucky Loot"
	if Business.district.can_pick_lucky_feature():
		mg_text += " — new game to choose!"
	elif mg_n > 0:
		mg_text += " (%d unlocked)" % mg_n
	else:
		mg_text += " (unlocks at Lucky's Level 1)"
	_button(mg_text, func(): _get_navigator().navigate_to("lucky_loot"))

	## ── Investments ──
	_section("🏦 Investments")
	var inv_text := "🏦 The Bank of Pho"
	if not Business.district.bank_investments_unlocked():
		inv_text += " (unlocks at Bank Level 1)"
	else:
		var running: int = Business.bank_invest.running_count()
		var ready := 0
		for inv in Business.bank_invest.all_investments():
			if Business.bank_invest.is_matured(inv):
				ready += 1
		if ready > 0:
			inv_text += " — %d ready to collect!" % ready
		elif running > 0:
			inv_text += " (%d running)" % running
	_button(inv_text, func(): _get_navigator().navigate_to("bank_investments"))

	## ── Wood Splitting (Carpenter's Shop) ──
	_section("🪓 Wood Splitting")
	var ws_text := "🪓 Carpenter's Shop"
	if not Business.district.carpenter_splitting_unlocked():
		ws_text += " (unlocks at Carpenter's Level 1)"
	else:
		var wood: int = Business.district.carpenter_splittable_wood()
		ws_text += " (%s wood ready)" % PlayerData.format_number(wood)
	_button(ws_text, func(): _get_navigator().navigate_to("wood_splitting"))

	## ── Fertilizer (Seed Shop) ──
	_section("🧪 Fertilizer")
	var fz_text := "🧪 Seed Shop"
	if not FertilizerData.kind_unlocked(FertilizerData.Kind.BASIC):
		fz_text += " (unlocks at Seed Shop Level 1)"
	else:
		var bags := 0
		for id in PlayerData.owned_fertilizer_ids():
			bags += PlayerData.get_fertilizer_count(id)
		fz_text += " (%s bags)" % PlayerData.format_number(bags)
	_button(fz_text, func(): _get_navigator().navigate_to("fertilizer"))

	## ── Tool Forge (Miner's Source) ──
	_section("⛏ Tool Forge")
	var tf_text := "⛏ Miner's Source"
	if not TieredTools.tier_unlocked(1):
		tf_text += " (unlocks at Miner's Source Level 1)"
	else:
		var n := 0
		for tid in TieredTools.TIERED_TOOL_IDS:
			for t in range(1, TieredTools.MAX_TIER + 1):
				n += TieredTools.count(tid, t)
		tf_text += " (%s tiered tools)" % PlayerData.format_number(n)
	_button(tf_text, func(): _get_navigator().navigate_to("tool_forge"))

	## ── Bouquets (Flower Shop) ──
	_section("💐 Bouquets")
	var bq_text := "💐 Flower Shop"
	if not Bouquets.unlocked():
		bq_text += " (unlocks at Flower Shop Level 1)"
	else:
		var nb := 0
		for id in Bouquets.owned_ids():
			nb += Bouquets.count(id)
		bq_text += " (%s bouquets)" % PlayerData.format_number(nb)
	_button(bq_text, func(): _get_navigator().navigate_to("bouquets"))

	## ── Houses (Carl's Construction) ──
	_section("🏠 Houses")
	var hs_text := "🏠 Carl's Construction"
	if Population.carl_level() < 1:
		hs_text += " (unlocks at Carl's Level 1)"
	else:
		hs_text += " (👥 %s)" % Population.display_text()
	_button(hs_text, func(): _get_navigator().navigate_to("houses"))

	## ── Farmers (Farmer's Stand) ──
	_section("🌾 Farmers")
	var fm_text := "🌾 Farmer's Stand"
	if Population.farm_level() < 1:
		fm_text += " (unlocks at Farmer's Stand Level 1)"
	else:
		var waiting := 0
		for cid in Population.farm_stock:
			waiting += Population.stock(str(cid))
		fm_text += " (%d/%d farmers" % [Population.farmers.size(), Population.farmer_slots()]
		fm_text += ", %s crops ready)" % PlayerData.format_number(waiting) if waiting > 0 else ")"
	_button(fm_text, func(): _get_navigator().navigate_to("farmers"))

	## ── Clam Market (The Black Pearl) ──
	_section("🦪 Clam Market")
	var cm_text := "🦪 The Black Pearl"
	if not ClamMarket.unlocked():
		cm_text += " (unlocks at Black Pearl Level 1)"
	else:
		cm_text += " — invest tokens, dividends on the 1st"
	_button(cm_text, func(): _get_navigator().navigate_to("clam_market"))

	## ── Fruit Catch (Lemonaid Stand) ──
	_section("🍋 Fruit Catch")
	var fc_text := "🍋 Lemonaid Stand"
	if Business.district.get_level("lemonaid") < 1:
		fc_text += " (unlocks at Lemonaid Stand Level 1)"
	else:
		fc_text += " — catch fruit for lemonade recipes"
	_button(fc_text, func(): _get_navigator().navigate_to("fruit_catch"))

	## ── Jeweler's Bench (Jewelers) ──
	_section("💍 Jeweler's Bench")
	var jb_text := "💍 Jewelers"
	if not JewelerBench.unlocked():
		jb_text += " (unlocks at Jewelers Level 1)"
	else:
		var jr := JewelerBench.ready_total()
		if jr > 0:
			jb_text += " — %d piece%s ready!" % [jr, "" if jr == 1 else "s"]
		else:
			jb_text += " (%d/%d slots crafting)" % [JewelerBench.jobs().size(), JewelerBench.slots()]
	_button(jb_text, func(): _get_navigator().navigate_to("jeweler_bench"))

	## ── Smoothie Bar (Smoothie Shop) ──
	_section("🥤 Smoothie Bar")
	var sb_text := "🥤 Smoothie Shop"
	if not Smoothies.unlocked():
		sb_text += " (unlocks at Smoothie Shop Level 1)"
	else:
		sb_text += " — blend fruit into boost smoothies"
	_button(sb_text, func(): _get_navigator().navigate_to("smoothie_bar"))


func _section(text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	_content.add_child(lbl)


func _button(text: String, on_press: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 48)
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(on_press)
	_content.add_child(b)
