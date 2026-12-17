extends Node

## Autoload: BusinessDistrict
##
## LOCAL-ONLY late-game feature. The player runs "shops"; depositing accepted
## items is a PERMANENT SINK that fills a shop toward level thresholds (0..15).
## Reaching levels grants cumulative gameplay bonuses. Up to 6 non-maxed shops
## are active at once; a maxed (L15) shop's bonus becomes permanent and no longer
## uses a slot. Switching a slot locks it for 72h.
##
## HARD RULE: this feature NEVER touches Supabase / the online marketplace /
## tokens. It only reads/writes the LOCAL save and applies LOCAL bonuses. Deposits
## use PlayerData's LOCAL market bridge (market_count_owned / market_remove_owned).
##
## Milestone 1 = state + catalog + level math + slots + deposits (no UI, no
## bonus wiring yet).

const SAVE_PATH := "user://business_save.cfg"

const SLOT_COUNT := 6
const MAX_LEVEL := 15
const SWITCH_COOLDOWN_SECONDS := 72.0 * 3600.0  ## 72 hours

## Deposits required to REACH each level (index 0 => level 1, ... index 14 => L15).
const THRESHOLDS: Array[int] = [
	50_000, 150_000, 300_000, 650_000, 1_400_000, 3_000_000, 6_500_000,
	14_000_000, 30_000_000, 65_000_000, 140_000_000, 300_000_000,
	550_000_000, 750_000_000, 1_000_000_000,
]

## Shop catalog. accepted_keys are canonical ItemKeyRegistry keys (deposits map
## 1:1 to the local PlayerData market bridge). `accepts_all_seeds` shops accept
## every seed:* key (resolved at runtime). `rate` meaning depends on bonus_type
## (see design.md); Milestone 2 consumes it.
const SHOPS: Array[Dictionary] = [
	{ "id": "flower",    "name": "Flower Shop",          "sprite": "res://Assets/business_district/flower_shop.png",
	  "bonus_type": "crop_sell",      "rate": 0.03, "desc": "Flowers sell for more.",
	  "accepted_keys": ["crop:sunflower", "crop:lavender", "crop:purple_lotus", "crop:pink_clover",
		"crop:cactus_flower", "crop:violink", "crop:zappodills"] },
	{ "id": "farmer",    "name": "Farmer's Stand",       "sprite": "res://Assets/business_district/farmers_stand.png",
	  "bonus_type": "crop_sell",      "rate": 0.03, "desc": "Vegetables sell for more.",
	  "accepted_keys": ["crop:beans", "crop:cucumbers", "crop:peppers", "crop:cauliflower", "crop:squash"] },
	{ "id": "smoothie",  "name": "Smoothie Shop",        "sprite": "res://Assets/business_district/smoothie_shop.png",
	  "bonus_type": "fruit_sell",     "rate": 0.03, "desc": "Fruit sells for more.",
	  "accepted_keys": ["crop:grapes", "crop:pineapple", "crop:watermelon", "fruit:plum", "fruit:apple", "fruit:banana", "fruit:coconut"] },
	{ "id": "lemonaid",  "name": "Lemonaid Stand",       "sprite": "res://Assets/business_district/lemonaid_stand.png",
	  "bonus_type": "fruit_sell",     "rate": 0.04, "desc": "Lemons sell for more.",
	  "accepted_keys": ["fruit:lemon"] },
	{ "id": "seed",      "name": "Seed Shop",            "sprite": "res://Assets/business_district/seed_shop.png",
	  "bonus_type": "harvest_yield",  "rate": 0.0,  "desc": "Plants yield extra crops per harvest.",
	  "accepted_keys": [], "accepts_all_seeds": true },
	{ "id": "miners",    "name": "Miners Source",        "sprite": "res://Assets/business_district/miners_source.png",
	  "bonus_type": "tool_price",     "rate": 0.02, "desc": "Tools cost less to buy.",
	  "accepted_keys": ["tool:shovel", "tool:scythe", "tool:magnifying_glass"] },
	{ "id": "jewelers",  "name": "Jewelers",             "sprite": "res://Assets/business_district/jewler.png",
	  "bonus_type": "saw_speed",      "rate": 0.02, "desc": "The Workshop saw cuts faster.",
	  "accepted_keys": ["polished:blue_stone", "polished:violet_stone", "polished:ruby", "polished:diamond"] },
	{ "id": "lucky",     "name": "Lucky's Lucky Loot",   "sprite": "res://Assets/business_district/luckys_lucky_loot.png",
	  "bonus_type": "luck",           "rate": 0.0,  "desc": "Raises your Luck (better random rewards).",
	  "accepted_keys": ["polished:emerald"] },
	{ "id": "blackpearl","name": "The Black Pearl",      "sprite": "res://Assets/business_district/the_black_pearl.png",
	  "bonus_type": "mine_find",      "rate": 0.03, "desc": "Find more in the Deep Mines.",
	  "accepted_keys": ["polished:black_pearl"] },
	{ "id": "valentine", "name": "The Valentine's Valor","sprite": "res://Assets/business_district/valentines_valor.png",
	  "bonus_type": "notifications",  "rate": 0.0,  "desc": "Adds uplifting notification messages.",
	  "accepted_keys": ["polished:pink_stone"] },
	{ "id": "carpenter", "name": "Carpenter's Shop",     "sprite": "res://Assets/business_district/carpenters_shop.png",
	  "bonus_type": "orchard_growth", "rate": 0.02, "desc": "Orchard trees grow faster.",
	  "accepted_keys": ["resource:wood", "resource:stick", "resource:timber"] },
	{ "id": "carl",      "name": "Carl's Construction",  "sprite": "res://Assets/business_district/carls_construction.png",
	  "bonus_type": "market_stock",   "rate": 0.05, "desc": "Marketplace restocks more items.",
	  "accepted_keys": ["resource:iron_bar", "resource:copper_ingot", "resource:timber"] },
	{ "id": "bank",      "name": "The Bank of Pho",      "sprite": "res://Assets/business_district/bank_of_pho.png",
	  "bonus_type": "coin_reward",    "rate": 0.04, "desc": "Coin rewards are increased.",
	  "accepted_keys": ["resource:gold_ingot"] },
]

