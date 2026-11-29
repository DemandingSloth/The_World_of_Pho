extends Node

## Autoload: PlayerData
## Persistent player profile — name, level, coins, and tile inventory.
## Saved to user://player_save.cfg

const SAVE_PATH := "user://player_save.cfg"
const DEFAULT_NAME := "Player"
const DEFAULT_COINS := 2000
const DEFAULT_LEVEL := 1


## ── Coin Formatting ────────────────────────────────────────────
## Formats a coin amount for display. Uses abbreviated suffixes for large numbers.
## Examples: 1500 -> "1,500", 25000 -> "25K", 1500000 -> "1.5M", 2300000000 -> "2.3B"
static func format_number(amount: int) -> String:
	var negative := amount < 0
	var abs_amount := absi(amount)
	var result: String

	if abs_amount >= 1_000_000_000_000:
		var val := float(abs_amount) / 1_000_000_000_000.0
		result = _format_abbreviated(val, "T")
	elif abs_amount >= 1_000_000_000:
		var val := float(abs_amount) / 1_000_000_000.0
		result = _format_abbreviated(val, "B")
	elif abs_amount >= 1_000_000:
		var val := float(abs_amount) / 1_000_000.0
		result = _format_abbreviated(val, "M")
	elif abs_amount >= 100_000:
		var val := float(abs_amount) / 1_000.0
		result = _format_abbreviated(val, "K")
	else:
		result = _add_commas(abs_amount)

	if negative:
		return "-" + result
	return result


## Helper: format abbreviated value with 1 decimal if < 10, otherwise whole number.
static func _format_abbreviated(val: float, suffix: String) -> String:
	if val < 10.0:
		return "%.1f%s" % [val, suffix]
	elif val < 100.0:
		return "%.1f%s" % [val, suffix]
	else:
		return "%d%s" % [int(val), suffix]


## Helper: add commas to numbers under 100K for readability.
static func _add_commas(amount: int) -> String:
	var s := str(amount)
	var result := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		if count > 0 and count % 3 == 0:
			result = "," + result
		result = s[i] + result
		count += 1
	return result

## Coin rewards per difficulty
const REWARD_EASY   := 50
const REWARD_MEDIUM := 200
const REWARD_HARD   := 500
const REWARD_BRUTAL := 1200

## Max tiles per purchase
const MAX_PURCHASE_QTY := 50

## Max inventory size (base + purchased upgrades)
const BASE_INVENTORY := 50
const STORAGE_UPGRADE_SLOTS := 10  ## Slots per upgrade purchase
const STORAGE_UPGRADE_COST := 1000  ## Coins per upgrade
const MAX_STORAGE_UPGRADES := 10  ## Max purchases (50 + 10*10 = 150 max)
var storage_upgrades: int = 0  ## How many upgrades purchased

## Convenience property for current max inventory (used everywhere)
var MAX_INVENTORY: int:
	get: return BASE_INVENTORY + (storage_upgrades * STORAGE_UPGRADE_SLOTS)

## Autosave interval (seconds)
const AUTOSAVE_INTERVAL := 30.0

signal data_changed
signal save_corrupted

## Flag indicating corruption was detected on last load.
## UI can check this on ready to display a notification to the player.
var corruption_detected: bool = false

var player_name: String = DEFAULT_NAME
var level: int = DEFAULT_LEVEL
var coins: int = DEFAULT_COINS
var has_set_name: bool = false  ## True after player sets name on first launch
var name_changes: int = 0  ## How many times the name has been changed (for scaling cost)

## ── Tutorial State ─────────────────────────────────────────────
var tutorial_completed: bool = false      ## True after tutorial finishes or is skipped
var tutorial_step_index: int = -1         ## Current step (-1 = not started, 0+ = in progress)

## Name change cost (scales 50% per change)
const NAME_CHANGE_BASE_COST := 100000
const NAME_CHANGE_SCALE := 1.5

## Persistent inventory — Array of dictionaries: { "type": Piece.Type, "direction": int }
## We store lightweight data so pieces can be reconstructed
var inventory: Array = []

## Shop pool — randomly generated stock that refreshes every 3 hours.
## Dictionary: { piece_type (int) -> quantity available (int) }
var shop_pool: Dictionary = {}
## Timestamp (Unix) when the current shop pool was generated.
var shop_pool_timestamp: float = 0.0
## Shop pool refresh interval: 3 hours in seconds.
const SHOP_REFRESH_INTERVAL := 10800.0
## Shop pool size range
const SHOP_POOL_MIN := 50
const SHOP_POOL_MAX := 75

## ── Tools ──────────────────────────────────────────────────────
enum ToolType { MAGNIFYING_GLASS, SCYTHE, TRACTOR, SHOVEL }

const TOOL_DEFS: Array[Dictionary] = [
	{ "id": 0, "name": "Magnifying Glass", "description": "Reveals the 3×3 area around a clicked mine tile.", "price": 150,  "weight": 10, "permanent": false, "sprite": "res://Assets/magnify_glass.png" },
	{ "id": 1, "name": "Scythe",           "description": "Harvest a 3×3 square in the garden. 3 uses per purchase.",      "price": 1500, "weight": 1,  "permanent": false, "uses_per_purchase": 3, "restock_min": 1, "restock_max": 5, "sprite": "res://Assets/Scythe.png"        },
	{ "id": 2, "name": "Tractor",          "description": "Toggle: harvest an entire row in the garden.",      "price": 5000, "weight": 1,  "permanent": true,  "sprite": "res://Assets/tractor.png"       },
	{ "id": 3, "name": "Shovel",           "description": "Remove a planted crop without harvesting.",         "price": 10,   "weight": 20, "permanent": false, "sprite": "res://Assets/Shovel.png"        },
]

const TOOL_SHOP_REFRESH_INTERVAL := 10800.0
const TOOL_SHOP_POOL_MIN := 20
const TOOL_SHOP_POOL_MAX := 35
var tool_shop_pool: Dictionary = {}  ## tool id (int) -> quantity
var tool_shop_timestamp: float = 0.0
var tools: Dictionary = {}           ## tool id (int) -> quantity owned

## ── Items ───────────────────────────────────────────────────────
const DIAMOND_RING_SELL_PRICE := 500_000

