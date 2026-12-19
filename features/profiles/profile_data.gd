extends Node
## Player Profiles ("The Crowd") — autoload `Profiles`.
##
## Local state (saved): which profile sections are shown to the crowd, and which
## (up to 3) horses are on the profile stable. Everything else is computed live.
## publish() uploads a SNAPSHOT to the server (migration 120); hidden sections
## are left out of the upload entirely, so they never reach the server. The
## player always sees every section of their own profile.

const SAVE_PATH := "user://profile_save.cfg"
const PUBLISH_MIN_INTERVAL := 300.0        ## seconds between automatic uploads
const MAX_STABLE_HORSES := 3

## Section ids in display order -> label. Name is always shown.
const SECTIONS := [
	["discord_badges", "Discord Badges"],
	["level", "Level"],
	["lifetime_xp", "Lifetime XP"],
	["net_worth", "Net Worth"],
	["population", "Population"],
	["stable", "Stable"],
	["gallery", "Display Gallery"],
	["bouquets", "Bouquets"],
	["pets", "Pet Gallery"],
	["high_scores", "High Scores"],
	["achievements", "Achievements"],
]

## Sort options for the crowd list: [server id, label].
const SORTS := [
	["recent", "Recently active"],
	["net_worth", "Net worth"],
	["level", "Level"],
	["name", "Name"],
]

signal profile_changed

var visible_sections: Dictionary = {}     ## section id -> bool (default true)
var stable_horse_ids: Array[String] = []  ## horses shown on the profile stable
var _last_publish: float = 0.0
var _publishing := false


func _ready() -> void:
	load_data()
	var t := Timer.new()
	t.wait_time = PUBLISH_MIN_INTERVAL
	t.autostart = true
	t.timeout.connect(func(): publish())
	add_child(t)


## ── Sections ─────────────────────────────────────────────────────

func is_section_visible(id: String) -> bool:
	return bool(visible_sections.get(id, true))

func set_section_visible(id: String, on: bool) -> void:
	visible_sections[id] = on
	save_data()
	profile_changed.emit()
	publish(true)


## ── Profile stable ───────────────────────────────────────────────

## Horses currently picked for the profile stable that the player still owns.
func stable_horses() -> Array:
	var out: Array = []
	if get_node_or_null("/root/World") == null:
		return out
	for id in stable_horse_ids:
		var h: Dictionary = World.horse_racing.horse_by_id(id)
		if not h.is_empty():
			out.append(h)
	return out

func is_on_stable(horse_id: String) -> bool:
	return stable_horse_ids.has(horse_id)

## Adds/removes a horse. Returns "" or an error message.
func toggle_stable_horse(horse_id: String) -> String:
	if stable_horse_ids.has(horse_id):
		stable_horse_ids.erase(horse_id)
	else:
		## Drop horses that were sold since they were picked.
		_prune_stable()
		if stable_horse_ids.size() >= MAX_STABLE_HORSES:
			return "Your profile stable holds %d horses. Remove one first." % MAX_STABLE_HORSES
		stable_horse_ids.append(horse_id)
	save_data()
	profile_changed.emit()
	return ""

func _prune_stable() -> void:
	if get_node_or_null("/root/World") == null or World.horse_racing.horses.is_empty():
		return  ## horses not loaded yet: keep the picks
	var keep: Array[String] = []
	for id in stable_horse_ids:
		if not World.horse_racing.horse_by_id(id).is_empty():
			keep.append(id)
	stable_horse_ids = keep


## ── Values / net worth ───────────────────────────────────────────

