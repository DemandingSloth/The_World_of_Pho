class_name FertilizerData
extends RefCounted
## Seed Shop extra (Business Extras): Fertilizer production.
##
## Every seed has a WEIGHT = its position in GardenData.PLANT_DEFS + 1, so the
## top weight is simply the number of seeds in the game. Adding a seed to
## PLANT_DEFS automatically gives it the next weight; nothing here hard-codes 9.
##
## A bag costs BAG_SEEDS seeds of any mix. The bag's TIER (1..10) comes from the
## mix's average weight: all lowest-weight seeds -> Tier 1, all top-weight seeds
## -> Tier 10. Tier N = N% strength.
##
## Kinds (unlocked by the Seed Shop's deposit level; crafting needs the shop
## slotted, unless it's maxed):
##   Basic   (L1)  — N% faster growth
##   Premium (L5)  — N% chance of a double harvest
##   Ultra   (L10) — both
##
## Use: Garden — one bag treats a whole ROW; each tile boosts its next
## GARDEN_USES_PER_TILE crops. Orchard — one bag treats one EMPTY space; the tree
## planted there keeps the boost for its whole life (double harvest also doubles
## that harvest's wood and presents).
##
## Bags are tradeable items, key "fertilizer:<kind>_<tier>" (e.g. fertilizer:ultra_7).

enum Kind { BASIC, PREMIUM, ULTRA }

const BAG_SEEDS := 1000
const MAX_TIER := 10
const GARDEN_USES_PER_TILE := 3
const KIND_IDS: Array[String] = ["basic", "premium", "ultra"]
const KIND_NAMES: Array[String] = ["Basic", "Premium", "Ultra Premium"]
const KIND_UNLOCK_LEVEL: Array[int] = [1, 5, 10]
const SHOP_ID := "seed"

## Sprite sheet: 10 columns (tiers 1..10) × 3 rows (basic, premium, ultra).
const SHEET_PATH := "res://Assets/business_district/Fertilizer.png"
const SHEET_COLS := 10
const SHEET_ROWS := 3
const ICON_H := 48   ## item icons are pre-scaled so controls don't blow up

## Soil tint per kind, multiplied into the farmland texture. Darker = higher kind.
const SOIL_TINTS: Array[Color] = [
	Color(0.78, 0.70, 0.62),
	Color(0.58, 0.50, 0.43),
	Color(0.40, 0.34, 0.29),
]

## Token suggestion per tier step on the online market (kind 1/2/3 × tier × this).
const SUGGESTED_TOKENS_PER_STEP := 50

static var _icon_cache: Dictionary = {}
static var _frame_cache: Dictionary = {}


## ── Seeds / tier maths ───────────────────────────────────────────

static func seed_weight(plant_type: int) -> int:
	return plant_type + 1

static func max_weight() -> int:
	return maxi(1, GardenData.PLANT_DEFS.size())

static func seed_count() -> int:
	return GardenData.PLANT_DEFS.size()

## hopper: { plant_type (int) -> qty (int) }. Returns 0 for an empty hopper.
static func hopper_total(hopper: Dictionary) -> int:
	var total := 0
	for k in hopper:
		total += maxi(0, int(hopper[k]))
	return total

static func tier_for(hopper: Dictionary) -> int:
	var total := 0
	var wsum := 0
	for k in hopper:
		var q: int = maxi(0, int(hopper[k]))
		total += q
		wsum += q * seed_weight(int(k))
	if total <= 0:
		return 0
	var mw := max_weight()
	if mw <= 1:
		return MAX_TIER
	var avg: float = float(wsum) / float(total)
	var t: int = 1 + int(round((avg - 1.0) / float(mw - 1) * float(MAX_TIER - 1)))
	return clampi(t, 1, MAX_TIER)


## ── Kinds / effects ──────────────────────────────────────────────

static func is_valid_kind(kind: int) -> bool:
	return kind >= 0 and kind < KIND_IDS.size()

static func speeds_growth(kind: int) -> bool:
	return kind == Kind.BASIC or kind == Kind.ULTRA

static func doubles_harvest(kind: int) -> bool:
	return kind == Kind.PREMIUM or kind == Kind.ULTRA