const ITEM_DEFS: Array[Dictionary] = [
	{
		"id": "diamond_ring",
		"name": "Diamond Ring",
		"description": "A rare ring that boosts crop growth speed by 25%.",
		"sell_price": 500_000,
		"sprite": "res://Assets/diamond_ring.png",
		"stackable": true,
		"effect": "growth_bonus",
		"effect_value": 0.25,
	},
]

var diamond_ring_count: int = 0

signal diamond_ring_awarded  ## Emitted when a ring drops from harvest


## ── Prospectors ────────────────────────────────────────────────
## Gem types ordered by sell value (cheapest first). Each prospector produces 1 gem/5 min.
const PROSPECTOR_GEM_ORDER: Array = [
	{"gem_type": "gold", "value": 50},
	{"gem_type": "blue_stone", "value": 75},
	{"gem_type": "pink_stone", "value": 75},
	{"gem_type": "violet_stone", "value": 100},
	{"gem_type": "black_pearl", "value": 150},
	{"gem_type": "emerald", "value": 200},
	{"gem_type": "ruby", "value": 300},
	{"gem_type": "diamond", "value": 500},
]

const PROSPECTOR_BASE_COST := 100000        ## Cost of the cheapest (gold) prospector
const PROSPECTOR_TIER_INCREMENT := 50000    ## Each tier costs 50k more
const PROSPECTOR_PRICE_SCALE := 0.15        ## 15% price increase per additional owned
const PROSPECTOR_INTERVAL := 300.0          ## 5 minutes in seconds
const PROSPECTOR_MAX_OFFLINE := 86400.0     ## 24 hours max offline accrual

## Dictionary: gem_type (String) -> count owned (int)
var prospectors: Dictionary = {}
## Unix timestamp of last prospector collection tick
var prospector_last_tick: float = 0.0

## ── Gemstone Inventory ─────────────────────────────────────────
## Stores gem counts compactly: { "gold": 95, "blue_stone": 12, ... }
## Value per gem is looked up from PROSPECTOR_GEM_ORDER at runtime.
var gemstones: Dictionary = {}  ## gem_type (String) -> count (int)

## Get how many of a gem type the player owns.
func get_gem_count(gem_type: String) -> int:
	return gemstones.get(gem_type, 0)

## Get the sell value for a gem type (from PROSPECTOR_GEM_ORDER).
func get_gem_value(gem_type: String) -> int:
	for def in PROSPECTOR_GEM_ORDER:
		if def["gem_type"] == gem_type:
			return int(def["value"])
	return 0

## Add gems to the compact inventory.
func add_gemstones(gem_type: String, qty: int = 1) -> void:
	gemstones[gem_type] = gemstones.get(gem_type, 0) + qty
	save_data()
	data_changed.emit()

## Sell one gem. Returns true on success.
func sell_gem(gem_type: String) -> bool:
	if gemstones.get(gem_type, 0) <= 0:
		return false
	gemstones[gem_type] -= 1
	if gemstones[gem_type] <= 0:
		gemstones.erase(gem_type)
	coins += get_gem_value(gem_type)
	save_data()
	data_changed.emit()
	return true

## Sell all gems of a type. Returns count sold.
func sell_all_gems(gem_type: String) -> int:
	var count: int = gemstones.get(gem_type, 0)
	if count <= 0:
		return 0
	gemstones.erase(gem_type)
	coins += get_gem_value(gem_type) * count
	save_data()
	data_changed.emit()
	return count

## Get how many prospectors the player owns for a gem type.
func get_prospector_count(gem_type: String) -> int:
	return prospectors.get(gem_type, 0)

## Get the base cost for a prospector tier (by gem type index in order).
func get_prospector_tier_cost(gem_type: String) -> int:
	for i in range(PROSPECTOR_GEM_ORDER.size()):
		if PROSPECTOR_GEM_ORDER[i]["gem_type"] == gem_type:
			return PROSPECTOR_BASE_COST + (i * PROSPECTOR_TIER_INCREMENT)
	return PROSPECTOR_BASE_COST

## Get the current purchase price for the next prospector of a given type.
## Price scales by 15% per one already owned.
func get_prospector_price(gem_type: String) -> int:
	var base := get_prospector_tier_cost(gem_type)
	var owned := get_prospector_count(gem_type)
	var price := float(base)
	for j in range(owned):
		price *= (1.0 + PROSPECTOR_PRICE_SCALE)
	return int(price)

## Purchase a prospector. Returns true on success.
func buy_prospector(gem_type: String) -> bool:
	var price := get_prospector_price(gem_type)
	if coins < price:
		return false
	coins -= price
	prospectors[gem_type] = get_prospector_count(gem_type) + 1
	if prospector_last_tick <= 0.0:
		prospector_last_tick = Time.get_unix_time_from_system()
	save_data()
	data_changed.emit()

	# Award XP proportional to the price paid (10% of cost as XP)
	var xp_reward := int(price * 0.1)
	award_xp(xp_reward)

	# Track prospector achievements
	var total_owned := 0
	for gt in prospectors:
		total_owned += prospectors[gt]
	Achievements.record_prospector_purchase(total_owned)

	return true

## Collect offline/accumulated prospector gems. Call on app start or screen enter.
## Returns the total gems added (Dictionary: gem_type -> count).
func collect_prospector_gems() -> Dictionary:
	var collected: Dictionary = {}
	if prospector_last_tick <= 0.0:
		prospector_last_tick = Time.get_unix_time_from_system()
		return collected

	var now := Time.get_unix_time_from_system()
	var elapsed := now - prospector_last_tick
	# Cap at 24 hours
	elapsed = minf(elapsed, PROSPECTOR_MAX_OFFLINE)

	var ticks := int(elapsed / PROSPECTOR_INTERVAL)
	if ticks <= 0:
		return collected

	# Advance the tick timestamp by exactly the ticks consumed
	prospector_last_tick += ticks * PROSPECTOR_INTERVAL

	for gem_def in PROSPECTOR_GEM_ORDER:
		var gt: String = gem_def["gem_type"]
		var gv: int = gem_def["value"]
		var count: int = get_prospector_count(gt)
		if count <= 0:
			continue
		var produced := count * ticks
		gemstones[gt] = gemstones.get(gt, 0) + produced
		collected[gt] = produced

	if not collected.is_empty():
		save_data()
		data_changed.emit()
	return collected