## Points each item is worth toward a shop's level. Scale: the cheapest item a
## shop accepts = 1 point, others = value / cheapest, rounded up. Items not
## listed count 1. Seed Shop points come from SEED_POINTS (by plant name).
const SHOP_POINTS := {
	"flower": { "crop:sunflower": 1, "crop:lavender": 2, "crop:purple_lotus": 2, "crop:pink_clover": 2,
		"crop:cactus_flower": 3, "crop:violink": 3, "crop:zappodills": 3 },
	"farmer": { "crop:beans": 1, "crop:cucumbers": 3, "crop:peppers": 4, "crop:squash": 7, "crop:cauliflower": 15 },
	"smoothie": { "crop:grapes": 1, "crop:pineapple": 2, "crop:watermelon": 2, "fruit:plum": 4,
		"fruit:apple": 10, "fruit:banana": 14, "fruit:coconut": 17 },
	"miners": { "tool:shovel": 1, "tool:magnifying_glass": 15, "tool:scythe": 50 },
	"jewelers": { "polished:blue_stone": 1, "polished:violet_stone": 2, "polished:ruby": 4, "polished:diamond": 7 },
	"carpenter": { "resource:stick": 1, "resource:wood": 2, "resource:timber": 10 },
	"carl": { "resource:timber": 1, "resource:iron_bar": 3, "resource:copper_ingot": 4 },
}
## Seed Shop points: the seed's buy price (GardenData seed_cost), by the seed
## key's plant name (the part after "seed:").
const SEED_POINTS := {
	"beans": 1, "cucumbers": 3, "peppers": 5, "squash": 7, "grapes": 9, "sunflower": 12,
	"cauliflower": 15, "lavender": 15, "pineapple": 18, "purple_lotus": 18, "watermelon": 20,
	"pink_clover": 21, "cactus_flower": 24, "violink": 27, "zappodills": 30,
}
## Points per item BEFORE the points system (timber counted 5 at the Carpenter's
## Shop, everything else 1). Only used to migrate old saves.
const _LEGACY_TIMBER_UNITS := 5

signal business_updated

## ── State (LOCAL, saved to SAVE_PATH) ───────────────────────────
## shop_id -> total deposit POINTS (int). Level is derived, not stored.
var deposits: Dictionary = {}
## shop_id -> number of items deposited (not points). Drives achievements.
var deposit_items: Dictionary = {}
## shop_id -> { item_key -> count } for the management panel's per-item list.
var deposits_by_item: Dictionary = {}
## Which shop occupies each of the 6 slots ("" = empty).
var slots: Array = ["", "", "", "", "", ""]
## Unix time each slot was last (re)assigned (0.0 = never). Drives the 72h lock.
var slot_changed_at: Array = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]


func _ready() -> void:
	load_data()
	## Keep global Luck in sync with Lucky's Lucky Loot (the only luck source).
	apply_luck()
	business_updated.connect(apply_luck)
	## Carpenter's Shop employees: catch up on load, then settle every minute.
	call_deferred("accrue_carpenter_employees")
	var emp_timer := Timer.new()
	emp_timer.wait_time = 60.0
	emp_timer.autostart = true
	emp_timer.timeout.connect(func(): accrue_carpenter_employees())
	add_child(emp_timer)


## ── Catalog helpers ─────────────────────────────────────────────

func get_shop_def(shop_id: String) -> Dictionary:
	for s in SHOPS:
		if s["id"] == shop_id:
			return s
	return {}

## Canonical keys a shop accepts. For seed shops, resolves to every seed:* key.
func accepted_keys_for(shop_id: String) -> Array:
	var def := get_shop_def(shop_id)
	if def.is_empty():
		return []
	if bool(def.get("accepts_all_seeds", false)):
		var keys: Array = []
		for k in ItemKeyRegistry.all_keys():
			if ItemKeyRegistry.category_of(k) == "seed":
				keys.append(k)
		return keys
	return (def.get("accepted_keys", []) as Array).duplicate()


## ── Level math ──────────────────────────────────────────────────

## Total deposit POINTS in a shop (this is what level math uses).
func get_deposit_count(shop_id: String) -> int:
	return int(deposits.get(shop_id, 0))

## Number of items deposited into a shop (not points).
func get_item_count(shop_id: String) -> int:
	return int(deposit_items.get(shop_id, 0))