## Growth-time multiplier (<= 1 is faster). Neutral for kinds without speed.
static func time_mult(kind: int, tier: int) -> float:
	if not speeds_growth(kind) or tier <= 0:
		return 1.0
	return 1.0 - float(clampi(tier, 1, MAX_TIER)) / 100.0

static func double_chance(kind: int, tier: int) -> float:
	if not doubles_harvest(kind) or tier <= 0:
		return 0.0
	return float(clampi(tier, 1, MAX_TIER)) / 100.0

static func effect_text(kind: int, tier: int) -> String:
	match kind:
		Kind.BASIC:
			return "%d%% faster growth" % tier
		Kind.PREMIUM:
			return "%d%% double-harvest chance" % tier
		Kind.ULTRA:
			return "%d%% faster growth + %d%% double-harvest chance" % [tier, tier]
	return ""


## ── Ids / names / textures ───────────────────────────────────────

static func bag_id(kind: int, tier: int) -> String:
	return "%s_%d" % [KIND_IDS[kind], tier]

## "ultra_7" -> [2, 7]; invalid -> [-1, 0].
static func parse_id(id: String) -> Array:
	var idx := id.rfind("_")
	if idx <= 0:
		return [-1, 0]
	var kind := KIND_IDS.find(id.substr(0, idx))
	var tier_s := id.substr(idx + 1)
	if kind < 0 or not tier_s.is_valid_int():
		return [-1, 0]
	var tier := int(tier_s)
	if tier < 1 or tier > MAX_TIER:
		return [-1, 0]
	return [kind, tier]

static func is_valid_id(id: String) -> bool:
	return int(parse_id(id)[0]) >= 0

static func all_ids() -> Array[String]:
	var out: Array[String] = []
	for k in range(KIND_IDS.size()):
		for t in range(1, MAX_TIER + 1):
			out.append(bag_id(k, t))
	return out

static func display_name(kind: int, tier: int) -> String:
	if not is_valid_kind(kind):
		return "Fertilizer"
	return "%s Fertilizer (Tier %d)" % [KIND_NAMES[kind], tier]

static func display_name_for_id(id: String) -> String:
	var p := parse_id(id)
	return display_name(int(p[0]), int(p[1]))

## Full-size sheet frame (129×228 on the current sheet). Use only where the
## control sizes itself explicitly (TextureRect with EXPAND_IGNORE_SIZE).
static func get_frame(kind: int, tier: int) -> Texture2D:
	if not is_valid_kind(kind) or tier < 1 or tier > MAX_TIER:
		return null
	var key := bag_id(kind, tier)
	if _frame_cache.has(key):
		return _frame_cache[key]
	if not ResourceLoader.exists(SHEET_PATH):
		return null
	var sheet: Texture2D = load(SHEET_PATH)
	if sheet == null:
		return null
	var fw: float = float(sheet.get_width()) / float(SHEET_COLS)
	var fh: float = float(sheet.get_height()) / float(SHEET_ROWS)
	var atlas := AtlasTexture.new()
	atlas.atlas = sheet
	atlas.region = Rect2(fw * float(tier - 1), fh * float(kind), fw, fh)
	_frame_cache[key] = atlas
	return atlas

## Small (ICON_H px tall) icon, safe for Button/OptionButton/ItemList icons.
static func get_icon(kind: int, tier: int) -> Texture2D:
	var key := bag_id(kind, tier) if is_valid_kind(kind) else ""
	if key == "":
		return null
	if _icon_cache.has(key):
		return _icon_cache[key]
	var frame := get_frame(kind, tier) as AtlasTexture
	if frame == null or frame.atlas == null:
		return null
	var img: Image = frame.atlas.get_image()
	if img == null:
		return frame
	if img.is_compressed():
		img.decompress()
	var r := frame.region
	var region_img := img.get_region(Rect2i(int(r.position.x), int(r.position.y), int(r.size.x), int(r.size.y)))
	var w := int(round(float(ICON_H) * r.size.x / r.size.y))
	region_img.resize(maxi(w, 1), ICON_H, Image.INTERPOLATE_BILINEAR)
	var tex := ImageTexture.create_from_image(region_img)
	_icon_cache[key] = tex
	return tex

static func get_icon_for_id(id: String) -> Texture2D:
	var p := parse_id(id)
	return get_icon(int(p[0]), int(p[1]))

