class_name PlayerPersistence
extends RefCounted
## Extracted persistence (save/load/backup/validation) helpers from PlayerData.

## ── Persistence ────────────────────────────────────────────────
const SAVE_DEBOUNCE_SECONDS: float = 1.5
static var _dirty: bool = false
static var _flush_timer: Timer = null


## Marks player data as dirty and schedules a debounced save_data() flush.
static func mark_dirty(pd: Node) -> void:
	_dirty = true
	if not pd.is_inside_tree():
		return
	if _flush_timer == null or not is_instance_valid(_flush_timer):
		_flush_timer = Timer.new()
		_flush_timer.one_shot = true
		_flush_timer.wait_time = SAVE_DEBOUNCE_SECONDS
		_flush_timer.timeout.connect(func() -> void: flush(pd))
		pd.add_child(_flush_timer)
	if _flush_timer.is_stopped():
		_flush_timer.start(SAVE_DEBOUNCE_SECONDS)


## Immediately flushes pending dirty changes to disk.
static func flush(pd: Node) -> void:
	if _flush_timer != null and is_instance_valid(_flush_timer) and not _flush_timer.is_stopped():
		_flush_timer.stop()
	if _dirty:
		_dirty = false
		save_data(pd)


static func save_data(pd: Node) -> void:
	_dirty = false
	var config := ConfigFile.new()
	config.set_value("player", "name", pd.player_name)
	config.set_value("player", "level", pd.level)
	config.set_value("player", "peak_level", pd.peak_level)
	config.set_value("player", "coins", pd.coins)
	config.set_value("player", "xp", pd.xp)
	config.set_value("player", "lifetime_xp", pd.lifetime_xp)
	config.set_value("player", "storage_upgrades", pd.storage_upgrades)
	config.set_value("player", "has_set_name", pd.has_set_name)
	config.set_value("player", "market_suggested_pricing_seen", pd.market_suggested_pricing_seen)
	config.set_value("player", "guild_reward_xp_watermark", pd.guild_reward_xp_watermark)
	config.set_value("prestige", "levels", pd.prestige_levels)
	config.set_value("prestige", "passive_xp_last_ts", pd.passive_xp_last_ts)
	config.set_value("prestige", "garden_auto_plant_rows", pd.garden_auto_plant_rows)
	config.set_value("prestige", "orchard_auto_plant_rows", pd.orchard_auto_plant_rows)
	config.set_value("prestige", "guild_garden_auto_plant_rows", pd.guild_garden_auto_plant_rows)
	config.set_value("player", "selected_fertilizer", pd.selected_fertilizer)
	config.set_value("player", "garden_selected_seed", pd.garden_selected_seed)
	config.set_value("player", "orchard_selected_sapling", pd.orchard_selected_sapling)
	config.set_value("prestige", "reprice_migrated", pd.prestige_reprice_migrated)
	config.set_value("prestige", "reprice_100b_migrated", pd.prestige_100b_migrated)
	config.set_value("prestige", "reprice_100b_v2_migrated", pd.prestige_100b_v2_migrated)
	config.set_value("prestige", "respec_count", pd.prestige_respec_count)
	config.set_value("player", "name_changes", pd.name_changes)

	## Serialize pd.inventory (tiles only — pd.gemstones stored separately).
	## Direction is intentionally NOT saved: it only matters while a tile is in
	## the player's hand during a battle and resets to the piece's default
	## afterwards. Storing compact counts per type keeps the save small.
	var inv_counts: Dictionary = {}
	for item in pd.inventory:
		if item.has("type"):
			var t := int(item["type"])
			inv_counts[t] = int(inv_counts.get(t, 0)) + 1
	config.set_value("player", "inventory_counts", inv_counts)

	## Serialize shop pool
	var pool_data: Dictionary = {}
	for key in pd.shop_pool:
		pool_data[int(key)] = pd.shop_pool[key]
	config.set_value("shop", "pool", pool_data)
	config.set_value("shop", "timestamp", pd.shop_pool_timestamp)

	## Save daily bonus
	config.set_value("daily", "streak", pd.daily_streak)
	config.set_value("daily", "last_claim", pd.daily_last_claim)

	## Save notification settings
	config.set_value("notifications", "daily_bonus", pd.notify_daily_bonus)
	config.set_value("notifications", "garden", pd.notify_garden)
	config.set_value("notifications", "orchard", pd.notify_orchard)
	config.set_value("notifications", "workshop", pd.notify_workshop)
	config.set_value("notifications", "foundry", pd.notify_foundry)
	config.set_value("notifications", "missions", pd.notify_missions)
	## Percent thresholds use new keys; the old count-based *_threshold keys
	## are ignored (they meant item/row counts, not percents).
	config.set_value("notifications", "saw_pct", pd.notify_saw_threshold)
	config.set_value("notifications", "foundry_pct", pd.notify_foundry_threshold)
	config.set_value("notifications", "garden_pct", pd.notify_garden_threshold)
	config.set_value("notifications", "orchard_hours", pd.notify_orchard_threshold)
	config.set_value("notifications", "orchard_last_alert", pd.notify_orchard_last_alert)
	config.set_value("notifications", "motd_last_shown_day", pd.motd_last_shown_day)

	## Save marketplace daily refresh counter
	config.set_value("market", "refreshes_used", pd.market_refreshes_used)
	config.set_value("market", "refresh_day", pd.market_refresh_day)

	## Save mission board daily reroll counter
	config.set_value("missions", "refreshes_used", pd.mission_refreshes_used)
	config.set_value("missions", "refresh_day", pd.mission_refresh_day)

	## Save pd.tools
	var tools_data: Dictionary = {}
	for key in pd.tools:
		tools_data[int(key)] = pd.tools[key]
	config.set_value("tools", "inventory", tools_data)
	var tool_pool_data: Dictionary = {}
	for key in pd.tool_shop_pool:
		tool_pool_data[int(key)] = pd.tool_shop_pool[key]
	config.set_value("tools", "shop_pool", tool_pool_data)
	config.set_value("tools", "shop_timestamp", pd.tool_shop_timestamp)

	## Save tutorial state
	config.set_value("tutorial", "completed", pd.tutorial_completed)
	config.set_value("tutorial", "step_index", pd.tutorial_step_index)
	config.set_value("tutorial", "home_dismissed", pd.tutorial_home_dismissed)

	## Save items
	config.set_value("items", "diamond_ring_count", pd.diamond_ring_count)
	config.set_value("items", "jewelry", pd.jewelry)
	config.set_value("items", "recipes", pd.recipes)
	config.set_value("items", "active_boosts", pd.active_boosts)
	config.set_value("items", "wonderstone_count", pd.wonderstone_count)
	config.set_value("items", "wonder_vessels", pd.wonder_vessels)
	config.set_value("items", "fertilizer_bags", pd.fertilizer_bags)
	config.set_value("items", "gallery", pd.gallery)
	config.set_value("items", "trade_pending_ack", pd.trade_pending_ack)
	config.set_value("items", "tiered_tools", pd.tiered_tools)
	config.set_value("items", "vases", pd.vases)
	config.set_value("items", "bouquets", pd.bouquets)
	config.set_value("items", "jeweler_jobs", pd.jeweler_jobs)
	config.set_value("items", "equipped_ring", pd.equipped_ring)
	config.set_value("items", "equipped_necklace", pd.equipped_necklace)
	config.set_value("items", "equipped_misc", pd.equipped_misc)
	config.set_value("items", "money_gun_owned", pd.money_gun_owned)
	config.set_value("items", "money_gun_level", pd.money_gun_level)
	config.set_value("items", "fruits", pd.fruits)
	config.set_value("items", "crops", pd.crops)
	config.set_value("items", "present_variant", pd.present_variant)
	config.set_value("ui", "market_prefs", pd.market_prefs)

	## Save pd.gemstones (compact: gem_type -> count)
	config.set_value("gemstones", "counts", pd.gemstones)
	## Save polished gems (Workshop saw output)
	config.set_value("gemstones", "polished", pd.polished_gems)

	## Save redeemed cheat codes
	config.set_value("cheats", "redeemed_codes", pd.redeemed_codes)
	config.set_value("cheats", "pending_promo_codes", pd.pending_promo_codes)
	config.set_value("cheats", "cash_stash_lifetime_granted", pd.cash_stash_lifetime_granted)

	## Save guild membership (cached; server is authoritative)
	config.set_value("guild", "id", pd.guild_id)
	config.set_value("guild", "role", pd.guild_role)

	## Save pd.prospectors
	config.set_value("prospectors", "owned", pd.prospectors)
	config.set_value("prospectors", "last_tick", pd.prospector_last_tick)

	_atomic_save(pd, config, pd.SAVE_PATH)


