extends BaseScreen
## The Crowd — a player profile.
##   • No params        → YOUR profile. Every section is shown to you, with a
##                        "Show to crowd" checkbox beside each one.
##   • {account_id: id} → another player's profile, fetched from the server.
##                        Only the sections they chose to share arrive.

var _content: VBoxContainer
var _status: Label
var _account_id: String = ""


func get_screen_name() -> String:
	return "profile"


func show_top_bar() -> bool:
	return true


func enter(params: Dictionary = {}) -> void:
	_account_id = str(params.get("account_id", ""))
	_build_scaffold()
	if _account_id == "" or _account_id == MarketplaceAccount.account_id:
		_account_id = ""
		_set_status("Loading your profile…")
		if get_node_or_null("/root/World") != null and MarketplaceAccount.has_account():
			await World.horse_racing.refresh()
		if get_node_or_null("/root/Social") != null:
			await Social.discord_badges.refresh()
		if not is_instance_valid(_content):
			return
		_render(Social.profiles.build_local_profile(), true)
		Social.profiles.publish()
	else:
		_set_status("Loading profile…")
		var res: Dictionary = await Social.profiles.get_crowd_profile(_account_id)
		if not is_instance_valid(_content):
			return
		if not res.get("ok", false):
			_set_status("Couldn't load this profile (%s)." % str(res.get("error", "offline")))
			return
		_render(res["profile"], false)


func exit() -> void:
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
	th.set_color("font_color", "CheckBox", Color(0.85, 0.85, 0.85))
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
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "👥 The Crowd"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	var crowd_btn := Button.new()
	crowd_btn.text = "View Crowd"
	crowd_btn.custom_minimum_size = Vector2(110, 44)
	crowd_btn.add_theme_font_size_override("font_size", 12)
	crowd_btn.disabled = not MarketplaceAccount.has_account()
	crowd_btn.tooltip_text = "See other players' profiles" if not crowd_btn.disabled \
		else "You need an online account to see the crowd."
	crowd_btn.pressed.connect(func(): _get_navigator().navigate_to("crowd"))
	top.add_child(crowd_btn)
	_content.add_child(top)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", Color(0.8, 0.85, 0.9))
	_content.add_child(_status)


func _clear_body() -> void:
	## Keep the top bar (index 0) and status label (index 1).
	for i in range(_content.get_child_count() - 1, 1, -1):
		_content.get_child(i).queue_free()


## ── Rendering ────────────────────────────────────────────────────