func has_diamond_ring() -> bool:
	return diamond_ring_count > 0


func add_diamond_ring(qty: int = 1) -> void:
	diamond_ring_count += qty
	save_data()
	diamond_ring_awarded.emit()
	data_changed.emit()


func sell_diamond_ring() -> bool:
	if diamond_ring_count <= 0:
		return false
	diamond_ring_count -= 1
	coins += DIAMOND_RING_SELL_PRICE
	save_data()
	data_changed.emit()
	return true


## ── Cheat Codes ─────────────────────────────────────────────────
## Registry of cheat codes. Each entry maps a code string to a Callable reward.
## Add new codes here to extend the system.
var _CHEAT_CODES: Dictionary = {
	"SlothLovesFreeStuff": func(): add_diamond_ring(),
	"SlothsStarterPack": func(): _grant_starter_pack(),
	"SlothsFatStacks": func(): _grant_cash(1000000),
	"SlothsMassiveGiveaway": func(): _grant_cash(1000000000),
}

## Tracks which codes have been redeemed (persisted in save file).
var redeemed_codes: Array[String] = []


## Attempts to redeem a cheat code. Returns a message string.
## Empty string means success; non-empty means error.
func redeem_code(code: String) -> String:
	if not _CHEAT_CODES.has(code):
		return "Invalid code."
	if code in redeemed_codes:
		return "Code already redeemed."
	# Execute the reward
	var reward_fn: Callable = _CHEAT_CODES[code]
	reward_fn.call()
	redeemed_codes.append(code)
	save_data()
	return ""

## Grants coins based on amount entered
func _grant_cash(amount) -> void:
	var rewards: Array = []
	# Grant 1m coins
	coins += amount
	rewards.append({"type": "coins", "amount": amount})
		
	save_data()
	data_changed.emit()
	
	# Show chest popup with level 5 animation (index 5)
	var popup := ChestPopup.new()
	popup.setup(5, rewards, "Fat Stacks of Cash", "Here's your cash, Spend Wisely")
	get_tree().root.add_child(popup)
	popup.popup_centered()
	
## Grants the Starter Pack: 5 of each player tile, 5 of each seed, and 500 coins.
## Shows a chest 5 animation with all rewards listed.
func _grant_starter_pack() -> void:
	var rewards: Array = []

	# Grant 5 of each non-enemy tile type
	var excluded := [Piece.Type.CLAW, Piece.Type.BITE]
	for t in Piece.Type.values():
		if t in excluded:
			continue
		var def = PieceRegistry.get_def(t as Piece.Type)
		if def == null or def.display_name == null or def.display_name == "":
			continue
		var dir: int = int(PieceDefinition.Direction.NONE)
		if def.effect_direction != PieceDefinition.Direction.NONE:
			dir = int(def.effect_direction)
		for i in range(5):
			inventory.append({"type": int(t), "direction": dir})
		rewards.append({"type": "piece", "piece_type": t, "count": 5})

	# Grant 5 of each seed type
	for plant_type in range(GardenData.PLANT_DEFS.size()):
		Garden.add_seeds(plant_type, 5, false)
		rewards.append({"type": "seed", "plant_type": plant_type, "quantity": 5})

	# Grant 500 coins
	coins += 500
	rewards.append({"type": "coins", "amount": 500})

	save_data()
	data_changed.emit()

	# Show chest popup with level 5 animation (index 5)
	var popup := ChestPopup.new()
	popup.setup(5, rewards, "Starter Pack", "Welcome to The World of Pho!")
	get_tree().root.add_child(popup)
	popup.popup_centered()


## ── Daily Bonus ────────────────────────────────────────────────
const DAILY_BONUS_BASE := 100         ## Coins per day of streak
const DAILY_BONUS_WEEK_BONUS := 100   ## Extra bonus every 7 days
const DAILY_RESET_HOURS := 24         ## Hours between claims (resets at 24h)
const DAILY_GRACE_HOURS := 48         ## Hours before streak resets (miss a day = reset)

var daily_streak: int = 0             ## Current consecutive days claimed
var daily_last_claim: float = 0.0     ## Unix timestamp of last daily claim

## Rarity weights for shop pool generation (higher = more common).
## Scaled inversely to price/power.
const SHOP_WEIGHTS := {
	Piece.Type.PAWN: 25,
	Piece.Type.SOLDIER: 20,
	Piece.Type.SAIL: 12,
	Piece.Type.WIND: 10,
	Piece.Type.MAGE: 8,
	Piece.Type.SHIELD: 8,
	Piece.Type.TREE: 6,
	Piece.Type.SLEEP: 5,
	Piece.Type.DRUID: 4,
	Piece.Type.CLERGY: 4,
	Piece.Type.DOME: 3,
	Piece.Type.BLACK_HOLE: 2,
	Piece.Type.WATCHTOWER: 4,
	Piece.Type.KING: 1,
}

## XP / level thresholds — scales with level
var xp: int = 0
const XP_BASE := 100  ## XP needed for level 2


## Returns the XP required to reach the next level from the current one.
## Doubles each level with ±15% random variation (seeded by level so it's consistent per player).
func xp_for_next_level() -> int:
	var base_needed: int = XP_BASE * int(pow(2, level - 1))
	## Add consistent variation per level using a simple hash
	var variation_seed: int = (level * 7919) % 100  ## deterministic per level
	var variation: float = 0.85 + (variation_seed / 100.0) * 0.30  ## range 0.85 to 1.15
	return int(base_needed * variation)

## Stores the result of offline prospector collection on startup (gem_type -> count).
## main.gd reads this to show a popup, then clears it.
var offline_prospector_haul: Dictionary = {}

func _ready() -> void:
	load_data()

	## Collect offline prospector gems and store result for popup
	offline_prospector_haul = collect_prospector_gems()

	## Ensure shop pools are generated immediately if empty (new player or first launch)
	_check_shop_pool_refresh()
	_check_tool_shop_refresh()

	## Periodic autosave
	var timer := Timer.new()
	timer.wait_time = AUTOSAVE_INTERVAL
	timer.autostart = true
	timer.timeout.connect(save_data)
	add_child(timer)

	## Periodic shop pool refresh check (every 60 seconds)
	var shop_timer := Timer.new()
	shop_timer.wait_time = 60.0
	shop_timer.autostart = true
	shop_timer.timeout.connect(_check_shop_pool_refresh)
	add_child(shop_timer)

	var tool_timer := Timer.new()
	tool_timer.wait_time = 60.0
	tool_timer.autostart = true
	tool_timer.timeout.connect(_check_tool_shop_refresh)
	add_child(tool_timer)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_data()
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		save_data()