## Writes `config` to `path` crash-safely: save to a temp file first, and only
## if that succeeds atomically rename it over the real save (keeping the prior
## save as a .bak). A crash mid-write can then never truncate the live save —
## it leaves either the old file or the fully-written new one intact.
static func _atomic_save(pd: Node, config: ConfigFile, path: String) -> void:
	var tmp_path := path + ".tmp"
	var err := config.save(tmp_path)
	if err != OK:
		## Temp write failed — do NOT touch the live save. Surface it, keep the
		## existing (good) file.
		push_error("PlayerData: temp save failed (err %d); keeping previous save." % err)
		return
	var dir := DirAccess.open("user://")
	if dir == null:
		push_error("PlayerData: cannot open user:// to finalize save.")
		return
	## Keep a backup of the last good save before replacing it.
	if dir.file_exists(path):
		dir.remove(path + ".bak")  ## ignore result; may not exist
		dir.copy(path, path + ".bak")
	## Swap temp over the real path. Some platforms reject rename onto an
	## existing file, so remove the destination first. If anything here fails,
	## the .bak we just wrote is a full, valid save the player can recover from.
	dir.remove(path)
	var rerr := dir.rename(tmp_path, path)
	if rerr != OK:
		push_error("PlayerData: atomic rename failed (err %d); backup retained at %s.bak" % [rerr, path])