## `p` = { username, level, lifetime_xp, net_worth, tokens, data:{...},
##         last_active? }. `own` adds the visibility checkboxes and editors.
func _render(p: Dictionary, own: bool) -> void:
	_clear_body()
	var data: Dictionary = p.get("data", {}) if p.get("data", {}) is Dictionary else {}
	if own:
		var hint := "This is your profile. Untick a section to hide it from other players — you'll still see it here."
		if not MarketplaceAccount.has_account():
			hint = "This is your profile. Create an online account (Settings) to share it with The Crowd."
		_set_status(hint)
	else:
		var ago := ""
		if p.get("last_active", null) != null:
			ago = "Last active: %s" % str(p["last_active"]).substr(0, 10)
		_set_status(ago)

	## Name (always shown).
	var name_lbl := Label.new()
	name_lbl.text = str(p.get("username", "Player"))
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.add_theme_font_size_override("font_size", 22)
	name_lbl.add_theme_color_override("font_color", Color(1.0, 0.95, 0.7))
	_content.add_child(name_lbl)

	## Another player's profile: start (or reopen) a trade with them.
	if not own and MarketplaceAccount.has_account():
		var trade_btn := Button.new()
		trade_btn.text = "🤝 Trade with %s" % str(p.get("username", "this player"))
		trade_btn.custom_minimum_size = Vector2(0, 44)
		trade_btn.add_theme_font_size_override("font_size", 13)
		var pid := str(p.get("account_id", _account_id))
		trade_btn.pressed.connect(func():
			trade_btn.disabled = true
			_set_status("Opening trade…")
			var res: Dictionary = await Social.trades.open_with(pid)
			if not is_instance_valid(trade_btn):
				return
			trade_btn.disabled = false
			if res.get("ok", false):
				var t = res.get("trade", {})
				_get_navigator().navigate_to("trades", {"trade_id": str(t.get("id", "")) if t is Dictionary else ""})
			else:
				_set_status(str(res.get("message", ""))))
		_content.add_child(trade_btn)

	## Discord badges (granted by the Discord bot; server sends them only when
	## the player shows this section).
	if own or p.get("badges", null) is Array:
		_section("discord_badges", "🎮 Discord Badges", own)
		_render_badges(p.get("badges", []) if p.get("badges", null) is Array else [], own)

	## Level / Lifetime XP.
	if own or p.get("level", null) != null:
		_section("level", "⭐ Level", own)
		_line("Level %s" % PlayerData.format_number(int(p.get("level", 0))))
	if own or p.get("lifetime_xp", null) != null:
		_section("lifetime_xp", "📈 Lifetime XP", own)
		_line("%s XP earned" % PlayerData.format_number(int(p.get("lifetime_xp", 0))))

	## Net worth (coins) + marketplace tokens held.
	if own or p.get("net_worth", null) != null:
		_section("net_worth", "💰 Net Worth", own)
		_line("%s coins" % PlayerData.format_number(int(p.get("net_worth", 0))))
		if p.get("tokens", null) != null:
			_line("%s marketplace tokens" % PlayerData.format_number(int(p.get("tokens", 0))))
		_small("Coins plus every item, horse and gallery piece at its sell price, including this player's bonuses. Tokens are shown separately.")

	## Population (prospectors + farmers / housing capacity).
	if own or data.has("population"):
		_section("population", "👥 Population", own)
		var pop = data.get("population", {})
		if pop is Dictionary:
			_line("Population: %s/%s" % [PlayerData.format_number(int(pop.get("used", 0))),
				PlayerData.format_number(int(pop.get("capacity", 0)))])
		_small("Prospectors and hired farmers, out of the room their houses allow.")

	## Stable (up to 3 horses).
	if own or data.has("stable"):
		_section("stable", "🐴 Stable", own)
		var horses: Array = data.get("stable", [])
		if horses.is_empty():
			_small("No horses on display." if not own else "Pick up to 3 horses to show here. They keep racing and training as normal.")
		for h in horses:
			if h is Dictionary:
				_content.add_child(_horse_row(h))
		if own:
			var pick := Button.new()
			pick.text = "Choose horses to display"
			pick.custom_minimum_size = Vector2(0, 40)
			pick.add_theme_font_size_override("font_size", 12)
			pick.pressed.connect(_open_horse_picker)
			_content.add_child(pick)

	## Display gallery.
	if own or data.has("gallery"):
		_section("gallery", "🖼 Display Gallery", own)
		var gal: Array = data.get("gallery", [])
		if own:
			_small("Safe storage: items here can't be sold, listed, deposited or put in a WonderVessel. Jewelry and horseshoes here still give their bonus. Up to %s of each item." %
				PlayerData.format_number(PlayerData.GALLERY_CAP_PER_ITEM))
		if gal.is_empty():
			_small("Nothing on display yet.")
		for e in gal:
			if e is Dictionary:
				_content.add_child(_gallery_row(str(e.get("key", "")), int(e.get("qty", 0)), own))
		if own:
			var add := Button.new()
			add.text = "Add items to the gallery"
			add.custom_minimum_size = Vector2(0, 40)
			add.add_theme_font_size_override("font_size", 12)
			add.pressed.connect(_open_gallery_add)
			_content.add_child(add)

	## Bouquets (Flower Shop).
	if own or data.has("bouquets"):
		_section("bouquets", "💐 Bouquets", own)
		var bqs: Array = data.get("bouquets", [])
		if bqs.is_empty():
			_small("No bouquets yet." if not own else "Make bouquets in Business Extras → Bouquets (Flower Shop Level 1+).")
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 8)
		for e in bqs:
			if e is Dictionary and Bouquets.is_valid_id(str(e.get("id", ""))):
				grid.add_child(_bouquet_card(str(e["id"]), int(e.get("qty", 1))))
		if grid.get_child_count() > 0:
			_content.add_child(grid)
		else:
			grid.queue_free()

	## Pets.
	if own or bool(data.get("pets_visible", false)):
		_section("pets", "🐾 Pet Gallery", own)
		_small("Coming soon 1/1/27")

	## High scores.
	if own or data.has("high_scores"):
		_section("high_scores", "🏆 High Scores", own)
		var hs: Array = data.get("high_scores", [])
		if hs.is_empty():
			_small("No high scores yet.")
		for e in hs:
			if e is Array and e.size() >= 2:
				_line("%s: %s" % [str(e[0]), PlayerData.format_number(int(e[1]))])

	## Achievements (text for now; badges later).
	if own or data.has("achievements"):
		_section("achievements", "🎖 Achievements", own)
		var ach: Array = data.get("achievements", [])
		if ach.is_empty():
			_small("No achievements unlocked yet.")
		else:
			var lbl := Label.new()
			lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lbl.add_theme_font_size_override("font_size", 11)
			var names: Array[String] = []
			for a in ach:
				names.append(str(a))
			lbl.text = " • ".join(names)
			_content.add_child(lbl)