## Points one `item_key` is worth at `shop_id` (minimum 1).
func points_for(shop_id: String, item_key: String) -> int:
	if shop_id == "seed":
		return int(SEED_POINTS.get(item_key.trim_prefix("seed:"), 1))
	var table: Dictionary = SHOP_POINTS.get(shop_id, {})
	return maxi(1, int(table.get(item_key, 1)))

## Current level 0..15 for a deposit count.
func level_for(count: int) -> int:
	var lvl := 0
	for t in THRESHOLDS:
		if count >= t:
			lvl += 1
		else:
			break
	return lvl

## Convenience: a shop's current level.
func get_level(shop_id: String) -> int:
	return level_for(get_deposit_count(shop_id))

## True once a shop hits the max level (bonus becomes permanent).
func is_maxed(shop_id: String) -> bool:
	return get_level(shop_id) >= MAX_LEVEL

## Progress info toward the next level:
##   { level, is_max, floor, next, into, span, frac }
## floor = threshold of current level (0 at L0), next = threshold of next level,
## into = deposits past floor, span = next-floor, frac = into/span (1.0 at max).
func progress_to_next(shop_id: String) -> Dictionary:
	var count := get_deposit_count(shop_id)
	var lvl := level_for(count)
	if lvl >= MAX_LEVEL:
		return { "level": lvl, "is_max": true, "floor": THRESHOLDS[MAX_LEVEL - 1],
			"next": THRESHOLDS[MAX_LEVEL - 1], "into": 0, "span": 0, "frac": 1.0 }
	var floor_t := 0 if lvl == 0 else THRESHOLDS[lvl - 1]
	var next_t := THRESHOLDS[lvl]
	var into := count - floor_t
	var span := next_t - floor_t
	var frac := 0.0 if span <= 0 else clampf(float(into) / float(span), 0.0, 1.0)
	return { "level": lvl, "is_max": false, "floor": floor_t, "next": next_t,
		"into": into, "span": span, "frac": frac }


## ── Active / slot logic ─────────────────────────────────────────

## A shop's bonus applies if it's assigned to a slot OR it's maxed (permanent,
## even if later unassigned).
func is_bonus_active(shop_id: String) -> bool:
	return is_maxed(shop_id) or _slot_of(shop_id) != -1

## Slot index a shop occupies, or -1.
func _slot_of(shop_id: String) -> int:
	return slots.find(shop_id)

## Number of NON-maxed shops currently occupying slots (these count against the
## 6-slot limit; maxed shops are free).
func active_nonmaxed_count() -> int:
	var n := 0
	for sid in slots:
		if sid != "" and not is_maxed(sid):
			n += 1
	return n

## Effective bonus capacity: base 6 plus one per maxed shop (maxed shops don't
## consume the base slots).
func effective_capacity() -> int:
	var maxed := 0
	for s in SHOPS:
		if is_maxed(s["id"]):
			maxed += 1
	return SLOT_COUNT + maxed

## Seconds remaining on a slot's 72h switch lock (0.0 = free to change).
func slot_cooldown_remaining(slot: int) -> float:
	if slot < 0 or slot >= SLOT_COUNT:
		return 0.0
	var last := float(slot_changed_at[slot])
	if last <= 0.0:
		return 0.0
	var elapsed := TrustedClock.now() - last
	return maxf(0.0, SWITCH_COOLDOWN_SECONDS - elapsed)

func is_slot_locked(slot: int) -> bool:
	return slot_cooldown_remaining(slot) > 0.0

## Assigns `shop_id` to `slot` (or clears it with ""). Returns { ok } or
## { ok=false, error }. Enforces: valid slot, not locked, shop not already in
## another slot, and the 6 non-maxed limit.
##   error codes: bad_slot, slot_locked, unknown_shop, already_assigned,
##                slot_limit_reached
func assign_shop(slot: int, shop_id: String) -> Dictionary:
	if slot < 0 or slot >= SLOT_COUNT:
		return { "ok": false, "error": "bad_slot" }
	if is_slot_locked(slot):
		return { "ok": false, "error": "slot_locked" }

	## Clearing a slot. The 72h lock only applies after PUTTING a shop in, so
	## emptying a slot leaves it free to fill right away (clearing is itself
	## only possible once the placement lock has run out — checked above).
	if shop_id == "":
		if slots[slot] != "":
			slots[slot] = ""
			slot_changed_at[slot] = 0.0
			save_data()
			business_updated.emit()
		return { "ok": true }

	if get_shop_def(shop_id).is_empty():
		return { "ok": false, "error": "unknown_shop" }
	## No duplicates across slots.
	var existing := _slot_of(shop_id)
	if existing != -1 and existing != slot:
		return { "ok": false, "error": "already_assigned" }
	if existing == slot:
		return { "ok": true }  ## no change

	## Enforce the non-maxed active limit. Assigning a non-maxed shop into a slot
	## that currently holds nothing/a maxed shop would add a non-maxed occupant.
	var current := str(slots[slot])
	var current_is_nonmaxed := current != "" and not is_maxed(current)
	var adding_nonmaxed := not is_maxed(shop_id)
	if adding_nonmaxed and not current_is_nonmaxed:
		if active_nonmaxed_count() >= SLOT_COUNT:
			return { "ok": false, "error": "slot_limit_reached" }

	slots[slot] = shop_id
	slot_changed_at[slot] = TrustedClock.now()
	save_data()
	business_updated.emit()
	return { "ok": true }


