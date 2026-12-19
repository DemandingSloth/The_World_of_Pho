extends BaseScreen
## Seed Shop — Fertilizer Production (Business Extras).
## Load exactly 1,000 seeds of any mix into the hopper and make one bag.
## Heavier seeds (later in the seed list) make a higher tier (1..10 = 1%..10%).
## Basic unlocks at Seed Shop Level 1, Premium at 5, Ultra Premium at 10.
## Crafting needs the Seed Shop slotted, unless it's maxed. Rules: FertilizerData.

var _info: Label
var _kind_btns: Array[Button] = []
var _preview_tex: TextureRect
var _preview_lbl: Label
var _total_lbl: Label
var _spins: Dictionary = {}          ## plant_type -> SpinBox
var _make_btn: Button
var _owned_box: VBoxContainer
var _status: Label
var _kind: int = FertilizerData.Kind.BASIC
var _hopper: Dictionary = {}         ## plant_type -> qty
var _refreshing := false             ## ignore SpinBox signals while we set them


func get_screen_name() -> String:
	return "fertilizer"


func show_top_bar() -> bool:
	return true


func enter(_params: Dictionary = {}) -> void:
	## Default to the best kind you've unlocked.
	_kind = FertilizerData.Kind.BASIC
	for k in [FertilizerData.Kind.ULTRA, FertilizerData.Kind.PREMIUM]:
		if FertilizerData.kind_unlocked(k):
			_kind = k
			break
	_hopper = {}
	_build_ui()
	_refresh()


func exit() -> void:
	_spins.clear()
	_kind_btns.clear()
	for child in get_children():
		child.queue_free()


## ── Scaffold ─────────────────────────────────────────────────────

func _build_ui() -> void:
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
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 6)
	scroll.add_child(root)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var back_btn := Button.new()
	back_btn.text = "< Back"
	back_btn.custom_minimum_size = Vector2(100, 44)
	back_btn.add_theme_font_size_override("font_size", 13)
	back_btn.pressed.connect(func(): _get_navigator().navigate_back())
	top.add_child(back_btn)
	var title := Label.new()
	title.text = "🧪 Fertilizer Production"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	top.add_child(title)
	root.add_child(top)

	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.add_theme_font_size_override("font_size", 11)
	root.add_child(_info)

	## Kind picker.
	var kinds := HBoxContainer.new()
	kinds.add_theme_constant_override("separation", 4)
	for k in range(FertilizerData.KIND_IDS.size()):
		var b := Button.new()
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 44)
		b.add_theme_font_size_override("font_size", 11)
		b.pressed.connect(_on_kind_pressed.bind(k))
		kinds.add_child(b)
		_kind_btns.append(b)
	root.add_child(kinds)

	## Preview: bag art + resulting tier/effect.
	var prev := HBoxContainer.new()
	prev.alignment = BoxContainer.ALIGNMENT_CENTER
	prev.add_theme_constant_override("separation", 10)
	_preview_tex = TextureRect.new()
	_preview_tex.custom_minimum_size = Vector2(56, 99)
	_preview_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	prev.add_child(_preview_tex)
	_preview_lbl = Label.new()
	_preview_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_lbl.custom_minimum_size = Vector2(220, 0)
	_preview_lbl.add_theme_font_size_override("font_size", 12)
	prev.add_child(_preview_lbl)
	root.add_child(prev)

	## Hopper rows: one per seed type.
	var hop_hdr := Label.new()
	hop_hdr.text = "Hopper — heavier seeds make better fertilizer"
	hop_hdr.add_theme_font_size_override("font_size", 13)
	hop_hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	root.add_child(hop_hdr)
	for pt in range(FertilizerData.seed_count()):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var name_lbl := Label.new()
		name_lbl.name = "Name"
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(name_lbl)
		var spin := SpinBox.new()
		spin.min_value = 0
		spin.step = 1
		spin.rounded = true
		spin.custom_minimum_size = Vector2(120, 36)
		spin.value_changed.connect(_on_spin_changed.bind(pt))
		row.add_child(spin)
		_spins[pt] = spin
		row.set_meta("plant_type", pt)
		root.add_child(row)

	_total_lbl = Label.new()
	_total_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_total_lbl.add_theme_font_size_override("font_size", 12)
	root.add_child(_total_lbl)

	var fills := HBoxContainer.new()
	fills.add_theme_constant_override("separation", 4)
	_small_btn(fills, "Fill Cheapest", func(): _set_hopper(FertilizerData.fill_cheapest()))
	_small_btn(fills, "Fill Best", func(): _set_hopper(FertilizerData.fill_best()))
	_small_btn(fills, "Fill Random", func(): _set_hopper(FertilizerData.fill_random()))
	_small_btn(fills, "Clear", func(): _set_hopper({}))
	root.add_child(fills)

	_make_btn = Button.new()
	_make_btn.custom_minimum_size = Vector2(0, 48)
	_make_btn.add_theme_font_size_override("font_size", 14)
	_make_btn.pressed.connect(_on_make_pressed)
	root.add_child(_make_btn)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 12)
	root.add_child(_status)

	var how := Label.new()
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	how.add_theme_font_size_override("font_size", 10)
	how.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8))
	how.text = ("Garden: pick a bag in the Garden's 🧪 Fertilizer menu and tap any tile — the whole row is treated, "
		+ "and each tile boosts its next %d crops.\nOrchard: tap an EMPTY space — the tree planted there keeps "
		+ "the boost for life (double harvests also double wood and presents).") % FertilizerData.GARDEN_USES_PER_TILE
	root.add_child(how)

	_owned_box = VBoxContainer.new()
	_owned_box.add_theme_constant_override("separation", 2)
	root.add_child(_owned_box)