## ── Persistence ────────────────────────────────────────────────

func save_data() -> void:
	var config := ConfigFile.new()
	config.set_value("player", "name", player_name)
	config.set_value("player", "level", level)
	config.set_value("player", "coins", coins)
	config.set_value("player", "xp", xp)
	config.set_value("player", "storage_upgrades", storage_upgrades)
	config.set_value("player", "has_set_name", has_set_name)
	config.set_value("player", "name_changes", name_changes)

	## Serialize inventory (tiles only — gemstones stored separately)
	var inv_data: Array = []
	for item in inventory:
		if item.has("type") and item.has("direction"):
			inv_data.append({"type": int(item["type"]), "direction": int(item["direction"])})
	config.set_value("player", "inventory", inv_data)

	## Serialize shop pool
	var pool_data: Dictionary = {}
	for key in shop_pool:
		pool_data[int(key)] = shop_pool[key]
	config.set_value("shop", "pool", pool_data)
	config.set_value("shop", "timestamp", shop_pool_timestamp)

	## Save daily bonus
	config.set_value("daily", "streak", daily_streak)
	config.set_value("daily", "last_claim", daily_last_claim)

	## Save tools
	var tools_data: Dictionary = {}
	for key in tools:
		tools_data[int(key)] = tools[key]
	config.set_value("tools", "inventory", tools_data)
	var tool_pool_data: Dictionary = {}
	for key in tool_shop_pool:
		tool_pool_data[int(key)] = tool_shop_pool[key]
	config.set_value("tools", "shop_pool", tool_pool_data)
	config.set_value("tools", "shop_timestamp", tool_shop_timestamp)

	## Save tutorial state
	config.set_value("tutorial", "completed", tutorial_completed)
	config.set_value("tutorial", "step_index", tutorial_step_index)

	## Save items
	config.set_value("items", "diamond_ring_count", diamond_ring_count)

	## Save gemstones (compact: gem_type -> count)
	config.set_value("gemstones", "counts", gemstones)

	## Save redeemed cheat codes
	config.set_value("cheats", "redeemed_codes", redeemed_codes)

	## Save prospectors
	config.set_value("prospectors", "owned", prospectors)
	config.set_value("prospectors", "last_tick", prospector_last_tick)

	config.save(SAVE_PATH)

func load_data() -> void:
	corruption_detected = false
	var config := ConfigFile.new()
	var err := config.load(SAVE_PATH)
	if err != OK:
		if not FileAccess.file_exists(SAVE_PATH):
			## First time — file doesn't exist yet, give starting inventory
			_give_starting_inventory()
			save_data()
			return
		## File exists but is corrupted/unreadable (Req 7.5)
		_handle_corrupted_save()
		return

	## File loaded structurally — now validate semantics
	var loaded_coins: int = config.get_value("player", "coins", DEFAULT_COINS)
	var loaded_level: int = config.get_value("player", "level", DEFAULT_LEVEL)
	var loaded_xp: int = config.get_value("player", "xp", 0)
	var loaded_storage: int = config.get_value("player", "storage_upgrades", 0)
	var loaded_inv = config.get_value("player", "inventory", [])

	## Semantic validation — detect nonsensical values
	if not _validate_loaded_data(loaded_coins, loaded_level, loaded_xp, loaded_storage, loaded_inv):
		_handle_corrupted_save()
		return

	## Data is valid — apply it
	player_name = config.get_value("player", "name", DEFAULT_NAME)
	level       = loaded_level
	coins       = loaded_coins
	xp          = loaded_xp
	storage_upgrades = loaded_storage
	has_set_name = config.get_value("player", "has_set_name", false)
	name_changes = config.get_value("player", "name_changes", 0)

	var inv_data = loaded_inv
	inventory.clear()
	for item in inv_data:
		if item is Dictionary:
			var item_type = item.get("type", null)
			if item_type is String and item_type == "gemstone" and item.has("gem_type") and item.has("value"):
				# Legacy gemstone in inventory — migrate to gemstones dictionary
				var gt: String = str(item["gem_type"])
				gemstones[gt] = gemstones.get(gt, 0) + 1
			elif item.has("type") and item.has("direction"):
				# Pho tile item
				inventory.append({"type": int(item["type"]), "direction": int(item["direction"])})

	## Load shop pool
	var pool_data = config.get_value("shop", "pool", {})
	shop_pool.clear()
	for key in pool_data:
		shop_pool[int(key)] = int(pool_data[key])
	shop_pool_timestamp = config.get_value("shop", "timestamp", 0.0)

	## Check if pool needs refresh (3hrs elapsed)
	_check_shop_pool_refresh()

	## Load daily bonus
	daily_streak = config.get_value("daily", "streak", 0)
	daily_last_claim = config.get_value("daily", "last_claim", 0.0)

	## Load tools
	var tools_data = config.get_value("tools", "inventory", {})
	tools.clear()
	if tools_data is Dictionary:
		for key in tools_data:
			tools[int(key)] = int(tools_data[key])
	var tool_pool_data = config.get_value("tools", "shop_pool", {})
	tool_shop_pool.clear()
	if tool_pool_data is Dictionary:
		for key in tool_pool_data:
			tool_shop_pool[int(key)] = int(tool_pool_data[key])
	tool_shop_timestamp = config.get_value("tools", "shop_timestamp", 0.0)
	_check_tool_shop_refresh()

	## Load tutorial state
	tutorial_completed = config.get_value("tutorial", "completed", false)
	tutorial_step_index = config.get_value("tutorial", "step_index", -1)
	# Clamp tutorial_step_index: -1 is valid (not started), [0, 25] is valid range.
	# Any other negative value is corrupted — reset to 0. Values > 25 clamp to 25.
	if tutorial_step_index < -1:
		push_warning("PlayerData: tutorial_step_index was %d (corrupted). Resetting to 0." % tutorial_step_index)
		tutorial_step_index = 0
	elif tutorial_step_index > 25:
		push_warning("PlayerData: tutorial_step_index was %d (out of range). Clamping to 25." % tutorial_step_index)
		tutorial_step_index = 25

	## Load items
	var loaded_ring_count = config.get_value("items", "diamond_ring_count", 0)
	if loaded_ring_count is int and loaded_ring_count >= 0:
		diamond_ring_count = loaded_ring_count
	else:
		if loaded_ring_count is int and loaded_ring_count < 0:
			push_warning("PlayerData: diamond_ring_count was %d (negative). Resetting to 0." % loaded_ring_count)
		else:
			push_warning("PlayerData: diamond_ring_count was invalid (non-integer). Resetting to 0.")
		diamond_ring_count = 0

	## Load gemstones (new compact format). Legacy gems were already migrated above during inventory load.
	var loaded_gems = config.get_value("gemstones", "counts", {})
	if loaded_gems is Dictionary:
		for key in loaded_gems:
			var count = loaded_gems[key]
			if count is int and count > 0:
				gemstones[str(key)] = gemstones.get(str(key), 0) + int(count)
			elif count is float and int(count) > 0:
				gemstones[str(key)] = gemstones.get(str(key), 0) + int(count)

	## Load redeemed cheat codes
	var loaded_codes = config.get_value("cheats", "redeemed_codes", [])
	if loaded_codes is Array:
		redeemed_codes.clear()
		for code in loaded_codes:
			if code is String:
				redeemed_codes.append(code)
	else:
		redeemed_codes.clear()

	## Load prospectors
	var loaded_prospectors = config.get_value("prospectors", "owned", {})
	prospectors.clear()
	if loaded_prospectors is Dictionary:
		for key in loaded_prospectors:
			if loaded_prospectors[key] is int or loaded_prospectors[key] is float:
				prospectors[str(key)] = int(loaded_prospectors[key])
	prospector_last_tick = config.get_value("prospectors", "last_tick", 0.0)

	if inventory.is_empty():
		_give_starting_inventory()
		save_data()


