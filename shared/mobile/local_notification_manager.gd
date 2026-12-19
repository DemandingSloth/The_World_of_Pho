extends Node

## Autoload: LocalNotificationManager
## Wraps the native kyoz/godot-local-notification plugin (Android & iOS).
## Safely no-ops on desktop/editor or when the native plugin is not yet installed.
##
## Usage:
##   LocalNotificationManager.schedule_notification(
##       LocalNotificationManager.ID_GARDEN,
##       "Garden Ready",
##       "Your garden crops are ready to harvest!",
##       300
##   )

const ID_GARDEN := 1001
const ID_ORCHARD := 1002
const ID_WORKSHOP_SAW := 1003
const ID_WORKSHOP_FOUNDRY := 1004
const ID_DAILY_BONUS := 1005

## Orchard reminders: schedules at most one upcoming reminder (using ID_ORCHARD)
## when fruit is ready or will become ready, honoring the player's 3h/6h/24h
## cadence since their last harvest or last in-app alert.
const ID_ORCHARD_REMINDER_BASE := 2000
const ORCHARD_REMINDER_MAX := 16   ## Kept for cancel_all() cleanup of legacy IDs

var _plugin: Object = null


func _ready() -> void:
	if Engine.has_singleton("LocalNotification"):
		_plugin = Engine.get_singleton("LocalNotification")
		print("[LocalNotificationManager] Plugin loaded: ", _plugin)
		if not _plugin.isPermissionGranted():
			_plugin.requestPermission()
	else:
		print("[LocalNotificationManager] LocalNotification singleton NOT found")


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_RESUMED:
			cancel_all()
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST:
			_schedule_on_background()


## Returns true when the native LocalNotification singleton is loaded (Android/iOS).
func is_available() -> bool:
	return _plugin != null


## Returns true when OS notification permission is granted.
func is_permission_granted() -> bool:
	return _plugin != null and _plugin.isPermissionGranted()


## Cap delay at 21 days so delay_seconds * 1000 never overflows 32-bit signed int ms on Android.
const MAX_DELAY_SECONDS := 21 * 86400

## Schedules a one-shot local notification after `delay_seconds` (> 0).
func schedule_notification(id: int, title: String, message: String, delay_seconds: int) -> void:
	if _plugin == null or delay_seconds <= 0 or delay_seconds > MAX_DELAY_SECONDS:
		return
	print("[LocalNotificationManager] Scheduling id=%d in %ds: %s" % [id, delay_seconds, title])
	_plugin.show(title, message, delay_seconds, id)


## Cancels a single scheduled notification by ID.
func cancel_notification(id: int) -> void:
	if _plugin == null:
		return
	_plugin.cancel(id)


## Cancels all scheduled local notifications.
func cancel_all() -> void:
	if _plugin == null:
		return
	for id in [ID_GARDEN, ID_ORCHARD, ID_WORKSHOP_SAW, ID_WORKSHOP_FOUNDRY, ID_DAILY_BONUS, 999]:
		_plugin.cancel(id)
	for n in range(ORCHARD_REMINDER_MAX):
		_plugin.cancel(ID_ORCHARD_REMINDER_BASE + n)


