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


## Returns the list of notifications that would be scheduled if the app
## went to background right now: [{id, title, message, delay_seconds, target}].
func get_upcoming_notifications() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var now: float = TrustedClock.now()

	## Garden: notify when the earliest growing crop finishes
	if PlayerData.is_notification_enabled("garden") and get_node_or_null("/root/Garden") != null:
		var garden_secs := _get_garden_next_ready_seconds(now)
		if garden_secs > 0:
			items.append({
				"id": ID_GARDEN,
				"title": "🌱 Garden Ready",
				"message": "Your garden crops are ready to harvest!",
				"delay_seconds": garden_secs,
				"target": "garden",
			})

	## Workshop Saw: notify when the next batch finishes (if none ready yet)
	if PlayerData.is_notification_enabled("workshop") and get_node_or_null("/root/Workshop") != null:
		if not Workshop.saw_queue.is_empty() and Workshop.get_ready_count() == 0:
			var saw_secs := int(ceil(Workshop.saw_start + Workshop.get_saw_cut_time() - now))
			if saw_secs > 0:
				items.append({
					"id": ID_WORKSHOP_SAW,
					"title": "🪚 Gems Polished",
					"message": "Polished gems are ready to collect in the Workshop!",
					"delay_seconds": saw_secs,
					"target": "workshop",
				})

	## Workshop Foundry: notify when the next batch finishes (if none ready yet)
	if PlayerData.is_notification_enabled("foundry") and get_node_or_null("/root/Workshop") != null:
		if not Workshop.foundry_queue.is_empty() and Workshop.get_foundry_ready_count() == 0:
			var foundry_secs := int(ceil(Workshop.foundry_start + Workshop.get_foundry_smelt_time() - now))
			if foundry_secs > 0:
				items.append({
					"id": ID_WORKSHOP_FOUNDRY,
					"title": "🏭 Bars Ready",
					"message": "Smelted bars are ready to collect in the Workshop!",
					"delay_seconds": foundry_secs,
					"target": "workshop",
				})

	## Orchard: notify when the next tree produces fruit (if none ready yet)
	if PlayerData.is_notification_enabled("orchard") and get_node_or_null("/root/Orchard") != null:
		var orchard_secs := _get_orchard_next_ready_seconds()
		if orchard_secs > 0:
			items.append({
				"id": ID_ORCHARD,
				"title": "🍎 Orchard Harvest",
				"message": "Your orchard trees have fruit ready to harvest!",
				"delay_seconds": orchard_secs,
				"target": "orchard",
			})

	## Daily Bonus: notify when the daily reward becomes claimable
	if PlayerData.is_notification_enabled("daily_bonus") and not PlayerData.can_claim_daily() and PlayerData.daily_last_claim > 0.0:
		var daily_secs := int(ceil(PlayerData.daily_last_claim + PlayerData.DAILY_RESET_HOURS * 3600.0 - now))
		if daily_secs > 0:
			items.append({
				"id": ID_DAILY_BONUS,
				"title": "🎁 Next Daily Bonus",
				"message": "Your next daily reward will be ready to claim.",
				"delay_seconds": daily_secs,
				"target": "home",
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

func _get_garden_next_ready_seconds(now: float) -> int:
	var earliest: float = INF
	for row in Garden.grid:
		if not (row is Array):
			continue
		for cell in row:
			if cell == null or not (cell is Dictionary):
				continue
			var ptype: int = int(cell.get("plant_type", -1))
			if ptype < 0 or ptype >= Garden.PLANT_DEFS.size():
				continue
			var ptime: float = float(cell.get("plant_time", 0.0))
			var harvest_time: float = float(Garden.PLANT_DEFS[ptype].get("harvest_time", 0.0))
			var rem: float = ptime + harvest_time - now
			if rem > 0.0 and rem < earliest:
				earliest = rem
	if earliest == INF:
		return 0
	return int(ceil(earliest))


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