## Base COIN value of ONE unit of an item key, with no bonuses applied (no
## prestige, jewelry, business or guild multipliers). Used for net worth and
## for valuing trades.
func base_value(key: String) -> int:
	var parts := ItemKeyRegistry.split_key(key)
	var cat: String = parts[0]
	var id: String = parts[1]
	match cat:
		"gem":
			for d in PlayerData.PROSPECTOR_GEM_ORDER:
				if str(d["gem_type"]) == id:
					return int(d["value"])
		"polished":
			for d in PlayerData.PROSPECTOR_GEM_ORDER:
				if str(d["gem_type"]) == id:
					return int(d["value"]) * PlayerData.POLISHED_VALUE_MULTIPLIER
		"resource":
			return int(PlayerData.get_resource_def(id).get("sell_price", 0))
		"crop":
			return int(PlayerData.get_crop_def(id).get("base_price", 0))
		"fruit":
			for d in PlayerData.ITEM_DEFS:
				if d.has("fruit_index") and str(d.get("id", "")) == id:
					return int(d.get("sell_price", 0))
		"item":
			if PlayerData.is_recipe_id(id):
				return PlayerData.get_recipe_sell_value(id)
			return int(PlayerData.get_jewelry_def(id).get("sell_price", 0))
		"tile":
			var pt: int = MarketplaceInventoryBridge._piece_type_from_key_id(PlayerData, id)
			return PlayerData.get_piece_price(pt) / 2 if pt != -1 else 0
		"tool":
			var tid: int = MarketplaceInventoryBridge._tool_id_from_key_id(PlayerData, id)
			return PlayerData.get_tool_sell_value(tid) if tid != -1 else 0
		"seed":
			var spt: int = MarketplaceInventoryBridge._plant_type_from_key_id(PlayerData, id)
			return PlayerData.get_seed_sell_value(spt) if spt != -1 else 0
		"present":
			return PlayerData.PRESENT_SELL_VALUE
		"sapling":
			var tt: int = MarketplaceInventoryBridge._tree_type_from_key_id(PlayerData, id)
			if tt != -1 and get_node_or_null("/root/World") != null:
				return World.orchard.get_sapling_sell_value(tt)
		"material":
			return PlayerData.WONDERSTONE_COIN_VALUE if id == "wonderstone" else 0
		"vessel":
			return PlayerData.get_vessel_sell_value(int(id)) if id.is_valid_int() else 0
		"fertilizer":
			## No shop buys bags; value them at 10 coins per suggested token.
			return FertilizerData.suggested_tokens(id) * 10
		"ttool":
			return TieredTools.sell_value_for_id(id)
		"bouquet":
			return Bouquets.base_value(id)
		"vase":
			## Vases don't sell back to the game; value them at their shop price.
			return Bouquets.VASE_PRICES[int(id)] if Bouquets.is_valid_vase_id(id) else 0
		"house":
			## Houses don't sell back to the game; value them at their materials.
			return Population.house_value(Population.tier_from_id(id))
	return 0

## COIN value of ONE unit at the price THIS player would get selling it back to
## the game, WITH their bonuses (prestige, jewelry, business, guild perks).
## Used for the player's own net worth only — trades use base_value().
## Falls back to base_value for items whose sale has no bonus.
func sell_value(key: String) -> int:
	var parts := ItemKeyRegistry.split_key(key)
	var cat: String = parts[0]
	var id: String = parts[1]
	match cat:
		"gem":
			return PlayerData.get_gem_sell_price(id)
		"polished":
			return PlayerData.get_polished_gem_sell_price(id)
		"resource":
			return PlayerData.get_resource_sell_price(id)
		"crop":
			return PlayerData.get_crop_sell_price(id)
		"fruit":
			return PlayerData.get_fruit_sell_price(id)
		"item":
			if PlayerData.is_recipe_id(id):
				return int(PlayerData.get_recipe_sell_value(id) * PlayerData._jewelry_sell_mult())
			return PlayerData.get_jewelry_sell_value(id)
		"vessel":
			if id.is_valid_int():
				return int(PlayerData.get_vessel_sell_value(int(id)) * PlayerData._jewelry_sell_mult())
		"bouquet":
			return Bouquets.sell_value(id)
		"fertilizer":
			return int(PlayerData.get_fertilizer_sell_value(id) * PlayerData._jewelry_sell_mult())
	return base_value(key)

## Sell-back value of a horse (stat total × 50,000).
func horse_value(h: Dictionary) -> int:
	return World.horse_racing.sell_price_for(float(h.get("life", 0)), float(h.get("speed", 0)),
		float(h.get("endurance", 0)))