## ── Deposits (permanent sink) ───────────────────────────────────

## Deposits up to `qty` of `item_key` into `shop_id`. Clamps to what the player
## holds locally, consumes it via the LOCAL market bridge (no coins/XP/tokens),
## and adds the count to the shop's deposit total. Returns { ok, deposited } or
## { ok=false, error }.
##   error codes: unknown_shop, item_not_accepted, invalid_qty, none_on_hand
func deposit(shop_id: String, item_key: String, qty: int) -> Dictionary:
	if get_shop_def(shop_id).is_empty():
		return { "ok": false, "error": "unknown_shop" }
	if not accepted_keys_for(shop_id).has(item_key):
		return { "ok": false, "error": "item_not_accepted" }
	if qty <= 0:
		return { "ok": false, "error": "invalid_qty" }

	## Clamp to what the player actually holds (LOCAL bridge).
	var on_hand := PlayerData.market_count_owned(item_key)
	var amount := mini(qty, on_hand)
	if amount <= 0:
		return { "ok": false, "error": "none_on_hand" }

	## Consume locally (permanent sink — no currency granted).
	if not PlayerData.market_remove_owned(item_key, amount):
		return { "ok": false, "error": "none_on_hand" }

	## Each item adds its points to the shop's level total.
	deposits[shop_id] = get_deposit_count(shop_id) + amount * points_for(shop_id, item_key)
	deposit_items[shop_id] = get_item_count(shop_id) + amount
	## Track the per-item breakdown for the management panel's list.
	var by_item: Dictionary = deposits_by_item.get(shop_id, {})
	by_item[item_key] = int(by_item.get(item_key, 0)) + amount
	deposits_by_item[shop_id] = by_item
	save_data()
	business_updated.emit()
	## Mission tracking: depositing items (Business District category mission).
	if get_node_or_null("/root/MissionBoard") != null:
		MissionBoard.on_business_deposit(amount)
	## Achievements: total deposited + shops maxed.
	if get_node_or_null("/root/Achievements") != null:
		Achievements.record_business_progress()
	return { "ok": true, "deposited": amount }

## Aggregate deposit total for a shop (drives level math).
func get_deposited_total(shop_id: String) -> int:
	return get_deposit_count(shop_id)

## Per-item deposited counts for a shop's management panel:
## { item_key -> count }, only items the player has actually deposited.
func get_deposits_by_item(shop_id: String) -> Dictionary:
	return (deposits_by_item.get(shop_id, {}) as Dictionary).duplicate()


## ── Persistence (LOCAL ONLY) ────────────────────────────────────

func save_data() -> void:
	var config := ConfigFile.new()
	config.set_value("business", "deposits", deposits)
	config.set_value("business", "deposits_by_item", deposits_by_item)
	config.set_value("business", "deposit_items", deposit_items)
	config.set_value("business", "points_version", 1)
	config.set_value("business", "slots", slots)
	config.set_value("business", "slot_changed_at", slot_changed_at)
	config.set_value("business", "lucky_features", lucky_features)
	config.set_value("carpenter", "lock", carpenter_lock)
	config.set_value("carpenter", "employees", carpenter_employees)
	config.set_value("carpenter", "emp_last_ts", carpenter_emp_last_ts)
	config.set_value("carpenter", "emp_carry", carpenter_emp_carry)
	config.set_value("carpenter", "emp_unseen_timber", carpenter_emp_unseen_timber)
	config.save(SAVE_PATH)

func load_data() -> void:
	deposits = {}
	deposit_items = {}
	deposits_by_item = {}
	slots = ["", "", "", "", "", ""]
	slot_changed_at = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	lucky_features.clear()
	carpenter_lock = -1
	carpenter_employees = 0
	carpenter_emp_last_ts = 0.0
	carpenter_emp_carry = 0.0
	carpenter_emp_unseen_timber = 0

	var config := ConfigFile.new()
	if config.load(SAVE_PATH) != OK:
		return  ## fresh player — defaults stand

	var d = config.get_value("business", "deposits", {})
	if d is Dictionary:
		for k in d:
			deposits[str(k)] = int(d[k])

	var di = config.get_value("business", "deposits_by_item", {})
	if di is Dictionary:
		for sid in di:
			var inner = di[sid]
			if inner is Dictionary:
				var m: Dictionary = {}
				for ik in inner:
					m[str(ik)] = int(inner[ik])
				deposits_by_item[str(sid)] = m

	var dit = config.get_value("business", "deposit_items", {})
	if dit is Dictionary:
		for k in dit:
			deposit_items[str(k)] = int(dit[k])

	## Older saves counted every item 1:1 (timber 5 at the Carpenter's Shop).
	## Re-score them with the points system. Nobody loses progress.
	var needs_points_migration := int(config.get_value("business", "points_version", 0)) < 1

	var s = config.get_value("business", "slots", [])
	if s is Array:
		for i in range(mini(s.size(), SLOT_COUNT)):
			slots[i] = str(s[i])

	var t = config.get_value("business", "slot_changed_at", [])
	if t is Array:
		for i in range(mini(t.size(), SLOT_COUNT)):
			slot_changed_at[i] = float(t[i])
	## Older saves locked a slot after EMPTYING it too. An empty slot never
	## carries a lock, so clear any leftover timer.
	for i in range(SLOT_COUNT):
		if str(slots[i]) == "":
			slot_changed_at[i] = 0.0

	carpenter_lock = int(config.get_value("carpenter", "lock", -1))
	carpenter_employees = clampi(int(config.get_value("carpenter", "employees", 0)), 0, CARPENTER_EMPLOYEE_MAX)
	carpenter_emp_last_ts = float(config.get_value("carpenter", "emp_last_ts", 0.0))
	carpenter_emp_carry = float(config.get_value("carpenter", "emp_carry", 0.0))
	carpenter_emp_unseen_timber = int(config.get_value("carpenter", "emp_unseen_timber", 0))

	var lf = config.get_value("business", "lucky_features", [])
	if lf is Array:
		for f in lf:
			var fs := str(f)
			if LUCKY_FEATURES.has(fs) and not lucky_features.has(fs):
				lucky_features.append(fs)

	## Last, so save_data() inside the migration writes the fully loaded state.
	if needs_points_migration:
		_migrate_to_points()


