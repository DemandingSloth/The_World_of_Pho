extends Node

## Autoload: NotificationWatcher
## Polls game state on a timer and fires in-app banners (via GameNotification)
## when notable things become ready, honoring the per-category settings on
## PlayerData. In-app only — does not schedule OS/background notifications.
##
## Triggers:
##   - Daily bonus: when the daily bonus becomes claimable.
##   - Garden / Saw / Foundry: when the player's chosen share (1/2, 3/4 or
##     Max — a percent on PlayerData) of the total is ready:
##       garden:  crops ready out of crops planted, per garden
##       saw:     gems finished out of gems in the saw
##       foundry: bars finished out of ores in the foundry
##     Each fires once, then re-arms when it drops back below the share.
##   - Orchard: a reminder every 3 hr / 6 hr / day (since the last harvest or
##     reminder) while any tree has fruit ready.
##   - Missions: when a mission slot becomes ready to claim.

const POLL_INTERVAL := 10.0                 ## Seconds between readiness checks

const MOTD_TEXT := "Be the good you want to see in the world"

var _daily_notified: bool = false            ## True while the daily banner is "used up"
## Threshold-based alerts: each stays "armed as used" until the ready count
## drops back below the player's chosen threshold, then re-arms.
var _garden_notified: bool = false           ## Garden reached its row threshold
var _saw_notified: bool = false              ## Saw reached its item threshold
var _foundry_notified: bool = false          ## Foundry reached its item threshold
## Per-slot flag: true while we've already alerted that this slot's current
## mission is ready to claim. Re-arms when the slot rolls a new mission.
var _mission_slots_notified: Dictionary = {} ## slot (int) -> true (already alerted)

## Message-of-the-day scheduling. Each day we pick a random target time-of-day
## (seconds since local midnight); the banner fires the first poll at/after it.
var _motd_day: int = -1                      ## Day index the target below was chosen for
var _motd_target_seconds: int = 0            ## Seconds-since-midnight to fire at


func _ready() -> void:
	var timer := Timer.new()
	timer.wait_time = POLL_INTERVAL
	timer.autostart = true
	timer.timeout.connect(_check_all)
	add_child(timer)
	## Wait until the Home screen has rendered and settled before running the
	## first readiness scan (so lazy World/Business hubs aren't woken on Frame 2).
	get_tree().create_timer(3.0).timeout.connect(_check_all)


func _check_all() -> void:
	_check_message_of_the_day()
	_check_daily_bonus()
	_check_garden()
	_check_orchard()
	_check_saw()
	_check_foundry()
	_check_missions()


## ── Missions ───────────────────────────────────────────────────

## Fires once when a mission slot becomes ready to claim (progress met, not yet
## claimed). Re-arms per slot when that slot rolls a new mission, so each newly
## completed mission alerts once.
func _check_missions() -> void:
	if not PlayerData.is_notification_enabled("missions"):
		return
	if get_node_or_null("/root/MissionBoard") == null:
		return
	var ready_count := 0
	for slot in range(MissionBoard.missions.size()):
		var m = MissionBoard.missions[slot]
		var is_ready := m != null and not bool(m.get("claimed", false)) \
			and int(m.get("progress", 0)) >= int(m.get("required", 1))
		if is_ready:
			if not _mission_slots_notified.get(slot, false):
				_mission_slots_notified[slot] = true
				ready_count += 1
		else:
			## Slot not ready (unclaimed-incomplete, claimed, or rerolled) — re-arm.
			_mission_slots_notified.erase(slot)

	## Condense multiple slots that became ready this poll into one banner.
	if ready_count == 1:
		GameNotification.show_message(
			"📋 Mission Complete",
			"A mission is ready to claim on the Mission Board!",
			"", "mission_board")
	elif ready_count > 1:
		GameNotification.show_message(
			"📋 Missions Complete",
			"%d missions are ready to claim!" % ready_count,
			"", "mission_board")


## ── Share helpers ──────────────────────────────────────────────

## True when at least `pct` percent of `total` is ready (and something is).
static func _share_reached(ready: int, total: int, pct: int) -> bool:
	return total > 0 and ready > 0 and ready * 100 >= total * clampi(pct, 1, 100)

## "Half", "Three quarters" or "All" for a percent threshold.
static func _share_word(pct: int) -> String:
	if pct >= 100:
		return "All"
	if pct >= 75:
		return "Three quarters"
	return "Half"


## ── Workshop saw ───────────────────────────────────────────────

## Fires once when the chosen share of the gems in the saw is polished.
## Re-arms when it drops back below that share (e.g. collected).
func _check_saw() -> void:
	if not PlayerData.is_notification_enabled("workshop"):
		return
	if get_node_or_null("/root/World") == null:
		return
	if not World.is_workshop_loaded() and not FileAccess.file_exists("user://workshop_save.cfg"):
		return
	var pct: int = PlayerData.get_notification_threshold("workshop")
	var ready: int = World.workshop.get_ready_count()
	var total: int = World.workshop.get_saw_load()
	if _share_reached(ready, total, pct):
		if not _saw_notified:
			_saw_notified = true
			GameNotification.show_message(
				"🪚 Gems Polished",
				"%s of your saw is done: %s of %s gems ready to collect!" % [
					_share_word(pct), PlayerData.format_number(ready), PlayerData.format_number(total)],
				"", "workshop")
	else:
		_saw_notified = false


## ── Workshop foundry ───────────────────────────────────────────