## Returns the list of notifications that would be scheduled if the app
## went to background right now: [{id, title, message, delay_seconds, target}].
func get_upcoming_notifications() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var now: float = TrustedClock.now()

	## Garden / Saw / Foundry honor the player's 1/2 · 3/4 · Max setting (a
	## percent on PlayerData), the same rule as the in-game banners
	## (NotificationWatcher): fire when that share of the total is ready.

	## Garden: when the chosen share of planted crops is ready (or 100% if that
	## share was already reached and crops are still growing).
	if PlayerData.is_notification_enabled("garden") and get_node_or_null("/root/World") != null:
		if get_node_or_null("/root/LazyLoader") != null:
			LazyLoader.ensure_initialized("Garden", World.garden.load_data)
		var g_pct: int = PlayerData.get_notification_threshold("garden")
		var garden_res := _get_garden_next_ready(now, g_pct)
		var garden_secs := int(garden_res.get("secs", 0))
		if garden_secs > 0:
			var used_pct := int(garden_res.get("pct", g_pct))
			items.append({
				"id": ID_GARDEN,
				"title": "🌾 Garden Ready",
				"message": "%s of your garden is ready to harvest!" % _share_word(used_pct),
				"delay_seconds": garden_secs,
				"target": "garden",
			})

	## Workshop Saw: when the chosen share (or 100% if already past it) is polished.
	if PlayerData.is_notification_enabled("workshop") and get_node_or_null("/root/World") != null:
		if get_node_or_null("/root/LazyLoader") != null:
			LazyLoader.ensure_initialized("Workshop", World.workshop.load_data)
		var saw_item := _build_workshop_upcoming(
			now, ID_WORKSHOP_SAW, "🪚 Gems Polished", "saw", "gems",
			PlayerData.get_notification_threshold("workshop"),
			World.workshop.get_saw_load(), World.workshop.get_ready_count(),
			World.workshop.saw_start, World.workshop.get_saw_cut_time(), World.workshop.get_saw_parallelism())
		if not saw_item.is_empty():
			items.append(saw_item)

	## Workshop Foundry: when the chosen share (or 100% if already past it) is smelted.
	if PlayerData.is_notification_enabled("foundry") and get_node_or_null("/root/World") != null:
		if get_node_or_null("/root/LazyLoader") != null:
			LazyLoader.ensure_initialized("Workshop", World.workshop.load_data)
		var foundry_item := _build_workshop_upcoming(
			now, ID_WORKSHOP_FOUNDRY, "🏭 Bars Ready", "foundry", "bars",
			PlayerData.get_notification_threshold("foundry"),
			World.workshop.get_foundry_load(), World.workshop.get_foundry_ready_count(),
			World.workshop.foundry_start, World.workshop.get_foundry_smelt_time(), World.workshop.get_foundry_parallelism())
		if not foundry_item.is_empty():
			items.append(foundry_item)

	## Orchard: schedule a single reminder when fruit is ready (or will be
	## ready), respecting the player's 3h/6h/24h cadence since last harvest or
	## last alert. Skips scheduling if there are no fruit-producing trees.
	if PlayerData.is_notification_enabled("orchard") and get_node_or_null("/root/World") != null:
		var orchard_item := _build_orchard_upcoming(now)
		if not orchard_item.is_empty():
			items.append(orchard_item)

	## Daily Bonus: when the daily reward cooldown expires (24h from last claim).
	if PlayerData.is_notification_enabled("daily_bonus") and not PlayerData.can_claim_daily():
		var daily_secs := int(ceil(PlayerData.get_daily_cooldown_remaining()))
		if daily_secs > 0:
			items.append({
				"id": ID_DAILY_BONUS,
				"title": "🎁 Daily Bonus Ready",
				"message": "Claim your daily reward on the home screen!",
				"delay_seconds": daily_secs,
				"target": "home",
			})

	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["delay_seconds"]) < int(b["delay_seconds"])
	)
	return items


## Called when the app goes to background or closes.
## Schedules OS notifications for Garden, Workshop (Saw & Foundry), Orchard, Daily Bonus.
func _schedule_on_background() -> void:
	if _plugin == null:
		return
	cancel_all()
	var upcoming := get_upcoming_notifications()
	_log_background_diagnostics(upcoming)
	for item in upcoming:
		schedule_notification(
			int(item["id"]),
			str(item["title"]),
			str(item["message"]),
			int(item["delay_seconds"])
		)


