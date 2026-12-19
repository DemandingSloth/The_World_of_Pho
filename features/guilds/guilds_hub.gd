extends Node

## Autoload: Guilds
## Lazy-initialized hub for all Guilds subsystems.
## Child nodes are only instantiated on first property access so players who
## never open Guilds pay zero startup cost.

const GUILD_MANAGER_UID := "uid://byxu3d1c6fcbh"
const GUILD_GARDEN_UID := "uid://ceou1ppmhx8xc"
const GUILD_MINE_UID := "uid://cf6dgbeg3orqr"
const GUILD_STOCKPILE_UID := "uid://dool3jp66riu"
const GUILD_LEADERBOARD_UID := "uid://66eo0mshctno"
const GUILD_PRODUCTION_UID := "uid://g5bpxwc6dxee"
const GUILD_STORE_UID := "uid://b8iu27hvma2re"

var _manager: Node = null
var _garden: Node = null
var _mine: Node = null
var _stockpile: Node = null
var _leaderboard: Node = null
var _production: Node = null
var _store: Node = null

var manager: Node:
	get:
		if _manager == null:
			var script: GDScript = load(GUILD_MANAGER_UID) as GDScript
			_manager = script.new()
			_manager.name = "GuildManager"
			add_child(_manager)
		return _manager

var garden: Node:
	get:
		if _garden == null:
			var script: GDScript = load(GUILD_GARDEN_UID) as GDScript
			_garden = script.new()
			_garden.name = "GuildGarden"
			add_child(_garden)
		return _garden

var mine: Node:
	get:
		if _mine == null:
			var script: GDScript = load(GUILD_MINE_UID) as GDScript
			_mine = script.new()
			_mine.name = "GuildMine"
			add_child(_mine)
		return _mine

var stockpile: Node:
	get:
		if _stockpile == null:
			var script: GDScript = load(GUILD_STOCKPILE_UID) as GDScript
			_stockpile = script.new()
			_stockpile.name = "GuildStockpile"
			add_child(_stockpile)
		return _stockpile

var leaderboard: Node:
	get:
		if _leaderboard == null:
			var script: GDScript = load(GUILD_LEADERBOARD_UID) as GDScript
			_leaderboard = script.new()
			_leaderboard.name = "GuildLeaderboard"
			add_child(_leaderboard)
		return _leaderboard

var production: Node:
	get:
		if _production == null:
			var script: GDScript = load(GUILD_PRODUCTION_UID) as GDScript
			_production = script.new()
			_production.name = "GuildProduction"
			add_child(_production)
		return _production

var store: Node:
	get:
		if _store == null:
			var script: GDScript = load(GUILD_STORE_UID) as GDScript
			_store = script.new()
			_store.name = "GuildStore"
			add_child(_store)
		return _store