## Coins + every owned item at YOUR sell price (bonuses included) + horses
## (+ display gallery, which is included in the owned counts). Marketplace
## tokens are NOT included.
func net_worth() -> int:
	var total: int = PlayerData.coins
	for key in ItemKeyRegistry.all_keys_with_owned():
		var n := PlayerData.market_count_owned(key)
		if n > 0:
			total += n * sell_value(key)
	## Display gallery pieces aren't in the normal stores, so add them here.
	for key in PlayerData.gallery:
		total += PlayerData.gallery_count(str(key)) * sell_value(str(key))
	if get_node_or_null("/root/World") != null:
		for h in World.horse_racing.horses:
			total += horse_value(h)
	return total


## ── Achievements / high scores ───────────────────────────────────

## Unlocked achievements as display strings ("Title" or "Title (Lv 3/10)").
func achievement_lines() -> Array[String]:
	var out: Array[String] = []
	for a in Achievements.get_all_achievements():
		var lvl := int(a.get("current_level", 0))
		if lvl <= 0:
			continue
		var title := str(a.get("title", ""))
		if str(a.get("type", "")) == "tiered":
			title += " (Lv %d/%d)" % [lvl, int(a.get("max_level", 1))]
		out.append(title)
	return out

## ── High scores ──────────────────────────────────────────────────
## best_scores: id -> best value ever. run_streaks: id -> current run (for the
## "best streak" scores). Tracked from this update on (saved).
var best_scores: Dictionary = {}
var run_streaks: Dictionary = {}
## Races already counted for the race win streak (so a result is never counted
## twice). Kept to the most recent 300.
var seen_race_ids: Array[String] = []

## Raises a best score if `value` beats it.
func record_best(id: String, value: int) -> void:
	if value > int(best_scores.get(id, 0)):
		best_scores[id] = value
		save_data()

## One win/loss for a streak score: a win extends the current run (and the best),
## a loss resets the run to 0.
func streak_result(id: String, won: bool) -> void:
	var cur := int(run_streaks.get(id, 0)) + 1 if won else 0
	run_streaks[id] = cur
	if cur > int(best_scores.get(id, 0)):
		best_scores[id] = cur
	save_data()

## Feeds recent race results (HorseRacing.recent_results) into the race win
## streak. Only races your horse ran in count; oldest first; each race once.
func note_race_results(races: Array) -> void:
	var mine: Array = []
	for r in races:
		if r is Dictionary and bool(r.get("mine_entered", false)) and not seen_race_ids.has(str(r.get("id", ""))):
			mine.append(r)
	if mine.is_empty():
		return
	mine.sort_custom(func(a, b): return str(a.get("run_at", "")) < str(b.get("run_at", "")))
	for r in mine:
		seen_race_ids.append(str(r.get("id", "")))
		var w = r.get("winner", {})
		streak_result("race_streak", w is Dictionary and bool(w.get("mine", false)))
	while seen_race_ids.size() > 300:
		seen_race_ids.remove_at(0)
	save_data()

## Total race wins across the horses you own now (from the server's horse data).
func total_race_wins() -> int:
	var n := 0
	if get_node_or_null("/root/World") != null:
		for h in World.horse_racing.horses:
			n += int(h.get("wins", 0))
	return n

func _race_wins_best() -> int:
	record_best("race_wins", total_race_wins())
	return int(best_scores.get("race_wins", 0))

## High scores as [label, value] pairs, in display order.
func high_scores() -> Array:
	var daily_best := int(PlayerData.daily_streak)
	var d := Achievements.get_achievement_data("daily_streak")
	if not d.is_empty():
		daily_best = maxi(daily_best, int(d.get("progress", 0)))
	return [
		["Battle Game best win streak", int(Achievements.best_win_streak)],
		["Mining Expeditions best win streak", int(best_scores.get("mines_streak", 0))],
		## Highest total ever seen, so selling a winning horse doesn't lower it.
		["Race wins", _race_wins_best()],
		["Best race win streak", int(best_scores.get("race_streak", 0))],
		["Most Timber in one splitting session", int(best_scores.get("timber_session", 0))],
		["Longest clean-split streak", int(best_scores.get("clean_split_streak", 0))],
		["Most consecutive claw wins", int(best_scores.get("claw_streak", 0))],
		["Biggest bank payout (coins)", int(best_scores.get("bank_payout_coins", 0))],
		["Biggest bank payout (tokens)", int(best_scores.get("bank_payout_tokens", 0))],
		["Longest daily bonus streak", daily_best],
		["Most fruit caught in one Fruit Catch game", int(best_scores.get("fruit_catch", 0))],
	]