static func load_data(pd: Node) -> void:
	pd.corruption_detected = false
	var config := ConfigFile.new()
	var err := config.load(pd.SAVE_PATH)
	if err != OK:
		if not FileAccess.file_exists(pd.SAVE_PATH):
			## First time — file doesn't exist yet, give starting pd.inventory
			_give_starting_inventory(pd)
			save_data(pd)
			return
		## File exists but is corrupted/unreadable (Req 7.5)
		_handle_corrupted_save(pd)
		return

	## File loaded structurally — now validate semantics
	var loaded_coins: int = config.get_value("player", "coins", pd.DEFAULT_COINS)
	var loaded_level: int = config.get_value("player", "level", pd.DEFAULT_LEVEL)
	var loaded_xp: int = config.get_value("player", "xp", 0)
	var loaded_lifetime_xp: int = config.get_value("player", "lifetime_xp", loaded_xp)
	var loaded_storage: int = config.get_value("player", "storage_upgrades", 0)
	## New compact format: { type_int: count }. Legacy format was an Array of
	## { "type": int, "direction": int } dicts — still read for migration.
	var loaded_inv_counts = config.get_value("player", "inventory_counts", null)
	var loaded_inv = config.get_value("player", "inventory", [])

	## Semantic validation — detect nonsensical values
	if not _validate_loaded_data(pd, loaded_coins, loaded_level, loaded_xp, loaded_storage, loaded_inv, loaded_inv_counts):
		_handle_corrupted_save(pd)
		return

	## Good load — clear the one-shot backup-restore guard so a future genuine
	## corruption (much later) can still attempt recovery from backup.
	pd._attempted_backup_restore = false

	## Data is valid — apply it
	pd.player_name = config.get_value("player", "name", pd.DEFAULT_NAME)
	pd.level       = loaded_level
	pd._pending_coin_reason = "load_data"
	pd.coins       = loaded_coins
	if pd.has_node("/root/DebugRecorder"):
		DebugRecorder.record_event("save", "Loaded save (pd.coins=%d, pd.level=%d)" % [loaded_coins, loaded_level], {
			"coins": loaded_coins,
			"level": loaded_level,
		})
	pd.xp          = loaded_xp
	pd.lifetime_xp = loaded_lifetime_xp
	## Guard: pd.xp and pd.lifetime_xp should never be negative
	if pd.xp < 0:
		push_warning("PlayerData: pd.xp was %d (negative). Resetting to 0." % pd.xp)
		pd.xp = 0
	if pd.lifetime_xp < 0:
		push_warning("PlayerData: pd.lifetime_xp was %d (negative). Resetting to 0." % pd.lifetime_xp)
		pd.lifetime_xp = 0

	## Load the all-time peak pd.level. Older saves without this key fall back to
	## the saved pd.level so the high-water mark is at least the current pd.level.
	pd.peak_level = maxi(int(config.get_value("player", "peak_level", loaded_level)), loaded_level)

	## Recalculate pd.level upon load based on current pd.xp value (also bumps peak).
	pd.recalculate_level()
	pd.storage_upgrades = loaded_storage
	pd.has_set_name = config.get_value("player", "has_set_name", false)
	pd.market_suggested_pricing_seen = bool(config.get_value("player", "market_suggested_pricing_seen", false))
	pd.guild_reward_xp_watermark = float(config.get_value("player", "guild_reward_xp_watermark", 0.0))
	pd.name_changes = config.get_value("player", "name_changes", 0)
	## Load prestige levels
	var loaded_prestige = config.get_value("prestige", "levels", {})
	if loaded_prestige is Dictionary:
		pd.prestige_levels = loaded_prestige
	pd.passive_xp_last_ts = float(config.get_value("prestige", "passive_xp_last_ts", 0.0))
	pd.garden_auto_plant_rows = int(config.get_value("prestige", "garden_auto_plant_rows", 0))
	pd.orchard_auto_plant_rows = int(config.get_value("prestige", "orchard_auto_plant_rows", 0))
	pd.guild_garden_auto_plant_rows = int(config.get_value("prestige", "guild_garden_auto_plant_rows", 0))
	pd.selected_fertilizer = str(config.get_value("player", "selected_fertilizer", ""))
	pd.garden_selected_seed = int(config.get_value("player", "garden_selected_seed", -1))
	pd.orchard_selected_sapling = int(config.get_value("player", "orchard_selected_sapling", -1))

	## One-time repricing migration: reconcile levels bought at old prices with
	## the retuned (pricier) curves, refunding any excess to spendable pd.xp.
	## The actual save is deferred to the end of load_data(pd) (below) so we don't
	## persist a half-loaded state (pd.inventory/gems aren't reconstructed yet).
	var _did_reprice_migration := false
	pd.prestige_reprice_migrated = bool(config.get_value("prestige", "reprice_migrated", false))
	if not pd.prestige_reprice_migrated:
		pd._migrate_prestige_repricing()
		## pd.xp may have grown from the refund — re-derive the player's pd.level.
		pd.recalculate_level()
		_did_reprice_migration = true

	## 100B prestige retune: recalculate every track against the new curves,
	## refunding any spend that no longer buys the same levels. Runs after the
	## older reprice migration so override tracks are already at their pre-100B
	## prices when we reconstruct spend. Runs exactly once per save.
	pd.prestige_100b_migrated = bool(config.get_value("prestige", "reprice_100b_migrated", false))
	if not pd.prestige_100b_migrated:
		pd._migrate_prestige_100b()
		## pd.xp may have grown from refunds — re-derive the player's pd.level.
		pd.recalculate_level()
		_did_reprice_migration = true

	## Straggler pass: five tracks were missing from the initial 100B migration
	## (Orchard Baron, Green Thumb, Scholar, Merchant's Ledger, Quartermaster).
	## This pass catches them on existing saves. Runs exactly once per save.
	pd.prestige_respec_count = maxi(0, int(config.get_value("prestige", "respec_count", 0)))
	pd.prestige_100b_v2_migrated = bool(config.get_value("prestige", "reprice_100b_v2_migrated", false))
	if not pd.prestige_100b_v2_migrated:
		pd._migrate_prestige_100b_v2()
		pd.recalculate_level()
		_did_reprice_migration = true

	pd.inventory.clear()
	if loaded_inv_counts is Dictionary:
		## New compact format — reconstruct tiles from per-type counts.
		## Direction is restored to each piece's default (see _default_direction_for).
		for type_key in loaded_inv_counts:
			var t := int(type_key)
			var count := int(loaded_inv_counts[type_key])
			var dir: int = pd._default_direction_for(t)
			for i in range(count):
				pd.inventory.append({"type": t, "direction": dir})
	else:
		## Legacy format — Array of { "type", "direction" } dicts.
		## Also handles migrating legacy gemstone entries that used to live here.
		for item in loaded_inv:
			if item is Dictionary:
				var item_type = item.get("type", null)
				if item_type is String and item_type == "gemstone" and item.has("gem_type") and item.has("value"):
					# Legacy gemstone in pd.inventory — migrate to pd.gemstones dictionary
					var gt: String = str(item["gem_type"])
					pd.gemstones[gt] = pd.gemstones.get(gt, 0) + 1
				elif item.has("type") and item.has("direction"):
					# Pho tile item — drop the saved direction, use the default
					pd.inventory.append({"type": int(item["type"]), "direction": pd._default_direction_for(int(item["type"]))})

	## Load shop pool
	var pool_data = config.get_value("shop", "pool", {})
	pd.shop_pool.clear()
	for key in pool_data:
		pd.shop_pool[int(key)] = int(pool_data[key])
	pd.shop_pool_timestamp = config.get_value("shop", "timestamp", 0.0)

	## Check if pool needs refresh (3hrs elapsed)
	pd._check_shop_pool_refresh()

	## Load daily bonus
	pd.daily_streak = config.get_value("daily", "streak", 0)
	pd.daily_last_claim = config.get_value("daily", "last_claim", 0.0)

	## Load notification settings (default on)
	pd.notify_daily_bonus = bool(config.get_value("notifications", "daily_bonus", true))
	pd.notify_garden = bool(config.get_value("notifications", "garden", true))
	pd.notify_orchard = bool(config.get_value("notifications", "orchard", true))
	pd.notify_workshop = bool(config.get_value("notifications", "workshop", true))
	pd.notify_foundry = bool(config.get_value("notifications", "foundry", true))
	pd.notify_missions = bool(config.get_value("notifications", "missions", true))
	pd.notify_saw_threshold = pd._valid_notify_pct(config.get_value("notifications", "saw_pct", pd.NOTIFY_PCT_DEFAULT))
	pd.notify_foundry_threshold = pd._valid_notify_pct(config.get_value("notifications", "foundry_pct", pd.NOTIFY_PCT_DEFAULT))
	pd.notify_garden_threshold = pd._valid_notify_pct(config.get_value("notifications", "garden_pct", pd.NOTIFY_PCT_DEFAULT))
	pd.notify_orchard_threshold = pd._valid_notify_value("orchard", config.get_value("notifications", "orchard_hours", pd.NOTIFY_ORCHARD_HOURS_DEFAULT))
	pd.notify_orchard_last_alert = float(config.get_value("notifications", "orchard_last_alert", 0.0))
	pd.motd_last_shown_day = int(config.get_value("notifications", "motd_last_shown_day", -1))

	## Load marketplace daily refresh counter (resets if the day has changed)
	pd.market_refreshes_used = int(config.get_value("market", "refreshes_used", 0))
	pd.market_refresh_day = int(config.get_value("market", "refresh_day", -1))
	TimedBoostsAndLimits._roll_over_market_refresh_day(pd)

	## Load mission board daily reroll counter (resets if the day has changed)
	pd.mission_refreshes_used = int(config.get_value("missions", "refreshes_used", 0))
	pd.mission_refresh_day = int(config.get_value("missions", "refresh_day", -1))
	TimedBoostsAndLimits._roll_over_mission_refresh_day(pd)

	## Load pd.tools
	var tools_data = config.get_value("tools", "inventory", {})
	pd.tools.clear()
	if tools_data is Dictionary:
		for key in tools_data:
			pd.tools[int(key)] = int(tools_data[key])
	var tool_pool_data = config.get_value("tools", "shop_pool", {})
	pd.tool_shop_pool.clear()
	if tool_pool_data is Dictionary:
		for key in tool_pool_data:
			pd.tool_shop_pool[int(key)] = int(tool_pool_data[key])
	pd.tool_shop_timestamp = config.get_value("tools", "shop_timestamp", 0.0)
	pd._check_tool_shop_refresh()

	## Load tutorial state
	pd.tutorial_completed = config.get_value("tutorial", "completed", false)
	pd.tutorial_step_index = config.get_value("tutorial", "step_index", -1)
	pd.tutorial_home_dismissed = config.get_value("tutorial", "home_dismissed", false)
	# Clamp tutorial_step_index: -1 is valid (not started), 0+ is in progress.
	# Any other negative value is corrupted — reset to 0. Clamp large values to
	# the sequence size via TutorialSystem at runtime; here just bound to 100.
	if pd.tutorial_step_index < -1:
		push_warning("PlayerData: pd.tutorial_step_index was %d (corrupted). Resetting to 0." % pd.tutorial_step_index)
		pd.tutorial_step_index = 0
	elif pd.tutorial_step_index > 100:
		push_warning("PlayerData: pd.tutorial_step_index was %d (out of range). Clamping to 0." % pd.tutorial_step_index)
		pd.tutorial_step_index = 0

	## Load items
	var loaded_ring_count = config.get_value("items", "diamond_ring_count", 0)
	if loaded_ring_count is int and loaded_ring_count >= 0:
		pd.diamond_ring_count = loaded_ring_count
	else:
		if loaded_ring_count is int and loaded_ring_count < 0:
			push_warning("PlayerData: pd.diamond_ring_count was %d (negative). Resetting to 0." % loaded_ring_count)
		else:
			push_warning("PlayerData: pd.diamond_ring_count was invalid (non-integer). Resetting to 0.")
		pd.diamond_ring_count = 0

	## Guild-produced jewelry pd.inventory (id -> count). Sanitized to int>=0.
	pd.jewelry.clear()
	var loaded_jewelry = config.get_value("items", "jewelry", {})
	if loaded_jewelry is Dictionary:
		for key in loaded_jewelry:
			var cnt = loaded_jewelry[key]
			if (cnt is int or cnt is float) and int(cnt) > 0:
				pd.jewelry[str(key)] = int(cnt)

	## Food recipe pd.inventory (id -> count). Sanitized to int>=0.
	pd.recipes.clear()
	var loaded_recipes = config.get_value("items", "recipes", {})
	if loaded_recipes is Dictionary:
		for key in loaded_recipes:
			var rcnt = loaded_recipes[key]
			if (rcnt is int or rcnt is float) and int(rcnt) > 0:
				pd.recipes[str(key)] = int(rcnt)

	## Active recipe boosts (effect -> {value, expires_at | remaining}).
	pd.active_boosts.clear()
	var loaded_boosts = config.get_value("items", "active_boosts", {})
	if loaded_boosts is Dictionary:
		for key in loaded_boosts:
			if loaded_boosts[key] is Dictionary:
				pd.active_boosts[str(key)] = (loaded_boosts[key] as Dictionary).duplicate()
	TimedBoostsAndLimits._prune_expired_boosts(pd)

	## WonderStone count + WonderVessel pd.inventory (tier -> count).
	var ws = config.get_value("items", "wonderstone_count", 0)
	pd.wonderstone_count = int(ws) if (ws is int or ws is float) and int(ws) > 0 else 0
	pd.wonder_vessels.clear()
	var loaded_vessels = config.get_value("items", "wonder_vessels", {})
	if loaded_vessels is Dictionary:
		for key in loaded_vessels:
			var vc = loaded_vessels[key]
			if (vc is int or vc is float) and int(vc) > 0:
				pd.wonder_vessels[int(key)] = int(vc)
	pd.tiered_tools.clear()
	var loaded_tt = config.get_value("items", "tiered_tools", {})
	if loaded_tt is Dictionary:
		for key in loaded_tt:
			var tq = loaded_tt[key]
			if (tq is int or tq is float) and int(tq) > 0 and TieredTools.is_valid_id(str(key)):
				pd.tiered_tools[str(key)] = int(tq)
	pd.vases.clear()
	var loaded_vases = config.get_value("items", "vases", {})
	if loaded_vases is Dictionary:
		for key in loaded_vases:
			var vq = loaded_vases[key]
			if (vq is int or vq is float) and int(vq) > 0 and Bouquets.is_valid_vase_id(str(key)):
				pd.vases[int(str(key))] = int(vq)
	pd.bouquets.clear()
	var loaded_bq = config.get_value("items", "bouquets", {})
	if loaded_bq is Dictionary:
		for key in loaded_bq:
			var bq = loaded_bq[key]
			if (bq is int or bq is float) and int(bq) > 0 and Bouquets.is_valid_id(str(key)):
				pd.bouquets[str(key)] = int(bq)
	pd.jeweler_jobs = []
	var loaded_jj = config.get_value("items", "jeweler_jobs", [])
	if loaded_jj is Array:
		for e in loaded_jj:
			if e is Dictionary and int(e.get("qty", 0)) > 0 and int(e.get("done", 0)) < int(e.get("qty", 0)):
				pd.jeweler_jobs.append({"id": str(e.get("id", "")), "qty": int(e["qty"]),
					"done": int(e.get("done", 0)), "secs": maxf(1.0, float(e.get("secs", 60.0))),
					"start": float(e.get("start", 0.0))})
	pd.trade_pending_ack = []
	var loaded_ack = config.get_value("items", "trade_pending_ack", [])
	if loaded_ack is Array:
		for e in loaded_ack:
			if e is Dictionary and int(e.get("qty", 0)) > 0:
				pd.trade_pending_ack.append({"key": str(e.get("key", "")), "qty": int(e["qty"])})
	pd.gallery.clear()
	var loaded_gal = config.get_value("items", "gallery", {})
	if loaded_gal is Dictionary:
		for key in loaded_gal:
			var gq = loaded_gal[key]
			if (gq is int or gq is float) and int(gq) > 0:
				pd.gallery[str(key)] = mini(int(gq), pd.GALLERY_CAP_PER_ITEM)
	pd.fertilizer_bags.clear()
	var loaded_fert = config.get_value("items", "fertilizer_bags", {})
	if loaded_fert is Dictionary:
		for key in loaded_fert:
			var fc = loaded_fert[key]
			if (fc is int or fc is float) and int(fc) > 0 and FertilizerData.is_valid_id(str(key)):
				pd.fertilizer_bags[str(key)] = int(fc)

	## Equipped jewelry slots. Only accept ids that are valid jewelry AND fit the
	## slot (defensive against hand-edited/old saves).
	pd.equipped_ring = pd._load_equip_slot(config, "equipped_ring", "ring")
	pd.equipped_necklace = pd._load_equip_slot(config, "equipped_necklace", "necklace")
	pd.equipped_misc = pd._load_equip_slot(config, "equipped_misc", "")

	## Money Gun (local cache of server-authoritative state).
	pd.money_gun_owned = bool(config.get_value("items", "money_gun_owned", false))
	pd.money_gun_level = clampi(int(config.get_value("items", "money_gun_level", 0)), 0, 10)

	## Load crops (harvested garden output — held items sold at the Marketplace)
	var loaded_crops = config.get_value("items", "crops", {})
	pd.crops.clear()
	if loaded_crops is Dictionary:
		for key in loaded_crops:
			var cc = loaded_crops[key]
			if (cc is int or cc is float) and int(cc) > 0:
				pd.crops[str(key)] = int(cc)

	## Load pd.fruits
	var loaded_fruits = config.get_value("items", "fruits", {})
	pd.fruits.clear()
	if loaded_fruits is Dictionary:
		for key in loaded_fruits:
			var fc = loaded_fruits[key]
			if (fc is int or fc is float) and int(fc) > 0:
				pd.fruits[str(key)] = int(fc)

	## Load the save's assigned present variant (-1 = not yet assigned).
	pd.present_variant = int(config.get_value("items", "present_variant", -1))
	if pd.present_variant < -1 or pd.present_variant >= pd.PRESENT_COUNT:
		pd.present_variant = -1

	## Load persisted marketplace UI preferences (qty/sort per tab).
	pd.market_prefs = {}
	var loaded_prefs = config.get_value("ui", "market_prefs", {})
	if loaded_prefs is Dictionary:
		for k in loaded_prefs:
			if loaded_prefs[k] is int or loaded_prefs[k] is float:
				pd.market_prefs[str(k)] = int(loaded_prefs[k])

	## Load pd.gemstones (new compact format). Legacy gems were already migrated above during pd.inventory load.
	var loaded_gems = config.get_value("gemstones", "counts", {})
	if loaded_gems is Dictionary:
		for key in loaded_gems:
			var count = loaded_gems[key]
			if count is int and count > 0:
				pd.gemstones[str(key)] = pd.gemstones.get(str(key), 0) + int(count)
			elif count is float and int(count) > 0:
				pd.gemstones[str(key)] = pd.gemstones.get(str(key), 0) + int(count)

	## Load polished gems
	pd.polished_gems.clear()
	var loaded_polished = config.get_value("gemstones", "polished", {})
	if loaded_polished is Dictionary:
		for key in loaded_polished:
			var pc = loaded_polished[key]
			if (pc is int or pc is float) and int(pc) > 0:
				pd.polished_gems[str(key)] = int(pc)

	## Load redeemed cheat codes
	var loaded_codes = config.get_value("cheats", "redeemed_codes", [])
	if loaded_codes is Array:
		pd.redeemed_codes.clear()
		for code in loaded_codes:
			if code is String:
				pd.redeemed_codes.append(code)
	else:
		pd.redeemed_codes.clear()
	var loaded_pending = config.get_value("cheats", "pending_promo_codes", [])
	pd.pending_promo_codes.clear()
	if loaded_pending is Array:
		for code in loaded_pending:
			if code is String:
				pd.pending_promo_codes.append(code)
	pd.cash_stash_lifetime_granted = int(config.get_value("cheats", "cash_stash_lifetime_granted", 0))

	## Load pd.prospectors
	var loaded_prospectors = config.get_value("prospectors", "owned", {})
	pd.prospectors.clear()
	if loaded_prospectors is Dictionary:
		for key in loaded_prospectors:
			if loaded_prospectors[key] is int or loaded_prospectors[key] is float:
				pd.prospectors[str(key)] = int(loaded_prospectors[key])
	pd.prospector_last_tick = config.get_value("prospectors", "last_tick", 0.0)

	## Load guild membership
	pd.guild_id   = str(config.get_value("guild", "id",   ""))
	pd.guild_role = str(config.get_value("guild", "role", ""))

	if pd.inventory.is_empty():
		_give_starting_inventory(pd)
		save_data(pd)
	elif _did_reprice_migration:
		## Persist the one-time repricing migration now that the full save state
		## is loaded, so it's recorded and never runs again for this save.
		save_data(pd)