func _small_btn(parent: Container, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, 40)
	b.add_theme_font_size_override("font_size", 11)
	b.pressed.connect(cb)
	parent.add_child(b)


## ── State → UI ───────────────────────────────────────────────────

func _refresh() -> void:
	if not is_instance_valid(_info) or _refreshing:
		return
	_refreshing = true
	_refresh_inner()
	_refreshing = false


func _refresh_inner() -> void:
	var lvl := FertilizerData.shop_level()
	var lines: Array[String] = []
	if not FertilizerData.kind_unlocked(FertilizerData.Kind.BASIC):
		lines.append("Deposit seeds into the Seed Shop to reach Level 1 and unlock fertilizer.")
	else:
		lines.append("Seed Shop Level %d  •  %s seeds per bag  •  You own %s seeds" % [
			lvl, PlayerData.format_number(FertilizerData.BAG_SEEDS),
			PlayerData.format_number(FertilizerData.total_owned_seeds())])
		if not Business.district.is_bonus_active(FertilizerData.SHOP_ID):
			lines.append("⚠ Put the Seed Shop in a district slot (or max it) to make fertilizer.")
	_info.text = "\n".join(lines)

	for k in range(_kind_btns.size()):
		var b := _kind_btns[k]
		var unlocked := FertilizerData.kind_unlocked(k)
		b.text = FertilizerData.KIND_NAMES[k] if unlocked else "🔒 %s (L%d)" % [
			FertilizerData.KIND_NAMES[k], FertilizerData.KIND_UNLOCK_LEVEL[k]]
		b.disabled = not unlocked
		b.set_pressed_no_signal(k == _kind)

	## Hopper rows.
	var mw := FertilizerData.max_weight()
	for pt in _spins:
		var spin: SpinBox = _spins[pt]
		var owned: int = World.garden.get_seed_count(int(pt))
		var want: int = mini(int(_hopper.get(pt, 0)), owned)
		if want > 0:
			_hopper[pt] = want
		else:
			_hopper.erase(pt)
		spin.set_value_no_signal(want)
		spin.max_value = mini(owned, FertilizerData.BAG_SEEDS)
		spin.set_value_no_signal(want)
		spin.editable = owned > 0
		var row := spin.get_parent()
		var name_lbl := row.get_node("Name") as Label
		var def: Dictionary = GardenData.PLANT_DEFS[int(pt)]
		name_lbl.text = "%s  (weight %d/%d, own %s)" % [def.get("name", "Seed"),
			FertilizerData.seed_weight(int(pt)), mw, PlayerData.format_number(owned)]

	var total := FertilizerData.hopper_total(_hopper)
	var tier := FertilizerData.tier_for(_hopper)
	_total_lbl.text = "Hopper: %s / %s seeds" % [PlayerData.format_number(total),
		PlayerData.format_number(FertilizerData.BAG_SEEDS)]
	_total_lbl.add_theme_color_override("font_color",
		Color(0.5, 1.0, 0.5) if total == FertilizerData.BAG_SEEDS else Color(1.0, 0.8, 0.4))

	var show_tier := maxi(tier, 1)
	_preview_tex.texture = FertilizerData.get_frame(_kind, show_tier)
	if tier <= 0:
		_preview_lbl.text = "%s\nAdd seeds to see the tier." % FertilizerData.KIND_NAMES[_kind]
	else:
		_preview_lbl.text = "%s\n%s" % [FertilizerData.display_name(_kind, tier),
			FertilizerData.effect_text(_kind, tier)]

	_make_btn.text = "Make 1 bag (uses %s seeds)" % PlayerData.format_number(FertilizerData.BAG_SEEDS)
	_make_btn.disabled = total != FertilizerData.BAG_SEEDS or not FertilizerData.can_craft_now() \
		or not FertilizerData.kind_unlocked(_kind)
	_rebuild_owned()


