class_name PromoAdminModal
extends RefCounted
## Admin-only popup for creating, updating, and toggling Supabase cheat codes.
## Gated server-side by `public.game_admins` (migration 128).

static var _cached_hash: String = ""
static var _cached_is_admin: int = -1  ## -1 = unknown, 0 = false, 1 = true
static var _check_in_flight: bool = false

const REWARD_TYPES: Array[Dictionary] = [
	{"id": "coins", "label": "Coins", "hint": "Amount (e.g. 50000000)"},
	{"id": "shovels", "label": "Shovels", "hint": "Quantity (e.g. 1000000000)"},
	{"id": "tool", "label": "Tool", "hint": "tool_id,qty (e.g. 1,5)"},
	{"id": "starter_pack", "label": "Starter Pack", "hint": "No value needed"},
	{"id": "seeds", "label": "Seeds", "hint": "plant_type,qty (e.g. 0,256)"},
	{"id": "saplings", "label": "Saplings", "hint": "tree_type,qty (e.g. 2,10)"},
	{"id": "all_saplings", "label": "All Saplings", "hint": "Qty each (e.g. 10)"},
	{"id": "items", "label": "Items / Resources", "hint": "item_ids[,qty] (e.g. iron_bar,100)"},
	{"id": "jewelry", "label": "Jewelry", "hint": "item_ids or 'all' (e.g. diamond_ring)"},
	{"id": "recipes", "label": "Recipes", "hint": "recipe_ids or 'all'"},
	{"id": "wonderstone", "label": "WonderStones", "hint": "Quantity (e.g. 20)"},
	{"id": "vessel", "label": "WonderVessel", "hint": "Tier 1-10 (e.g. 5)"},
	{"id": "vessel_set", "label": "WonderVessel Set", "hint": "No value needed"},
	{"id": "present", "label": "Present", "hint": "Quantity (e.g. 1)"},
]


## Synchronous check of the cached admin status for the current device.
static func is_cached_admin(host: Node) -> bool:
	var market: Node = host.get_node_or_null("/root/MarketplaceAccount")
	if market == null:
		return false
	return _cached_is_admin == 1 and _cached_hash == str(market._device_hash())


## Prefetches admin status in the background at app startup so Settings shows
## the admin button immediately on first open.
static func prefetch(host: Node) -> void:
	await is_current_user_admin(host)


## Checks whether the current device/account is in `public.game_admins` (via `promo_is_admin`).
static func is_current_user_admin(host: Node) -> bool:
	var supa: Node = host.get_node_or_null("/root/SupabaseClient")
	var market: Node = host.get_node_or_null("/root/MarketplaceAccount")
	if supa == null or market == null or not supa.is_configured():
		print("[PromoAdmin] skipped: supa=%s market=%s configured=%s" % [
			supa != null, market != null, supa != null and supa.is_configured()
		])
		return false
	var dev_hash := str(market._device_hash())
	if _cached_hash == dev_hash and _cached_is_admin >= 0:
		return _cached_is_admin == 1
	if _check_in_flight:
		while _check_in_flight and is_instance_valid(host):
			await host.get_tree().process_frame
		if _cached_hash == dev_hash and _cached_is_admin >= 0:
			return _cached_is_admin == 1
	_check_in_flight = true
	var res: Dictionary = await supa.request_json(
		"POST",
		"/rest/v1/rpc/promo_is_admin",
		{"p_device_hash": dev_hash}
	)
	_check_in_flight = false
	if not res.get("ok", false):
		print("[PromoAdmin] RPC promo_is_admin failed: status=%s err=%s" % [
			str(res.get("status", "")), str(res.get("error", ""))
		])
		return false
	var data = res.get("data", {})
	var is_admin := data is Dictionary and bool(data.get("is_admin", false))
	_cached_hash = dev_hash
	_cached_is_admin = 1 if is_admin else 0
	print("[PromoAdmin] promo_is_admin -> %s (account_id=%s hash=%s...)" % [
		str(is_admin), str(market.account_id), dev_hash.left(8)
	])
	return is_admin