## Validates loaded data for semantic corruption.
## Returns true if data is valid, false if corrupted.
func _validate_loaded_data(p_coins: int, p_level: int, p_xp: int, p_storage: int, p_inventory) -> bool:
	## Coins must be non-negative
	if p_coins < 0:
		return false

	## Level must be >= 1
	if p_level < 1:
		return false

	## XP must be non-negative
	if p_xp < 0:
		return false

	## Storage upgrades must be within valid range
	if p_storage < 0 or p_storage > MAX_STORAGE_UPGRADES:
		return false

	## Inventory must be an array
	if not p_inventory is Array:
		return false

	## Validate each inventory item has valid structure
	var max_type: int = Piece.Type.values().size() - 1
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


## Handles corrupted save data: resets to defaults and signals corruption. (Req 7.5)
func _handle_corrupted_save() -> void:
	corruption_detected = true
	## Reset all values to defaults
	player_name = DEFAULT_NAME
	level = DEFAULT_LEVEL
	coins = DEFAULT_COINS
	xp = 0
	storage_upgrades = 0
	inventory.clear()
	gemstones.clear()
	shop_pool.clear()
	shop_pool_timestamp = 0.0
	daily_streak = 0
	daily_last_claim = 0.0
	tools.clear()
	tool_shop_pool.clear()
	tool_shop_timestamp = 0.0
	diamond_ring_count = 0
	## Give fresh starting inventory
	_give_starting_inventory()
	save_data()
	## Notify listeners (UI can display a message to the player)
	save_corrupted.emit()

func _give_starting_inventory() -> void:
	## Start with a basic set of pawns and soldiers
	for i in range(10):
		inventory.append({"type": int(Piece.Type.PAWN), "direction": int(PieceDefinition.Direction.NONE)})
	for i in range(5):
		inventory.append({"type": int(Piece.Type.SOLDIER), "direction": int(PieceDefinition.Direction.NORTH)})
	for i in range(2):
		inventory.append({"type": int(Piece.Type.MAGE), "direction": int(PieceDefinition.Direction.NORTH)})
	inventory.append({"type": int(Piece.Type.WATCHTOWER), "direction": int(PieceDefinition.Direction.NONE)})
	inventory.append({"type": int(Piece.Type.CLERGY), "direction": int(PieceDefinition.Direction.NONE)})
	## Generate initial shop pool
	_generate_shop_pool()


## ── Shop Pool ──────────────────────────────────────────────────


## Checks if the shop pool needs to be refreshed (3hrs elapsed or empty).
## Accumulates multiple restocks if offline for longer than one interval.
func _check_shop_pool_refresh() -> void:
	var now := Time.get_unix_time_from_system()
	if shop_pool.is_empty():
		_generate_shop_pool()
		save_data()
		emit_signal("data_changed")
		return
	var elapsed := now - shop_pool_timestamp
	if elapsed < SHOP_REFRESH_INTERVAL:
		return
	var cycles := int(elapsed / SHOP_REFRESH_INTERVAL)
	for i in range(cycles):
		_generate_shop_pool()
	## Advance timestamp by exact cycles consumed (not current time) to preserve remainder
	shop_pool_timestamp += cycles * SHOP_REFRESH_INTERVAL
	save_data()
	emit_signal("data_changed")


## Generates a new random shop pool of 50-75 pieces based on rarity weights.
## Adds to existing stock (capped at 1000 per piece type).
func _generate_shop_pool() -> void:
	if shop_pool_timestamp <= 0.0:
		shop_pool_timestamp = Time.get_unix_time_from_system()

	## Calculate total weight
	var total_weight: int = 0
	for w in SHOP_WEIGHTS.values():
		total_weight += w

	## Determine pool size (random between min and max)
	var pool_size: int = randi_range(SHOP_POOL_MIN, SHOP_POOL_MAX)

	## Roll each slot using weighted random
	for i in range(pool_size):
		var roll: int = randi() % total_weight
		var cumulative: int = 0
		for piece_type in SHOP_WEIGHTS:
			cumulative += SHOP_WEIGHTS[piece_type]
			if roll < cumulative:
				shop_pool[piece_type] = mini(shop_pool.get(piece_type, 0) + 1, 1000)
				break