func _log_background_diagnostics(upcoming: Array[Dictionary]) -> void:
	var g_info := "off"
	if PlayerData.is_notification_enabled("garden") and get_node_or_null("/root/World") != null:
		var planted := 0
		for g in World.garden.get_owned_gardens():
			for row_arr in g["grid"]:
				if row_arr is Array:
					for cell in row_arr:
						if cell is Dictionary and cell.has("plant_type"):
							planted += 1
		g_info = "on(planted=%d,pct=%d)" % [planted, PlayerData.get_notification_threshold("garden")]

	var s_info := "off"
	if PlayerData.is_notification_enabled("workshop") and get_node_or_null("/root/World") != null:
		s_info = "on(load=%d,ready=%d,start=%.0f,cut=%.1f,pct=%d)" % [
			World.workshop.get_saw_load(), World.workshop.get_ready_count(), World.workshop.saw_start,
			World.workshop.get_saw_cut_time(), PlayerData.get_notification_threshold("workshop")]

	var f_info := "off"
	if PlayerData.is_notification_enabled("foundry") and get_node_or_null("/root/World") != null:
		f_info = "on(load=%d,ready=%d,start=%.0f,smelt=%.1f,pct=%d)" % [
			World.workshop.get_foundry_load(), World.workshop.get_foundry_ready_count(), World.workshop.foundry_start,
			World.workshop.get_foundry_smelt_time(), PlayerData.get_notification_threshold("foundry")]

	var d_info := "off"
	if PlayerData.is_notification_enabled("daily_bonus"):
		d_info = "on(claimable=%s,rem=%.0f)" % [str(PlayerData.can_claim_daily()), PlayerData.get_daily_cooldown_remaining()]

	print("[LocalNotificationManager] Backgrounded: scheduling %d | garden=%s saw=%s foundry=%s daily=%s" % [
		upcoming.size(), g_info, s_info, f_info, d_info])

## ── Share helpers (match NotificationWatcher's in-game rule) ─────

## Items that must be ready for `pct` percent of `total` (at least 1).
static func _share_target(total: int, pct: int) -> int:
	if total <= 0:
		return 0
	return clampi(int(ceil(float(total) * clampi(pct, 1, 100) / 100.0)), 1, total)

## "Half", "Three quarters" or "All" for a percent setting.
static func _share_word(pct: int) -> String:
	if pct >= 100:
		return "All"
	if pct >= 75:
		return "Three quarters"
	return "Half"


## Seconds until a saw/foundry queue has `target` items finished, or 0 if
## there's nothing to schedule (empty/idle queue, or already reached — the
## in-game banner covers that). The machine finishes `per_batch` items every
## `batch_time` seconds from `start`.
static func _queue_target_seconds(now: float, start: float, batch_time: float,
		per_batch: int, ready_now: int, target: int) -> int:
	if target <= 0 or start <= 0.0 or batch_time <= 0.0 or ready_now >= target:
		return 0
	var batches := int(ceil(float(target) / float(maxi(1, per_batch))))
	var secs := start + batches * batch_time - now
	return int(ceil(secs)) if secs > 0.0 else 0


## Builds an upcoming Workshop (Saw or Foundry) notification. If the chosen
## share is already ready but items are still processing, falls back to 100%.
func _build_workshop_upcoming(now: float, id: int, title: String, machine: String,
		item_word: String, pct: int, total: int, ready_now: int, start: float,
		batch_time: float, per_batch: int) -> Dictionary:
	if get_node_or_null("/root/LazyLoader") != null:
		LazyLoader.ensure_initialized("Workshop", World.workshop.load_data)
	if total <= 0 or ready_now >= total:
		return {}
	var target := _share_target(total, pct)
	var used_pct := pct
	if ready_now >= target:
		target = total
		used_pct = 100
	var secs := _queue_target_seconds(now, start, batch_time, per_batch, ready_now, target)
	if secs <= 0:
		return {}
	return {
		"id": id,
		"title": title,
		"message": "%s of your %s is done: %s of %s %s ready to collect!" % [
			_share_word(used_pct), machine, PlayerData.format_number(target),
			PlayerData.format_number(total), item_word],
		"delay_seconds": secs,
		"target": "workshop",
	}


## Returns {secs, pct} for the earliest owned garden to reach its chosen share
## (or 100% if that share is already ready and crops are still growing).
func _get_garden_next_ready(now: float, pct: int) -> Dictionary:
	var earliest_share: float = INF
	var earliest_full: float = INF
	for g in World.garden.get_owned_gardens():
		var ready_times: Array[float] = []
		var cells: Array = g["grid"]
		for r in range(mini(int(g["rows"]), cells.size())):
			if not (cells[r] is Array):
				continue
			for c in range(mini(int(g["cols"]), cells[r].size())):
				var cell = cells[r][c]
				if not (cell is Dictionary) or not cell.has("plant_type"):
					continue
				var grow: float = World.garden.get_cell_harvest_time(cell)
				if grow <= 0.0:
					continue
				ready_times.append(float(cell.get("plant_time", 0.0)) + grow)
		var target := _share_target(ready_times.size(), pct)
		if target <= 0:
			continue
		ready_times.sort()
		var when: float = ready_times[target - 1]
		if when > now:
			earliest_share = minf(earliest_share, when)
		elif ready_times.back() > now:
			earliest_full = minf(earliest_full, ready_times.back())
	if earliest_share != INF:
		return {"secs": int(ceil(earliest_share - now)), "pct": pct}
	if earliest_full != INF:
		return {"secs": int(ceil(earliest_full - now)), "pct": 100}
	return {}


