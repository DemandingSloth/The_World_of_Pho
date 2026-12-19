extends Node

## Autoload: Social
## Lazy-initialized hub for Social subsystems (Profiles, DiscordBadges, Trades).
## Child nodes are only instantiated on first property access so players who
## never open Social features pay zero startup cost.

const PROFILE_DATA_UID := "uid://cxysfw3wj6i1v"
const DISCORD_BADGES_UID := "uid://31n8n3wjvxmw"
const TRADE_DATA_UID := "uid://bif6u3q3is700"

var _profiles: Node = null
var _discord_badges: Node = null
var _trades: Node = null

var profiles: Node:
	get:
		if _profiles == null:
			var script: GDScript = load(PROFILE_DATA_UID) as GDScript
			_profiles = script.new()
			_profiles.name = "Profiles"
			add_child(_profiles)
		return _profiles

var discord_badges: Node:
	get:
		if _discord_badges == null:
			var script: GDScript = load(DISCORD_BADGES_UID) as GDScript
			_discord_badges = script.new()
			_discord_badges.name = "DiscordBadges"
			add_child(_discord_badges)
		return _discord_badges

var trades: Node:
	get:
		if _trades == null:
			var script: GDScript = load(TRADE_DATA_UID) as GDScript
			_trades = script.new()
			_trades.name = "Trades"
			add_child(_trades)
		return _trades

func is_trades_loaded() -> bool:
	return _trades != null and is_instance_valid(_trades)