## Returns the number of a piece type available in the current shop pool.
func get_shop_stock(piece_type: Piece.Type) -> int:
	return shop_pool.get(piece_type, 0)


## Decrements shop stock after a purchase. Returns false if out of stock.
func consume_shop_stock(piece_type: Piece.Type, qty: int) -> bool:
	var available: int = shop_pool.get(piece_type, 0)
	if available < qty:
		return false
	shop_pool[piece_type] = available - qty
	return true


## Returns seconds remaining until shop pool refreshes.
func get_shop_refresh_remaining() -> float:
	var now := Time.get_unix_time_from_system()
	var elapsed := now - shop_pool_timestamp
	return maxf(0.0, SHOP_REFRESH_INTERVAL - elapsed)


## ── Tool Shop ──────────────────────────────────────────────────

func get_tool_count(tool_id: int) -> int:
	return tools.get(tool_id, 0)

func add_tool(tool_id: int, qty: int = 1) -> void:
	var def: Dictionary = TOOL_DEFS[tool_id]
	var uses: int = int(def.get("uses_per_purchase", 1)) * qty
	tools[tool_id] = tools.get(tool_id, 0) + uses
	save_data()
	emit_signal("data_changed")

func consume_tool(tool_id: int) -> bool:
	if tools.get(tool_id, 0) <= 0:
		return false
	tools[tool_id] -= 1
	save_data()
	emit_signal("data_changed")
	return true

func _check_tool_shop_refresh() -> void:
	var now := Time.get_unix_time_from_system()
	if tool_shop_pool.is_empty():
		_generate_tool_shop_pool()
		save_data()
		emit_signal("data_changed")
		return
	var elapsed := now - tool_shop_timestamp
	if elapsed < TOOL_SHOP_REFRESH_INTERVAL:
		return
	var cycles := int(elapsed / TOOL_SHOP_REFRESH_INTERVAL)
	for i in range(cycles):
		_generate_tool_shop_pool()
	tool_shop_timestamp += cycles * TOOL_SHOP_REFRESH_INTERVAL
	save_data()
	emit_signal("data_changed")

func _generate_tool_shop_pool() -> void:
	if tool_shop_timestamp <= 0.0:
		tool_shop_timestamp = Time.get_unix_time_from_system()

	## Guarantee stock for tools with restock_min/restock_max (additive, capped at 1000)
	for def in TOOL_DEFS:
		if def.has("restock_min") and def.has("restock_max"):
			var tid: int = int(def["id"])
			var add_qty: int = randi_range(int(def["restock_min"]), int(def["restock_max"]))
			tool_shop_pool[tid] = mini(tool_shop_pool.get(tid, 0) + add_qty, 1000)

	## Fill remaining pool randomly using weights
	var total_weight: int = 0
	for def in TOOL_DEFS:
		total_weight += int(def["weight"])

	var pool_size: int = randi_range(TOOL_SHOP_POOL_MIN, TOOL_SHOP_POOL_MAX)
	for i in range(pool_size):
		var roll := randi() % total_weight
		var cumulative := 0
		for def in TOOL_DEFS:
			cumulative += int(def["weight"])
			if roll < cumulative:
				var tid: int = int(def["id"])
				tool_shop_pool[tid] = mini(tool_shop_pool.get(tid, 0) + 1, 1000)
				break

func get_tool_shop_stock(tool_id: int) -> int:
	return tool_shop_pool.get(tool_id, 0)

func consume_tool_shop_stock(tool_id: int, qty: int) -> bool:
	var available: int = tool_shop_pool.get(tool_id, 0)
	if available < qty:
		return false
	tool_shop_pool[tool_id] = available - qty
	return true

func get_tool_shop_refresh_remaining() -> float:
	var now := Time.get_unix_time_from_system()
	return maxf(0.0, TOOL_SHOP_REFRESH_INTERVAL - (now - tool_shop_timestamp))


## ── Daily Bonus ────────────────────────────────────────────────

## Returns true if the player can claim today's daily bonus.
func can_claim_daily() -> bool:
	if daily_last_claim == 0.0:
		return true  ## Never claimed
	var now := Time.get_unix_time_from_system()
	var hours_since_claim := (now - daily_last_claim) / 3600.0
	return hours_since_claim >= DAILY_RESET_HOURS


## Returns the reward amount for the current streak day (next claim).
## Formula: (streak + 1) * 100 base + 100 bonus for each completed 7-day period.
func get_daily_bonus_amount() -> int:
	var next_day := daily_streak + 1
	var base := next_day * DAILY_BONUS_BASE
	## Add 100 bonus for each full 7-day period completed (inclusive of this day)
	var week_bonuses := int(next_day / 7) * DAILY_BONUS_WEEK_BONUS
	return base + week_bonuses


## Claims the daily bonus. Returns the coins awarded, or 0 if not available.
func claim_daily_bonus() -> int:
	if not can_claim_daily():
		return 0

	var now := Time.get_unix_time_from_system()

	## Check if streak should reset (missed more than DAILY_GRACE_HOURS)
	if daily_last_claim > 0.0:
		var hours_since_claim := (now - daily_last_claim) / 3600.0
		if hours_since_claim >= DAILY_GRACE_HOURS:
			daily_streak = 0  ## Streak broken — reset

	daily_streak += 1
	daily_last_claim = now

	## Calculate reward
	var base := daily_streak * DAILY_BONUS_BASE
	var week_bonuses := int(daily_streak / 7) * DAILY_BONUS_WEEK_BONUS
	var reward := base + week_bonuses

	coins += reward
	save_data()
	emit_signal("data_changed")
	return reward


## Returns the current daily streak.
func get_daily_streak() -> int:
	return daily_streak


## Returns seconds until next daily bonus is available (0 if claimable now).
func get_daily_cooldown_remaining() -> float:
	if daily_last_claim == 0.0:
		return 0.0
	var now := Time.get_unix_time_from_system()
	var elapsed := now - daily_last_claim
	var remaining := (DAILY_RESET_HOURS * 3600.0) - elapsed
	return maxf(0.0, remaining)


## ── Economy ────────────────────────────────────────────────────

