extends Node

## Autoload: Population — Houses (Carl's Construction extra) and hired Farmers
## (Farmer's Stand extra).
##
## POPULATION = how many workers your houses have room for. Every prospector and
## every hired farmer uses 1. Shown as "used / capacity" (e.g. 11/50) on the
## home screen and the Crowd profile.
##
## Houses: 5 types, unlocked by Carl's Construction level (1/4/7/10/13). Each
## costs the same amount of timber, iron bars, copper ingots, gold ingots and
## sticks. Building needs Carl's slotted (or maxed); houses you've built keep
## their population for good.
##
## Farmers: Farmer's Stand level N gives N farmer slots. Each farmer grows one
## crop you've unlocked into a stockpile, which you buy from at half the crop's
## base sell value (no bonuses). Rate per farmer = 1 crop per that crop's grow
## time (with your growth bonuses) at L1, rising evenly to 50 at L15. Hiring,
## changing crops and production all need the Farmer's Stand slotted (or
## maxed). Offline production is capped at 24 hours.
##
## Existing players who already own more prospectors than their capacity get
## free houses once (biggest first) so they keep them.

const SAVE_PATH := "user://population_save.cfg"
const CARL_ID := "carl"
const FARM_ID := "farmer"

const HOUSE_NAMES: Array[String] = ["Shack", "Double Wide", "Standard House", "Fancy House", "Bunker"]
const HOUSE_POP: Array[int] = [1, 5, 10, 25, 50]
const HOUSE_UNLOCK: Array[int] = [1, 4, 7, 10, 13]
const HOUSE_COST: Array[int] = [1_000, 5_000, 10_000, 20_000, 35_000]   ## of EACH material
const HOUSE_MATERIALS: Array[String] = ["timber", "iron_bar", "copper_ingot", "gold_ingot", "stick"]
const HOUSE_ICONS: Array[String] = ["🛖", "🏚", "🏠", "🏡", "🏰"]

const FARMER_MIN_RATE := 1.0    ## crops per grow time at Farmer's Stand L1
const FARMER_MAX_RATE := 50.0   ## ... at L15
const FARMER_OFFLINE_CAP := 86400.0

signal population_changed

var houses: Array[int] = [0, 0, 0, 0, 0]
## Hired farmers: [{ "crop": crop_id, "carry": float }]
var farmers: Array = []
## Farm stockpile waiting to be bought: crop_id -> count.
var farm_stock: Dictionary = {}
var farm_last_ts: float = 0.0
var grandfathered := false
## One-time check: every player gets 1 Standard House if they have none.
var starter_house_checked := false

const STARTER_HOUSE_TIER := 2   ## Standard House


func _ready() -> void:
	load_data()
	call_deferred("_grandfather_prospectors")
	call_deferred("_grant_starter_house")
	call_deferred("accrue_farmers")
	var t := Timer.new()
	t.wait_time = 60.0
	t.autostart = true
	t.timeout.connect(func(): accrue_farmers())
	add_child(t)


## ── Population ───────────────────────────────────────────────────

func capacity() -> int:
	var n := 0
	for i in range(HOUSE_POP.size()):
		n += houses[i] * HOUSE_POP[i]
	return n

func prospector_count() -> int:
	var n := 0
	for gt in PlayerData.prospectors:
		n += int(PlayerData.prospectors[gt])
	return n

func used() -> int:
	return prospector_count() + farmers.size()

func free_space() -> int:
	return maxi(0, capacity() - used())

func display_text() -> String:
	return "%s/%s" % [PlayerData.format_number(used()), PlayerData.format_number(capacity())]


## ── Houses (Carl's Construction) ─────────────────────────────────

func carl_level() -> int:
	return Business.district.get_level(CARL_ID)

func house_unlocked(tier: int) -> bool:
	return tier >= 0 and tier < HOUSE_NAMES.size() and carl_level() >= HOUSE_UNLOCK[tier]

func can_build_now() -> bool:
	return carl_level() >= 1 and Business.district.is_bonus_active(CARL_ID)

## How many of `tier` you can afford with your materials right now.
func max_affordable(tier: int) -> int:
	var n := 1 << 30
	for m in HOUSE_MATERIALS:
		n = mini(n, PlayerData.get_item_count(m) / HOUSE_COST[tier])
	return n