## Discord badge cards (icon, name, bonus). Unknown badge ids (from a newer
## game version) are skipped.
func _render_badges(ids: Array, own: bool) -> void:
	var known: Array[String] = []
	for b in ids:
		if Social.discord_badges.is_known(str(b)) and not known.has(str(b)):
			known.append(str(b))
	if known.is_empty():
		if own:
			_small("No Discord badges yet. Join the Pho Discord or the Moon Turtle Discord and link your account to earn badges. Each one gives a bonus.")
		else:
			_small("Not linked to a Discord server.")
		return
	if not own:
		_small("✅ Linked to Discord")
	for id in known:
		_content.add_child(_badge_card(id))
	if own:
		_small("Badges and their bonuses come from the Discord servers you're in. Leave a server and its badge goes away.")


func _badge_card(id: String) -> Control:
	var def: Dictionary = Social.discord_badges.badge_def(id)
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.20, 0.22, 0.38, 0.55)
	sb.border_color = Color(0.45, 0.52, 0.95, 0.65)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 8; sb.content_margin_right = 8
	sb.content_margin_top = 6; sb.content_margin_bottom = 6
	card.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card.add_child(row)
	var tex: Texture2D = Social.discord_badges.badge_texture(id)
	if tex != null:
		var icon := TextureRect.new()
		icon.texture = tex
		icon.custom_minimum_size = Vector2(44, 44)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 2)
	row.add_child(col)
	var name_lbl := Label.new()
	name_lbl.text = str(def.get("name", id))
	name_lbl.add_theme_font_size_override("font_size", 13)
	name_lbl.add_theme_color_override("font_color", Color(0.85, 0.88, 1.0))
	col.add_child(name_lbl)
	var bonus_lbl := Label.new()
	bonus_lbl.text = "Member of %s • %s" % [str(def.get("server", "")), str(def.get("bonus", ""))]
	bonus_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bonus_lbl.add_theme_font_size_override("font_size", 10)
	bonus_lbl.add_theme_color_override("font_color", Color(0.72, 0.75, 0.85))
	col.add_child(bonus_lbl)
	return card


## Section header with an optional "Show to crowd" checkbox (own profile only).
func _section(id: String, title: String, own: bool) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var lbl := Label.new()
	lbl.text = title
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	row.add_child(lbl)
	if own:
		var cb := CheckBox.new()
		cb.text = "Show to crowd"
		cb.add_theme_font_size_override("font_size", 11)
		cb.button_pressed = Social.profiles.is_section_visible(id)
		cb.toggled.connect(func(on: bool): Social.profiles.set_section_visible(id, on))
		row.add_child(cb)
	_content.add_child(row)


func _line(text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 13)
	_content.add_child(lbl)


