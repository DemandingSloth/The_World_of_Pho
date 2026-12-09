extends Node
## Discord profile badges — autoload `DiscordBadges`.
##
## Badges are granted on the server by the Discord verify bot (migration 124);
## the game only reads them. This autoload:
##   • holds the list of known badges (name, icon, bonus text) — add a badge by
##     adding one entry to BADGES (and having the bot grant that id);
##   • fetches YOUR badges (get_my_badges) and caches them, so the bonuses still
##     work offline until the next successful refresh;
##   • exposes the bonuses the badges give.
##
## Bonuses:
##   pho         — all XP received ×1.03 (applied in PlayerData.award_xp)
##   moonturtle  — +1 egg tag neighbour radius (summed in EggTags with every
##                 other source, e.g. the Smoothie Shop's Kindred Code)

const SAVE_PATH := "user://discord_badges.cfg"
const REFRESH_INTERVAL := 600.0   ## seconds between automatic refreshes

const PHO_XP_MULT := 1.03

## badge id -> { name, server, icon, bonus }
const BADGES := {
	"pho": {
		"name": "Pho Discord",
		"server": "the Pho Discord",
		"icon": "res://icon.svg",
		"bonus": "+3% XP from everything",
	},
	"moonturtle": {
		"name": "Moon Turtle",
		"server": "the Moon Turtle Discord",
		"icon": "res://Assets/Discord/moonturtle.png",
		"bonus": "Eggs also hatch for the tag one either side of yours",
	},
}

signal badges_changed

## Badge ids this player owns (last known from the server).
var owned: Array[String] = []
var _refreshing := false


func _ready() -> void:
	load_data()
	call_deferred("refresh")
	var t := Timer.new()
	t.wait_time = REFRESH_INTERVAL
	t.autostart = true
	t.timeout.connect(func(): refresh())
	add_child(t)


## ── Queries ──────────────────────────────────────────────────────

func has_badge(id: String) -> bool:
	return owned.has(id)

## Known badges this player owns, in BADGES order (unknown ids are skipped).
func owned_known() -> Array[String]:
	var out: Array[String] = []
	for id in BADGES:
		if owned.has(id):
			out.append(id)
	return out

static func is_known(id: String) -> bool:
	return BADGES.has(id)

static func badge_def(id: String) -> Dictionary:
	return BADGES.get(id, {})

static func badge_texture(id: String) -> Texture2D:
	var path := str(BADGES.get(id, {}).get("icon", ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


## ── Bonuses ──────────────────────────────────────────────────────

## Multiplier for all XP received (1.0 = no bonus).
func xp_multiplier() -> float:
	return PHO_XP_MULT if has_badge("pho") else 1.0

## Egg tag neighbour radius from badges (0 = none). EggTags sums this with
## every other source.
func egg_tag_neighbor_radius() -> int:
	return 1 if has_badge("moonturtle") else 0


## ── Server ───────────────────────────────────────────────────────

## Fetches this player's badges. Keeps the cached list if offline / no account.
func refresh() -> void:
	if _refreshing:
		return
	if get_node_or_null("/root/MarketplaceAccount") == null or not MarketplaceAccount.has_account():
		return
	if get_node_or_null("/root/SupabaseClient") == null or not SupabaseClient.is_configured():
		return
	_refreshing = true
	var res: Dictionary = await SupabaseClient.request_json("POST", "/rest/v1/rpc/get_my_badges",
		{"p_device_hash": MarketplaceAccount._device_hash()})
	_refreshing = false
	if not res.get("ok", false):
		return
	var data = res.get("data", null)
	if not (data is Dictionary) or data.has("error") or not (data.get("badges", null) is Array):
		return
	var fresh: Array[String] = []
	for b in data["badges"]:
		var id := str(b)
		if not fresh.has(id):
			fresh.append(id)
	if fresh != owned:
		owned = fresh
		save_data()
		badges_changed.emit()


## ── Persistence ──────────────────────────────────────────────────

func save_data() -> void:
	var c := ConfigFile.new()
	c.set_value("badges", "owned", owned)
	c.save(SAVE_PATH)

func load_data() -> void:
	owned = []
	var c := ConfigFile.new()
	if c.load(SAVE_PATH) != OK:
		return
	var v = c.get_value("badges", "owned", [])
	if v is Array:
		for b in v:
			if not owned.has(str(b)):
				owned.append(str(b))
