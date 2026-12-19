class_name TieredTools
extends RefCounted
## Miner's Source extra: the Tool Forge — Bronze / Silver / Gold tools.
##
## Standard tools are exchanged straight into a tier:
##   Bronze 2 : 1  (Miner's Source Level 1)
##   Silver 5 : 1  (Level 5)
##   Gold  10 : 1  (Level 10)
## Exchanging needs the Miner's Source slotted, unless it's maxed (Level 15).
##
## Tiered tools are used up one per use, exactly like standard tools. A tier
## picker beside each tool button chooses which tier the next use takes
## (defaults to the best tier you own). Effects:
##   Shovel  — Deep Mine / Community Mine: +1 / +2 / +3 dig layers (never more
##             than +10; the community mine still stops at the guild's depth).
##             Orchard: stump decays 25% / 50% / 75% faster.
##   Scythe  — on its own: 4×4 / 5×5 / 6×6 (standard 3×3).
##             With the Tractor: 4 / 6 / 10 rows (standard 3).
##   Magnifying Glass — 4 wide × 3 tall / 4×4 / 5×5 (standard 3×3).
## The Tractor and the Excavator have no tiers.
##
## Tiered tools are tradeable items, key "ttool:<slug>_<tier>" (e.g.
## ttool:shovel_2). They sell back to the game for the standard tools used ×
## 2 / 3 / 4. Stored in PlayerData.tiered_tools ("<slug>_<tier>" -> count).

const SHOP_ID := "miners"
const CAT := "ttool"
const TIER_NAMES: Array[String] = ["Standard", "Bronze", "Silver", "Gold"]
const COST: Array[int] = [1, 2, 5, 10]           ## standard tools per tiered tool
const SELL_MULT: Array[int] = [1, 2, 3, 4]
const UNLOCK_LEVEL: Array[int] = [0, 1, 5, 10]
const TINTS: Array[Color] = [
	Color(1, 1, 1),
	Color(0.80, 0.50, 0.20),   ## bronze
	Color(0.78, 0.80, 0.86),   ## silver
	Color(1.00, 0.80, 0.20),   ## gold
]
const MAX_TIER := 3
const MAX_EXTRA_LAYERS := 10
const ICON_PX := 48   ## small, so OptionButton / list icons don't inflate rows

## Tools that have tiers (PlayerData.ToolType ids).
const TIERED_TOOL_IDS: Array[int] = [0, 1, 3]   ## magnifying glass, scythe, shovel

## Session choice per tool from the tier pickers: tool_id -> tier.
static var _selected: Dictionary = {}
static var _icon_cache: Dictionary = {}


## ── Ids / keys ───────────────────────────────────────────────────

static func is_tiered_tool(tool_id: int) -> bool:
	return TIERED_TOOL_IDS.has(tool_id)

static func slug(tool_id: int) -> String:
	return str(ItemKeyRegistry.TOOL_SLUGS.get(tool_id, ""))

static func store_id(tool_id: int, tier: int) -> String:
	return "%s_%d" % [slug(tool_id), tier]

static func key(tool_id: int, tier: int) -> String:
	return "%s:%s" % [CAT, store_id(tool_id, tier)]

## "shovel_2" -> [3, 2]; invalid -> [-1, 0].
static func parse_id(id: String) -> Array:
	var idx := id.rfind("_")
	if idx <= 0:
		return [-1, 0]
	var s := id.substr(0, idx)
	var t_s := id.substr(idx + 1)
	if not t_s.is_valid_int():
		return [-1, 0]
	var tier := int(t_s)
	if tier < 1 or tier > MAX_TIER:
		return [-1, 0]
	for tid in TIERED_TOOL_IDS:
		if slug(tid) == s:
			return [tid, tier]
	return [-1, 0]

static func is_valid_id(id: String) -> bool:
	return int(parse_id(id)[0]) >= 0

static func all_ids() -> Array[String]:
	var out: Array[String] = []
	for tid in TIERED_TOOL_IDS:
		for t in range(1, MAX_TIER + 1):
			out.append(store_id(tid, t))
	return out

static func tool_name(tool_id: int) -> String:
	if tool_id >= 0 and tool_id < PlayerData.TOOL_DEFS.size():
		return str(PlayerData.TOOL_DEFS[tool_id].get("name", "Tool"))
	return "Tool"

static func display_name(tool_id: int, tier: int) -> String:
	if tier <= 0:
		return tool_name(tool_id)
	return "%s %s" % [TIER_NAMES[clampi(tier, 0, MAX_TIER)], tool_name(tool_id)]

static func display_name_for_id(id: String) -> String:
	var p := parse_id(id)
	return display_name(int(p[0]), int(p[1]))


## ── Counts / use ─────────────────────────────────────────────────

## Count of a tier (0 = standard tools).
static func count(tool_id: int, tier: int) -> int:
	if tier <= 0:
		return PlayerData.get_tool_count(tool_id)
	return int(PlayerData.tiered_tools.get(store_id(tool_id, tier), 0))

static func total_count(tool_id: int) -> int:
	var n := 0
	for t in range(0, MAX_TIER + 1):
		n += count(tool_id, t)
	return n