func get_piece_price(piece_type: Piece.Type) -> int:
	match piece_type:
		Piece.Type.PAWN:
			return 0         ## Free
		Piece.Type.SOLDIER:
			return 10
		Piece.Type.SAIL:
			return 30
		Piece.Type.WIND:
			return 40
		Piece.Type.MAGE:
			return 50
		Piece.Type.SHIELD:
			return 60
		Piece.Type.TREE:
			return 80
		Piece.Type.SLEEP:
			return 400
		Piece.Type.DRUID:
			return 120
		Piece.Type.CLERGY:
			return 150
		Piece.Type.DOME:
			return 200
		Piece.Type.BLACK_HOLE:
			return 300
		Piece.Type.WATCHTOWER:
			return 100
		Piece.Type.KING:
			return 500
		_:
			return 50

func can_afford(piece_type: Piece.Type, qty: int = 1) -> bool:
	return coins >= get_piece_price(piece_type) * qty

func purchase_tiles(piece_type: Piece.Type, qty: int) -> bool:
	## Clamp qty by remaining inventory space
	var space := MAX_INVENTORY - inventory.size()
	if space <= 0:
		return false
	qty = clampi(qty, 1, mini(MAX_PURCHASE_QTY, space))

	## Check shop stock (pawns are unlimited, others limited by pool)
	if piece_type != Piece.Type.PAWN:
		var stock := get_shop_stock(piece_type)
		if stock <= 0:
			return false
		qty = mini(qty, stock)

	var total_cost := get_piece_price(piece_type) * qty
	if coins < total_cost:
		return false
	coins -= total_cost

	## Consume from shop pool (pawns are unlimited)
	if piece_type != Piece.Type.PAWN:
		consume_shop_stock(piece_type, qty)

	var def := PieceRegistry.get_def(piece_type)
	var dir := int(PieceDefinition.Direction.NONE)
	if def:
		dir = int(def.effect_direction)

	for i in range(qty):
		inventory.append({"type": int(piece_type), "direction": dir})

	save_data()
	emit_signal("data_changed")
	return true


## Sell tiles back to the shop for half their purchase price.
## Returns true if the sale succeeded, false if player doesn't own enough.
func sell_tiles(piece_type: Piece.Type, qty: int) -> bool:
	var owned := count_in_inventory(piece_type)
	if owned <= 0:
		return false
	qty = clampi(qty, 1, owned)

	## Calculate sell price (half of buy price, rounded down)
	var sell_price := get_piece_price(piece_type) / 2
	var total_revenue := sell_price * qty

	## Remove pieces from inventory
	var removed := 0
	var i := inventory.size() - 1
	while i >= 0 and removed < qty:
		if int(inventory[i].get("type", -1)) == int(piece_type):
			inventory.remove_at(i)
			removed += 1
		i -= 1

	coins += total_revenue
	save_data()
	emit_signal("data_changed")
	return true


## Returns the current cost for the next storage upgrade.
func get_storage_upgrade_cost() -> int:
	return int(STORAGE_UPGRADE_COST * storage_upgrades)


## Purchase a storage upgrade (10 extra inventory slots, scaling cost).
## Returns true if successful, false if maxed out or can't afford.
func buy_storage_upgrade() -> bool:
	if storage_upgrades >= MAX_STORAGE_UPGRADES:
		return false
	var cost := get_storage_upgrade_cost()
	if coins < cost:
		return false
	coins -= cost
	storage_upgrades += 1
	save_data()
	emit_signal("data_changed")
	return true


## Returns true if the player can purchase more storage upgrades.
func can_buy_storage() -> bool:
	return storage_upgrades < MAX_STORAGE_UPGRADES and coins >= get_storage_upgrade_cost()


## ── Name Management ────────────────────────────────────────────

## Basic profanity word list for filtering
const PROFANITY_LIST := [
	"fuck", "shit", "ass", "bitch", "damn", "dick", "cock", "pussy",
	"cunt", "fag", "nigger", "nigga", "retard", "slut", "whore",
	"bastard", "piss", "crap", "twat", "wank", "bollocks",
]


## Returns the current cost for changing the name.
func get_name_change_cost() -> int:
	if name_changes == 0:
		return NAME_CHANGE_BASE_COST
	return int(NAME_CHANGE_BASE_COST * pow(NAME_CHANGE_SCALE, name_changes))


## Check if a name contains profanity. Returns true if clean.
func is_name_clean(name_text: String) -> bool:
	var lower := name_text.to_lower()
	for word in PROFANITY_LIST:
		if lower.find(word) >= 0:
			return false
	return true


## Validate a name: length, characters, and profanity check.
## Returns an error string or "" if valid.
func validate_name(name_text: String) -> String:
	var stripped := name_text.strip_edges()
	if stripped.length() < 2:
		return "Name must be at least 2 characters."
	if stripped.length() > 16:
		return "Name must be 16 characters or fewer."
	if not stripped.is_valid_identifier() and not _is_alphanumeric_with_spaces(stripped):
		return "Name can only contain letters, numbers, and spaces."
	if not is_name_clean(stripped):
		return "That name contains inappropriate language."
	return ""


## Set the player name (first time — free, no cost check).
func set_initial_name(name_text: String) -> String:
	var error := validate_name(name_text)
	if error != "":
		return error
	player_name = name_text.strip_edges()
	has_set_name = true
	save_data()
	emit_signal("data_changed")
	return ""


## Change the player name for a cost (scales with each change).
func change_name(name_text: String) -> String:
	var error := validate_name(name_text)
	if error != "":
		return error
	var cost := get_name_change_cost()
	if coins < cost:
		return "Not enough coins! Need %d." % cost
	coins -= cost
	player_name = name_text.strip_edges()
	name_changes += 1
	save_data()
	emit_signal("data_changed")
	return ""