## Display gallery as [{key, qty}] (names/icons resolved by whoever renders it).
func gallery_snapshot() -> Array:
	var out: Array = []
	for key in PlayerData.gallery_keys():
		out.append({"key": str(key), "qty": PlayerData.gallery_count(str(key))})
	return out

## Owned bouquets as [{id, qty}], most valuable first. Capped so the upload
## stays well under the server's 64 KB profile limit.
const MAX_PROFILE_BOUQUETS := 50
func bouquet_snapshot() -> Array:
	var ids := Bouquets.owned_ids()
	ids.sort_custom(func(a, b): return Bouquets.sell_value(a) > Bouquets.sell_value(b))
	var out: Array = []
	for id in ids:
		if out.size() >= MAX_PROFILE_BOUQUETS:
			break
		out.append({"id": id, "qty": Bouquets.count(id)})
	return out


## ── Snapshot for the server ──────────────────────────────────────

func _horse_snapshot(h: Dictionary) -> Dictionary:
	return {
		"name": str(h.get("name", "")),
		"breed": str(h.get("breed", "")),
		"life": snappedf(float(h.get("life", 0)), 0.01),
		"speed": snappedf(float(h.get("speed", 0)), 0.01),
		"endurance": snappedf(float(h.get("endurance", 0)), 0.01),
		"wins": int(h.get("wins", 0)),
		"races_run": int(h.get("races_run", 0)),
	}

## Builds the full local profile (every section) in the same shape other players'
## profiles arrive in, so one screen renders both.
func build_local_profile() -> Dictionary:
	var horses: Array = []
	for h in stable_horses():
		horses.append(_horse_snapshot(h))
	return {
		"username": MarketplaceAccount.username if MarketplaceAccount.username != "" else PlayerData.player_name,
		"level": PlayerData.level,
		"lifetime_xp": PlayerData.lifetime_xp,
		"net_worth": net_worth(),
		"tokens": MarketplaceAccount.token_balance,
		## Badges come from the server (granted by the Discord bot); never uploaded.
		"badges": Social.discord_badges.owned.duplicate() if get_node_or_null("/root/Social") != null else [],
		"data": {
			"stable": horses,
			"gallery": gallery_snapshot(),
			"bouquets": bouquet_snapshot(),
			"population": {"used": Population.used(), "capacity": Population.capacity()},
			"high_scores": high_scores(),
			"achievements": achievement_lines(),
		},
	}

## Uploads the snapshot. Throttled unless `force`. Silently skips when offline
## or without an online account.
func publish(force: bool = false) -> void:
	if _publishing:
		return
	if get_node_or_null("/root/MarketplaceAccount") == null or not MarketplaceAccount.has_account():
		return
	if get_node_or_null("/root/SupabaseClient") == null or not SupabaseClient.is_configured():
		return
	var now := Time.get_unix_time_from_system()
	if not force and now - _last_publish < PUBLISH_MIN_INTERVAL:
		return
	_publishing = true
	_last_publish = now
	var p := build_local_profile()
	var full: Dictionary = p["data"]
	var data := {}
	for id in ["stable", "gallery", "bouquets", "population", "high_scores", "achievements"]:
		if is_section_visible(id):
			data[id] = full.get(id, [])
	data["pets_visible"] = is_section_visible("pets")
	## The server only shows this player's Discord badges when this is true
	## (get_profile, migration 124). The badges themselves are server-side.
	data["badges_visible"] = is_section_visible("discord_badges")
	var res: Dictionary = await SupabaseClient.request_json("POST", "/rest/v1/rpc/publish_profile", {
		"p_device_hash": MarketplaceAccount._device_hash(),
		"p_level": p["level"] if is_section_visible("level") else null,
		"p_lifetime_xp": p["lifetime_xp"] if is_section_visible("lifetime_xp") else null,
		"p_net_worth": p["net_worth"] if is_section_visible("net_worth") else null,
		"p_show_tokens": is_section_visible("net_worth"),
		"p_data": data,
	})
	_publishing = false
	if not res.get("ok", false):
		## SupabaseClient._finish_active already logged the HTTP/transport failure.
		return
	var res_data = res.get("data", null)
	if res_data is Dictionary and res_data.has("error"):
		var err_code := str(res_data["error"])
		_record_error("publish_profile", err_code, {"code": err_code}, "error")