## Builds a single upcoming orchard notification if any tree has fruit ready
## or will produce fruit, respecting the player's reminder interval since the
## last harvest or last alert. Returns {} if nothing should be scheduled.
func _build_orchard_upcoming(now: float) -> Dictionary:
	if get_node_or_null("/root/LazyLoader") != null:
		LazyLoader.ensure_initialized("Orchard", World.orchard.load_data)

	var ready_trees := 0
	for r in range(mini(World.orchard.orchard_rows, World.orchard.grid.size())):
		var row_arr = World.orchard.grid[r]
		if not (row_arr is Array):
			continue
		for c in range(mini(World.orchard.orchard_cols, row_arr.size())):
			if World.orchard.get_available_fruit(r, c) >= 1:
				ready_trees += 1

	var hours: int = maxi(1, PlayerData.get_notification_threshold("orchard"))
	var interval_secs: float = float(hours) * 3600.0
	var since: float = maxf(float(World.orchard.last_harvest_time), PlayerData.notify_orchard_last_alert)
	var cooldown_rem: float = (since + interval_secs - now) if since > 0.0 else 0.0

	if ready_trees > 0:
		var delay_secs: int = int(ceil(cooldown_rem)) if cooldown_rem > 0.0 else int(interval_secs)
		return {
			"id": ID_ORCHARD,
			"title": "🍎 Orchard Reminder",
			"message": "%d tree%s have fruit ready to pick!" % [ready_trees, "" if ready_trees == 1 else "s"],
			"delay_seconds": maxi(1, delay_secs),
			"target": "orchard",
		}

	var next_secs: int = _get_orchard_next_ready_seconds()
	if next_secs <= 0:
		return {}

	var delay_secs: int = int(ceil(maxf(float(next_secs), cooldown_rem)))
	return {
		"id": ID_ORCHARD,
		"title": "🍎 Orchard Reminder",
		"message": "Fruit is ready to pick in your orchard!",
		"delay_seconds": maxi(1, delay_secs),
		"target": "orchard",
	}


func _get_orchard_next_ready_seconds() -> int:
	var shop_mult: float = 1.0
	if get_node_or_null("/root/Business") != null:
		var m: float = Business.district.orchard_growth_multiplier()
		if m > 0.0:
			shop_mult = m

	var earliest: float = INF
	for r in range(mini(World.orchard.orchard_rows, World.orchard.grid.size())):
		var row_arr = World.orchard.grid[r]
		if not (row_arr is Array):
			continue
		for c in range(mini(World.orchard.orchard_cols, row_arr.size())):
			if World.orchard.get_available_fruit(r, c) >= 1:
				return 0
			var cell = row_arr[c]
			if not (cell is Dictionary) or cell.get("is_stump", false):
				continue
			var stage: int = World.orchard.get_growth_stage(r, c)
			if stage <= 0:
				continue
			var rate: float = World.orchard.get_stage_daily_rate(stage)
			if rate <= 0.0:
				continue
			var def: Dictionary = World.orchard.get_tree_def(int(cell.get("tree_type", 0)))
			if bool(def.get("is_conifer", false)):
				continue
			var harvested: int = int(cell.get("harvested_count", 0))
			var days: float = World.orchard.get_tree_age_days(r, c)
			var speed: float = World.orchard._fert_speed_factor(cell) / shop_mult
			var rem: float = ((float(harvested + 1) / rate - days) * 86400.0) / maxf(0.001, speed)
			if rem > 0.0 and rem < earliest:
				earliest = rem
	if earliest == INF:
		return 0
	return int(ceil(earliest))
