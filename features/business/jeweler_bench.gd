class_name JewelerBench
extends RefCounted
## Jewelers extra: the Jeweler's Bench — craft jewelry (and horseshoes) yourself
## from the same recipes the guilds use (PlayerData.ITEM_DEFS "recipe" +
## "craft_minutes"). Crafted pieces are identical to guild-made ones, so they
## stack, sell, trade and count toward jewelry bonuses the same way.
##
## Each craft is a JOB of `qty` pieces running in one crafting slot; pieces
## finish one after another (per-piece time). Ingredients are taken when the job
## starts. Starting needs the Jewelers slotted (or maxed); running jobs keep
## going either way, offline too. State: PlayerData.jeweler_jobs (saved).
##
## Jewelers level perks:
##   Unlocks: L1 Gold Ring + both Horseshoes · L3 Blue Stone Necklace, Pink Stone
##            Ring · L5 Violet Stone Ring · L7 Black Pearl Ring · L9 Emerald
##            Necklace · L11 Ruby Ring · L13 Diamond Ring
##   Slots:   1 · L4 2 · L8 3 · L12 4 · L15 6
##   Speed:   −3% craft time per level (−45% at L15)
##   Recipes: −10% ingredients at L10, −20% at L15 (rounded up)
##   Lucky extra (free 2nd piece): 5% L6 · 10% L11 · 15% L15

const SHOP_ID := "jewelers"

const UNLOCK_LEVEL := {
	"gold_ring": 1, "copper_horseshoe": 1, "iron_horseshoe": 1,
	"blue_stone_necklace": 3, "pink_stone_necklace": 3,
	"violet_stone_ring": 5,
	"black_pearl_necklace": 7,
	"emerald_necklace": 9,
	"ruby_ring": 11,
	"diamond_ring": 13,
}


## ── Level perks ─────────────────────────────────────────────────

static func level() -> int:
	return Business.district.get_level(SHOP_ID)

static func unlocked() -> bool:
	return level() >= 1

static func can_start_now() -> bool:
	return unlocked() and Business.district.is_bonus_active(SHOP_ID)

static func slots(lvl: int = -1) -> int:
	if lvl < 0: lvl = level()
	if lvl >= 15: return 6
	if lvl >= 12: return 4
	if lvl >= 8: return 3
	if lvl >= 4: return 2
	return 1 if lvl >= 1 else 0