static func best_tier(tool_id: int) -> int:
	for t in range(MAX_TIER, -1, -1):
		if count(tool_id, t) > 0:
			return t
	return -1

## The tier the next use will take: the picker's choice if you still own one,
## otherwise your best. -1 if you own none at all.
static func pick_tier(tool_id: int) -> int:
	var sel := int(_selected.get(tool_id, -1))
	if sel >= 0 and count(tool_id, sel) > 0:
		return sel
	return best_tier(tool_id)

static func select_tier(tool_id: int, tier: int) -> void:
	_selected[tool_id] = tier

## Uses up one tool of `tier`. Returns true on success.
static func consume(tool_id: int, tier: int) -> bool:
	if tier <= 0:
		return PlayerData.consume_tool(tool_id)
	var id := store_id(tool_id, tier)
	var have := int(PlayerData.tiered_tools.get(id, 0))
	if have <= 0:
		return false
	_set_count(id, have - 1)
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	return true

## Gives one back (used when a server action fails after consuming).
static func refund(tool_id: int, tier: int) -> void:
	if tier <= 0:
		PlayerData.tools[tool_id] = PlayerData.tools.get(tool_id, 0) + 1
	else:
		var id := store_id(tool_id, tier)
		_set_count(id, int(PlayerData.tiered_tools.get(id, 0)) + 1)
	PlayerData.save_data()
	PlayerData.data_changed.emit()

static func add(tool_id: int, tier: int, qty: int) -> void:
	if qty <= 0 or tier < 1 or tier > MAX_TIER:
		return
	var id := store_id(tool_id, tier)
	_set_count(id, int(PlayerData.tiered_tools.get(id, 0)) + qty)
	PlayerData.save_data()
	PlayerData.data_changed.emit()

static func _set_count(id: String, n: int) -> void:
	if n <= 0:
		PlayerData.tiered_tools.erase(id)
	else:
		PlayerData.tiered_tools[id] = n


## ── Effects ──────────────────────────────────────────────────────

## Extra dig layers for a shovel tier (Deep Mine + Community Mine).
static func extra_layers(tier: int) -> int:
	return clampi(maxi(tier, 0), 0, MAX_EXTRA_LAYERS)

## Orchard stump decay multiplier (1.0 standard, 0.25 gold).
static func stump_decay_mult(tier: int) -> float:
	return 1.0 - 0.25 * float(clampi(tier, 0, MAX_TIER))

## Scythe on its own: side length of the square harvested.
static func scythe_square(tier: int) -> int:
	return 3 + clampi(tier, 0, MAX_TIER)

## Scythe + Tractor: rows harvested.
static func scythe_rows(tier: int) -> int:
	return [3, 4, 6, 10][clampi(tier, 0, MAX_TIER)]

## Magnifying glass reveal size as Vector2i(width, height).
static func magnify_size(tier: int) -> Vector2i:
	return [Vector2i(3, 3), Vector2i(4, 3), Vector2i(4, 4), Vector2i(5, 5)][clampi(tier, 0, MAX_TIER)]

static func effect_text(tool_id: int, tier: int) -> String:
	match tool_id:
		3:
			return "+%d dig layer%s, stumps clear %d%% faster" % [extra_layers(tier),
				"" if extra_layers(tier) == 1 else "s", int(round((1.0 - stump_decay_mult(tier)) * 100.0))]
		1:
			var s := scythe_square(tier)
			return "Harvests %d×%d, or %d rows with the Tractor" % [s, s, scythe_rows(tier)]
		0:
			var m := magnify_size(tier)
			return "Reveals %d×%d" % [m.x, m.y]
	return ""


## ── Values ───────────────────────────────────────────────────────

## Coin sell-back value of one tiered tool: standard sell value × tools used ×
## tier multiplier (e.g. Silver = 5 × value × 3).
static func sell_value(tool_id: int, tier: int) -> int:
	if tier <= 0:
		return PlayerData.get_tool_sell_value(tool_id)
	return PlayerData.get_tool_sell_value(tool_id) * COST[tier] * SELL_MULT[tier]

static func sell_value_for_id(id: String) -> int:
	var p := parse_id(id)
	return sell_value(int(p[0]), int(p[1])) if int(p[0]) >= 0 else 0

## Sells `qty` tiered tools back to the game (coins + XP like other sales).
static func sell(tool_id: int, tier: int, qty: int) -> int:
	var have := count(tool_id, tier)
	qty = mini(qty, have)
	if tier <= 0 or qty <= 0:
		return 0
	_set_count(store_id(tool_id, tier), have - qty)
	var total := sell_value(tool_id, tier) * qty
	PlayerData.coins += total
	PlayerData.award_xp(total / 2)   ## saves + emits
	return qty


## ── Forge (exchange) ─────────────────────────────────────────────

static func shop_level() -> int:
	return Business.district.get_level(SHOP_ID)

static func tier_unlocked(tier: int) -> bool:
	return tier >= 1 and tier <= MAX_TIER and shop_level() >= UNLOCK_LEVEL[tier]