func material_name(m: String) -> String:
	return ItemKeyRegistry.display_name(ItemKeyRegistry.resource_key(m))

## Builds `qty` houses of `tier`. Returns { ok } or { ok=false, message }.
func build_house(tier: int, qty: int = 1) -> Dictionary:
	if tier < 0 or tier >= HOUSE_NAMES.size() or qty <= 0:
		return {"ok": false, "message": "Pick a house."}
	if not house_unlocked(tier):
		return {"ok": false, "message": "%s unlocks at Carl's Construction Level %d." % [HOUSE_NAMES[tier], HOUSE_UNLOCK[tier]]}
	if not Business.district.is_bonus_active(CARL_ID):
		return {"ok": false, "message": "Put Carl's Construction in a district slot (or max it) to build."}
	var need := HOUSE_COST[tier] * qty
	for m in HOUSE_MATERIALS:
		if PlayerData.get_item_count(m) < need:
			return {"ok": false, "message": "You need %s %s (you have %s)." % [PlayerData.format_number(need),
				material_name(m), PlayerData.format_number(PlayerData.get_item_count(m))]}
	for m in HOUSE_MATERIALS:
		PlayerData.fruits[m] = PlayerData.get_item_count(m) - need
		if int(PlayerData.fruits[m]) <= 0:
			PlayerData.fruits.erase(m)
	houses[tier] += qty
	save_data()
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	population_changed.emit()
	return {"ok": true}


## ── Trading houses (Online Market / trades) ──────────────────────
## Item keys are house:1..5 (tier + 1), so players below Level 25 can buy homes
## for their prospectors. Only EMPTY houses can leave: selling never drops your
## room below the prospectors + farmers you already have.

const HOUSE_CAT := "house"

func house_key(tier: int) -> String:
	return "%s:%d" % [HOUSE_CAT, tier + 1]

func is_valid_house_id(id: String) -> bool:
	return id.is_valid_int() and int(id) >= 1 and int(id) <= HOUSE_NAMES.size()

## Tier (0..4) for a key id "1".."5", or -1.
func tier_from_id(id: String) -> int:
	return int(id) - 1 if is_valid_house_id(id) else -1

## How many houses of `tier` are empty enough to sell or trade away.
func sellable_houses(tier: int) -> int:
	if tier < 0 or tier >= HOUSE_POP.size():
		return 0
	return mini(houses[tier], free_space() / HOUSE_POP[tier])

## Base coin value of one house: what its materials sell for.
func house_value(tier: int) -> int:
	if tier < 0 or tier >= HOUSE_COST.size():
		return 0
	var per := 0
	for m in HOUSE_MATERIALS:
		per += int(PlayerData.get_resource_def(m).get("sell_price", 0))
	return per * HOUSE_COST[tier]

## Removes `qty` empty houses (listing / trade offer). False if not enough empty.
func remove_houses(tier: int, qty: int) -> bool:
	if qty <= 0 or sellable_houses(tier) < qty:
		return false
	houses[tier] -= qty
	save_data()
	population_changed.emit()
	return true

## Adds `qty` houses (bought / returned from escrow). Works at any level.
func add_houses(tier: int, qty: int) -> bool:
	if qty <= 0 or tier < 0 or tier >= houses.size():
		return false
	houses[tier] += qty
	save_data()
	population_changed.emit()
	return true


## ── Farmers (Farmer's Stand) ─────────────────────────────────────

func farm_level() -> int:
	return Business.district.get_level(FARM_ID)

func farmer_slots() -> int:
	return clampi(farm_level(), 0, Business.district.MAX_LEVEL)

## Hiring, changing crops and production all need the shop slotted (or maxed).
func farm_active() -> bool:
	return farm_level() >= 1 and Business.district.is_bonus_active(FARM_ID)

## Crops per grow time for each farmer: 1 at L1 up to 50 at L15.
func farmer_rate() -> float:
	var lvl := farm_level()
	if lvl <= 0:
		return 0.0
	return FARMER_MIN_RATE + float(lvl - 1) * (FARMER_MAX_RATE - FARMER_MIN_RATE) / float(Business.district.MAX_LEVEL - 1)

