class_name Smoothies
extends RefCounted
## Smoothie Shop extra: the Smoothie Bar — blend up to 3 fruits into a smoothie.
##
## Each fruit has points (Grapes 5 … Coconut 100). A smoothie's 3-digit number
## is the TOTAL of its fruits' points (max 300 = 3 coconuts). The total picks
## the boost band, and higher totals inside a band are stronger (×1.0 → ×2.0):
##   001–099  Smoothie Rush     +10%→+20% XP from everything (30 min)
##   100–199  Warm Incubator    eggs hatch 15%→30% faster (60 min)
##   200–300  Kindred Code      eggs also open for the tag characters one
##                              either side of yours (30→60 min)
## Each slot uses 10 of its fruit; repeats add up. Making is instant and needs
## the Smoothie Shop slotted (or maxed).
##
## Smoothies are food recipes (category "recipe"): item id "smoothie_<abc>" —
## the three fruit digits (1–7, 0 = empty slot) sorted high→low, so the same
## blend always stacks. They sell for 10 × the base sell value of the fruits
## used (3 coconuts: 10 × 3 × coconut), rounded to the nearest 100.
##
## Smoothie Shop level perks:
##   Fruit unlocks: Grapes, Pineapple, Watermelon L1 · Plum, Apple L5 ·
##                  Banana, Coconut L10
##   Boost duration: +5% per level (+75% at L15)
##   Lucky extra smoothie: 5% L6 · 10% L11 · 15% L15
##
## The two egg boosts are read by the egg/creature system (Valentine's Valor)
## through egg_hatch_time_mult() and egg_tag_neighbor_radius().

const SHOP_ID := "smoothie"
const PER_SLOT := 10
const SLOTS := 3
const SELL_MULT := 10

## Index 1..7 (0 = empty slot).
const FRUITS: Array[Dictionary] = [
	{},
	{"key": "crop:grapes",     "name": "Grapes",     "points": 5,   "unlock": 1},
	{"key": "crop:pineapple",  "name": "Pineapple",  "points": 15,  "unlock": 1},
	{"key": "crop:watermelon", "name": "Watermelon", "points": 25,  "unlock": 1},
	{"key": "fruit:plum",      "name": "Plum",       "points": 40,  "unlock": 5},
	{"key": "fruit:apple",     "name": "Apple",      "points": 55,  "unlock": 5},
	{"key": "fruit:banana",    "name": "Banana",     "points": 75,  "unlock": 10},
	{"key": "fruit:coconut",   "name": "Coconut",    "points": 100, "unlock": 10},
]

const EFFECT_XP := "smoothie_xp"
const EFFECT_INCUBATOR := "warm_incubator"
const EFFECT_KINDRED := "kindred_code"
const BAND_NAMES: Array[String] = ["", "Smoothie Rush", "Warm Incubator", "Kindred Code"]
const SPRITE_PATH := "res://Assets/Recipes/smoothie_%d.png"
const FALLBACK_SPRITE := "res://Assets/Recipes/coconut_water_hydration.png"

static var _def_cache: Dictionary = {}


## ── Level perks ─────────────────────────────────────────────────

static func level() -> int:
	return BusinessDistrict.get_level(SHOP_ID)

static func unlocked() -> bool:
	return level() >= 1

static func can_make_now() -> bool:
	return unlocked() and BusinessDistrict.is_bonus_active(SHOP_ID)

static func fruit_unlocked(idx: int) -> bool:
	return idx >= 1 and idx < FRUITS.size() and level() >= int(FRUITS[idx]["unlock"])