## Opens the Cheat Code Admin modal attached to `host` using ModalHelper
## so it matches the Settings page's dark rounded style.
static func open(host: Node) -> void:
	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 10)
	root_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# ── Tab Switcher (keeps active inputs & results above mobile keyboard) ──
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 6)
	root_vbox.add_child(tab_row)

	var tab_group := ButtonGroup.new()

	var manage_tab_btn := Button.new()
	manage_tab_btn.text = "Existing Codes"
	manage_tab_btn.toggle_mode = true
	manage_tab_btn.button_group = tab_group
	manage_tab_btn.button_pressed = true
	manage_tab_btn.focus_mode = Control.FOCUS_NONE
	manage_tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	manage_tab_btn.add_theme_font_size_override("font_size", 12)
	manage_tab_btn.custom_minimum_size.y = 34
	tab_row.add_child(manage_tab_btn)

	var create_tab_btn := Button.new()
	create_tab_btn.text = "+ Create / Edit"
	create_tab_btn.toggle_mode = true
	create_tab_btn.button_group = tab_group
	create_tab_btn.focus_mode = Control.FOCUS_NONE
	create_tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_tab_btn.add_theme_font_size_override("font_size", 12)
	create_tab_btn.custom_minimum_size.y = 34
	tab_row.add_child(create_tab_btn)

	# ── Tab 1: Existing Codes (Search + List at top) ─────────────────────────
	var manage_box := VBoxContainer.new()
	manage_box.add_theme_constant_override("separation", 8)
	manage_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(manage_box)

	var search_row := HBoxContainer.new()
	search_row.add_theme_constant_override("separation", 6)
	manage_box.add_child(search_row)

	var search_input := LineEdit.new()
	search_input.placeholder_text = "Search codes..."
	search_input.clear_button_enabled = true
	search_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_input.add_theme_font_size_override("font_size", 13)
	search_input.custom_minimum_size.y = 38
	for sb_name in ["normal", "focus"]:
		var sb := search_input.get_theme_stylebox(sb_name)
		if sb != null:
			var dup := sb.duplicate()
			dup.content_margin_right = maxf(dup.content_margin_right, 0.0) + 6.0
			if dup is StyleBoxFlat:
				dup.expand_margin_left = 0.0
				dup.expand_margin_right = 0.0
			search_input.add_theme_stylebox_override(sb_name, dup)
	search_input.text_submitted.connect(func(_t: String): search_input.release_focus())
	search_row.add_child(search_input)

	var refresh_btn := Button.new()
	refresh_btn.text = "↻"
	refresh_btn.tooltip_text = "Refresh list"
	refresh_btn.add_theme_font_size_override("font_size", 19)
	refresh_btn.custom_minimum_size = Vector2(38, 38)
	search_row.add_child(refresh_btn)

	var status_lbl := Label.new()
	status_lbl.add_theme_font_size_override("font_size", 11)
	status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.visible = false
	manage_box.add_child(status_lbl)

	var list_scroll := ScrollContainer.new()
	list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_scroll.custom_minimum_size.y = 360
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	manage_box.add_child(list_scroll)

	var list_vbox := VBoxContainer.new()
	list_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_vbox.add_theme_constant_override("separation", 6)
	list_scroll.add_child(list_vbox)

	# ── Tab 2: Create / Update Form ──────────────────────────────────────────
	var create_box := VBoxContainer.new()
	create_box.add_theme_constant_override("separation", 10)
	create_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_box.visible = false
	root_vbox.add_child(create_box)

	var code_input := LineEdit.new()
	code_input.placeholder_text = "Code (e.g. SlothsMassiveShovels)"
	code_input.add_theme_font_size_override("font_size", 14)
	code_input.custom_minimum_size.y = 40
	create_box.add_child(code_input)

	var type_row := HBoxContainer.new()
	type_row.add_theme_constant_override("separation", 6)
	create_box.add_child(type_row)

	var type_opt := OptionButton.new()
	type_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_opt.add_theme_font_size_override("font_size", 13)
	type_opt.custom_minimum_size.y = 38
	for rt in REWARD_TYPES:
		type_opt.add_item(str(rt["label"]))
	type_row.add_child(type_opt)

	var max_uses_input := LineEdit.new()
	max_uses_input.text = "1"
	max_uses_input.placeholder_text = "Max (0=∞)"
	max_uses_input.add_theme_font_size_override("font_size", 13)
	max_uses_input.custom_minimum_size = Vector2(96, 38)
	type_row.add_child(max_uses_input)

	var value_input := LineEdit.new()
	value_input.placeholder_text = str(REWARD_TYPES[0]["hint"])
	value_input.add_theme_font_size_override("font_size", 14)
	value_input.custom_minimum_size.y = 40
	create_box.add_child(value_input)

	type_opt.item_selected.connect(func(idx: int):
		if idx >= 0 and idx < REWARD_TYPES.size():
			value_input.placeholder_text = str(REWARD_TYPES[idx]["hint"])
	)

	var label_input := LineEdit.new()
	label_input.placeholder_text = "Player message (optional, e.g. 1B Shovels)"
	label_input.add_theme_font_size_override("font_size", 14)
	label_input.custom_minimum_size.y = 40
	create_box.add_child(label_input)

	var create_status_lbl := Label.new()
	create_status_lbl.add_theme_font_size_override("font_size", 11)
	create_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	create_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	create_box.add_child(create_status_lbl)

	var save_btn := Button.new()
	save_btn.text = "Save Code"
	save_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_btn.add_theme_font_size_override("font_size", 13)
	save_btn.custom_minimum_size.y = 38
	create_box.add_child(save_btn)

	manage_tab_btn.pressed.connect(func():
		manage_box.visible = true
		create_box.visible = false
	)
	create_tab_btn.pressed.connect(func():
		manage_box.visible = false
		create_box.visible = true
	)

	ModalHelper.show_modal(host, "🛠 Cheat Code Admin", root_vbox, Vector2(380, 560))

	search_input.text_changed.connect(func(new_text: String):
		_filter_rows(list_vbox, new_text)
	)

	var reload_list := func():
		await _load_codes(host, list_vbox, status_lbl, search_input)

	refresh_btn.pressed.connect(func(): reload_list.call())

	save_btn.pressed.connect(func():
		var code_str := code_input.text.strip_edges()
		if code_str == "":
			create_status_lbl.text = "Enter a code name."
			create_status_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		var idx := type_opt.selected
		var rtype := str(REWARD_TYPES[idx]["id"])
		var parsed := _build_payload(rtype, value_input.text.strip_edges())
		if not bool(parsed.get("ok", false)):
			create_status_lbl.text = str(parsed.get("error", "Invalid value."))
			create_status_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			return
		var max_uses_str := max_uses_input.text.strip_edges()
		var max_uses := int(max_uses_str) if max_uses_str.is_valid_int() else 1

		save_btn.disabled = true
		create_status_lbl.text = "Saving…"
		create_status_lbl.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		var res := await _rpc(host, "promo_admin_upsert", {
			"p_code": code_str,
			"p_reward_type": rtype,
			"p_reward_payload": parsed["payload"],
			"p_label": label_input.text.strip_edges(),
			"p_max_uses": max_uses,
		})
		if not is_instance_valid(save_btn):
			return
		save_btn.disabled = false
		if bool(res.get("ok", false)):
			create_status_lbl.text = "✅ Saved %s" % str(res.get("code", code_str.to_upper()))
			create_status_lbl.add_theme_color_override("font_color", Color(0.3, 1.0, 0.3))
			code_input.text = ""
			value_input.text = ""
			label_input.text = ""
			reload_list.call()
		else:
			create_status_lbl.text = str(res.get("error", "Save failed."))
			create_status_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
	)

	reload_list.call()