## ── Reading the crowd ────────────────────────────────────────────

func _record_error(op: String, err: String, data: Dictionary = {}, severity: String = "error") -> void:
	if has_node("/root/DebugRecorder"):
		DebugRecorder.record_subsystem_error("Profiles", op, err, data, severity)


## Returns { ok, profiles: Array } or { ok=false, error }.
func list_crowd(search: String, sort: String, offset: int = 0) -> Dictionary:
	var res := await _rpc("list_profiles", {
		"p_search": search.strip_edges(), "p_sort": sort, "p_limit": 50, "p_offset": offset})
	if not res.get("ok", false):
		return res
	var data = res.get("data", {})
	if not (data is Dictionary) or not (data.get("profiles", null) is Array):
		_record_error("list_profiles", "Unexpected server response.", {"data_type": typeof(data)}, "error")
		return {"ok": true, "profiles": []}
	return {"ok": true, "profiles": data["profiles"]}

## Returns { ok, profile } or { ok=false, error }.
func get_crowd_profile(account_id: String) -> Dictionary:
	var res := await _rpc("get_profile", {"p_account_id": account_id})
	if not res.get("ok", false):
		return res
	var data = res.get("data", {})
	if data is Dictionary and data.get("profile", null) is Dictionary:
		return {"ok": true, "profile": data["profile"]}
	_record_error("get_profile", "Unexpected server response (missing profile).", {"account_id": account_id, "data_type": typeof(data)}, "error")
	return {"ok": false, "error": "not_found"}

func _rpc(fn: String, body: Variant) -> Dictionary:
	if get_node_or_null("/root/SupabaseClient") == null or not SupabaseClient.is_configured():
		_record_error(fn, "SupabaseClient not configured.", {}, "warn")
		return {"ok": false, "error": "offline"}
	var res := await SupabaseClient.request_json("POST", "/rest/v1/rpc/%s" % fn, body)
	if not res.get("ok", false):
		## SupabaseClient._finish_active already logged the HTTP/transport failure.
		return {"ok": false, "error": str(res.get("error", "offline"))}
	var data = res.get("data", null)
	if data is Dictionary and data.has("error"):
		var err_code := str(data["error"])
		_record_error(fn, err_code, {"code": err_code}, "error")
		return {"ok": false, "error": err_code}
	return {"ok": true, "data": data}


## ── Persistence ──────────────────────────────────────────────────

func save_data() -> void:
	var c := ConfigFile.new()
	c.set_value("profile", "visible_sections", visible_sections)
	c.set_value("profile", "stable_horse_ids", stable_horse_ids)
	c.set_value("scores", "best", best_scores)
	c.set_value("scores", "runs", run_streaks)
	c.set_value("scores", "seen_races", seen_race_ids)
	var err := c.save(SAVE_PATH)
	if err != OK:
		_record_error("save_data", "Failed to save profile data.", {"err": err, "path": SAVE_PATH}, "warn")

func load_data() -> void:
	visible_sections = {}
	stable_horse_ids = []
	best_scores = {}
	run_streaks = {}
	seen_race_ids = []
	var c := ConfigFile.new()
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var err := c.load(SAVE_PATH)
	if err != OK:
		_record_error("load_data", "Failed to load profile data.", {"err": err, "path": SAVE_PATH}, "warn")
		return
	for pair in [[best_scores, "best"], [run_streaks, "runs"]]:
		var src = c.get_value("scores", str(pair[1]), {})
		if src is Dictionary:
			var dst: Dictionary = pair[0]
			for k in src:
				dst[str(k)] = int(src[k])
	var sr = c.get_value("scores", "seen_races", [])
	if sr is Array:
		for id in sr:
			seen_race_ids.append(str(id))
	var v = c.get_value("profile", "visible_sections", {})
	if v is Dictionary:
		for k in v:
			visible_sections[str(k)] = bool(v[k])
	var s = c.get_value("profile", "stable_horse_ids", [])
	if s is Array:
		for id in s:
			if stable_horse_ids.size() < MAX_STABLE_HORSES:
				stable_horse_ids.append(str(id))