## Works while the Miner's Source is slotted, or any time once it's maxed.
static func forge_usable() -> bool:
	return Business.district.is_bonus_active(SHOP_ID)

## Exchanges qty × COST[tier] standard tools for qty tiered tools.
## Returns { ok, made } or { ok=false, message }.
static func exchange(tool_id: int, tier: int, qty: int) -> Dictionary:
	if not is_tiered_tool(tool_id):
		return {"ok": false, "message": "That tool has no tiers."}
	if not tier_unlocked(tier):
		return {"ok": false, "message": "%s tools unlock at Miner's Source Level %d." % [
			TIER_NAMES[clampi(tier, 0, MAX_TIER)], UNLOCK_LEVEL[clampi(tier, 0, MAX_TIER)]]}
	if not forge_usable():
		return {"ok": false, "message": "Put the Miner's Source in a district slot (or max it) to use the Forge."}
	if qty <= 0:
		return {"ok": false, "message": "Pick an amount."}
	var need := qty * COST[tier]
	var have := PlayerData.get_tool_count(tool_id)
	if have < need:
		return {"ok": false, "message": "You need %d %s (you have %d)." % [need, tool_name(tool_id), have]}
	PlayerData.tools[tool_id] = have - need
	if int(PlayerData.tools[tool_id]) <= 0:
		PlayerData.tools.erase(tool_id)
	add(tool_id, tier, qty)   ## saves + emits
	return {"ok": true, "made": qty}


## ── Icons (existing sprite, tinted per tier) ─────────────────────

static func base_texture(tool_id: int) -> Texture2D:
	if tool_id < 0 or tool_id >= PlayerData.TOOL_DEFS.size():
		return null
	var path := str(PlayerData.TOOL_DEFS[tool_id].get("sprite", ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D

## Tier icon: the standard sprite tinted bronze / silver / gold, scaled to
## ICON_PX (safe for Button / OptionButton icons). Tier 0 = the plain sprite.
static func icon(tool_id: int, tier: int) -> Texture2D:
	if tier <= 0:
		return base_texture(tool_id)
	var ck := "%d_%d" % [tool_id, tier]
	if _icon_cache.has(ck):
		return _icon_cache[ck]
	var base := base_texture(tool_id)
	if base == null:
		return null
	var img: Image = base.get_image()
	if img == null:
		return base
	img = img.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var longest := maxi(img.get_width(), img.get_height())
	if longest > ICON_PX:
		var sc := float(ICON_PX) / float(longest)
		img.resize(maxi(1, int(img.get_width() * sc)), maxi(1, int(img.get_height() * sc)), Image.INTERPOLATE_BILINEAR)
	var tint: Color = TINTS[clampi(tier, 0, MAX_TIER)]
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			var c := img.get_pixel(x, y)
			if c.a <= 0.01:
				continue
			var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var shade := 0.45 + 0.85 * lum
			var metal := Color(tint.r * shade, tint.g * shade, tint.b * shade, c.a)
			img.set_pixel(x, y, c.lerp(metal, 0.8))
	var tex := ImageTexture.create_from_image(img)
	_icon_cache[ck] = tex
	return tex

static func icon_for_id(id: String) -> Texture2D:
	var p := parse_id(id)
	return icon(int(p[0]), int(p[1])) if int(p[0]) >= 0 else null


## ── Tier picker (put next to a tool button) ──────────────────────

## Builds an OptionButton listing the tiers you own of `tool_id`, defaulting to
## the best. `on_change` (optional) is called after the player picks a tier.
static func make_picker(tool_id: int, on_change: Callable = Callable()) -> OptionButton:
	var dd := OptionButton.new()
	dd.custom_minimum_size = Vector2(96, 40)
	# Keep it 96 px wide: long "Silver ×10" labels otherwise push tool rows off-screen.
	dd.fit_to_longest_item = false
	dd.clip_text = true
	dd.add_theme_font_size_override("font_size", 11)
	dd.tooltip_text = "Which %s to use next" % tool_name(tool_id)
	dd.item_selected.connect(func(i: int):
		select_tier(tool_id, int(dd.get_item_metadata(i)))
		if on_change.is_valid():
			on_change.call())
	refresh_picker(dd, tool_id)
	return dd

## Re-fills a picker from current counts. Hidden when you only own standard
## tools (nothing to choose) or none at all.
static func refresh_picker(dd: OptionButton, tool_id: int) -> void:
	if dd == null or not is_instance_valid(dd):
		return
	dd.clear()
	var current := pick_tier(tool_id)
	var tiers_owned := 0
	for t in range(MAX_TIER, -1, -1):
		var n := count(tool_id, t)
		if n <= 0:
			continue
		dd.add_item("%s ×%d" % [TIER_NAMES[t], n])
		var idx := dd.item_count - 1
		dd.set_item_metadata(idx, t)
		var ic := icon(tool_id, t)
		if ic != null and t > 0:
			dd.set_item_icon(idx, ic)
		if t == current:
			dd.select(idx)
		if t > 0:
			tiers_owned += 1
	dd.visible = tiers_owned > 0