static func _load_codes(host: Node, list_vbox: VBoxContainer, status_lbl: Label, search_input: LineEdit = null) -> void:
	for child in list_vbox.get_children():
		child.queue_free()

	var loading_lbl := Label.new()
	loading_lbl.text = "Loading."
	loading_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	loading_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	loading_lbl.custom_minimum_size.y = 80
	loading_lbl.add_theme_font_size_override("font_size", 12)
	loading_lbl.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
	list_vbox.add_child(loading_lbl)

	var dot_state := {"count": 1}
	var dot_timer := Timer.new()
	dot_timer.wait_time = 0.35
	dot_timer.autostart = true
	dot_timer.timeout.connect(func():
		if not is_instance_valid(loading_lbl):
			return
		dot_state["count"] = (int(dot_state["count"]) % 3) + 1
		loading_lbl.text = "Loading" + ".".repeat(int(dot_state["count"]))
	)
	loading_lbl.add_child(dot_timer)

	status_lbl.visible = false
	status_lbl.text = ""
	var res := await _rpc(host, "promo_admin_list", {"p_limit": 250})
	if not is_instance_valid(list_vbox):
		return
	if is_instance_valid(loading_lbl):
		loading_lbl.queue_free()
	if not bool(res.get("ok", false)):
		status_lbl.text = str(res.get("error", "Failed to load codes."))
		status_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
		status_lbl.visible = true
		return

	var codes: Array = res.get("codes", [])
	for item in codes:
		if not (item is Dictionary):
			continue
		var code_str := str(item.get("code", ""))
		var rtype := str(item.get("reward_type", ""))
		var label_str := str(item.get("label", ""))
		var uses := int(item.get("uses_count", 0))
		var max_u := int(item.get("max_uses", 1))
		var is_active := bool(item.get("active", true))

		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var card_style := StyleBoxFlat.new()
		card_style.bg_color = Color(0.14, 0.16, 0.21, 0.95) if is_active else Color(0.11, 0.12, 0.16, 0.65)
		card_style.border_color = Color(0.24, 0.28, 0.36, 0.9) if is_active else Color(0.2, 0.2, 0.24, 0.5)
		card_style.set_border_width_all(1)
		card_style.set_corner_radius_all(6)
		card_style.content_margin_left = 10
		card_style.content_margin_right = 8
		card_style.content_margin_top = 7
		card_style.content_margin_bottom = 7
		card.add_theme_stylebox_override("panel", card_style)
		card.set_meta("search_text", ("%s %s %s" % [code_str, label_str, rtype]).to_lower())

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		card.add_child(row)

		var text_col := VBoxContainer.new()
		text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text_col.add_theme_constant_override("separation", 2)
		row.add_child(text_col)

		var code_lbl := Label.new()
		code_lbl.text = code_str
		code_lbl.add_theme_font_size_override("font_size", 13)
		code_lbl.clip_text = true
		code_lbl.tooltip_text = code_str
		code_lbl.add_theme_color_override("font_color", Color(0.95, 0.96, 1.0) if is_active else Color(0.55, 0.57, 0.62))
		text_col.add_child(code_lbl)

		var max_txt := "∞" if max_u <= 0 else str(max_u)
		var desc := label_str if label_str != "" else rtype
		var meta_lbl := Label.new()
		meta_lbl.text = "%s  •  %d/%s uses" % [desc, uses, max_txt]
		meta_lbl.add_theme_font_size_override("font_size", 11)
		meta_lbl.clip_text = true
		meta_lbl.add_theme_color_override("font_color", Color(0.68, 0.72, 0.80) if is_active else Color(0.45, 0.47, 0.52))
		text_col.add_child(meta_lbl)

		var toggle_btn := Button.new()
		toggle_btn.text = "Disable" if is_active else "Enable"
		toggle_btn.custom_minimum_size = Vector2(72, 30)
		toggle_btn.add_theme_font_size_override("font_size", 11)
		var row_state := {"active": is_active}
		toggle_btn.pressed.connect(func():
			var next_active: bool = not bool(row_state["active"])
			toggle_btn.disabled = true
			var t_res := await _rpc(host, "promo_admin_set_active", {
				"p_code": code_str,
				"p_active": next_active,
			})
			if not is_instance_valid(toggle_btn):
				return
			toggle_btn.disabled = false
			if bool(t_res.get("ok", false)):
				row_state["active"] = next_active
				toggle_btn.text = "Disable" if next_active else "Enable"
				code_lbl.add_theme_color_override("font_color", Color(0.95, 0.96, 1.0) if next_active else Color(0.55, 0.57, 0.62))
				meta_lbl.add_theme_color_override("font_color", Color(0.68, 0.72, 0.80) if next_active else Color(0.45, 0.47, 0.52))
				card_style.bg_color = Color(0.14, 0.16, 0.21, 0.95) if next_active else Color(0.11, 0.12, 0.16, 0.65)
				card_style.border_color = Color(0.24, 0.28, 0.36, 0.9) if next_active else Color(0.2, 0.2, 0.24, 0.5)
			else:
				status_lbl.text = str(t_res.get("error", "Update failed."))
				status_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
				status_lbl.visible = true
		)
		row.add_child(toggle_btn)

		var delete_btn := Button.new()
		delete_btn.text = "🗑"
		delete_btn.tooltip_text = "Delete %s" % code_str
		delete_btn.custom_minimum_size = Vector2(34, 30)
		delete_btn.add_theme_font_size_override("font_size", 12)
		delete_btn.add_theme_color_override("font_color", Color(1.0, 0.45, 0.45))
		delete_btn.pressed.connect(func():
			delete_btn.disabled = true
			toggle_btn.disabled = true
			var d_res := await _rpc(host, "promo_admin_delete", {
				"p_code": code_str,
			})
			if not is_instance_valid(list_vbox):
				return
			if bool(d_res.get("ok", false)):
				status_lbl.text = "Deleted %s" % code_str
				status_lbl.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
				status_lbl.visible = true
				_load_codes(host, list_vbox, status_lbl, search_input)
			else:
				status_lbl.text = str(d_res.get("error", "Delete failed."))
				status_lbl.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
				status_lbl.visible = true
				if is_instance_valid(delete_btn):
					delete_btn.disabled = false
				if is_instance_valid(toggle_btn):
					toggle_btn.disabled = false
		)
		row.add_child(delete_btn)
		list_vbox.add_child(card)

	if is_instance_valid(search_input):
		_filter_rows(list_vbox, search_input.text)