## One-time conversion of pre-points saves. For each shop: points = the tracked
## items re-scored + any "untracked" remainder from before per-item tracking
## existed, and never lower than the old total. The item count becomes the old
## total's item equivalent (tracked items + untracked remainder).
func _migrate_to_points() -> void:
	for s in SHOPS:
		var sid: String = s["id"]
		var old_total := get_deposit_count(sid)
		var by_item: Dictionary = deposits_by_item.get(sid, {})
		var old_tracked := 0
		var new_tracked := 0
		var item_total := 0
		for ik in by_item:
			var n := int(by_item[ik])
			var old_unit := _LEGACY_TIMBER_UNITS if (sid == "carpenter" and ik == "resource:timber") else 1
			old_tracked += n * old_unit
			new_tracked += n * points_for(sid, str(ik))
			item_total += n
		var untracked := maxi(0, old_total - old_tracked)
		if old_total <= 0 and by_item.is_empty():
			continue
		deposits[sid] = maxi(new_tracked + untracked, old_total)
		deposit_items[sid] = item_total + untracked
	save_data()


## ════════════════════════════════════════════════════════════════
## Milestone 2 — Bonus getters
## ════════════════════════════════════════════════════════════════
## Every getter returns a NEUTRAL value (×1.0 multiplier, +0 bonus, luck 1) when
## the relevant shop is not active/maxed, so callers can wire these in safely
## before any shop is unlocked. All LOCAL — no online state touched.

## Effective bonus level for a shop: its deposit level IF its bonus is active
## (assigned to a slot) or maxed (permanent); otherwise 0 (neutral).
func _bonus_level(shop_id: String) -> int:
	if not is_bonus_active(shop_id):
		return 0
	return get_level(shop_id)

## Cumulative fractional bonus for a shop: rate × active level.
## e.g. rate 0.03 at level 5 → 0.15 (a +15% or −15% swing depending on use).
func _bonus_frac(shop_id: String) -> float:
	var def := get_shop_def(shop_id)
	if def.is_empty():
		return 0.0
	return float(def.get("rate", 0.0)) * float(_bonus_level(shop_id))


## ── Sell-price multipliers (increase) ───────────────────────────

## Multiplier for a crop's sell value. All 7 flowers → Flower Shop; the five
## vegetables → Farmer's Stand; grapes/pineapple/watermelon → Smoothie Shop.
## Returns 1.0 when no relevant shop is active.
func crop_sell_multiplier(crop_id: String) -> float:
	var key := "crop:" + crop_id
	var frac := 0.0
	for s in SHOPS:
		if s["bonus_type"] == "crop_sell" or s["bonus_type"] == "fruit_sell":
			if (s.get("accepted_keys", []) as Array).has(key):
				frac += _bonus_frac(s["id"])
	return 1.0 + frac

## Multiplier for a fruit's sell value (ITEM_DEFS fruit id, e.g. "plum",
## "lemon"). Smoothie Shop (plum/apple/banana/coconut) and Lemonaid (lemon).
func fruit_sell_multiplier(fruit_id: String) -> float:
	var key := "fruit:" + fruit_id
	var frac := 0.0
	for s in SHOPS:
		if s["bonus_type"] == "fruit_sell":
			if (s.get("accepted_keys", []) as Array).has(key):
				frac += _bonus_frac(s["id"])
	return 1.0 + frac


## ── Reduction multipliers (make things cheaper/faster) ──────────

## Tool shop price multiplier for a tool id (Miners Source). Reduces price by
## rate×level, floored at 0.5 (−50% max) so prices never go absurd.
func tool_price_multiplier(tool_id: int) -> float:
	var slug: String = ItemKeyRegistry.TOOL_SLUGS.get(tool_id, "")
	if slug == "":
		return 1.0
	var key := "tool:" + slug
	var frac := 0.0
	for s in SHOPS:
		if s["bonus_type"] == "tool_price" and (s.get("accepted_keys", []) as Array).has(key):
			frac += _bonus_frac(s["id"])
	return clampf(1.0 - frac, 0.5, 1.0)