## Validates loaded data for semantic corruption.
## Returns true if data is valid, false if corrupted.
static func _validate_loaded_data(pd: Node, p_coins: int, p_level: int, p_xp: int, p_storage: int, p_inventory, p_inventory_counts = null) -> bool:
	## Coins must be non-negative
	if p_coins < 0:
		return false

	## Level must be >= 1
	if p_level < 1:
		return false

	## XP negative is recoverable — do not treat as corruption (will be clamped to 1 on load)

	## Storage upgrades must be within valid range
	if p_storage < 0 or p_storage > pd.MAX_STORAGE_UPGRADES:
		return false

	var max_type: int = Piece.Type.values().size() - 1

	## New compact format takes precedence when present: { type_int: count }.
	if p_inventory_counts != null:
		if not p_inventory_counts is Dictionary:
			return false
		for type_key in p_inventory_counts:
			var t := int(type_key)
			if t < 0 or t > max_type:
				return false
			if int(p_inventory_counts[type_key]) < 0:
				return false
		return true

	## Legacy format — pd.inventory must be an array of item dicts.
	if not p_inventory is Array:
		return false

	## Validate each pd.inventory item has valid structure
	for item in p_inventory:
		if not item is Dictionary:
			return false
		var item_type = item.get("type", null)
		if item_type is String and item_type == "gemstone":
			# Legacy gemstone item — will be migrated, just needs gem_type
			if not item.has("gem_type"):
				return false
		else:
			# Pho tile item — needs type (int) and direction
			if not item.has("type") or not item.has("direction"):
				return false
			var piece_type: int = int(item["type"])
			if piece_type < 0 or piece_type > max_type:
				return false

	return true