func _is_alphanumeric_with_spaces(text: String) -> bool:
	for c in text:
		if not (c == " " or c == "_" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")):
			return false
	return true


## Award coins for winning a battle at a given difficulty
func award_win(enemy_count: int) -> int:
	var reward := REWARD_EASY
	match enemy_count:
		1: reward = REWARD_EASY
		3: reward = REWARD_MEDIUM
		5: reward = REWARD_HARD
		9: reward = REWARD_BRUTAL
	coins += reward
	xp += reward
	_check_level_up()
	save_data()
	emit_signal("data_changed")
	return reward


## Award XP from any successful activity. Checks for level-up.
func award_xp(amount: int) -> void:
	xp += amount
	_check_level_up()
	save_data()
	emit_signal("data_changed")

## Emitted when player levels up. Includes ALL rewards if multiple levels gained at once.
signal leveled_up(new_level: int, rewards: Array)

func _check_level_up() -> void:
	var levels_gained: int = 0
	var all_rewards: Array = []
	var total_budget: int = 0

	while xp >= xp_for_next_level():
		xp -= xp_for_next_level()
		level += 1
		levels_gained += 1
		total_budget += level * 100

	if levels_gained > 0:
		## Generate combined rewards from total budget
		all_rewards = _generate_level_rewards_from_budget(total_budget)
		_add_reward_pieces(all_rewards)
		leveled_up.emit(level, all_rewards)


## Generates random piece rewards worth (level × 100) coins.
## Repeatedly picks a random affordable piece until budget < 10.
func _generate_level_rewards(new_level: int) -> Array:
	return _generate_level_rewards_from_budget(new_level * 100)


## Generates random piece rewards from a given coin budget.
## Repeatedly picks a random affordable piece until budget < 10.
func _generate_level_rewards_from_budget(budget: int) -> Array:
	var rewards: Array = []  ## Array of Piece.Type, Dictionary for seeds, or Dictionary for gemstones

	## Piece types eligible for rewards (no pawns, no enemy-only)
	var eligible: Array = [
		Piece.Type.SOLDIER, Piece.Type.SAIL, Piece.Type.WIND, Piece.Type.MAGE,
		Piece.Type.SHIELD, Piece.Type.TREE, Piece.Type.SLEEP, Piece.Type.DRUID,
		Piece.Type.CLERGY, Piece.Type.DOME,
	]

	## Gemstone types and their values for chest rewards
	var gem_types: Array = ["gold", "blue_stone", "pink_stone", "violet_stone", "black_pearl", "emerald", "ruby", "diamond"]
	var gem_values: Dictionary = {
		"gold": 50, "blue_stone": 75, "pink_stone": 75, "violet_stone": 100,
		"black_pearl": 150, "emerald": 200, "ruby": 300, "diamond": 500,
	}

	while budget >= 1:
		var roll := randi() % 100
		if roll < 50:
			## 50% — Pho tile
			var affordable: Array = []
			for pt in eligible:
				if get_piece_price(pt) <= budget:
					affordable.append(pt)
			if affordable.is_empty():
				break
			var chosen: Piece.Type = affordable[randi() % affordable.size()] as Piece.Type
			rewards.append(chosen)
			budget -= get_piece_price(chosen)
		elif roll < 75:
			## 25% — Gemstone
			var affordable_gems: Array = []
			for gt in gem_types:
				if gem_values[gt] <= budget:
					affordable_gems.append(gt)
			if affordable_gems.is_empty():
				break
			var chosen_gem: String = affordable_gems[randi() % affordable_gems.size()]
			rewards.append({"gem_type": chosen_gem, "value": gem_values[chosen_gem]})
			budget -= gem_values[chosen_gem]
		else:
			## 25% — Seeds
			var seed_type := randi() % GardenData.PLANT_DEFS.size()
			var seed_def: Dictionary = GardenData.PLANT_DEFS[seed_type]
			var seed_cost: int = maxi(int(seed_def["seed_cost"]), 1)
			var max_qty := mini(5, int(budget / seed_cost))
			if max_qty <= 0:
				break
			var qty := randi_range(1, max_qty)
			rewards.append({"seed_type": seed_type, "quantity": qty})
			budget -= seed_cost * qty

	return rewards


## Adds reward pieces directly to inventory. Overflow converts to coins (sell value).
## Also handles seed rewards and gemstone rewards.
func _add_reward_pieces(rewards: Array) -> void:
	var overflow_coins: int = 0
	for reward in rewards:
		if reward is Dictionary and reward.has("seed_type"):
			## Seed reward
			Garden.add_seeds(int(reward["seed_type"]), int(reward["quantity"]))
			continue
		if reward is Dictionary and reward.has("gem_type"):
			## Gemstone reward — add to compact gemstones dictionary
			gemstones[str(reward["gem_type"])] = gemstones.get(str(reward["gem_type"]), 0) + 1
			continue
		## Piece reward (raw Piece.Type enum value)
		var piece_type = reward
		if inventory.size() >= MAX_INVENTORY:
			## Convert to coins at sell value (half buy price)
			overflow_coins += get_piece_price(piece_type as Piece.Type) / 2
			continue
		var def := PieceRegistry.get_def(piece_type as Piece.Type)
		var dir := int(PieceDefinition.Direction.NONE)
		if def:
			dir = int(def.effect_direction)
		inventory.append({"type": int(piece_type), "direction": dir})
	if overflow_coins > 0:
		coins += overflow_coins
	save_data()

## ── Inventory helpers ──────────────────────────────────────────

## Build Piece objects from inventory for use in battles
func get_inventory_as_pieces() -> Array[Piece]:
	var pieces: Array[Piece] = []
	for item in inventory:
		var p := Piece.create(item["type"] as Piece.Type, Piece.Owner.PLAYER)
		p.direction = item["direction"] as PieceDefinition.Direction
		pieces.append(p)
	return pieces

## Remove pieces that were placed on the board (consumed after battle)
func consume_pieces(placed_pieces: Array[Piece]) -> void:
	for piece in placed_pieces:
		## Find and remove the first matching entry from inventory
		for i in range(inventory.size()):
			if int(inventory[i]["type"]) == int(piece.type):
				inventory.remove_at(i)
				break
	save_data()
	emit_signal("data_changed")

## Count how many of a given type are in inventory
func count_in_inventory(piece_type: Piece.Type) -> int:
	var count := 0
	for item in inventory:
		if int(item["type"]) == int(piece_type):
			count += 1
	return count

func get_inventory_size() -> int:
	return inventory.size()

## Reset player data (for testing)
func reset() -> void:
	player_name = DEFAULT_NAME
	level = DEFAULT_LEVEL
	coins = DEFAULT_COINS
	xp = 0
	diamond_ring_count = 0
	redeemed_codes.clear()
	inventory.clear()
	gemstones.clear()
	inventory.clear()
	_give_starting_inventory()
	save_data()
	emit_signal("data_changed")