## Saw cut-time multiplier (Jewelers). Reduces by rate×level, floored at 0.5.
## Multiplies with the existing saw_speed prestige multiplicatively.
func saw_speed_multiplier() -> float:
	return clampf(1.0 - _bonus_frac("jewelers"), 0.5, 1.0)

## Orchard growth-time multiplier (Carpenter's Shop). Reduces by rate×level,
## floored at 0.5.
func orchard_growth_multiplier() -> float:
	return clampf(1.0 - _bonus_frac("carpenter"), 0.5, 1.0)


## ── Other multipliers / bonuses ─────────────────────────────────

## Deep-mine find-rate multiplier (The Black Pearl). Increases by rate×level.
func mine_find_multiplier() -> float:
	return 1.0 + _bonus_frac("blackpearl")

## Coin-reward multiplier (The Bank of Pho). Increases by rate×level.
func coin_reward_multiplier() -> float:
	return 1.0 + _bonus_frac("bank")

## Market shop-stock multiplier (Carl's Construction). Increases pool size by
## rate×level.
func market_stock_multiplier() -> float:
	return 1.0 + _bonus_frac("carl")

## Extra harvest units per harvest (Seed Shop). "Plants produce multiple per
## harvest": grows with level as 1 + floor(level/3) extra at higher levels.
## Returns 0 when the Seed Shop isn't active. `plant_type` reserved for future
## per-plant tuning (currently uniform).
func harvest_yield_bonus(_plant_type: int = -1) -> int:
	var lvl := _bonus_level("seed")
	if lvl <= 0:
		return 0
	return 1 + int(lvl / 3)  ## L1-2 → +1, L3-5 → +2, ... L15 → +6


## ── Luck (Lucky's Lucky Loot) ───────────────────────────────────

## Level → luck value. 1 at L0, reaching 20 at L15 with +2 steps spread at
## levels 4, 8, 12 and 15 (deltas otherwise +1).
const LUCK_BY_LEVEL: Array[int] = [
	1, 2, 3, 4, 6, 7, 8, 9, 11, 12, 13, 14, 16, 17, 18, 20,
]  ## index = level 0..15

## The luck value granted by Lucky's Lucky Loot at its ACTIVE level (1 if the
## shop isn't active/maxed).
## ── Lucky's Lucky Loot: prize machines + Play Tokens ────────────
## Machines unlock by Lucky's DEPOSIT level: pick 1 at L1, a 2nd at L5, and the
## 3rd unlocks automatically at L10. They can only be PLAYED while the shop's
## bonus is active (slotted) or maxed. The existing Luck bonus is unaffected.
const LUCKY_FEATURES: Array[String] = ["wheel", "claw", "gumball"]
const LUCKY_PICK_LEVELS: Array[int] = [1, 5, 10]

## Play Tokens per day by ACTIVE Lucky level (index = level, 0 = inactive).
## L1 = 1/day .. L15 = 15/day (one more per level). Server caps at 15 (mig 116).
const PLAY_TOKENS_PER_DAY: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]

## Machines the player picked (L1 and L5 picks). Persisted.
var lucky_features: Array[String] = []

## How many machines the player may have at their current Lucky level (0..3).
func lucky_feature_slots() -> int:
	var lvl := get_level("lucky")
	var n := 0
	for need in LUCKY_PICK_LEVELS:
		if lvl >= need:
			n += 1
	return n

## True once a machine is unlocked (picked, or everything at L10+).
func has_lucky_feature(feature: String) -> bool:
	return get_level("lucky") >= LUCKY_PICK_LEVELS[2] or lucky_features.has(feature)

## Unlocked machines, in LUCKY_FEATURES order.
func lucky_unlocked_features() -> Array[String]:
	var out: Array[String] = []
	for f in LUCKY_FEATURES:
		if has_lucky_feature(f):
			out.append(f)
	return out

## True if the player has an unused pick (below L10, where all 3 unlock).
func can_pick_lucky_feature() -> bool:
	return get_level("lucky") < LUCKY_PICK_LEVELS[2] \
		and lucky_features.size() < lucky_feature_slots()

## Permanently picks a machine. Returns false if no pick is available or it's
## already unlocked.
func pick_lucky_feature(feature: String) -> bool:
	if not LUCKY_FEATURES.has(feature) or has_lucky_feature(feature):
		return false
	if not can_pick_lucky_feature():
		return false
	lucky_features.append(feature)
	save_data()
	business_updated.emit()
	return true

## Machines stay playable once earned, even if Lucky is swapped out of its slot
## (tokens are only EARNED while the shop is active or maxed).
func lucky_machines_usable() -> bool:
	return not lucky_unlocked_features().is_empty()

## Current Play Token rate (0 while the shop isn't active/maxed).
func lucky_tokens_per_day() -> int:
	return PLAY_TOKENS_PER_DAY[clampi(_bonus_level("lucky"), 0, PLAY_TOKENS_PER_DAY.size() - 1)]



## ── Carpenter's Shop: Wood Splitting (Business Extras) ───────────
## Splits EXCESS deposited wood into Timber. The player locks the shop at a
## level; only wood deposited above that level's threshold can be split, so
## splitting never drops the shop below the lock. Works only while the shop is
## slotted, unless it's maxed. Tiers from deposit level:
##   L1 mini-game · L5 employees · L10 5 timber/wood · L15 10 timber/wood.
const CARPENTER_EMPLOYEE_MAX := 10
const CARPENTER_EMPLOYEE_BASE_COST := 50_000_000
const CARPENTER_EMPLOYEE_COST_SCALE := 1.5
const CARPENTER_EMPLOYEE_WOOD_PER_HOUR := 60.0
const CARPENTER_EMPLOYEE_OFFLINE_CAP := 24.0 * 3600.0