static func soil_tint(kind: int) -> Color:
	if not is_valid_kind(kind):
		return Color(1, 1, 1)
	return SOIL_TINTS[kind]

static func suggested_tokens(id: String) -> int:
	var p := parse_id(id)
	if int(p[0]) < 0:
		return 1
	return (int(p[0]) + 1) * int(p[1]) * SUGGESTED_TOKENS_PER_STEP


## ── Seed Shop gating ─────────────────────────────────────────────

static func shop_level() -> int:
	return Business.district.get_level(SHOP_ID)

static func kind_unlocked(kind: int) -> bool:
	return is_valid_kind(kind) and shop_level() >= KIND_UNLOCK_LEVEL[kind]

## Crafting works only while the Seed Shop is slotted, unless it's maxed.
static func can_craft_now() -> bool:
	return Business.district.is_bonus_active(SHOP_ID) and kind_unlocked(Kind.BASIC)


## ── Crafting ─────────────────────────────────────────────────────

## Spends exactly BAG_SEEDS seeds from the player's garden stock and adds one bag.
## Returns { ok, tier } or { ok=false, message }.
static func craft(kind: int, hopper: Dictionary) -> Dictionary:
	if not is_valid_kind(kind):
		return {"ok": false, "message": "Pick a fertilizer type."}
	if not kind_unlocked(kind):
		return {"ok": false, "message": "%s Fertilizer unlocks at Seed Shop Level %d." % [
			KIND_NAMES[kind], KIND_UNLOCK_LEVEL[kind]]}
	if not Business.district.is_bonus_active(SHOP_ID):
		return {"ok": false, "message": "Put the Seed Shop in a district slot (or max it) to make fertilizer."}
	if hopper_total(hopper) != BAG_SEEDS:
		return {"ok": false, "message": "The hopper needs exactly %s seeds." % PlayerData.format_number(BAG_SEEDS)}
	for k in hopper:
		var q := int(hopper[k])
		if q < 0 or World.garden.get_seed_count(int(k)) < q:
			return {"ok": false, "message": "You don't have enough of those seeds."}
	var tier := tier_for(hopper)
	for k in hopper:
		var q := int(hopper[k])
		if q > 0:
			World.garden.add_seeds(int(k), -q, false)
	World.garden.save_data()
	World.garden.garden_updated.emit()
	PlayerData.add_fertilizer(bag_id(kind, tier), 1)
	return {"ok": true, "tier": tier}


## ── Hopper fill helpers (respect owned seeds, fill up to BAG_SEEDS) ──

static func _owned() -> Dictionary:
	var out: Dictionary = {}
	for pt in range(seed_count()):
		var n: int = World.garden.get_seed_count(pt)
		if n > 0:
			out[pt] = n
	return out

static func total_owned_seeds() -> int:
	return hopper_total(_owned())

## Lowest-weight seeds first.
static func fill_cheapest() -> Dictionary:
	return _fill_ordered(false)

## Highest-weight seeds first.
static func fill_best() -> Dictionary:
	return _fill_ordered(true)

static func _fill_ordered(best_first: bool) -> Dictionary:
	var owned := _owned()
	var order: Array = owned.keys()
	order.sort()
	if best_first:
		order.reverse()
	var hopper: Dictionary = {}
	var left := BAG_SEEDS
	for pt in order:
		if left <= 0:
			break
		var take: int = mini(int(owned[pt]), left)
		if take > 0:
			hopper[int(pt)] = take
			left -= take
	return hopper

## Random mix: repeatedly adds a random-sized handful (1..100) of a random owned
## seed type until the hopper holds BAG_SEEDS (or you run out of seeds).
static func fill_random() -> Dictionary:
	var owned := _owned()
	var hopper: Dictionary = {}
	var left := mini(BAG_SEEDS, hopper_total(owned))
	while left > 0:
		var types: Array = []
		for t in owned:
			if int(owned[t]) > 0:
				types.append(int(t))
		if types.is_empty():
			break
		var pick: int = int(types[randi() % types.size()])
		var chunk: int = mini(mini(int(owned[pick]), left), 1 + randi() % 100)
		owned[pick] = int(owned[pick]) - chunk
		hopper[pick] = int(hopper.get(pick, 0)) + chunk
		left -= chunk
	return hopper