func _small(text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", Color(0.7, 0.72, 0.78))
	_content.add_child(lbl)


func _horse_row(h: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(56, 56)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if get_node_or_null("/root/World") != null:
		icon.texture = World.horse_racing.breed_texture(str(h.get("breed", "")))
	row.add_child(icon)
	var info := Label.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_theme_font_size_override("font_size", 11)
	var life := float(h.get("life", 0))
	var spd := float(h.get("speed", 0))
	var endu := float(h.get("endurance", 0))
	info.text = "%s (%s)\nLife %.1f • Speed %.1f • Endurance %.1f • Total %.0f\nWins %d / %d races" % [
		str(h.get("name", "Horse")), str(h.get("breed", "")).capitalize(),
		life, spd, endu, life + spd + endu, int(h.get("wins", 0)), int(h.get("races_run", 0))]
	row.add_child(info)
	return row


## One gallery stack: icon, name, count, and (own profile) an amount + Remove.
func _gallery_row(key: String, qty: int, own: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(40, 40)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = ItemKeyRegistry.get_texture(key)
	row.add_child(icon)
	var lbl := Label.new()
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.text = "%s ×%s" % [ItemKeyRegistry.display_name(key), PlayerData.format_number(qty)]
	row.add_child(lbl)
	if own:
		var amt := SpinBox.new()
		amt.min_value = 1
		amt.max_value = maxi(1, qty)
		amt.value = qty
		amt.custom_minimum_size = Vector2(100, 36)
		row.add_child(amt)
		var rm := Button.new()
		rm.text = "Remove"
		rm.custom_minimum_size = Vector2(76, 36)
		rm.add_theme_font_size_override("font_size", 11)
		rm.pressed.connect(func():
			var res: Dictionary = PlayerData.remove_from_gallery(key, int(amt.value))
			_set_status(("Moved %s back to your inventory." % PlayerData.format_number(int(res.get("moved", 0)))) \
				if res.get("ok", false) else str(res.get("message", "")))
			_rerender_own())
		row.add_child(rm)
	return row


## One bouquet: the generated art, vase name, flowers and count.
func _bouquet_card(id: String, qty: int) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 2)
	var art := TextureRect.new()
	art.custom_minimum_size = Vector2(96, 120)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	art.texture = Bouquets.texture(id)
	box.add_child(art)
	var p := Bouquets.parse_id(id)
	var lbl := Label.new()
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.text = "%s%s\n%s" % [Bouquets.VASE_NAMES[int(p[0])], (" ×%d" % qty) if qty > 1 else "",
		Bouquets.flowers_text(str(p[1]))]
	box.add_child(lbl)
	return box


## Popup: pick an owned item + amount to place in the gallery.
func _open_gallery_add() -> void:
	var layer := _modal("Add to Display Gallery")
	var box: VBoxContainer = layer.get_meta("box")
	var keys: Array[String] = []
	for k in ItemKeyRegistry.all_keys_with_owned():
		if ItemKeyRegistry.is_tradeable(k) and PlayerData.market_count_owned(k) > 0 \
				and PlayerData.gallery_count(k) < PlayerData.GALLERY_CAP_PER_ITEM:
			keys.append(k)
	keys.sort_custom(func(a, b): return ItemKeyRegistry.display_name(a) < ItemKeyRegistry.display_name(b))
	var msg := Label.new()
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.add_theme_font_size_override("font_size", 11)
	msg.add_theme_color_override("font_color", Color(0.95, 0.75, 0.45))
	if keys.is_empty():
		msg.text = "You have nothing that can go in the gallery."
		box.add_child(msg)
	else:
		var search := LineEdit.new()
		search.placeholder_text = "Filter (e.g. ruby, ring, gem)"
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
		var fill := func():
			dd.clear()
			for k in keys:
				if ItemKeyRegistry.matches_search(k, search.text):
					dd.add_item("%s (have %s)" % [ItemKeyRegistry.display_name(k),
						PlayerData.format_number(PlayerData.market_count_owned(k))])
					dd.set_item_metadata(dd.item_count - 1, k)
		var set_max := func():
			if dd.item_count <= 0 or dd.selected < 0:
				return
			var k := str(dd.get_item_metadata(dd.selected))
			var cap := mini(PlayerData.market_count_owned(k), PlayerData.GALLERY_CAP_PER_ITEM - PlayerData.gallery_count(k))
			amt.max_value = maxi(1, cap)
			amt.value = maxi(1, cap)
		fill.call()
		set_max.call()
		search.text_changed.connect(func(_t: String):
			fill.call()
			set_max.call())
		dd.item_selected.connect(func(_i: int): set_max.call())
		var put := Button.new()
		put.text = "Place in gallery"
		put.custom_minimum_size = Vector2(0, 44)
		put.pressed.connect(func():
			if dd.item_count <= 0 or dd.selected < 0:
				return
			var k := str(dd.get_item_metadata(dd.selected))
			var res: Dictionary = PlayerData.add_to_gallery(k, int(amt.value))
			if res.get("ok", false):
				layer.queue_free()
				_set_status("Placed %s × %s in your gallery." % [
					PlayerData.format_number(int(res.get("moved", 0))), ItemKeyRegistry.display_name(k)])
				_rerender_own()
			else:
				msg.text = str(res.get("message", "")))
		box.add_child(put)
		box.add_child(msg)
	var close := Button.new()
	close.text = "Close"
	close.custom_minimum_size = Vector2(0, 40)
	close.pressed.connect(func(): layer.queue_free())
	box.add_child(close)


## Re-renders your own profile after a change and re-publishes it.
func _rerender_own() -> void:
	if _account_id != "":
		return
	_render(Social.profiles.build_local_profile(), true)
	Social.profiles.publish(true)


## A centred modal on its own CanvasLayer. The content VBox is in meta "box".
func _modal(title_text: String) -> CanvasLayer:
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
	var t := Label.new()
	t.text = title_text
	t.add_theme_font_size_override("font_size", 14)
	t.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	box.add_child(t)
	layer.set_meta("box", box)
	return layer


## Popup listing every owned horse (active and pastured) with a toggle each.
func _open_horse_picker() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 50
	add_child(layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(dim)
	var panel := PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.12, 0.12, 0.17)
	ps.set_corner_radius_all(8)
	ps.content_margin_left = 10; ps.content_margin_right = 10
	ps.content_margin_top = 10; ps.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", ps)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(minf(380.0, get_viewport_rect().size.x - 20.0), 0)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var t := Label.new()
	t.text = "Pick up to %d horses for your profile" % Social.profiles.MAX_STABLE_HORSES
	t.add_theme_font_size_override("font_size", 14)
	t.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	box.add_child(t)
	var msg := Label.new()
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.add_theme_font_size_override("font_size", 11)
	msg.add_theme_color_override("font_color", Color(0.95, 0.6, 0.45))
	var horses: Array = World.horse_racing.horses if get_node_or_null("/root/World") != null else []
	if horses.is_empty():
		var none := Label.new()
		none.text = "You don't own any horses yet (or they couldn't be loaded)."
		none.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		box.add_child(none)
	for h in horses:
		var id := str(h.get("id", ""))
		var cb := CheckBox.new()
		cb.text = "%s (%s)%s" % [str(h.get("name", "")), str(h.get("breed", "")).capitalize(),
			"  — pastured" if str(h.get("status", "")) != "active" else ""]
		cb.add_theme_font_size_override("font_size", 12)
		cb.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9))
		cb.button_pressed = Social.profiles.is_on_stable(id)
		cb.toggled.connect(func(on: bool):
			if on == Social.profiles.is_on_stable(id):
				return
			var err: String = Social.profiles.toggle_stable_horse(id)
			if err != "":
				msg.text = err
				cb.set_pressed_no_signal(false)
			else:
				msg.text = "")
		box.add_child(cb)
	box.add_child(msg)
	var done := Button.new()
	done.text = "Done"
	done.custom_minimum_size = Vector2(0, 44)
	done.pressed.connect(func():
		layer.queue_free()
		_render(Social.profiles.build_local_profile(), true)
		Social.profiles.publish(true))
	box.add_child(done)


func _set_status(text: String) -> void:
	if is_instance_valid(_status):
		_status.text = text