func crop_plant_type(crop_id: String) -> int:
	return int(PlayerData.get_crop_def(crop_id).get("plant_type", -1))

## Grow time (seconds) for a crop, with your growth bonuses.
func grow_time(crop_id: String) -> float:
	var pt := crop_plant_type(crop_id)
	if pt < 0:
		return 0.0
	return World.garden.get_effective_harvest_time(pt)

## Crops a farmer of `crop_id` makes per hour right now.
func crops_per_hour(crop_id: String) -> float:
	var gt := grow_time(crop_id)
	return 0.0 if gt <= 0.0 else farmer_rate() * 3600.0 / gt

## Crops a farmer can grow: every crop whose seed you've unlocked.
func hireable_crops() -> Array[String]:
	var out: Array[String] = []
	for c in PlayerData.CROP_DEFS:
		if World.garden.is_plant_unlocked(int(c["plant_type"])):
			out.append(str(c["id"]))
	return out

## Coins per crop bought from the farmers: half the base sell value, rounded up.
func buy_price(crop_id: String) -> int:
	return int(ceil(float(PlayerData.get_crop_def(crop_id).get("base_price", 0)) / 2.0))

func stock(crop_id: String) -> int:
	return int(farm_stock.get(crop_id, 0))

func hire_farmer(crop_id: String) -> Dictionary:
	if not farm_active():
		return {"ok": false, "message": "Put the Farmer's Stand in a district slot (or max it) to hire farmers."}
	if farmers.size() >= farmer_slots():
		return {"ok": false, "message": "All %d farmer slots are full. Each Farmer's Stand level adds one." % farmer_slots()}
	if free_space() <= 0:
		return {"ok": false, "message": "No room: your population is full (%s). Build more houses at Carl's Construction." % display_text()}
	if not hireable_crops().has(crop_id):
		return {"ok": false, "message": "Pick a crop you've unlocked."}
	accrue_farmers()
	farmers.append({"crop": crop_id, "carry": 0.0})
	if farm_last_ts <= 0.0:
		farm_last_ts = TrustedClock.now()
	save_data()
	population_changed.emit()
	return {"ok": true}

func set_farmer_crop(index: int, crop_id: String) -> Dictionary:
	if index < 0 or index >= farmers.size():
		return {"ok": false, "message": "No such farmer."}
	if not farm_active():
		return {"ok": false, "message": "Put the Farmer's Stand in a district slot (or max it) to change crops."}
	if not hireable_crops().has(crop_id):
		return {"ok": false, "message": "Pick a crop you've unlocked."}
	accrue_farmers()
	farmers[index] = {"crop": crop_id, "carry": 0.0}
	save_data()
	population_changed.emit()
	return {"ok": true}

## Lets a farmer go (frees 1 population). Allowed any time.
func dismiss_farmer(index: int) -> void:
	if index < 0 or index >= farmers.size():
		return
	accrue_farmers()
	farmers.remove_at(index)
	save_data()
	population_changed.emit()

## Farmers grow crops over the time since the last accrual (offline capped at
## 24h). Time while the Farmer's Stand isn't active is skipped, not banked.
func accrue_farmers() -> void:
	var now := TrustedClock.now()
	if farmers.is_empty() or farm_last_ts <= 0.0 or farm_last_ts > now or not farm_active():
		farm_last_ts = now
		return
	var elapsed := minf(now - farm_last_ts, FARMER_OFFLINE_CAP)
	farm_last_ts = now
	var rate := farmer_rate()
	var made := false
	for f in farmers:
		var cid := str(f.get("crop", ""))
		var gt := grow_time(cid)
		if gt <= 0.0:
			continue
		var work := float(f.get("carry", 0.0)) + rate * elapsed / gt
		var whole := int(floor(work))
		f["carry"] = work - float(whole)
		if whole > 0:
			farm_stock[cid] = stock(cid) + whole
			made = true
	save_data()
	if made:
		population_changed.emit()