static func duration_mult(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	return 1.0 + 0.05 * float(clampi(lvl, 0, 15))

static func extra_chance(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	if lvl >= 15: return 0.15
	if lvl >= 11: return 0.10
	if lvl >= 6: return 0.05
	return 0.0


## ── Ids ─────────────────────────────────────────────────────────

## [a, b, c] fruit indices (0 = empty) -> "smoothie_abc" (sorted high→low).
static func make_id(fruits: Array) -> String:
	var d: Array[int] = []
	for f in fruits:
		d.append(clampi(int(f), 0, FRUITS.size() - 1))
	while d.size() < SLOTS:
		d.append(0)
	d.sort()
	d.reverse()
	return "smoothie_%d%d%d" % [d[0], d[1], d[2]]

## "smoothie_770" -> [7, 7, 0]; invalid -> [].
static func parse_id(id: String) -> Array[int]:
	var out: Array[int] = []
	if not id.begins_with("smoothie_") or id.length() != 12:
		return out
	var code := id.substr(9)
	for ch in code:
		if not ch.is_valid_int():
			out.clear()
			return out
		var v := int(ch)
		if v < 0 or v >= FRUITS.size():
			out.clear()
			return out
		out.append(v)
	## Must be canonical (sorted high→low) with at least one fruit.
	if out[0] < out[1] or out[1] < out[2] or out[0] == 0:
		out.clear()
		return out
	return out

static func is_valid_id(id: String) -> bool:
	return not parse_id(id).is_empty()

static func total_points(fruits: Array) -> int:
	var t := 0
	for f in fruits:
		var i := int(f)
		if i >= 1 and i < FRUITS.size():
			t += int(FRUITS[i]["points"])
	return t

## 1 (1–99), 2 (100–199), 3 (200–300); 0 = nothing.
static func band(total: int) -> int:
	if total >= 200: return 3
	if total >= 100: return 2
	if total >= 1: return 1
	return 0

## ×1.0 at the bottom of the band up to ×2.0 at the top.
static func strength(total: int) -> float:
	match band(total):
		1: return 1.0 + float(total - 1) / 98.0
		2: return 1.0 + float(total - 100) / 99.0
		3: return 1.0 + float(total - 200) / 100.0
	return 0.0


## ── Values ──────────────────────────────────────────────────────

static func fruit_base_value(idx: int) -> int:
	if idx < 1 or idx >= FRUITS.size():
		return 0
	var key := str(FRUITS[idx]["key"])
	var id := key.substr(key.find(":") + 1)
	if key.begins_with("crop:"):
		return int(PlayerData.get_crop_def(id).get("base_price", 0))
	for d in PlayerData.ITEM_DEFS:
		if d.has("fruit_index") and str(d.get("id", "")) == id:
			return int(d.get("sell_price", 0))
	return 0

## 10 × the base sell value of the fruits used, rounded to the nearest 100.
static func sell_value(fruits: Array) -> int:
	var t := 0
	for f in fruits:
		t += fruit_base_value(int(f))
	return int(round(float(t * SELL_MULT) / 100.0)) * 100

static func effect_for_band(b: int) -> String:
	match b:
		1: return EFFECT_XP
		2: return EFFECT_INCUBATOR
		3: return EFFECT_KINDRED
	return ""

## { effect, value, duration } for a blend at the current Smoothie Shop level.
static func boost_for(fruits: Array) -> Dictionary:
	var total := total_points(fruits)
	var s := strength(total)
	var dm := duration_mult()
	match band(total):
		1: return {"effect": EFFECT_XP, "value": snappedf(0.10 * s, 0.001), "duration": int(1800 * dm)}
		2: return {"effect": EFFECT_INCUBATOR, "value": snappedf(0.15 * s, 0.001), "duration": int(3600 * dm)}
		3: return {"effect": EFFECT_KINDRED, "value": 1.0, "duration": int(1800 * s * dm)}
	return {}

static func boost_text(fruits: Array) -> String:
	var b := boost_for(fruits)
	if b.is_empty():
		return ""
	var mins := int(b["duration"]) / 60
	match str(b["effect"]):
		EFFECT_XP:
			return "+%d%% XP from everything for %d min" % [int(round(float(b["value"]) * 100.0)), mins]
		EFFECT_INCUBATOR:
			return "Eggs hatch %d%% faster for %d min" % [int(round(float(b["value"]) * 100.0)), mins]
		EFFECT_KINDRED:
			return "Eggs also open for the tag one either side of yours, for %d min" % mins
	return ""

static func fruit_names(fruits: Array) -> String:
	var names: Array[String] = []
	for f in fruits:
		var i := int(f)
		if i >= 1 and i < FRUITS.size():
			names.append(str(FRUITS[i]["name"]))
	return " + ".join(names)

static func sprite_for(fruits: Array) -> String:
	var p := SPRITE_PATH % maxi(1, band(total_points(fruits)))
	return p if ResourceLoader.exists(p) else FALLBACK_SPRITE


## A recipe definition (same shape as PlayerData.ITEM_DEFS recipes) for a
## smoothie id, so the Food tabs, selling, using and trading all work.
static func def_for(id: String) -> Dictionary:
	var f := parse_id(id)
	if f.is_empty():
		return {}
	var lvl := level()
	var ck := "%s@%d" % [id, lvl]
	if _def_cache.has(ck):
		return _def_cache[ck]
	var total := total_points(f)
	var d := {
		"id": id,
		"name": "%s Smoothie (%03d)" % [BAND_NAMES[band(total)], total],
		"description": "%s. Blended from %s." % [boost_text(f), fruit_names(f)],
		"sell_price": sell_value(f),
		"token_value": maxi(1, sell_value(f) / 100),
		"sprite": sprite_for(f),
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"smoothie": true,
		"boost": boost_for(f),
	}
	_def_cache[ck] = d
	return d


## ── Making ──────────────────────────────────────────────────────

## item_key -> qty needed for a blend.
static func requirements(fruits: Array) -> Dictionary:
	var need: Dictionary = {}
	for x in fruits:
		var i := int(x)
		if i >= 1 and i < FRUITS.size():
			var k := str(FRUITS[i]["key"])
			need[k] = int(need.get(k, 0)) + PER_SLOT
	return need

static func max_affordable(fruits: Array) -> int:
	var need := requirements(fruits)
	if need.is_empty():
		return 0
	var n := 1 << 30
	for k in need:
		n = mini(n, PlayerData.market_count_owned(str(k)) / int(need[k]))
	return n

## Makes `qty` smoothies of a blend. Returns { ok, id, made, extra } or
## { ok=false, message }.
static func make(fruits: Array, qty: int = 1) -> Dictionary:
	if not unlocked():
		return {"ok": false, "message": "The Smoothie Bar opens at Smoothie Shop Level 1."}
	if not BusinessDistrict.is_bonus_active(SHOP_ID):
		return {"ok": false, "message": "Put the Smoothie Shop in a district slot (or max it) to make smoothies."}
	var picked: Array[int] = []
	for x in fruits:
		var i := int(x)
		if i == 0:
			continue
		if not fruit_unlocked(i):
			return {"ok": false, "message": "%s unlocks at Smoothie Shop Level %d." % [FRUITS[i]["name"], int(FRUITS[i]["unlock"])]}
		picked.append(i)
	if picked.is_empty():
		return {"ok": false, "message": "Pick at least one fruit."}
	if qty <= 0:
		return {"ok": false, "message": "Pick an amount."}
	if max_affordable(picked) < qty:
		return {"ok": false, "message": "Not enough fruit for %d smoothie%s." % [qty, "" if qty == 1 else "s"]}
	var need := requirements(picked)
	for k in need:
		if not PlayerData.market_remove_owned(str(k), int(need[k]) * qty):
			return {"ok": false, "message": "Couldn't take the fruit. Try again."}
	var extra := 0
	var ch := extra_chance()
	for _i in range(qty):
		if ch > 0.0 and randf() < ch:
			extra += 1
	var id := make_id(picked)
	PlayerData.add_recipe(id, qty + extra)   ## saves + emits
	return {"ok": true, "id": id, "made": qty, "extra": extra}


## Owned smoothie ids (in PlayerData.recipes), strongest first.
static func owned_ids() -> Array[String]:
	var out: Array[String] = []
	for k in PlayerData.recipes:
		var id := str(k)
		if is_valid_id(id) and int(PlayerData.recipes[k]) > 0:
			out.append(id)
	out.sort_custom(func(a, b): return total_points(parse_id(a)) > total_points(parse_id(b)))
	return out


## ── Hooks for the egg / creature system (Valentine's Valor) ─────

## Multiply an egg's remaining hatch time by this (1.0 = no boost).
static func egg_hatch_time_mult() -> float:
	return 1.0 - clampf(PlayerData.boost_value(EFFECT_INCUBATOR), 0.0, 0.9)

## How many tag characters either side of the player's own also match an egg
## (0 normally, 1 while Kindred Code is active). The tag alphabet's neighbour
## order is up to the egg system.
## NOTE for the egg system: this is only ONE source of neighbour radius. Discord
## profile badges (Moon Turtle, maybe others) will add to it too — sum every
## source in one egg-side function. See docs/plans/eggs_and_badges_plan.md.
static func egg_tag_neighbor_radius() -> int:
	return 1 if PlayerData.boost_active(EFFECT_KINDRED) else 0