## -1 = follow the current level (default lock = "never drop at all").
var carpenter_lock: int = -1
var carpenter_employees: int = 0
var carpenter_emp_last_ts: float = 0.0
var carpenter_emp_carry: float = 0.0
## Timber made by employees since the player last looked (shown + cleared by UI).
var carpenter_emp_unseen_timber: int = 0

signal carpenter_updated

func carpenter_level() -> int:
	return get_level("carpenter")

func carpenter_splitting_unlocked() -> bool:
	return carpenter_level() >= 1

func carpenter_employees_unlocked() -> bool:
	return carpenter_level() >= 5

## Works only while slotted, unless maxed (is_bonus_active covers both).
func carpenter_usable() -> bool:
	return is_bonus_active("carpenter")

## Timber made per wood split (by the player or employees).
func carpenter_timber_per_wood() -> int:
	var lvl := carpenter_level()
	if lvl >= 15: return 10
	if lvl >= 10: return 5
	return 1

## The level the shop is locked at (0 = no lock, use all deposited wood).
func carpenter_lock_level() -> int:
	if carpenter_lock < 0:
		return carpenter_level()
	return clampi(carpenter_lock, 0, carpenter_level())

func set_carpenter_lock_level(lvl: int) -> void:
	carpenter_lock = clampi(lvl, 0, MAX_LEVEL)
	save_data()
	carpenter_updated.emit()

## Wood that can be split right now: deposited wood above the lock threshold.
func carpenter_splittable_wood() -> int:
	var by_item: Dictionary = deposits_by_item.get("carpenter", {})
	var wood := int(by_item.get("resource:wood", 0))
	var lock := carpenter_lock_level()
	var floor_total := 0 if lock <= 0 else THRESHOLDS[lock - 1]
	var excess := get_deposit_count("carpenter") - floor_total
	## Each wood is worth points_for("carpenter", wood) toward the level.
	var per := points_for("carpenter", "resource:wood")
	return maxi(0, mini(wood, excess / per))

## Removes up to `n` splittable wood from the shop's deposits. Returns how many.
func carpenter_take_wood(n: int) -> int:
	var take := mini(n, carpenter_splittable_wood())
	if take <= 0:
		return 0
	deposits["carpenter"] = get_deposit_count("carpenter") - take * points_for("carpenter", "resource:wood")
	deposit_items["carpenter"] = maxi(0, get_item_count("carpenter") - take)
	var by_item: Dictionary = deposits_by_item.get("carpenter", {})
	by_item["resource:wood"] = int(by_item.get("resource:wood", 0)) - take
	if int(by_item["resource:wood"]) <= 0:
		by_item.erase("resource:wood")
	deposits_by_item["carpenter"] = by_item
	save_data()
	return take

func carpenter_employee_cost() -> int:
	return int(CARPENTER_EMPLOYEE_BASE_COST * pow(CARPENTER_EMPLOYEE_COST_SCALE, carpenter_employees))

## Hires one employee for coins. Returns { ok } or { ok=false, message }.
func hire_carpenter_employee() -> Dictionary:
	if not carpenter_employees_unlocked():
		return {"ok": false, "message": "Employees unlock at Carpenter's Shop Level 5."}
	if carpenter_employees >= CARPENTER_EMPLOYEE_MAX:
		return {"ok": false, "message": "You already have the most employees."}
	var cost := carpenter_employee_cost()
	if PlayerData.coins < cost:
		return {"ok": false, "message": "Not enough coins."}
	accrue_carpenter_employees()   ## settle work so far at the old crew size
	PlayerData.coins -= cost
	carpenter_employees += 1
	if carpenter_emp_last_ts <= 0.0:
		carpenter_emp_last_ts = TrustedClock.now()
	save_data()
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	carpenter_updated.emit()
	return {"ok": true}

## Employees split wood over the time since the last accrual (offline capped at
## 24h). They only work while the shop is usable and at Level 5+; time when they
## can't work is skipped, not banked. Each wood becomes timber at the shop's
## current per-wood rate. Returns the timber produced.
func accrue_carpenter_employees() -> int:
	var now := TrustedClock.now()
	if carpenter_employees <= 0 or not carpenter_usable() or not carpenter_employees_unlocked() \
			or carpenter_emp_last_ts <= 0.0 or carpenter_emp_last_ts > now:
		carpenter_emp_last_ts = now
		return 0
	var elapsed := minf(now - carpenter_emp_last_ts, CARPENTER_EMPLOYEE_OFFLINE_CAP)
	carpenter_emp_last_ts = now
	var work := carpenter_emp_carry + float(carpenter_employees) * CARPENTER_EMPLOYEE_WOOD_PER_HOUR * elapsed / 3600.0
	var whole := int(floor(work))
	carpenter_emp_carry = work - float(whole)
	if whole <= 0:
		save_data()
		return 0
	var cut := carpenter_take_wood(whole)
	if cut < whole:
		carpenter_emp_carry = 0.0   ## ran out of wood: don't bank the leftover
	var timber := cut * carpenter_timber_per_wood()
	if timber > 0:
		PlayerData.add_item("timber", timber)
		carpenter_emp_unseen_timber += timber
	save_data()
	if cut > 0:
		business_updated.emit()
		carpenter_updated.emit()
	return timber