## Attempts to recover from the last good backup (path + ".bak") written by the
## atomic save. Promotes the backup to the primary save and reloads. Returns
## true if recovery succeeded. Guarded so a bad backup can't loop forever.
static func _try_restore_from_backup(pd: Node) -> bool:
	if pd._attempted_backup_restore:
		return false
	pd._attempted_backup_restore = true

	var bak_path: String = pd.SAVE_PATH + ".bak"
	if not FileAccess.file_exists(bak_path):
		return false

	## Only trust the backup if it loads AND passes the same semantic checks.
	var probe := ConfigFile.new()
	if probe.load(bak_path) != OK:
		return false
	var b_coins: int = probe.get_value("player", "coins", pd.DEFAULT_COINS)
	var b_level: int = probe.get_value("player", "level", pd.DEFAULT_LEVEL)
	var b_xp: int = probe.get_value("player", "xp", 0)
	var b_storage: int = probe.get_value("player", "storage_upgrades", 0)
	var b_inv_counts = probe.get_value("player", "inventory_counts", null)
	var b_inv = probe.get_value("player", "inventory", [])
	if not _validate_loaded_data(pd, b_coins, b_level, b_xp, b_storage, b_inv, b_inv_counts):
		return false

	## Promote the backup to the primary save, then reload from it.
	var dir := DirAccess.open("user://")
	if dir == null:
		return false
	dir.remove(pd.SAVE_PATH)  ## ignore result
	if dir.copy(bak_path, pd.SAVE_PATH) != OK:
		return false
	push_warning("PlayerData: primary save was bad; recovered from backup.")
	load_data(pd)
	return true