static func time_mult(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	return 1.0 - 0.03 * float(clampi(lvl, 0, 15))

static func ingredient_mult(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	if lvl >= 15: return 0.8
	if lvl >= 10: return 0.9
	return 1.0

static func extra_chance(lvl: int = -1) -> float:
	if lvl < 0: lvl = level()
	if lvl >= 15: return 0.15
	if lvl >= 11: return 0.10
	if lvl >= 6: return 0.05
	return 0.0


## ── Pieces ──────────────────────────────────────────────────────

## Every craftable piece, in unlock order.
static func piece_ids() -> Array[String]:
	var out: Array[String] = []
	for id in UNLOCK_LEVEL:
		if not def(str(id)).is_empty():
			out.append(str(id))
	out.sort_custom(func(a, b): return int(UNLOCK_LEVEL[a]) < int(UNLOCK_LEVEL[b]))
	return out

static func def(id: String) -> Dictionary:
	for d in PlayerData.ITEM_DEFS:
		if str(d.get("id", "")) == id and d.has("recipe"):
			return d
	return {}

static func piece_unlocked(id: String) -> bool:
	return level() >= int(UNLOCK_LEVEL.get(id, 99))

static func piece_name(id: String) -> String:
	return str(def(id).get("name", id))

## Ingredients for ONE piece at the current level: { item_key: qty }.
static func ingredients(id: String) -> Dictionary:
	var out: Dictionary = {}
	var r = def(id).get("recipe", {})
	if r is Dictionary:
		for k in r:
			out[str(k)] = maxi(1, int(ceil(float(r[k]) * ingredient_mult())))
	return out

## Seconds per piece at the current level.
static func piece_seconds(id: String) -> float:
	return maxf(1.0, float(def(id).get("craft_minutes", 10)) * 60.0 * time_mult())

## How many you can afford right now.
static func max_affordable(id: String) -> int:
	var n := 1 << 30
	var ing := ingredients(id)
	if ing.is_empty():
		return 0
	for k in ing:
		n = mini(n, PlayerData.market_count_owned(str(k)) / int(ing[k]))
	return n


## ── Jobs ────────────────────────────────────────────────────────
## PlayerData.jeweler_jobs: [{ "id", "qty", "done" (collected), "secs" (per
## piece, locked at start), "start" (unix) }]

static func jobs() -> Array:
	return PlayerData.jeweler_jobs

static func free_slots() -> int:
	return maxi(0, slots() - jobs().size())

## Pieces of a job finished so far (collected or not).
static func job_finished(j: Dictionary) -> int:
	var secs := maxf(1.0, float(j.get("secs", 60.0)))
	var n := int(floor((TrustedClock.now() - float(j.get("start", 0.0))) / secs))
	return clampi(n, 0, int(j.get("qty", 0)))

static func job_ready(j: Dictionary) -> int:
	return maxi(0, job_finished(j) - int(j.get("done", 0)))

## Seconds until the job's next piece (0 if the job is complete).
static func job_next_in(j: Dictionary) -> float:
	var fin := job_finished(j)
	if fin >= int(j.get("qty", 0)):
		return 0.0
	var secs := float(j.get("secs", 60.0))
	return maxf(0.0, float(j.get("start", 0.0)) + secs * float(fin + 1) - TrustedClock.now())

static func ready_total() -> int:
	var n := 0
	for j in jobs():
		n += job_ready(j)
	return n

## Starts a job: takes ingredients now. Returns { ok } or { ok=false, message }.
static func start_job(id: String, qty: int) -> Dictionary:
	if not unlocked():
		return {"ok": false, "message": "The Jeweler's Bench opens at Jewelers Level 1."}
	if not Business.district.is_bonus_active(SHOP_ID):
		return {"ok": false, "message": "Put the Jewelers in a district slot (or max it) to start crafting."}
	if def(id).is_empty():
		return {"ok": false, "message": "Pick a piece."}
	if not piece_unlocked(id):
		return {"ok": false, "message": "%s unlocks at Jewelers Level %d." % [piece_name(id), int(UNLOCK_LEVEL.get(id, 99))]}
	if free_slots() <= 0:
		return {"ok": false, "message": "All %d crafting slots are busy." % slots()}
	if qty <= 0:
		return {"ok": false, "message": "Pick an amount."}
	if max_affordable(id) < qty:
		return {"ok": false, "message": "Not enough materials for %d × %s." % [qty, piece_name(id)]}
	var ing := ingredients(id)
	for k in ing:
		if not PlayerData.market_remove_owned(str(k), int(ing[k]) * qty):
			return {"ok": false, "message": "Couldn't take the materials. Try again."}
	PlayerData.jeweler_jobs.append({"id": id, "qty": qty, "done": 0,
		"secs": piece_seconds(id), "start": TrustedClock.now()})
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	return {"ok": true}

## Collects every finished piece (with the lucky-extra roll per piece).
## Removes completed jobs. Returns { made, extra } totals.
static func collect_all() -> Dictionary:
	var made := 0
	var extra := 0
	var chance := extra_chance()
	var keep: Array = []
	for j in jobs():
		var r := job_ready(j)
		if r > 0:
			var bonus := 0
			for _i in range(r):
				if chance > 0.0 and randf() < chance:
					bonus += 1
			PlayerData.market_add_owned("item:" + str(j["id"]), r + bonus)
			j["done"] = int(j.get("done", 0)) + r
			made += r
			extra += bonus
		if int(j.get("done", 0)) < int(j.get("qty", 0)):
			keep.append(j)
	PlayerData.jeweler_jobs = keep
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	return {"made": made, "extra": extra}