## ── The Bank of Pho: Investments (Business Extras) ───────────────
## Tiers come from the Bank's DEPOSIT level (permanent). Investing and claiming
## need the Bank active (slotted) or maxed; running investments keep maturing
## when it isn't. Token rules are mirrored server-side (migration 118).
const BANK_TERMS: Array[int] = [1, 3, 6]                      ## months
const BANK_TERM_BONUS := {1: 1.0, 3: 1.1, 6: 1.25}
const BANK_MONTH_SECONDS := 30.0 * 86400.0

## Bank tier index for its level: 0 = locked, 1 = L1+, 2 = L5+, 3 = L10+, 4 = L15.
func _bank_tier() -> int:
	var lvl := get_level("bank")
	if lvl >= 15: return 4
	if lvl >= 10: return 3
	if lvl >= 5: return 2
	if lvl >= 1: return 1
	return 0

func bank_investments_unlocked() -> bool:
	return _bank_tier() >= 1

func bank_tokens_unlocked() -> bool:
	return _bank_tier() >= 2

## Coin + token investments running at once (combined).
func bank_max_investments() -> int:
	return [0, 1, 3, 5, 12][_bank_tier()]

func bank_coin_cap() -> int:
	return [0, 100_000_000, 1_000_000_000, 100_000_000_000, 1_000_000_000_000][_bank_tier()]

func bank_token_cap() -> int:
	return [0, 0, 100_000, 100_000_000, 1_000_000_000][_bank_tier()]

## Investing / claiming requires the Bank active or maxed.
func bank_usable() -> bool:
	return is_bonus_active("bank")

## Monthly interest % : 0.02 floor + luck ramp (0.0..2.0 in 0.1 steps over
## luck 1..20) + bank level bonus (+0.5 at L10, +1.0 at L15).
func bank_monthly_rate(luck: int = -1) -> float:
	if luck < 0:
		luck = Luck.get_luck() if get_node_or_null("/root/Luck") != null else 1
	var l := clampi(luck, 1, 20)
	var luck_part := roundf(float(l - 1) / 19.0 * 20.0) / 10.0
	var tier := _bank_tier()
	var level_part := 1.0 if tier >= 4 else (0.5 if tier >= 3 else 0.0)
	return 0.02 + luck_part + level_part

## Whole-term % for a term (monthly rate × months × term bonus).
func bank_total_rate(months: int, luck: int = -1) -> float:
	return bank_monthly_rate(luck) * float(months) * float(BANK_TERM_BONUS.get(months, 1.0))

## Payout (principal + interest) for an amount over a term.
func bank_payout(amount: int, months: int, luck: int = -1) -> int:
	return amount + int(floor(float(amount) * bank_total_rate(months, luck) / 100.0))


func current_luck() -> int:
	var lvl := _bonus_level("lucky")
	lvl = clampi(lvl, 0, MAX_LEVEL)
	return LUCK_BY_LEVEL[lvl]

## Pushes the current luck value into the global Luck autoload. Lucky's Lucky
## Loot is the ONLY source of luck, so this fully defines it.
func apply_luck() -> void:
	if get_node_or_null("/root/Luck") != null:
		Luck.set_luck(current_luck())


## ── Valentine's Valor (uplifting notifications) ─────────────────

## One message unlocked per active level (up to 15). Surfaced by the
## notification system (wired in Milestone 4).
const VALENTINE_MESSAGES: Array[String] = [
	"Slow and steady always wins the race, and today, you are moving at the exact right pace.",
	"Take a deep breath, hang onto your favorite branch, and let the rest of the world rush by without you.",
	"There is no rush to bloom; even the slowest creatures eventually reach the highest canopy.",
	"Give yourself permission to pause today. Rest is not falling behind, it is simply catching your breath.",
	"You do not have to move mountains today; just holding your ground is a victory.",
	"Embrace the quiet moments, because the best views in the forest are reserved for those who take their time.",
	"Slowing down doesn't mean stopping; it means you are paying attention to the beauty along the way.",
	"Let your worries hang loose below you, completely out of reach.",
	"Your gentle energy is a soothing balm to a world that is always in a hurry.",
	"There is profound strength in stillness, and you carry it effortlessly.",
	"Take things one branch at a time, trusting that you will get precisely where you need to be.",
	"Wrap yourself in a cozy blanket of patience; you are doing wonderfully just as you are.",
	"A peaceful heart is your superpower, and nobody can rush your inner calm.",
	"Rest as deeply as you need to, knowing tomorrow's trees will still be right where you left them.",
	"You are exactly where you belong, moving through life with a grace all your own.",
]

## Messages unlocked so far (empty if The Valentine's Valor isn't active). One
## message per active level, capped at the 15 available.
func active_valentine_messages() -> Array:
	var lvl := _bonus_level("valentine")
	if lvl <= 0:
		return []
	return VALENTINE_MESSAGES.slice(0, mini(lvl, VALENTINE_MESSAGES.size()))
