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

## Orchard reminders: a plain timed reminder every 3 hr / 6 hr / day (the
## player's orchard setting, in hours) — it does NOT check the orchard. The
## plugin only schedules one-shot alerts, so we schedule a series covering the
## next ORCHARD_REMINDER_WINDOW_HOURS, each with its own id
## (ID_ORCHARD_REMINDER_BASE + n). They're all cancelled when the game reopens.
const ID_ORCHARD_REMINDER_BASE := 2000
const ORCHARD_REMINDER_WINDOW_HOURS := 48
const ORCHARD_REMINDER_MAX := 16   ## 48 h / 3 h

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


## Schedules a one-shot local notification after `delay_seconds` (> 0).
func schedule_notification(id: int, title: String, message: String, delay_seconds: int) -> void:
	if _plugin == null or delay_seconds <= 0:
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

	## Garden: when the chosen share of planted crops is ready (either garden).
	if PlayerData.is_notification_enabled("garden") and get_node_or_null("/root/Garden") != null:
		var g_pct: int = PlayerData.get_notification_threshold("garden")
		var garden_secs := _get_garden_share_ready_seconds(now, g_pct)
		if garden_secs > 0:
			items.append({
				"id": ID_GARDEN,
				"title": "🌾 Garden Ready",
				"message": "%s of your garden is ready to harvest!" % _share_word(g_pct),
				"delay_seconds": garden_secs,
				"target": "garden",
			})

	## Workshop Saw: when the chosen share of the queued gems is polished.
	if PlayerData.is_notification_enabled("workshop") and get_node_or_null("/root/Workshop") != null:
		var s_pct: int = PlayerData.get_notification_threshold("workshop")
		var s_total: int = Workshop.get_saw_load()
		var s_target := _share_target(s_total, s_pct)
		var saw_secs := _queue_target_seconds(now, Workshop.saw_start, Workshop.get_saw_cut_time(),
			Workshop.get_saw_parallelism(), Workshop.get_ready_count(), s_target)
		if saw_secs > 0:
			items.append({
				"id": ID_WORKSHOP_SAW,
				"title": "🪚 Gems Polished",
				"message": "%s of your saw is done: %s of %s gems ready to collect!" % [
					_share_word(s_pct), PlayerData.format_number(s_target), PlayerData.format_number(s_total)],
				"delay_seconds": saw_secs,
				"target": "workshop",
			})

	## Workshop Foundry: when the chosen share of the queued ores is smelted.
	if PlayerData.is_notification_enabled("foundry") and get_node_or_null("/root/Workshop") != null:
		var f_pct: int = PlayerData.get_notification_threshold("foundry")
		var f_total: int = Workshop.get_foundry_load()
		var f_target := _share_target(f_total, f_pct)
		var foundry_secs := _queue_target_seconds(now, Workshop.foundry_start, Workshop.get_foundry_smelt_time(),
			Workshop.get_foundry_parallelism(), Workshop.get_foundry_ready_count(), f_target)
		if foundry_secs > 0:
			items.append({
				"id": ID_WORKSHOP_FOUNDRY,
				"title": "🏭 Bars Ready",
				"message": "%s of your foundry is done: %s of %s bars ready to collect!" % [
					_share_word(f_pct), PlayerData.format_number(f_target), PlayerData.format_number(f_total)],
				"delay_seconds": foundry_secs,
				"target": "workshop",
			})

	## Orchard: a plain reminder every 3 hr / 6 hr / day after leaving the game
	## (doesn't look at the trees). One alert per interval over the next
	## ORCHARD_REMINDER_WINDOW_HOURS.
	if PlayerData.is_notification_enabled("orchard"):
		var hours: int = maxi(1, PlayerData.get_notification_threshold("orchard"))
		var count := mini(ORCHARD_REMINDER_MAX, maxi(1, ORCHARD_REMINDER_WINDOW_HOURS / hours))
		for n in range(count):
			items.append({
				"id": ID_ORCHARD_REMINDER_BASE + n,
				"title": "🍎 Orchard Reminder",
				"message": "Time to check your orchard for fruit to pick!",
				"delay_seconds": hours * 3600 * (n + 1),
				"target": "orchard",
			})

	return items


## Called when the app goes to background or closes.
## Schedules OS notifications for Garden, Workshop (Saw & Foundry), etc.
func _schedule_on_background() -> void:
	if _plugin == null:
		return
	cancel_all()
	for item in get_upcoming_notifications():
		schedule_notification(
			int(item["id"]),
			str(item["title"]),
			str(item["message"]),
			int(item["delay_seconds"])
		)
	if PlayerData.is_notification_enabled("daily_bonus") and not PlayerData.can_claim_daily() and PlayerData.daily_last_claim > 0.0:
		var daily_secs := int(ceil(PlayerData.daily_last_claim + PlayerData.DAILY_RESET_HOURS * 3600.0 - TrustedClock.now()))
		if daily_secs > 0:
			schedule_notification(
				ID_DAILY_BONUS,
				"🎁 Daily Bonus Ready",
				"Claim your daily reward on the home screen!",
				daily_secs
			)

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


## Seconds until the chosen share of planted crops is ready in ANY owned garden
## (each garden checked on its own, like the in-game banner), using each crop's
## real grow time (prestige, boosts, fertilizer). 0 = nothing to schedule
## (no crops, or a garden has already reached its share).
func _get_garden_share_ready_seconds(now: float, pct: int) -> int:
	var earliest: float = INF
	for g in Garden.get_owned_gardens():
		var ready_times: Array[float] = []
		var cells: Array = g["grid"]
		for r in range(mini(int(g["rows"]), cells.size())):
			if not (cells[r] is Array):
				continue
			for c in range(mini(int(g["cols"]), cells[r].size())):
				var cell = cells[r][c]
				if not (cell is Dictionary) or not cell.has("plant_type"):
					continue
				var grow: float = Garden.get_cell_harvest_time(cell)
				if grow <= 0.0:
					continue
				ready_times.append(float(cell.get("plant_time", 0.0)) + grow)
		var target := _share_target(ready_times.size(), pct)
		if target <= 0:
			continue
		ready_times.sort()
		var when: float = ready_times[target - 1]   ## time the target-th crop is ready
		if when <= now:
			return 0   ## already reached in this garden
		earliest = minf(earliest, when)
	if earliest == INF:
		return 0
	return int(ceil(earliest - now))


func _get_orchard_next_ready_seconds() -> int:
	var earliest: float = INF
	for r in range(Orchard.orchard_rows):
		for c in range(Orchard.orchard_cols):
			if Orchard.get_available_fruit(r, c) >= 1:
				return 0
			var cell = Orchard.grid[r][c]
			if not (cell is Dictionary) or cell.get("is_stump", false):
				continue
			var stage: int = Orchard.get_growth_stage(r, c)
			if stage <= 0:
				continue
			var rate: float = Orchard.get_stage_daily_rate(stage)
			if rate <= 0.0:
				continue
			var def: Dictionary = Orchard.get_tree_def(int(cell.get("tree_type", 0)))
			if bool(def.get("is_conifer", false)):
				continue
			var harvested: int = int(cell.get("harvested_count", 0))
			var days: float = Orchard.get_tree_age_days(r, c)
			var rem: float = (float(harvested + 1) / rate - days) * 86400.0
			if rem > 0.0 and rem < earliest:
				earliest = rem
	if earliest == INF:
		return 0
	return int(ceil(earliest))