## Fires once when the chosen share of the ores in the foundry is smelted.
## Re-arms when it drops back below that share.
func _check_foundry() -> void:
	if not PlayerData.is_notification_enabled("foundry"):
		return
	if get_node_or_null("/root/World") == null:
		return
	if not World.is_workshop_loaded() and not FileAccess.file_exists("user://workshop_save.cfg"):
		return
	if not World.workshop.has_method("get_foundry_ready_count"):
		return
	var pct: int = PlayerData.get_notification_threshold("foundry")
	var ready: int = World.workshop.get_foundry_ready_count()
	var total: int = World.workshop.get_foundry_load()
	if _share_reached(ready, total, pct):
		if not _foundry_notified:
			_foundry_notified = true
			GameNotification.show_message(
				"🏭 Bars Ready",
				"%s of your foundry is done: %s of %s bars ready to collect!" % [
					_share_word(pct), PlayerData.format_number(ready), PlayerData.format_number(total)],
				"", "workshop")
	else:
		_foundry_notified = false


## ── Message of the Day ─────────────────────────────────────────

## Fires the inspirational banner once per day at a random time. If the app
## isn't open when the target time passes, it shows the next time the app is
## open that day. Persisted so it fires only once per calendar day.
func _check_message_of_the_day() -> void:
	var today := int(TrustedClock.now() / 86400.0)

	## Already shown today? Nothing to do.
	if PlayerData.motd_last_shown_day == today:
		return

	## Choose a fresh random target time for this day (once per day).
	if _motd_day != today:
		_motd_day = today
		_motd_target_seconds = randi() % 86400  ## Any second of the day

	## Seconds elapsed since local midnight.
	var t := TrustedClock.local_datetime_dict()
	var now_seconds: int = int(t["hour"]) * 3600 + int(t["minute"]) * 60 + int(t["second"])

	if now_seconds >= _motd_target_seconds:
		PlayerData.motd_last_shown_day = today
		PlayerData.save_data()
		GameNotification.show_message("💚 Daily Message", _daily_message())


## Picks the day's uplifting message. The Valentine's Valor shop (Business
## District) unlocks extra messages (one per level); when active, draw from that
## pool. Otherwise use the default message of the day.
func _daily_message() -> String:
	if get_node_or_null("/root/Business") != null \
			and (Business.is_district_loaded() or FileAccess.file_exists("user://business_save.cfg")):
		var msgs: Array = Business.district.active_valentine_messages()
		if not msgs.is_empty():
			return str(msgs[randi() % msgs.size()])
	return MOTD_TEXT


## ── Daily bonus ────────────────────────────────────────────────

func _check_daily_bonus() -> void:
	if not PlayerData.is_notification_enabled("daily_bonus"):
		return
	var claimable: bool = PlayerData.can_claim_daily()
	if claimable and not _daily_notified:
		_daily_notified = true
		GameNotification.show_message(
			"🎁 Daily Bonus Ready",
			"Claim your daily reward on the home screen!",
			"", "home")
	elif not claimable:
		## Reset once claimed / no longer available, so it can fire again tomorrow.
		_daily_notified = false


## ── Garden ─────────────────────────────────────────────────────

func _check_garden() -> void:
	if not PlayerData.is_notification_enabled("garden"):
		return
	if get_node_or_null("/root/World") == null:
		return
	if not World.is_garden_loaded() and not FileAccess.file_exists("user://garden_save.cfg"):
		return
	var garden: Node = World.garden

	## Share of planted crops that are ready, checked for each owned garden
	## (Garden 1 and, if bought, Garden 2) no matter which one is being viewed.
	var pct: int = PlayerData.get_notification_threshold("garden")
	var gardens: Array = garden.get_owned_gardens()
	var ready_names: Array = []
	for g in gardens:
		var rows: int = int(g["rows"])
		var cols: int = int(g["cols"])
		var cells: Array = g["grid"]
		var planted := 0
		var ready := 0
		for r in range(mini(rows, cells.size())):
			for c in range(mini(cols, cells[r].size())):
				var cell = cells[r][c]
				if cell != null:
					planted += 1
					if garden.is_cell_harvestable(cell):
						ready += 1
		if _share_reached(ready, planted, pct):
			ready_names.append("Garden %d" % (int(g["index"]) + 1))

	if not ready_names.is_empty():
		if not _garden_notified:
			_garden_notified = true
			## Only name the garden when the player owns more than one.
			var where: String = "your garden" if gardens.size() <= 1 else " & ".join(ready_names)
			GameNotification.show_message(
				"🌾 Garden Ready",
				"%s of %s is ready to harvest!" % [_share_word(pct), where],
				"", "garden")
	else:
		_garden_notified = false


## ── Orchard ────────────────────────────────────────────────────

func _check_orchard() -> void:
	if not PlayerData.is_notification_enabled("orchard"):
		return
	if get_node_or_null("/root/World") == null:
		return
	if not World.is_orchard_loaded() and not FileAccess.file_exists("user://orchard_save.cfg"):
		return
	var orchard: Node = World.orchard

	## Reminder: fires when fruit is ready and the chosen interval (3 hr / 6 hr
	## / daily) has passed since the last orchard harvest or the last reminder,
	## whichever is later. Repeats on that interval until the player harvests.
	var ready_trees := 0
	for r in range(orchard.orchard_rows):
		for c in range(orchard.orchard_cols):
			if orchard.get_available_fruit(r, c) >= 1:
				ready_trees += 1
	if ready_trees <= 0:
		return

	var hours: int = maxi(1, PlayerData.get_notification_threshold("orchard"))
	var since: float = maxf(float(orchard.last_harvest_time), PlayerData.notify_orchard_last_alert)
	var now := TrustedClock.now()
	if now - since < hours * 3600.0:
		return
	PlayerData.notify_orchard_last_alert = now
	PlayerData.save_data()
	GameNotification.show_message(
		"🍎 Orchard Harvest",
		"%d tree%s have fruit ready to pick!" % [ready_trees, "" if ready_trees == 1 else "s"],
		"", "orchard")