## Handles corrupted save data: resets to defaults and signals corruption. (Req 7.5)
static func _handle_corrupted_save(pd: Node) -> void:
	if pd.has_node("/root/DebugRecorder"):
		DebugRecorder.record_event("save", "Corrupted save detected; attempting backup restore", {}, "error")
	## Before wiping to defaults, try to recover from the last good backup that
	## the atomic save keeps. This is what saves a player from a truncated /
	## corrupt primary save (e.g. app killed mid-write).
	if _try_restore_from_backup(pd):
		if pd.has_node("/root/DebugRecorder"):
			DebugRecorder.record_event("save", "Restored save from backup", {}, "warn")
		return

	pd.corruption_detected = true
	## Reset all values to defaults
	pd.player_name = pd.DEFAULT_NAME
	pd.level = pd.DEFAULT_LEVEL
	pd.peak_level = pd.DEFAULT_LEVEL
	pd._pending_coin_reason = "corrupt_save_reset"
	pd.coins = pd.DEFAULT_COINS
	pd.xp = 0
	pd.storage_upgrades = 0
	pd.inventory.clear()
	pd.gemstones.clear()
	pd.polished_gems.clear()
	pd.shop_pool.clear()
	pd.shop_pool_timestamp = 0.0
	pd.daily_streak = 0
	pd.daily_last_claim = 0.0
	pd.market_refreshes_used = 0
	pd.market_refresh_day = -1
	pd.mission_refreshes_used = 0
	pd.mission_refresh_day = -1
	pd.tools.clear()
	pd.tool_shop_pool.clear()
	pd.tool_shop_timestamp = 0.0
	pd.diamond_ring_count = 0
	pd.jewelry.clear()
	pd.equipped_ring = ""
	pd.equipped_necklace = ""
	pd.equipped_misc = ""
	pd.money_gun_owned = false
	pd.money_gun_level = 0
	pd.fruits.clear()
	pd.crops.clear()
	## Give fresh starting pd.inventory
	_give_starting_inventory(pd)
	save_data(pd)
	## Notify listeners (UI can display a message to the player)
	pd.save_corrupted.emit()

static func _give_starting_inventory(pd: Node) -> void:
	## Start with a basic set of pawns and soldiers
	for i in range(10):
		pd.inventory.append({"type": int(Piece.Type.PAWN), "direction": int(PieceDefinition.Direction.NONE)})
	for i in range(5):
		pd.inventory.append({"type": int(Piece.Type.SOLDIER), "direction": int(PieceDefinition.Direction.NORTH)})
	for i in range(2):
		pd.inventory.append({"type": int(Piece.Type.MAGE), "direction": int(PieceDefinition.Direction.NORTH)})
	pd.inventory.append({"type": int(Piece.Type.WATCHTOWER), "direction": int(PieceDefinition.Direction.NONE)})
	pd.inventory.append({"type": int(Piece.Type.CLERGY), "direction": int(PieceDefinition.Direction.NONE)})
	## Generate initial shop pool
	pd._generate_shop_pool()