## Buys `qty` of a crop from the farm stockpile. Returns { ok, bought } or
## { ok=false, message }.
func buy_stock(crop_id: String, qty: int) -> Dictionary:
	accrue_farmers()
	qty = mini(qty, stock(crop_id))
	if qty <= 0:
		return {"ok": false, "message": "Nothing to buy."}
	var cost := buy_price(crop_id) * qty
	if PlayerData.coins < cost:
		qty = PlayerData.coins / maxi(1, buy_price(crop_id))
		if qty <= 0:
			return {"ok": false, "message": "Not enough coins."}
		cost = buy_price(crop_id) * qty
	PlayerData.coins -= cost
	farm_stock[crop_id] = stock(crop_id) - qty
	if int(farm_stock[crop_id]) <= 0:
		farm_stock.erase(crop_id)
	save_data()
	PlayerData.add_crop(crop_id, qty)   ## saves + emits
	population_changed.emit()
	return {"ok": true, "bought": qty, "cost": cost}


## ── Existing players: free houses for prospectors they already own ──

func _grandfather_prospectors() -> void:
	if grandfathered:
		return
	grandfathered = true
	var deficit := used() - capacity()
	var given: Array[String] = []
	if deficit > 0:
		for tier in range(HOUSE_POP.size() - 1, -1, -1):
			var n := deficit / HOUSE_POP[tier]
			if n > 0:
				houses[tier] += n
				deficit -= n * HOUSE_POP[tier]
				given.append("%d × %s" % [n, HOUSE_NAMES[tier]])
	save_data()
	if not given.is_empty():
		population_changed.emit()
		if get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("🏠 Free housing",
				"Prospectors now need homes. You've been given %s so you keep every prospector you own. Population: %s." % [
					", ".join(given), display_text()])


## ── Starter house: one-time check for every player ──────────────
## Runs once per save (new and existing players). If the player has no
## Standard House, grants one. Runs after _grandfather_prospectors so that
## grant is unchanged.

func _grant_starter_house() -> void:
	if starter_house_checked:
		return
	starter_house_checked = true
	var granted := houses[STARTER_HOUSE_TIER] <= 0
	if granted:
		houses[STARTER_HOUSE_TIER] += 1
	save_data()
	if granted:
		population_changed.emit()
		if get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("%s Free house" % HOUSE_ICONS[STARTER_HOUSE_TIER],
				"You've been given 1 × %s. Population: %s." % [
					HOUSE_NAMES[STARTER_HOUSE_TIER], display_text()])


## ── Save / load ──────────────────────────────────────────────────

func save_data() -> void:
	var c := ConfigFile.new()
	c.set_value("population", "houses", houses)
	c.set_value("population", "farmers", farmers)
	c.set_value("population", "farm_stock", farm_stock)
	c.set_value("population", "farm_last_ts", farm_last_ts)
	c.set_value("population", "grandfathered", grandfathered)
	c.set_value("population", "starter_house_checked", starter_house_checked)
	c.save(SAVE_PATH)

func load_data() -> void:
	houses = [0, 0, 0, 0, 0]
	farmers = []
	farm_stock = {}
	farm_last_ts = 0.0
	grandfathered = false
	starter_house_checked = false
	var c := ConfigFile.new()
	if c.load(SAVE_PATH) != OK:
		return
	var h = c.get_value("population", "houses", [])
	if h is Array:
		for i in range(mini(h.size(), houses.size())):
			houses[i] = maxi(0, int(h[i]))
	var f = c.get_value("population", "farmers", [])
	if f is Array:
		for e in f:
			if e is Dictionary and not PlayerData.get_crop_def(str(e.get("crop", ""))).is_empty():
				farmers.append({"crop": str(e["crop"]), "carry": clampf(float(e.get("carry", 0.0)), 0.0, 1.0)})
	var s = c.get_value("population", "farm_stock", {})
	if s is Dictionary:
		for k in s:
			if int(s[k]) > 0 and not PlayerData.get_crop_def(str(k)).is_empty():
				farm_stock[str(k)] = int(s[k])
	farm_last_ts = float(c.get_value("population", "farm_last_ts", 0.0))
	grandfathered = bool(c.get_value("population", "grandfathered", false))
	starter_house_checked = bool(c.get_value("population", "starter_house_checked", false))