static func _filter_rows(list_vbox: VBoxContainer, raw_query: String) -> void:
	var query := raw_query.strip_edges().to_lower()
	for child in list_vbox.get_children():
		if not child.has_meta("search_text"):
			continue
		child.visible = query.is_empty() or str(child.get_meta("search_text", "")).contains(query)


static func _rpc(host: Node, fn_name: String, body: Dictionary) -> Dictionary:
	var supa: Node = host.get_node_or_null("/root/SupabaseClient")
	var market: Node = host.get_node_or_null("/root/MarketplaceAccount")
	if supa == null or market == null or not supa.is_configured():
		return {"ok": false, "error": "Supabase unavailable."}
	var payload := body.duplicate()
	payload["p_device_hash"] = str(market._device_hash())
	var res: Dictionary = await supa.request_json("POST", "/rest/v1/rpc/%s" % fn_name, payload)
	if not res.get("ok", false):
		return {"ok": false, "error": str(res.get("error", "Request failed."))}
	var data = res.get("data", {})
	if data is Dictionary:
		return data
	return {"ok": false, "error": "Unexpected server response."}


static func _build_payload(rtype: String, raw_val: String) -> Dictionary:
	match rtype:
		"starter_pack", "vessel_set":
			return {"ok": true, "payload": {}}
		"coins":
			if not raw_val.is_valid_int():
				return {"ok": false, "error": "Enter a valid coin amount."}
			return {"ok": true, "payload": {"amount": int(raw_val)}}
		"shovels", "wonderstone", "present", "all_saplings":
			if not raw_val.is_valid_int():
				return {"ok": false, "error": "Enter a valid integer quantity."}
			return {"ok": true, "payload": {"qty": int(raw_val)}}
		"vessel":
			if not raw_val.is_valid_int():
				return {"ok": false, "error": "Enter a tier from 1 to 10."}
			return {"ok": true, "payload": {"tier": clampi(int(raw_val), 1, 10)}}
		"tool", "seeds", "saplings":
			var parts := raw_val.split(",", false)
			if parts.is_empty() or not parts[0].strip_edges().is_valid_int():
				return {"ok": false, "error": "Enter an integer ID (optionally followed by ,qty)."}
			var id_val := int(parts[0].strip_edges())
			var default_qty := 256 if rtype == "seeds" else (10 if rtype == "saplings" else 1)
			var qty := int(parts[1].strip_edges()) if parts.size() > 1 and parts[1].strip_edges().is_valid_int() else default_qty
			var key_name := "tool_id" if rtype == "tool" else ("plant_type" if rtype == "seeds" else "tree_type")
			return {"ok": true, "payload": {key_name: id_val, "qty": qty}}
		"items":
			var tokens := raw_val.split(",", false)
			if tokens.is_empty():
				return {"ok": false, "error": "Enter at least one item id (e.g. iron_bar,100)."}
			var qty := 10
			var ids: Array[String] = []
			for i in range(tokens.size()):
				var tok := tokens[i].strip_edges()
				if i == tokens.size() - 1 and tokens.size() > 1 and tok.is_valid_int():
					qty = int(tok)
				elif tok != "":
					ids.append(tok)
			if ids.is_empty():
				return {"ok": false, "error": "Enter at least one item id."}
			return {"ok": true, "payload": {"item_ids": ids, "qty": qty}}
		"jewelry", "recipes":
			var lower := raw_val.to_lower()
			var default_q := 1 if rtype == "jewelry" else 10
			if lower == "all":
				return {"ok": true, "payload": {"all": true, "qty": default_q}}
			var list_ids: Array[String] = []
			for tok in raw_val.split(",", false):
				var clean := tok.strip_edges()
				if clean != "":
					list_ids.append(clean)
			if list_ids.is_empty():
				return {"ok": false, "error": "Enter one or more IDs, or 'all'."}
			var field := "item_ids" if rtype == "jewelry" else "recipe_ids"
			return {"ok": true, "payload": {field: list_ids, "qty": default_q}}
	return {"ok": false, "error": "Unsupported reward type."}