func _rebuild_owned() -> void:
	for c in _owned_box.get_children():
		c.queue_free()
	var ids := PlayerData.owned_fertilizer_ids()
	var hdr := Label.new()
	hdr.add_theme_font_size_override("font_size", 13)
	hdr.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
	hdr.text = "Your fertilizer" if not ids.is_empty() else "Your fertilizer: none yet"
	_owned_box.add_child(hdr)
	for id in ids:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var icon := TextureRect.new()
		icon.texture = FertilizerData.get_icon_for_id(id)
		icon.custom_minimum_size = Vector2(20, 36)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
		var lbl := Label.new()
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.text = "%s ×%s" % [FertilizerData.display_name_for_id(id),
			PlayerData.format_number(PlayerData.get_fertilizer_count(id))]
		row.add_child(lbl)
		_owned_box.add_child(row)


## ── Input ────────────────────────────────────────────────────────

func _on_kind_pressed(k: int) -> void:
	if FertilizerData.kind_unlocked(k):
		_kind = k
	_refresh()


## Typing into one row is capped so the hopper never goes past 1,000.
func _on_spin_changed(value: float, pt: int) -> void:
	if _refreshing:
		return
	var others := FertilizerData.hopper_total(_hopper) - int(_hopper.get(pt, 0))
	var v := clampi(int(value), 0, maxi(0, FertilizerData.BAG_SEEDS - others))
	if v > 0:
		_hopper[pt] = v
	else:
		_hopper.erase(pt)
	_refresh()


func _set_hopper(h: Dictionary) -> void:
	_hopper = h.duplicate()
	if FertilizerData.hopper_total(_hopper) < FertilizerData.BAG_SEEDS and not _hopper.is_empty():
		_set_status("Not enough seeds to fill the hopper (need %s)." % PlayerData.format_number(FertilizerData.BAG_SEEDS),
			Color(1.0, 0.8, 0.4))
	else:
		_set_status("", Color.WHITE)
	_refresh()


func _on_make_pressed() -> void:
	var res: Dictionary = FertilizerData.craft(_kind, _hopper)
	if res.get("ok", false):
		var tier := int(res.get("tier", 1))
		_set_status("🧪 Made 1 × %s (%s)!" % [FertilizerData.display_name(_kind, tier),
			FertilizerData.effect_text(_kind, tier)], Color(0.5, 1.0, 0.5))
		_hopper = {}
	else:
		_set_status(str(res.get("message", "Couldn't make fertilizer.")), Color(0.95, 0.45, 0.35))
	_refresh()


func _set_status(text: String, color: Color) -> void:
	if is_instance_valid(_status):
		_status.text = text
		_status.add_theme_color_override("font_color", color)