## Formats a stored uppercase code (e.g. "SLOTHSBILLIONSHOVELS") into a clean
## display name without the leading SLOTH/SLOTHS prefix (e.g. "Billion Shovels").
static func _format_code_name(raw_code: String) -> String:
	var s := raw_code.strip_edges()
	var upper := s.to_upper()
	if upper.begins_with("SLOTHS") and s.length() > 6:
		s = s.substr(6)
	elif upper.begins_with("SLOTH") and s.length() > 5:
		s = s.substr(5)
	s = s.lstrip("-_ ")
	if s.is_empty():
		return raw_code

	# If mixed-case (e.g. "MassiveShovels"), split on capitals/separators.
	if s != s.to_upper() and s != s.to_lower():
		var out := ""
		for i in range(s.length()):
			var ch := s[i]
			if ch == "-" or ch == "_":
				out += " "
			elif i > 0 and ch == ch.to_upper() and ch != ch.to_lower() and s[i - 1] != " ":
				out += " " + ch
			else:
				out += ch
		return out.strip_edges()

	# Stored all-caps: split known words greedily into Title Case.
	var lower := s.to_lower().replace("-", " ").replace("_", " ")
	const WORDS: Array[String] = [
		"billionaire", "treasures", "cauliflower", "watermelon", "pineapple",
		"sunflower", "aristocrat", "untroubled", "inheritance", "motionless",
		"tremendous", "monumental", "overflowing", "treehouse", "rainforest",
		"sedentary", "stillness", "plentiful", "luxurious", "sumptuous",
		"bountiful", "grandiose", "expansive", "boundless", "limitless",
		"billion", "shovels", "starter", "present", "stacks", "massive",
		"giveaway", "pocket", "change", "golden", "acorn", "vault", "hidden",
		"stash", "branch", "bonus", "canopy", "jungle", "jackpot", "naptime",
		"slowburn", "bounty", "mossy", "money", "chilled", "coins", "hangout",
		"hoard", "comfy", "capital", "snooze", "pillow", "payout", "dream",
		"dollars", "hammock", "heist", "snack", "mellow", "millions", "yawn",
		"yield", "resting", "richness", "snuggle", "lethargic", "sleepy",
		"surprise", "peaceful", "tranquil", "quiet", "quarters", "gentle",
		"serene", "savings", "earnings", "placid", "treasure", "static",
		"supply", "passive", "inert", "dormant", "latent", "stagnant",
		"income", "heavy", "handout", "giant", "grant", "colossal", "enormous",
		"gigantic", "mammoth", "immense", "broad", "estate", "grand", "major",
		"prime", "supreme", "ultimate", "infinite", "unending", "couture",
		"royal", "kingpin", "kitties", "emperor", "dynasty", "sovereign",
		"monarch", "regal", "imperial", "noble", "elite", "prestige", "opulent",
		"offer", "lavish", "abundant", "assets", "copious", "profuse",
		"option", "rewards", "loves", "stuff", "diamond", "necklace", "emerald",
		"violet", "pearl", "stone", "jewelry", "pickle", "barrel", "pepper",
		"squash", "grapes", "wrath", "power", "cloud", "express", "orchard",
		"overload", "coconut", "banana", "apple", "lemon", "grove", "timber",
		"stick", "bundle", "copper", "ingot", "mountain", "resource", "grape",
		"juice", "trail", "melon", "salad", "stuffed", "peppers", "glaze",
		"fruit", "crisp", "lemonade", "veggie", "recipe", "wonder", "stones",
		"vessel", "vessels", "free", "lazy", "loot", "tree", "bark", "fund",
		"cozy", "calm", "gold", "soft", "stack", "easy", "idle", "huge",
		"vast", "gain", "rich", "ring", "blue", "pink", "black", "ruby",
		"box", "bean", "bunch", "comp", "wave", "plum", "haul", "iron",
		"vein", "ore", "bar", "pack", "mix", "jam", "soup", "mash", "water",
		"bowl", "pho", "set", "fat", "the", "of",
	]
	var parts: Array[String] = []
	var pos := 0
	while pos < lower.length():
		if lower[pos] == " ":
			pos += 1
			continue
		var matched := ""
		for w in WORDS:
			if lower.substr(pos).begins_with(w):
				matched = w
				break
		if matched != "":
			parts.append(matched.capitalize())
			pos += matched.length()
		else:
			# Fallback: consume until next space or end
			var next_sp := lower.find(" ", pos)
			var chunk := lower.substr(pos) if next_sp < 0 else lower.substr(pos, next_sp - pos)
			parts.append(chunk.capitalize())
			pos += chunk.length()
	return " ".join(parts)
