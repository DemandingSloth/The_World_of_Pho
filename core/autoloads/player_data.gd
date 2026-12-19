extends Node

## Autoload: PlayerData
## Persistent player profile — name, level, coins, and tile inventory.
## Saved to user://player_save.cfg

const SAVE_PATH := "user://player_save.cfg"
const DEFAULT_NAME := "Player"
const DEFAULT_COINS := 2000
const DEFAULT_LEVEL := 1


## ── Number Formatting ────────────────────────────────────────────
## Formats a Number amount for display. Accepts both int and float.
## Examples: 1500 -> "1,500", 250000 -> "250K", 1500000 -> "1.5M"
func format_number(amount: Variant) -> String:
	return FormatUtils.format_number(amount)


## Formats a coin amount for display, appending a "c" suffix ONLY when the number
## is NOT abbreviated. Abbreviated values already end in a letter (K/M/B/T), so
## adding "c" (e.g. "250Kc") reads as confusing — those are returned as-is.
## Examples: 1500 -> "1,500c", 250000 -> "250K", 1500000 -> "1.5M".
func format_coins(amount: Variant) -> String:
	return FormatUtils.format_coins(amount)
	
## Coin rewards per difficulty
const REWARD_EASY   := 50
const REWARD_MEDIUM := 200
const REWARD_HARD   := 500
const REWARD_BRUTAL := 1200

## Max tiles per purchase
const MAX_PURCHASE_QTY := 50

## Chest level (0-9) at/above which the "hard" chest bonus rewards (saplings +
## prospectors) are granted. 8 = Lv.9 chest and up (the top tier).
const HARD_CHEST_LEVEL := 8

## Max inventory size (base + purchased upgrades)
const BASE_INVENTORY := 50
const STORAGE_UPGRADE_SLOTS := 10  ## Slots per upgrade purchase
const STORAGE_UPGRADE_COST := 1000  ## Coins per upgrade
const MAX_STORAGE_UPGRADES := 100  ## Max purchases (50 + 10*10 = 150 max)
var storage_upgrades: int = 0  ## How many upgrades purchased

## Convenience property for current max inventory (used everywhere)
var MAX_INVENTORY: int:
	get: return BASE_INVENTORY + (storage_upgrades * STORAGE_UPGRADE_SLOTS)

## Autosave interval (seconds)
const AUTOSAVE_INTERVAL := 30.0

signal data_changed
signal boosts_changed
signal save_corrupted

var active_boosts: Dictionary = {}

var _batch_depth: int = 0
var _batch_dirty: bool = false


## Begins a batch of mutations; defers data_changed.emit() until end_batch().
func begin_batch() -> void:
	_batch_depth += 1


## Ends a mutation batch and emits data_changed once if any change occurred.
func end_batch() -> void:
	_batch_depth = maxi(0, _batch_depth - 1)
	if _batch_depth == 0 and _batch_dirty:
		_batch_dirty = false
		data_changed.emit()


## Emits data_changed immediately, or defers it if inside a begin_batch() block.
func emit_data_changed() -> void:
	if _batch_depth > 0:
		_batch_dirty = true
		return
	data_changed.emit()

## Flag indicating corruption was detected on last load.
## UI can check this on ready to display a notification to the player.
var corruption_detected: bool = false

## Guards against infinite recursion if the backup save is ALSO corrupt:
## _handle_corrupted_save -> restore backup -> load_data -> corrupt -> ...
var _attempted_backup_restore: bool = false

var player_name: String = DEFAULT_NAME
var level: int = DEFAULT_LEVEL
## Highest level ever reached (a high-water mark). Never decreases when XP is
## spent on prestige — only rises when `level` sets a new record. Shown on the
## home screen as "current/peak".
var peak_level: int = DEFAULT_LEVEL
var _pending_coin_reason: String = ""
var coins: int = DEFAULT_COINS:
	set(value):
		var old_val := coins
		coins = value
		if is_inside_tree() and has_node("/root/DebugRecorder"):
			DebugRecorder.record_coin_change(old_val, coins, _pending_coin_reason)
		_pending_coin_reason = ""
var has_set_name: bool = false  ## True after player sets name on first launch
## True once the online-market Sell tab has shown the new suggested token prices
## once. The FIRST time it's shown, the suggested price overrides any existing
## listing price (a one-time nudge toward the new pricing); after that, an
## existing listing's price auto-fills as normal.
var market_suggested_pricing_seen: bool = false
## Watermark (unix secs) of the newest guild_reward token-ledger entry we've
## already granted XP for. Guild missions pay tokens; we award XP = tokens × 5
## for them exactly once by only counting ledger rows newer than this mark.
var guild_reward_xp_watermark: float = 0.0
var name_changes: int = 0  ## How many times the name has been changed (for scaling cost)

## ── Tutorial State ─────────────────────────────────────────────
var tutorial_completed: bool = false      ## True after tutorial finishes or is skipped
var tutorial_step_index: int = -1         ## Current step (-1 = not started, 0+ = in progress)
var tutorial_home_dismissed: bool = false ## True once the tutorial button on home screen is tapped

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
	{ "id": 1, "name": "Scythe",           "description": "Harvest a 3×3 square in the garden. Single use.",      "price": 500, "weight": 1,  "permanent": false, "restock_min": 1, "restock_max": 5, "sprite": "res://Assets/Scythe.png"        },
	{ "id": 2, "name": "Tractor",          "description": "Toggle: harvest an entire row in the garden.",      "price": 5000, "weight": 1,  "permanent": true,  "sprite": "res://Assets/tractor.png"       },
	{ "id": 3, "name": "Shovel",           "description": "Remove a planted crop without harvesting. Use in deep mines to dig.",         "price": 10,   "weight": 20, "permanent": false, "sprite": "res://Assets/Shovel.png"        },
]

const TOOL_SHOP_REFRESH_INTERVAL := 10800.0
const TOOL_SHOP_POOL_MIN := 20
const TOOL_SHOP_POOL_MAX := 35
var tool_shop_pool: Dictionary = {}  ## tool id (int) -> quantity
var tool_shop_timestamp: float = 0.0
var tools: Dictionary = {}           ## tool id (int) -> quantity owned
## Bronze/Silver/Gold tools from the Miner's Source Forge: "<slug>_<tier>" ->
## count (e.g. "shovel_2"). Rules live in TieredTools. Tradeable as "ttool:<id>".
var tiered_tools: Dictionary = {}
## Flower Shop bouquets: vase tier (int 1..5) -> count, and bouquet id
## ("<vase>_<code>", e.g. "3_45246") -> count. Rules live in Bouquets.
## Tradeable as "vase:<tier>" / "bouquet:<id>".
var vases: Dictionary = {}
var bouquets: Dictionary = {}
## Jeweler's Bench crafting jobs (Jewelers extra). Rules live in JewelerBench.
## [{ "id", "qty", "done", "secs", "start" }]
var jeweler_jobs: Array = []

## ── Items ───────────────────────────────────────────────────────
const DIAMOND_RING_SELL_PRICE := 500_000

## ── Jewelry (guild-produced; see JEWELRY_IDS / jewelry helpers) ──────────────
## Each jewelry item is produced by the Guild Production Facility (Stage 3) from
## stockpiled gems + bars (`recipe`: canonical_item_key -> qty), carries a single
## passive `bonus` keyed by gem type (behavior wired in Stage 3b), and sells for
## `sell_price`. `craft_minutes` is the base production time per unit (Stage 3).
## Sprites: only diamond_ring.png exists today; the rest reuse it as a placeholder
## (drop e.g. res://Assets/emerald_necklace.png later and update the path).
## IMPORTANT: jewelry entries carry `jewelry: true` and NO `fruit_index`, so the
## fruit/jewelry split in ItemKeyRegistry keys off those markers (not the index).
const ITEM_DEFS: Array[Dictionary] = [
	{
		"id": "diamond_ring",
		"name": "Diamond Ring",
		"description": "A rare ring that boosts crop growth speed by 25%.",
		"sell_price": 500_000,
		"sprite": "res://Assets/diamond_ring.png",
		"stackable": true,
		"jewelry": true,
		"gem": "diamond",
		"recipe": {"polished:diamond": 8, "resource:gold_ingot": 12},
		"craft_minutes": 180,
		## Existing effect (crop growth speed). The bonus key names the gem-typed
		## effect the Stage-3b resolver applies.
		"effect": "growth_bonus",
		"effect_value": 0.25,
		"bonus": "growth_speed",
		"slot": "ring",
	},
	{
		"id": "gold_ring",
		"name": "Gold Ring",
		"description": "A gleaming gold ring. Boosts all sell values.",
		"sell_price": 250_000,
		"sprite": "res://Assets/gold_ring.png",
		"stackable": true,
		"jewelry": true,
		"gem": "gold",
		## Gold is not polishable, so this uses raw gems.
		"recipe": {"gem:gold": 20, "resource:gold_ingot": 5},
		"craft_minutes": 20,
		"bonus": "all_sell_value",
		"slot": "ring",
	},
	{
		"id": "blue_stone_necklace",
		"name": "Blue Stone Necklace",
		"description": "A cool blue necklace. Improves your luck on chests and gives crops a chance to yield double.",
		"sell_price": 400_000,
		"sprite": "res://Assets/blue_stone_necklace.png",
		"stackable": true,
		"jewelry": true,
		"gem": "blue_stone",
		"recipe": {"polished:blue_stone": 15, "resource:iron_bar": 5},
		"craft_minutes": 30,
		"bonus": "chest_luck",
		"slot": "necklace",
	},
	{
		## ID kept as *_necklace for backend/recipe compatibility (migration 055);
		## the art + player-facing name/slot are a RING (artist's final render).
		"id": "pink_stone_necklace",
		"name": "Pink Stone Ring",
		"description": "A sweet pink ring that sends you loving messages.",
		"sell_price": 400_000,
		"sprite": "res://Assets/polished_pink_stone_ring.png",
		"stackable": true,
		"jewelry": true,
		"gem": "pink_stone",
		"recipe": {"polished:pink_stone": 15, "resource:iron_bar": 5},
		"craft_minutes": 30,
		"bonus": "loving_messages",
		"slot": "ring",
	},
	{
		"id": "violet_stone_ring",
		"name": "Violet Stone Ring",
		"description": "A regal violet ring. Boosts XP gains.",
		"sell_price": 600_000,
		"sprite": "res://Assets/polished_violet_ring.png",
		"stackable": true,
		"jewelry": true,
		"gem": "violet_stone",
		"recipe": {"polished:violet_stone": 12, "resource:copper_ingot": 5},
		"craft_minutes": 45,
		"bonus": "xp_gain",
		"slot": "ring",
	},
	{
		## ID kept as *_necklace for backend/recipe compatibility (migration 055);
		## the art + player-facing name/slot are a RING (artist's final render).
		"id": "black_pearl_necklace",
		"name": "Black Pearl Ring",
		"description": "A lustrous black pearl ring. Boosts the daily bonus.",
		"sell_price": 900_000,
		"sprite": "res://Assets/black_pearl_ring.png",
		"stackable": true,
		"jewelry": true,
		"gem": "black_pearl",
		"recipe": {"polished:black_pearl": 12, "resource:copper_ingot": 8},
		"craft_minutes": 60,
		"bonus": "daily_bonus",
		"slot": "ring",
	},
	{
		"id": "emerald_necklace",
		"name": "Emerald Necklace",
		"description": "A brilliant emerald necklace. Increases coin gains.",
		"sell_price": 1_400_000,
		"sprite": "res://Assets/polished_emerald_necklace.png",
		"stackable": true,
		"jewelry": true,
		"gem": "emerald",
		"recipe": {"polished:emerald": 10, "resource:gold_ingot": 8},
		"craft_minutes": 90,
		"bonus": "coin_gain",
		"slot": "necklace",
	},
	{
		"id": "ruby_ring",
		"name": "Ruby Ring",
		"description": "A fiery ruby ring. Improves odds of finding rarer gems.",
		"sell_price": 2_500_000,
		"sprite": "res://Assets/polished_ruby_ring.png",
		"stackable": true,
		"jewelry": true,
		"gem": "ruby",
		"recipe": {"polished:ruby": 10, "resource:gold_ingot": 10},
		"craft_minutes": 120,
		"bonus": "rarer_gems",
		"slot": "ring",
	},
	{
		## HORSESHOES — guild-produced + storefront-sold like jewelry (so they
		## carry `jewelry: true` for the produce→list→buy→claim loop), but their
		## `slot` is "horse" (NOT ring/necklace), so they do NOT occupy the three
		## jewelry equip slots. They equip to a HORSE (server-side, migration 082)
		## and boost that horse's race stats, scaled by how many you OWN (same
		## count→level curve as jewelry bonuses). Copper = lighter = SPEED; iron =
		## sturdier = ENDURANCE.
		"id": "copper_horseshoe",
		"name": "Copper Horseshoe",
		"description": "A light copper shoe. Equipped to a horse, it boosts its race Speed and raises the most Sprint training can earn (stronger the more you own).",
		"sell_price": 300_000,
		"sprite": "res://Assets/copper_ingot.png",
		"stackable": true,
		"jewelry": true,
		"horseshoe": true,
		"horse_stat": "speed",
		"slot": "horse",
		"recipe": {"resource:copper_ingot": 4},
		"craft_minutes": 10,
	},
	{
		"id": "iron_horseshoe",
		"name": "Iron Horseshoe",
		"description": "A sturdy iron shoe. Equipped to a horse, it boosts its race Endurance and raises the most Hurdle training can earn (stronger the more you own).",
		"sell_price": 300_000,
		"sprite": "res://Assets/iron_bar.png",
		"stackable": true,
		"jewelry": true,
		"horseshoe": true,
		"horse_stat": "endurance",
		"slot": "horse",
		"recipe": {"resource:iron_bar": 4},
		"craft_minutes": 15,
	},
	## ── Food Recipes (gardening-guild produced; USED locally for a timed boost) ──
	## These ride the guild produce→collect→storefront loop (jewelry:true) but are
	## NOT wearable — recipe_item:true + category:"recipe" mark them so they're
	## gated to gardening guilds (migration 096) and surfaced in the Food tab.
	## Each requires 10 of every ingredient. craft_minutes=30 (= craft_seconds
	## 1800 in migration 097). token_value = Σ(ingredient token value) × 10 — the
	## storefront recommended price; sell_price (coins) = token_value × 100.
	## `boost`: {effect, value, duration (sec)} or {effect, value, uses (count)}.
	{
		"id": "sparkling_grape_juice", "name": "Sparkling Grape Juice",
		"description": "Crisp, bubbly, and refreshing. +20% chance to double-harvest crops for 30 min.",
		"sell_price": 115_000, "token_value": 1_150,
		"sprite": "res://Assets/Recipes/sparkling_grape_juice.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:grapes": 10, "fruit:lemon": 10}, "craft_minutes": 30,
		"boost": {"effect": "double_crop_chance", "value": 0.20, "duration": 1800},
	},
	{
		"id": "sun_dried_trail_mix", "name": "Sun-Dried Trail Mix",
		"description": "Crunchy energy snack. Newly planted crops grow 15% faster for 45 min.",
		"sell_price": 219_000, "token_value": 2_190,
		"sprite": "res://Assets/Recipes/sun_dried_trail_mix.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:sunflower": 10, "fruit:banana": 10}, "craft_minutes": 30,
		"boost": {"effect": "fast_sprout", "value": 0.15, "duration": 2700},
	},
	{
		"id": "summer_melon_salad", "name": "Summer Melon Salad",
		"description": "Light and hydrating. +1 guaranteed extra crop per harvested tile for 20 min.",
		"sell_price": 134_000, "token_value": 1_340,
		"sprite": "res://Assets/Recipes/summer_melon_salad.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:watermelon": 10, "crop:cucumbers": 10, "fruit:lemon": 10}, "craft_minutes": 30,
		"boost": {"effect": "bountiful_yield", "value": 1, "duration": 1200},
	},
	{
		"id": "stuffed_roasted_peppers", "name": "Stuffed Roasted Peppers",
		"description": "Hearty and spicy. Prevents fails in Mining Expeditions for 20 min.",
		"sell_price": 18_000, "token_value": 180,
		"sprite": "res://Assets/Recipes/stuffed_roasted_peppers.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:peppers": 10, "crop:beans": 10, "crop:squash": 10}, "craft_minutes": 30,
		"boost": {"effect": "miner_stamina", "value": 1, "duration": 1200},
	},
	{
		"id": "spiced_plum_jam", "name": "Spiced Plum Jam",
		"description": "A sweet spread with a kick. +15% chance of rare raw gems, ores, or Black Pearls for 1 hr.",
		"sell_price": 56_000, "token_value": 560,
		"sprite": "res://Assets/Recipes/spicy_plum_jam.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"fruit:plum": 10, "crop:peppers": 10}, "craft_minutes": 30,
		"boost": {"effect": "deep_prospector", "value": 0.15, "duration": 3600},
	},
	{
		"id": "roasted_cauliflower_squash_soup", "name": "Roasted Cauliflower & Squash Soup",
		"description": "Warm comfort food that sharpens focus. −25% Gem Saw processing time for 30 min.",
		"sell_price": 34_000, "token_value": 340,
		"sprite": "res://Assets/Recipes/roasted_cauliflower_and_squash_soup.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:cauliflower": 10, "crop:squash": 10}, "craft_minutes": 30,
		"boost": {"effect": "precision_cutting", "value": 0.25, "duration": 1800},
	},
	{
		"id": "smoked_apple_glaze", "name": "Smoked Apple Glaze",
		"description": "A sweet, tangy glaze for workshop stamina. −20% Foundry smelting time for 45 min.",
		"sell_price": 250_000, "token_value": 2_500,
		"sprite": "res://Assets/Recipes/smoked_apple_glaze.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"fruit:apple": 10, "fruit:lemon": 10}, "craft_minutes": 30,
		"boost": {"effect": "furnace_fuel", "value": 0.20, "duration": 2700},
	},
	{
		"id": "tropical_oat_fruit_mash", "name": "Tropical Oat & Fruit Mash",
		"description": "A favorite treat. +25% XP & stat gains from Speed/Endurance training for 15 min.",
		"sell_price": 476_000, "token_value": 4_760,
		"sprite": "res://Assets/Recipes/tropical_oat_and_fruit_mash.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"fruit:pineapple": 10, "fruit:coconut": 10, "fruit:banana": 10}, "craft_minutes": 30,
		"boost": {"effect": "equestrian_spark", "value": 0.25, "duration": 900},
	},
	{
		"id": "coconut_water_hydration", "name": "Coconut Water Hydration",
		"description": "Pure, electrolyte-packed coconut water. Grooming gives +50% life/vitality recovery for 1 hr.",
		"sell_price": 250_000, "token_value": 2_500,
		"sprite": "res://Assets/Recipes/coconut_water_hydration.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"fruit:coconut": 10}, "craft_minutes": 30,
		"boost": {"effect": "grooming_bliss", "value": 0.50, "duration": 3600},
	},
	{
		"id": "sweet_banana_crisp", "name": "Sweet Banana Crisp",
		"description": "Crisp snack packed with natural energy. +10% race prize money (next 3 races).",
		"sell_price": 219_000, "token_value": 2_190,
		"sprite": "res://Assets/Recipes/sweet_banana_crisp.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"fruit:banana": 10, "crop:sunflower": 10}, "craft_minutes": 30,
		"boost": {"effect": "jockeys_luck", "value": 0.10, "uses": 3},
	},
	{
		"id": "citrus_melon_lemonade", "name": "Citrus Melon Lemonade",
		"description": "Bright and thirst-quenching. +15% high-tier gem drop while panning for 30 min.",
		"sell_price": 130_000, "token_value": 1_300,
		"sprite": "res://Assets/Recipes/citrus_melon_lemonade.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"fruit:lemon": 10, "crop:watermelon": 10}, "craft_minutes": 30,
		"boost": {"effect": "eagle_eye", "value": 0.15, "duration": 1800},
	},
	{
		"id": "curried_veggie_bowl", "name": "Curried Veggie Bowl",
		"description": "A rich dish that impresses buyers. Double Online Special Mission rewards for 1 hr.",
		"sell_price": 41_000, "token_value": 410,
		"sprite": "res://Assets/Recipes/curried_veggie_bowl.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:cauliflower": 10, "crop:beans": 10, "crop:peppers": 10, "crop:squash": 10}, "craft_minutes": 30,
		"boost": {"effect": "traders_tongue", "value": 2.0, "duration": 3600},
	},
	{
		"id": "spiced_pho_noodle_bowl", "name": "Spiced Pho Noodle Bowl",
		"description": "A steaming, aromatic bowl that sharpens the mind. +1 to each non-pawn tile placed (next 3 Pho games).",
		"sell_price": 130_000, "token_value": 1_300,
		"sprite": "res://Assets/Recipes/spiced_pho_noodle_bowl.png",
		"stackable": true, "jewelry": true, "recipe_item": true, "category": "recipe",
		"recipe": {"crop:beans": 10, "crop:peppers": 10, "crop:cauliflower": 10, "fruit:lemon": 10}, "craft_minutes": 30,
		"boost": {"effect": "pho_focus", "value": 1, "uses": 3},
	},
	{
		"id": "plum",
		"name": "Plum",
		"description": "Sweet and juicy plum harvested from the Orchard.",
		"sell_price": 500,
		"sprite": "res://Assets/Plants/orchard_fruit.png",
		"fruit_index": 0,
		"stackable": true,
	},
	{
		"id": "lemon",
		"name": "Lemon",
		"description": "Bright and tangy lemon harvested from the Orchard.",
		"sell_price": 1000,
		"sprite": "res://Assets/Plants/orchard_fruit.png",
		"fruit_index": 1,
		"stackable": true,
	},
	{
		"id": "apple",
		"name": "Apple",
		"description": "Crisp red apple harvested from the Orchard.",
		"sell_price": 1500,
		"sprite": "res://Assets/Plants/orchard_fruit.png",
		"fruit_index": 2,
		"stackable": true,
	},
	{
		"id": "banana",
		"name": "Banana",
		"description": "Delicious ripe banana harvested from the Orchard.",
		"sell_price": 2000,
		"sprite": "res://Assets/Plants/orchard_fruit.png",
		"fruit_index": 3,
		"stackable": true,
	},
	{
		"id": "coconut",
		"name": "Coconut",
		"description": "Tropical coconut harvested from the Orchard.",
		"sell_price": 2500,
		"sprite": "res://Assets/Plants/orchard_fruit.png",
		"fruit_index": 4,
		"stackable": true,
	},
]

## ── Resource Items (wood, sticks, ores, bars) ───────────────────
## Stored in the same `fruits` item store (a generic item-id -> count map), but
## their sell value scales with a different prestige line depending on
## "value_group": "misc" (wood/sticks) uses misc_value; "gem" (ores/bars/ingots)
## rides the shared gem_profit line. Sprites come from the ores sheet
## (OreSprites), except gold which keeps its Gold Panning sprite.
const RESOURCE_DEFS: Array[Dictionary] = [
	{
		"id": "wood",
		"name": "Wood",
		"description": "Lumber harvested from orchard trees. Craft into sticks or sell.",
		"sell_price": 500,
		"ore_sprite": "wood",
		"value_group": "misc",
	},
	{
		"id": "stick",
		"name": "Stick",
		"description": "Crafted from wood (1 wood -> 2 sticks).",
		"sell_price": 250,
		"ore_sprite": "stick",
		"value_group": "misc",
	},
	{
		## Produced by the Carpenter's Shop wood-splitting extra. 5× wood's value;
		## "misc" group so the Lumber Baron prestige boosts it like wood.
		"id": "timber",
		"name": "Timber",
		"description": "Split from wood at the Carpenter's Shop. Sells for 5× wood.",
		"sell_price": 2_500,
		"ore_sprite": "timber",
		"value_group": "misc",
	},
	{
		"id": "iron_ore",
		"name": "Iron Ore",
		"description": "Raw iron ore. Smelt in the Workshop Foundry into an iron bar.",
		"sell_price": 750,
		"ore_sprite": "iron_ore",
		"value_group": "gem",
	},
	{
		"id": "iron_bar",
		"name": "Iron Bar",
		"description": "Refined iron, smelted from ore in the Foundry.",
		"sell_price": 7_500,
		"ore_sprite": "iron_bar",
		"value_group": "gem",
	},
	{
		"id": "copper_ore",
		"name": "Copper Ore",
		"description": "Raw copper ore. Smelt in the Workshop Foundry into a copper ingot.",
		"sell_price": 1_000,
		"ore_sprite": "copper_ore",
		"value_group": "gem",
	},
	{
		"id": "copper_ingot",
		"name": "Copper Ingot",
		"description": "Refined copper, smelted from ore in the Foundry.",
		"sell_price": 10_000,
		"ore_sprite": "copper_ingot",
		"value_group": "gem",
	},
	{
		"id": "gold_ingot",
		"name": "Gold Ingot",
		"description": "Refined gold, smelted from gold in the Foundry.",
		"sell_price": 25_000,
		"ore_sprite": "gold_ingot",
		"value_group": "gem",
	},
]

## ── Presents (Christmas Conifer output) ─────────────────────────
## Presents are 8 collectible variants. Each SAVE is randomly assigned ONE
## variant (present_variant, 0..7) at first production — the Christmas Conifer
## only ever produces that variant. Presents are stored in the generic `fruits`
## item store under ids "present_0".."present_7". They sell for PRESENT_SELL_VALUE
## and can be USED to grant one random tradeable item each (see use_present).
## Sprite sheet: res://Assets/present.png — 256x106, 8 cells (4 cols x 2 rows),
## each 64x53. Variant index -> (row = idx/4, col = idx%4).
const PRESENT_COUNT := 8
const PRESENT_SELL_VALUE := 500_000
const PRESENT_SHEET_PATH := "res://Assets/present.png"

## The save's assigned present variant (0..7). -1 = not yet assigned; assigned
## on first present production so it's stable for the life of the save.
var present_variant: int = -1

## Item id for a present variant (0..7), e.g. "present_3".
static func present_id(variant: int) -> String:
	return "present_%d" % variant

## True if an item id is a present.
static func is_present_id(item_id: String) -> bool:
	return item_id.begins_with("present_")


## Ore/bar smelting recipes for the Foundry: ore item id -> bar item id.
## Gold is special: the raw material is the gemstone "gold" (not a resource item).
const SMELT_RECIPES := {
	"iron_ore": "iron_bar",
	"copper_ore": "copper_ingot",
}

## Smelted-bar item ids (foundry outputs). Selling any of these credits the
## SELL_BARS mission.
const SMELTED_BAR_IDS: Array[String] = ["iron_bar", "copper_ingot", "gold_ingot"]

var diamond_ring_count: int = 0

## Guild-produced jewelry inventory (everything EXCEPT the diamond ring, which
## keeps its legacy `diamond_ring_count` for save compatibility). Maps jewelry
## id -> count, e.g. { "emerald_necklace": 2 }.
var jewelry: Dictionary = {}

## Food recipe inventory (gardening-guild produced, used locally for a timed
## boost). Maps recipe id -> count. Kept SEPARATE from `jewelry` so wearable /
## equip logic never sees recipes, even though both ride the server produce loop
## and arrive as "item:<id>" escrow claims. Routed here by the market bridge.
var recipes: Dictionary = {}

## ── WonderStone + WonderVessels (local rare material + duplicators) ──────────
## WonderStone: a rare material that drops from Lv10 chests, watermelon harvest,
## and the deepest two deep-mine layers. Spent to craft WonderVessels.
const WONDERSTONE_COIN_VALUE := 1_000_000
const WONDERSTONE_TOKEN_VALUE := 250_000
var wonderstone_count: int = 0

## WonderVessel tiers (index 0 = tier 1). mode: "add" (output = input + n) or
## "mult" (output = input*n + input, i.e. input*(n+1)). x = per-vessel cost unit
## (coins + WonderStones + per-base-resource qty). types = distinct item types
## the vessel can duplicate; cap = max input qty PER type.
const WONDERVESSEL_DEFS: Array[Dictionary] = [
	{"tier": 1,  "x": 1,             "types": 1,  "cap": 1,       "mode": "add",  "n": 1},
	{"tier": 2,  "x": 10,            "types": 2,  "cap": 1,       "mode": "add",  "n": 2},
	{"tier": 3,  "x": 100,           "types": 3,  "cap": 1,       "mode": "add",  "n": 3},
	{"tier": 4,  "x": 1_000,         "types": 1,  "cap": 100,     "mode": "mult", "n": 2},
	{"tier": 5,  "x": 10_000,        "types": 3,  "cap": 150,     "mode": "mult", "n": 2},
	{"tier": 6,  "x": 100_000,       "types": 5,  "cap": 250,     "mode": "mult", "n": 2},
	{"tier": 7,  "x": 1_000_000,     "types": 1,  "cap": 500,     "mode": "mult", "n": 3},
	{"tier": 8,  "x": 10_000_000,    "types": 3,  "cap": 15_000,  "mode": "mult", "n": 3},
	{"tier": 9,  "x": 100_000_000,   "types": 5,  "cap": 100_000, "mode": "mult", "n": 3},
	{"tier": 10, "x": 1_000_000_000, "types": 10, "cap": 1_000_000,"mode": "mult", "n": 5},
]
## tier (int) -> count owned.
var wonder_vessels: Dictionary = {}

## Fertilizer bags (Seed Shop extra): "<kind>_<tier>" id -> count. Tradeable as
## "fertilizer:<id>". Rules live in FertilizerData.
var fertilizer_bags: Dictionary = {}

## Items that can NEVER be placed in a WonderVessel (unique / special).
const VESSEL_EXCLUDED_KEYS := ["tool:tractor", "item:excavator", "item:benjamin_gun"]

## ── Display Gallery (profile) ───────────────────────────────────────────────
## Safe storage shown on the player's profile: item_key -> qty. Items placed here
## are REMOVED from their normal store, so they can't be sold, listed,
## deposited or put in a WonderVessel. Jewelry and horseshoes in the gallery
## still count toward their bonus (see get_jewelry_bonus_count), and may stay
## equipped. Up to GALLERY_CAP_PER_ITEM of each item (the max-bonus count).
const GALLERY_CAP_PER_ITEM := 1_000_000
var gallery: Dictionary = {}

## Trade items already added to this save but not yet acknowledged to the
## server ([{key, qty}]). Saved with the inventory so a crash mid-claim can't
## add the same items twice (see Trades.claim).
var trade_pending_ack: Array = []

func gallery_count(key: String) -> int:
	return int(gallery.get(key, 0))

## Gallery keys in a stable order (by display name).
func gallery_keys() -> Array:
	var keys: Array = gallery.keys()
	keys.sort_custom(func(a, b): return ItemKeyRegistry.display_name(str(a)) < ItemKeyRegistry.display_name(str(b)))
	return keys

## Moves up to `qty` of `key` from inventory into the gallery. Returns
## { ok, moved } or { ok=false, message }.
func add_to_gallery(key: String, qty: int) -> Dictionary:
	if qty <= 0:
		return {"ok": false, "message": "Pick an amount."}
	if not ItemKeyRegistry.is_tradeable(key):
		return {"ok": false, "message": "That item can't go in the gallery."}
	var room := GALLERY_CAP_PER_ITEM - gallery_count(key)
	if room <= 0:
		return {"ok": false, "message": "The gallery already holds the most of that item (%s)." % format_number(GALLERY_CAP_PER_ITEM)}
	var n := mini(mini(qty, room), market_count_owned(key))
	if n <= 0:
		return {"ok": false, "message": "You don't have any of that item."}
	if not market_remove_owned(key, n):
		return {"ok": false, "message": "Couldn't move that item."}
	gallery[key] = gallery_count(key) + n
	save_data()
	data_changed.emit()
	return {"ok": true, "moved": n}

## Moves up to `qty` of `key` from the gallery back to inventory.
func remove_from_gallery(key: String, qty: int) -> Dictionary:
	var n := mini(qty, gallery_count(key))
	if n <= 0:
		return {"ok": false, "message": "That item isn't in your gallery."}
	if not market_add_owned(key, n):
		return {"ok": false, "message": "Couldn't return that item."}
	gallery[key] = gallery_count(key) - n
	if int(gallery[key]) <= 0:
		gallery.erase(key)
	save_data()
	data_changed.emit()
	return {"ok": true, "moved": n}


## ── Jewelry count/add/remove (routes diamond_ring to its legacy counter) ─────

func get_jewelry_count(item_id: String) -> int:
	if item_id == "diamond_ring":
		return diamond_ring_count
	return int(jewelry.get(item_id, 0))

## Count that drives jewelry/horseshoe BONUSES and equip rules: inventory plus
## any held in the Display Gallery.
func get_jewelry_bonus_count(item_id: String) -> int:
	return get_jewelry_count(item_id) + gallery_count("item:%s" % item_id)


func add_jewelry(item_id: String, qty: int = 1) -> void:
	if qty <= 0:
		return
	if item_id == "diamond_ring":
		add_diamond_ring(qty)
		return
	jewelry[item_id] = int(jewelry.get(item_id, 0)) + qty
	save_data()
	data_changed.emit()


func remove_jewelry(item_id: String, qty: int = 1) -> bool:
	if qty <= 0:
		return false
	if item_id == "diamond_ring":
		if diamond_ring_count < qty:
			return false
		diamond_ring_count -= qty
		save_data()
		data_changed.emit()
		return true
	if int(jewelry.get(item_id, 0)) < qty:
		return false
	jewelry[item_id] = int(jewelry[item_id]) - qty
	if jewelry[item_id] <= 0:
		jewelry.erase(item_id)
	save_data()
	data_changed.emit()
	return true


## ── Jewelry equipment slots (Stage 3b) ──────────────────────────
## Three personal equip slots. Only EQUIPPED jewelry grants its bonus; the bonus
## strength scales with how many of that item the player currently HOLDS (see
## the JewelryBonus autoload). Equipping does NOT consume the item — it stays in
## inventory (sellable/tradeable); the bonus reads the live held count and goes
## inactive if the count hits 0. A given jewelry type may occupy only ONE slot.
##   equipped_ring     — a ring-slot jewelry id, or ""
##   equipped_necklace — a necklace-slot jewelry id, or ""
##   equipped_misc     — any jewelry id (ring or necklace), or ""
var equipped_ring: String = ""
var equipped_necklace: String = ""
var equipped_misc: String = ""

signal jewelry_equipment_changed()

## Returns the slot-type a jewelry id belongs to: "ring" | "necklace" | "".
func jewelry_slot_type(item_id: String) -> String:
	return str(get_jewelry_def(item_id).get("slot", ""))


## The three equipped ids as a dict {ring, necklace, misc}.
func equipped_jewelry() -> Dictionary:
	return {"ring": equipped_ring, "necklace": equipped_necklace, "misc": equipped_misc}


## True if a jewelry id is currently equipped in any slot.
func is_jewelry_equipped(item_id: String) -> bool:
	if item_id == "":
		return false
	return item_id == equipped_ring or item_id == equipped_necklace or item_id == equipped_misc


## Equips a jewelry id into a slot ("ring" | "necklace" | "misc"). Validates the
## item exists, is owned (>=1), and fits the slot (ring/necklace slots only take
## their own type; misc takes either). Enforces NO DUPLICATES: if the item is
## already in another slot, it's removed from that slot first. Returns true on
## success. Pass item_id "" to clear the slot.
func equip_jewelry(slot: String, item_id: String) -> bool:
	if slot not in ["ring", "necklace", "misc"]:
		return false

	## Clearing a slot.
	if item_id == "":
		_set_equip_slot(slot, "")
		save_data()
		jewelry_equipment_changed.emit()
		data_changed.emit()
		return true

	if not is_jewelry_id(item_id):
		return false
	if get_jewelry_bonus_count(item_id) <= 0:
		return false

	var st := jewelry_slot_type(item_id)
	if slot == "ring" and st != "ring":
		return false
	if slot == "necklace" and st != "necklace":
		return false
	## misc accepts either ring or necklace (st is "ring"/"necklace").

	## No duplicates: if this item is already in a DIFFERENT slot, clear it there.
	if equipped_ring == item_id and slot != "ring":
		equipped_ring = ""
	if equipped_necklace == item_id and slot != "necklace":
		equipped_necklace = ""
	if equipped_misc == item_id and slot != "misc":
		equipped_misc = ""

	_set_equip_slot(slot, item_id)
	save_data()
	jewelry_equipment_changed.emit()
	data_changed.emit()
	return true


func _set_equip_slot(slot: String, item_id: String) -> void:
	match slot:
		"ring":     equipped_ring = item_id
		"necklace": equipped_necklace = item_id
		"misc":     equipped_misc = item_id


## Loads + validates a saved equip-slot id. require_slot_type "" means any
## jewelry (misc slot). Returns "" if the saved value is invalid for the slot.
func _load_equip_slot(config: ConfigFile, key: String, require_slot_type: String) -> String:
	var id := str(config.get_value("items", key, ""))
	if id == "" or not is_jewelry_id(id):
		return ""
	if require_slot_type != "" and jewelry_slot_type(id) != require_slot_type:
		return ""
	return id


## Clears any equipped slot whose item the player no longer owns (count 0).
## Call after a sale/removal so a sold-out item stops granting its bonus.
func prune_equipped_jewelry() -> void:
	var changed := false
	for slot in ["ring", "necklace", "misc"]:
		var id := str(equipped_jewelry()[slot])
		if id != "" and get_jewelry_bonus_count(id) <= 0:
			_set_equip_slot(slot, "")
			changed = true
	if changed:
		save_data()
		jewelry_equipment_changed.emit()
		data_changed.emit()


## Money Gun (server-authoritative; mirrored here for synchronous UI gating such
## as the prestige-row visibility). The SERVER owns the real values — these are a
## cache updated by MoneyGun.refresh(). money_gun_owned also persists locally so
## the prestige row can gate before the first server fetch of a session.
var money_gun_owned: bool = false
var money_gun_level: int = 0
## Dictionary: fruit_id (String) -> count (int)
var fruits: Dictionary = {}

## Persisted UI preferences for the Marketplace/Inventory (per-tab qty + sort
## selections), so they survive leaving the screen and app restarts. Keyed by a
## short string like "qty_tiles" / "sort_gems" -> int. Free-form; screens own
## the keys.
var market_prefs: Dictionary = {}

## Reads a saved marketplace UI pref (int) with a default.
func get_market_pref(key: String, default_value: int) -> int:
	return int(market_prefs.get(key, default_value))

## Writes a marketplace UI pref and persists it. No-op if unchanged.
func set_market_pref(key: String, value: int) -> void:
	if int(market_prefs.get(key, -999999999)) == value:
		return
	market_prefs[key] = value
	save_data()

## ── Harvested Crops (garden output) ─────────────────────────────
## Crops are now HELD items: harvesting adds one to this store instead of
## auto-selling. They're sold in the Marketplace, where the garden-profit
## prestige is applied to the sale price (get_crop_sell_value). `base_price` is
## the per-crop sell value at prestige L0 — it equals the crop's old garden
## harvest `reward`, so selling one crop pays exactly what auto-harvest used to.
## `plant_type` matches GardenData.PlantType. `sprite` is the <crop>_collected
## art shown in the Inventory and Marketplace.
const CROP_DEFS: Array[Dictionary] = [
	{ "id": "beans",       "name": "Beans",       "plant_type": 0, "base_price": 15,  "sprite": "res://Assets/Plants/beans_collected.png" },
	{ "id": "cucumbers",   "name": "Cucumbers",   "plant_type": 1, "base_price": 36,  "sprite": "res://Assets/Plants/cucumbers_collected.png" },
	{ "id": "peppers",     "name": "Peppers",     "plant_type": 2, "base_price": 60,  "sprite": "res://Assets/Plants/peppers_collected.png" },
	{ "id": "squash",      "name": "Squash",      "plant_type": 3, "base_price": 105, "sprite": "res://Assets/Plants/Squash_collected.png" },
	{ "id": "grapes",      "name": "Grapes",      "plant_type": 4, "base_price": 150, "sprite": "res://Assets/Plants/grapes_collected.png" },
	{ "id": "sunflower",   "name": "Sunflower",   "plant_type": 5, "base_price": 195, "sprite": "res://Assets/Plants/sunflower_collected.png" },
	{ "id": "cauliflower", "name": "Cauliflower", "plant_type": 6, "base_price": 225, "sprite": "res://Assets/Plants/cauliflower_collected.png" },
	{ "id": "pineapple",   "name": "Pineapple",   "plant_type": 7, "base_price": 264, "sprite": "res://Assets/Plants/pineapple_collected.png" },
	{ "id": "watermelon",  "name": "Watermelon",  "plant_type": 8, "base_price": 300, "sprite": "res://Assets/Plants/Watermelon_collected.png" },
	## Flowers (Flower Shop). Ids match GardenData.PlantType names (lowercased).
	{ "id": "lavender",      "name": "Lavender",      "plant_type": 9,  "base_price": 246, "sprite": "res://Assets/Plants/lavender_collected.png" },
	{ "id": "purple_lotus",  "name": "Purple Lotus",  "plant_type": 10, "base_price": 297, "sprite": "res://Assets/Plants/purple_lotus_collected.png" },
	{ "id": "pink_clover",   "name": "Pink Clover",   "plant_type": 11, "base_price": 348, "sprite": "res://Assets/Plants/pink_clover_collected.png" },
	{ "id": "cactus_flower", "name": "Cactus Flower", "plant_type": 12, "base_price": 398, "sprite": "res://Assets/Plants/cactus_flower_collected.png" },
	{ "id": "violink",       "name": "Violink",       "plant_type": 13, "base_price": 449, "sprite": "res://Assets/Plants/violink_flowers_collected.png" },
	{ "id": "zappodills",    "name": "Zappodills",    "plant_type": 14, "base_price": 500, "sprite": "res://Assets/Plants/Zappodills_collected.png" },
]

## Dictionary: crop_id (String) -> count (int)
var crops: Dictionary = {}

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
const PROSPECTOR_INTERVAL := 1800.0          ## 30 minutes in seconds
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
## Null-safe guild gem-sell perk factor (1.0 when no guild / perk). Applied to
## raw gems, polished gems, and gem-group ores/bars so the guild "Gem Sell
## Value" upgrade actually boosts payouts, not just the display.
func _guild_gem_perk() -> float:
	if get_node_or_null("/root/Guilds") == null:
		return 1.0
	return Guilds.manager.gem_sell_perk_mult()


## Equipped-jewelry sell multiplier (gold "all_sell_value" + emerald "coin_gain",
## count-scaled; 1.0 when none equipped). Applied to every sell-value source so
## the bonus shows in both the displayed price and the actual payout. Null-safe.
func _jewelry_sell_mult() -> float:
	if get_node_or_null("/root/Business") == null:
		return 1.0
	return Business.jewelry_bonus.sell_value_multiplier()


func get_gem_value(gem_type: String) -> int:
	for def in PROSPECTOR_GEM_ORDER:
		if def["gem_type"] == gem_type:
			return int(def["value"] * get_gem_profit_multiplier() * _guild_gem_perk())
	return 0


## Effective COIN sell price of a gem = base value × equipped-jewelry sell
## multiplier. Kept separate from get_gem_value so XP (which uses get_gem_value
## as a "base value") is NOT inflated by the jewelry sell bonus.
func get_gem_sell_price(gem_type: String) -> int:
	return int(get_gem_value(gem_type) * _jewelry_sell_mult())

## Add gems to the compact inventory.
func add_gemstones(gem_type: String, qty: int = 1) -> void:
	gemstones[gem_type] = gemstones.get(gem_type, 0) + qty
	save_data()
	data_changed.emit()
	## Notify MissionBoard regardless of gem source
	for _i in range(qty):
		MissionBoard.on_gem_collected(gem_type)

## Sell one gem. Returns true on success.
func sell_gem(gem_type: String) -> bool:
	if gemstones.get(gem_type, 0) <= 0:
		return false
	## Coins use the jewelry-boosted sell price; XP uses the base value.
	var price := get_gem_sell_price(gem_type)
	var base := get_gem_value(gem_type)
	gemstones[gem_type] -= 1
	if gemstones[gem_type] <= 0:
		gemstones.erase(gem_type)
	coins += price
	award_xp(base / 2)  ## award_xp handles save + level-up + data_changed
	return true

## Sell up to `qty` gems of a type in one bulk operation. Returns count sold.
func sell_gems(gem_type: String, qty: int) -> int:
	if qty <= 0:
		return 0
	var owned: int = gemstones.get(gem_type, 0)
	var count: int = mini(qty, owned)
	if count <= 0:
		return 0
	var price := get_gem_sell_price(gem_type)
	var base := get_gem_value(gem_type)
	var remaining := owned - count
	if remaining <= 0:
		gemstones.erase(gem_type)
	else:
		gemstones[gem_type] = remaining
	coins += price * count
	award_xp((base * count) / 2)  ## award_xp handles save + level-up + data_changed
	return count


## Sell all gems of a type. Returns count sold.
func sell_all_gems(gem_type: String) -> int:
	return sell_gems(gem_type, gemstones.get(gem_type, 0))


## ── Polished Gems (Workshop saw output) ─────────────────────────
## Gems can be cut/polished in the Workshop saw into a polished version worth
## 10x the base value. Gold is intentionally NOT polishable — it will go to the
## future Foundry (for gold bars) along with ores.
const POLISHED_VALUE_MULTIPLIER := 10

## Gem types that can be polished in the saw (everything except gold).
const POLISHABLE_GEMS: Array[String] = [
	"blue_stone", "pink_stone", "violet_stone",
	"black_pearl", "emerald", "ruby", "diamond",
]

## Polished gem counts: { gem_type -> count }.
var polished_gems: Dictionary = {}

## True if a gem type can be polished (gold cannot).
func is_polishable(gem_type: String) -> bool:
	return POLISHABLE_GEMS.has(gem_type)

func get_polished_gem_count(gem_type: String) -> int:
	return polished_gems.get(gem_type, 0)

## Sell value of a polished gem: 10x the uncut base value, scaled by gem prestige.
func get_polished_gem_value(gem_type: String) -> int:
	for def in PROSPECTOR_GEM_ORDER:
		if def["gem_type"] == gem_type:
			return int(def["value"] * POLISHED_VALUE_MULTIPLIER * get_gem_profit_multiplier() * _guild_gem_perk())
	return 0


## Effective COIN sell price of a polished gem = base value × jewelry sell mult.
## Separate from get_polished_gem_value so XP isn't inflated.
func get_polished_gem_sell_price(gem_type: String) -> int:
	return int(get_polished_gem_value(gem_type) * _jewelry_sell_mult())

func add_polished_gems(gem_type: String, qty: int = 1) -> void:
	if qty <= 0:
		return
	polished_gems[gem_type] = polished_gems.get(gem_type, 0) + qty
	save_data()
	data_changed.emit()

## Sell one polished gem. Returns true on success.
func sell_polished_gem(gem_type: String) -> bool:
	if polished_gems.get(gem_type, 0) <= 0:
		return false
	var price := get_polished_gem_sell_price(gem_type)
	var base := get_polished_gem_value(gem_type)
	polished_gems[gem_type] -= 1
	if polished_gems[gem_type] <= 0:
		polished_gems.erase(gem_type)
	coins += price
	award_xp(base / 2)
	if get_node_or_null("/root/MissionBoard") != null:
		MissionBoard.on_polished_gems_sold(1)
	return true

## Sell all polished gems of a type. Returns count sold.
func sell_polished_gems(gem_type: String, qty: int) -> int:
	if qty <= 0:
		return 0
	var owned: int = polished_gems.get(gem_type, 0)
	var count: int = mini(qty, owned)
	if count <= 0:
		return 0
	var price := get_polished_gem_sell_price(gem_type)
	var base := get_polished_gem_value(gem_type)
	var remaining := owned - count
	if remaining <= 0:
		polished_gems.erase(gem_type)
	else:
		polished_gems[gem_type] = remaining
	coins += price * count
	award_xp((base * count) / 2)
	if get_node_or_null("/root/MissionBoard") != null:
		MissionBoard.on_polished_gems_sold(count)
	return count


func sell_all_polished_gems(gem_type: String) -> int:
	return sell_polished_gems(gem_type, polished_gems.get(gem_type, 0))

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
	price *= get_prospector_cost_multiplier()
	## Guild "Prospector Cost" perk (−5%/level; lower = cheaper).
	if get_node_or_null("/root/Guilds") != null:
		price *= Guilds.manager.prospector_cost_perk_mult()
	return int(price)

## Grants prospectors for free (from chest rewards). Unlike buy_prospector,
## no coins are spent and no XP awarded. Still updates achievement and
## mission tracking.
func add_prospectors(gem_type: String, qty: int = 1) -> void:
	if qty <= 0:
		return
	prospectors[gem_type] = get_prospector_count(gem_type) + qty
	if prospector_last_tick <= 0.0:
		prospector_last_tick = TrustedClock.now()
	save_data()
	data_changed.emit()
	if get_node_or_null("/root/Achievements") != null:
		var total_owned := 0
		for gt in prospectors:
			total_owned += prospectors[gt]
		Achievements.record_prospector_purchase(total_owned)
	## Mission tracking: chest prospectors count toward "acquire prospectors".
	if get_node_or_null("/root/MissionBoard") != null:
		MissionBoard.on_prospector_acquired(qty)


## Purchase a prospector. Returns true on success.
func buy_prospector(gem_type: String) -> bool:
	var price := get_prospector_price(gem_type)
	if coins < price:
		return false
	## Each prospector needs a home (1 population, Carl's Construction houses).
	if get_node_or_null("/root/Population") != null and Population.free_space() <= 0:
		return false
	coins -= price
	prospectors[gem_type] = get_prospector_count(gem_type) + 1
	if prospector_last_tick <= 0.0:
		prospector_last_tick = TrustedClock.now()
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

	## Mission tracking: acquiring prospectors (Mines category mission).
	if get_node_or_null("/root/MissionBoard") != null:
		MissionBoard.on_prospector_acquired(1)

	return true

## Seconds until the next prospector production tick.
func get_prospector_next_tick_remaining() -> float:
	var effective_interval: float = maxf(PROSPECTOR_INTERVAL * get_prospector_time_multiplier(), 0.01)
	if prospector_last_tick <= 0.0:
		return effective_interval
	var elapsed := TrustedClock.now() - prospector_last_tick
	if elapsed <= 0.0:
		return effective_interval
	var remainder := fmod(elapsed, effective_interval)
	if remainder <= 0.0:
		return effective_interval
	return effective_interval - remainder


## Advances PlayerData's time-based systems by the given number of hours, used by
## the Workshop hourglass. Shifts timestamps back so elapsed-time calculations
## behave as if that much time passed: prospectors accrue, shop/tool restock
## timers shrink. The daily bonus cooldown is intentionally NOT affected.
## Returns prospector gems collected from the skipped time.
func advance_time_hours(hours: float) -> Dictionary:
	var seconds := hours * 3600.0
	if prospector_last_tick > 0.0:
		prospector_last_tick -= seconds
	if shop_pool_timestamp > 0.0:
		shop_pool_timestamp -= seconds
	if tool_shop_timestamp > 0.0:
		tool_shop_timestamp -= seconds
	## Apply the effects of the skipped time immediately.
	var collected := collect_prospector_gems()
	_check_shop_pool_refresh()
	_check_tool_shop_refresh()
	save_data()
	data_changed.emit()
	return collected


## Collect offline/accumulated prospector gems. Call on app start or screen enter.
## Returns the total gems added (Dictionary: gem_type -> count).
func collect_prospector_gems() -> Dictionary:
	var collected: Dictionary = {}
	if prospector_last_tick <= 0.0:
		prospector_last_tick = TrustedClock.now()
		return collected

	var now := TrustedClock.now()
	var elapsed := now - prospector_last_tick
	if elapsed < 0.0:
		prospector_last_tick = now
		return collected

	# Cap at 24 hours. Remainder is taken from the capped window so leftover
	# time beyond the cap cannot be collected again on the next visit.
	elapsed = minf(elapsed, PROSPECTOR_MAX_OFFLINE)

	var effective_interval: float = maxf(PROSPECTOR_INTERVAL * get_prospector_time_multiplier(), 0.01)
	var ticks := int(elapsed / effective_interval)
	var remainder := elapsed - float(ticks) * effective_interval
	prospector_last_tick = now - remainder
	if ticks <= 0:
		return collected

	for gem_def in PROSPECTOR_GEM_ORDER:
		var gt: String = gem_def["gem_type"]
		var count: int = get_prospector_count(gt)
		if count <= 0:
			continue
		var produced := count * ticks
		gemstones[gt] = gemstones.get(gt, 0) + produced
		collected[gt] = produced

	if not collected.is_empty():
		save_data()
		data_changed.emit()
		## Notify MissionBoard for each gem type produced (bulk, not per-gem loop)
		for gt in collected:
			for _i in range(collected[gt]):
				MissionBoard.on_gem_collected(gt)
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
	## Selling anything grants XP = half the coin value.
	## award_xp handles save + level-up + data_changed.
	award_xp(DIAMOND_RING_SELL_PRICE / 2)
	return true


## Effective sell value of a jewelry item (base sell_price × jewelry sell bonus).
func get_jewelry_sell_value(item_id: String) -> int:
	var def := get_jewelry_def(item_id)
	if def.is_empty():
		return 0
	return int(int(def.get("sell_price", 0)) * _jewelry_sell_mult())


## Sells `qty` of a jewelry item for coins (+jewelry sell bonus) + XP. Routes the
## diamond ring through its legacy counter. Returns true on success.
func sell_jewelry(item_id: String, qty: int = 1) -> bool:
	if qty <= 0:
		return false
	var owned := get_jewelry_count(item_id)
	if owned < qty:
		return false
	var base_unit := int(get_jewelry_def(item_id).get("sell_price", 0))
	if item_id == "diamond_ring":
		diamond_ring_count -= qty
	else:
		jewelry[item_id] = int(jewelry.get(item_id, 0)) - qty
		if jewelry[item_id] <= 0:
			jewelry.erase(item_id)
	var base_total := base_unit * qty
	coins += int(base_total * _jewelry_sell_mult())
	award_xp(base_total / 2)  ## handles save + level-up + data_changed
	## Selling the last of an equipped piece clears its slot so it stops
	## granting a bonus.
	prune_equipped_jewelry()
	return true


## ── Fruit Inventory Helpers ─────────────────────────────────────

func get_fruit_count(fruit_id: String) -> int:
	return fruits.get(fruit_id, 0)


## Adds fruit to inventory. Pass defer=true to skip the disk save + signal (for
## bulk operations like Orchard "Harvest All"); call flush_bulk_adds() once when
## the batch is done to persist and notify listeners a single time.
func add_fruit(fruit_id: String, qty: int = 1, defer: bool = false) -> void:
	if qty <= 0:
		return
	fruits[fruit_id] = fruits.get(fruit_id, 0) + qty
	if defer:
		return
	save_data()
	data_changed.emit()


## Effective per-fruit sell value: base price × orchard-profit prestige × any
## Business District fruit bonus (Smoothie / Lemonaid). Single source of truth so
## the UI display and the actual payout always match.
func get_fruit_sell_value(fruit_id: String) -> int:
	var price := 0
	for def in ITEM_DEFS:
		if def["id"] == fruit_id:
			price = int(def["sell_price"])
			break
	if price <= 0:
		return 0
	var mult := get_fruit_profit_multiplier()
	if get_node_or_null("/root/Business") != null:
		mult *= Business.district.fruit_sell_multiplier(fruit_id)
	return int(price * mult)


## Effective COIN price of a fruit = base sell value × jewelry sell mult.
## Separate from get_fruit_sell_value so XP (coin-derived) isn't inflated by the
## jewelry bonus — matching the gem coin/XP split.
func get_fruit_sell_price(fruit_id: String) -> int:
	return int(get_fruit_sell_value(fruit_id) * _jewelry_sell_mult())


func sell_fruit(fruit_id: String, qty: int = 1) -> bool:
	var owned := get_fruit_count(fruit_id)
	if owned < qty or qty <= 0:
		return false
	var unit := get_fruit_sell_value(fruit_id)
	if unit <= 0:
		return false
	fruits[fruit_id] = owned - qty
	var base_total := unit * qty
	## Coins get the jewelry sell bonus; XP is from the base (pre-jewelry) coins.
	coins += int(base_total * _jewelry_sell_mult())
	## award_xp handles save + level-up + data_changed.
	award_xp(base_total / 2)
	return true


func sell_all_fruit(fruit_id: String) -> int:
	var owned := get_fruit_count(fruit_id)
	if owned <= 0:
		return 0
	if sell_fruit(fruit_id, owned):
		return owned
	return 0


## Normal orchard fruits accepted in guild deposit missions (presents excluded).
const ORCHARD_FRUIT_IDS: Array[String] = ["plum", "lemon", "apple", "banana", "coconut"]

func is_orchard_fruit(id: String) -> bool:
	return id in ORCHARD_FRUIT_IDS

func get_fruit_def(fruit_id: String) -> Dictionary:
	for def in ITEM_DEFS:
		if def.get("id", "") == fruit_id:
			return def
	return {}

func get_total_fruit_count() -> int:
	var total := 0
	for fid in ORCHARD_FRUIT_IDS:
		total += get_fruit_count(fid)
	return total

## Removes `qty` of a fruit from inventory without selling (used for guild mission deposits).
func consume_fruit(fruit_id: String, qty: int = 1) -> bool:
	var owned := get_fruit_count(fruit_id)
	if owned < qty or qty <= 0:
		return false
	fruits[fruit_id] = owned - qty
	if fruits[fruit_id] <= 0:
		fruits.erase(fruit_id)
	save_data()
	data_changed.emit()
	return true


## ── Harvested Crops (garden output) ─────────────────────────────
## Held items sold in the Marketplace. The garden-profit prestige is applied to
## the SALE price here (get_crop_sell_value), not to the harvest anymore.

## Returns the CROP_DEFS entry for a crop id, or {} if not a crop.
func get_crop_def(crop_id: String) -> Dictionary:
	for def in CROP_DEFS:
		if def["id"] == crop_id:
			return def
	return {}

## Maps a GardenData.PlantType index to its crop id, or "" if out of range.
func get_crop_id_for_plant_type(plant_type: int) -> String:
	for def in CROP_DEFS:
		if int(def["plant_type"]) == plant_type:
			return str(def["id"])
	return ""

func get_crop_count(crop_id: String) -> int:
	return crops.get(crop_id, 0)

## Per-crop sell value: base price scaled by the garden-profit prestige.
func get_crop_sell_value(crop_id: String) -> int:
	var def := get_crop_def(crop_id)
	if def.is_empty():
		return 0
	var mult := get_garden_profit_multiplier()
	if get_node_or_null("/root/Business") != null:
		mult *= Business.district.crop_sell_multiplier(crop_id)
	## Guild "Crop Sell Value" perk (+5%/level), including a linked guild's.
	if get_node_or_null("/root/Guilds") != null:
		mult *= Guilds.manager.crop_sell_perk_mult()
	return int(int(def["base_price"]) * mult)


## Effective COIN price of a crop = base sell value × jewelry sell mult.
## Separate from get_crop_sell_value so coin-derived XP isn't inflated.
func get_crop_sell_price(crop_id: String) -> int:
	return int(get_crop_sell_value(crop_id) * _jewelry_sell_mult())

## Adds harvested crops to the held store. Called by the Garden on harvest.
## Adds harvested crops. Pass defer=true to skip the per-call disk save + signal
## during a batch (e.g. Garden.harvest_batch, which saves/emits once at the end).
func add_crop(crop_id: String, qty: int = 1, defer: bool = false) -> void:
	if qty <= 0 or get_crop_def(crop_id).is_empty():
		return
	crops[crop_id] = crops.get(crop_id, 0) + qty
	if defer:
		return
	save_data()
	data_changed.emit()

## Adds crops by GardenData.PlantType index (convenience for the Garden).
func add_crop_by_plant_type(plant_type: int, qty: int = 1, defer: bool = false) -> void:
	var cid := get_crop_id_for_plant_type(plant_type)
	if cid != "":
		add_crop(cid, qty, defer)

## Removes `qty` of a crop from the held store without granting coins.
## Used for guild mission deposits. Returns true if the crop was consumed.
func consume_crop(crop_id: String, qty: int = 1) -> bool:
	var owned := get_crop_count(crop_id)
	if owned < qty or qty <= 0:
		return false
	crops[crop_id] = owned - qty
	if crops[crop_id] <= 0:
		crops.erase(crop_id)
	save_data()
	data_changed.emit()
	return true


## ── Unified Crop & Orchard Fruit Helpers (Guild Missions) ────────

const CROP_IDS: Array[String] = [
	"beans", "cucumbers", "peppers", "squash",
	"grapes", "sunflower", "cauliflower", "pineapple", "watermelon"
]

const PRODUCE_IDS: Array[String] = [
	"beans", "cucumbers", "peppers", "squash",
	"grapes", "sunflower", "cauliflower", "pineapple", "watermelon",
	"plum", "lemon", "apple", "banana", "coconut"
]

func is_garden_crop(id: String) -> bool:
	return not get_crop_def(id).is_empty()

func is_produce(id: String) -> bool:
	return is_garden_crop(id) or is_orchard_fruit(id)

func get_total_produce_count() -> int:
	var total := 0
	for pid in PRODUCE_IDS:
		total += get_crop_or_fruit_count(pid)
	return total

func get_crop_or_fruit_def(item_id: String) -> Dictionary:
	var cdef := get_crop_def(item_id)
	if not cdef.is_empty():
		return cdef
	return get_fruit_def(item_id)

func get_crop_or_fruit_count(item_id: String) -> int:
	if is_orchard_fruit(item_id) or get_crop_def(item_id).is_empty():
		return get_fruit_count(item_id)
	return get_crop_count(item_id)

func consume_crop_or_fruit(item_id: String, qty: int = 1) -> bool:
	if is_orchard_fruit(item_id) or get_crop_def(item_id).is_empty():
		return consume_fruit(item_id, qty)
	return consume_crop(item_id, qty)

func add_crop_or_fruit(item_id: String, qty: int = 1) -> void:
	if is_orchard_fruit(item_id) or get_crop_def(item_id).is_empty():
		add_fruit(item_id, qty)
	else:
		add_crop(item_id, qty)


## Sells `qty` of a crop at the prestige-scaled value. Returns true on success.
func sell_crop(crop_id: String, qty: int = 1) -> bool:
	var owned := get_crop_count(crop_id)
	if owned < qty or qty <= 0:
		return false
	var unit_value := get_crop_sell_value(crop_id)
	if unit_value <= 0:
		return false
	crops[crop_id] = owned - qty
	if crops[crop_id] <= 0:
		crops.erase(crop_id)
	var base_total := unit_value * qty
	## Coins get the jewelry sell bonus; XP is from the base (pre-jewelry) coins.
	coins += int(base_total * _jewelry_sell_mult())
	## award_xp handles save + level-up + data_changed.
	award_xp(base_total / 2)
	return true

## Sells all owned crops of a type. Returns count sold.
func sell_all_crop(crop_id: String) -> int:
	var owned := get_crop_count(crop_id)
	if owned <= 0:
		return 0
	if sell_crop(crop_id, owned):
		return owned
	return 0


## ── Marketplace inventory bridge (by canonical item-key) ────────
## Delegated to MarketplaceInventoryBridge (features/marketplace/marketplace_inventory_bridge.gd).
func market_count_owned(item_key: String) -> int:
	return MarketplaceInventoryBridge.market_count_owned(self, item_key)

func market_storage_space_for(item_key: String) -> int:
	return MarketplaceInventoryBridge.market_storage_space_for(self, item_key)

func market_remove_owned(item_key: String, qty: int) -> bool:
	return MarketplaceInventoryBridge.market_remove_owned(self, item_key, qty)

func market_add_owned(item_key: String, qty: int, defer: bool = false) -> bool:
	return MarketplaceInventoryBridge.market_add_owned(self, item_key, qty, defer)

## ── Resource Items (wood/sticks/ores/bars) ──────────────────────
## These share the generic `fruits` item store (id -> count) but scale with a
## per-item prestige line via `value_group`.

## Returns the RESOURCE_DEFS entry for an id, or {} if not a resource item.
func get_resource_def(item_id: String) -> Dictionary:
	for def in RESOURCE_DEFS:
		if def["id"] == item_id:
			return def
	return {}


## ── Jewelry helpers (guild-produced item: entries in ITEM_DEFS) ──────────────
## Jewelry entries are the ITEM_DEFS rows marked `jewelry: true` (they have a
## `recipe`, a `gem` type, and a `bonus`). Fruit entries (with `fruit_index`)
## and any future item: entries are excluded.

## Returns the ITEM_DEFS entry for a jewelry id, or {} if not jewelry.
func get_jewelry_def(item_id: String) -> Dictionary:
	for def in ITEM_DEFS:
		if def.get("jewelry", false) and str(def.get("id", "")) == item_id:
			return def
	return {}


## True if an item id names a jewelry item.
func is_jewelry_id(item_id: String) -> bool:
	return not get_jewelry_def(item_id).is_empty()


## All WEARABLE jewelry item ids, in ITEM_DEFS order. Excludes food recipes
## (recipe_item:true) which carry jewelry:true only to ride the produce loop —
## they are NOT equippable and must not appear in the jewelry/equip UI.
func jewelry_ids() -> Array[String]:
	var out: Array[String] = []
	for def in ITEM_DEFS:
		if def.get("jewelry", false) and not def.get("recipe_item", false):
			out.append(str(def["id"]))
	return out


## ── Horseshoes (guild-produced; carry jewelry:true but slot:"horse") ─────────
## Horseshoes ride the jewelry produce/list/claim loop (jewelry:true) but equip
## to a HORSE, not the personal jewelry slots. These helpers let horse systems
## enumerate them and let the jewelry-equip UI exclude them (slot != ring/necklace).

## The ITEM_DEFS entry for a horseshoe id, or {} if not a horseshoe.
func get_horseshoe_def(item_id: String) -> Dictionary:
	for def in ITEM_DEFS:
		if def.get("horseshoe", false) and str(def.get("id", "")) == item_id:
			return def
	return {}


## True if an item id names a horseshoe.
func is_horseshoe_id(item_id: String) -> bool:
	return not get_horseshoe_def(item_id).is_empty()


## All horseshoe item ids, in ITEM_DEFS order.
func horseshoe_ids() -> Array[String]:
	var out: Array[String] = []
	for def in ITEM_DEFS:
		if def.get("horseshoe", false):
			out.append(str(def["id"]))
	return out


## ── Guild production specialization gating (client mirror of migration 096) ──
## Production category for a producible item id: "recipe" (food), "horseshoe",
## or "jewelry". Mirrors the server's guild_production_recipes.category so the
## production dropdown only offers what the guild can actually craft.
func recipe_category(item_id: String) -> String:
	var def := {}
	for d in ITEM_DEFS:
		if str(d.get("id", "")) == item_id:
			def = d
			break
	if def.is_empty():
		return ""
	if bool(def.get("recipe_item", false)) or str(def.get("category", "")) == "recipe":
		return "recipe"
	if bool(def.get("horseshoe", false)) or str(def.get("category", "")) == "horseshoe":
		return "horseshoe"
	if bool(def.get("jewelry", false)):
		return "jewelry"
	return ""

## True if a guild of `spec` (gardening/mining/horse) may craft `category`.
func _spec_can_produce(spec: String, category: String) -> bool:
	match category:
		"recipe":    return spec == "gardening"
		"jewelry":   return spec == "mining"
		"horseshoe": return spec == "mining" or spec == "horse"
	return false

## Producible item ids a guild of the given specialization may craft, in
## ITEM_DEFS order. Used to build the production dropdown.
func producible_ids_for_spec(spec: String) -> Array[String]:
	var out: Array[String] = []
	for def in ITEM_DEFS:
		var id := str(def.get("id", ""))
		if id == "":
			continue
		var cat := recipe_category(id)
		if cat != "" and _spec_can_produce(spec, cat):
			out.append(id)
	return out


## ── Food recipes (gardening-guild produced, used for timed boosts) ──────────

## ITEM_DEFS entry for a recipe id, or {} if not a recipe.
func get_recipe_def(item_id: String) -> Dictionary:
	## Smoothie Bar blends (Smoothie Shop extra) are generated recipes.
	if item_id.begins_with("smoothie_"):
		return Smoothies.def_for(item_id)
	for def in ITEM_DEFS:
		if def.get("recipe_item", false) and str(def.get("id", "")) == item_id:
			return def
	return {}

## recipe_ids() plus every smoothie blend the player owns (for Food tabs).
func owned_recipe_ids() -> Array[String]:
	var out := recipe_ids()
	out.append_array(Smoothies.owned_ids())
	return out

## True if an item id names a food recipe.
func is_recipe_id(item_id: String) -> bool:
	return not get_recipe_def(item_id).is_empty()

## All recipe item ids, in ITEM_DEFS order.
func recipe_ids() -> Array[String]:
	var out: Array[String] = []
	for def in ITEM_DEFS:
		if def.get("recipe_item", false):
			out.append(str(def["id"]))
	return out

func get_recipe_count(item_id: String) -> int:
	return int(recipes.get(item_id, 0))

func add_recipe(item_id: String, qty: int = 1) -> void:
	if qty <= 0:
		return
	recipes[item_id] = int(recipes.get(item_id, 0)) + qty
	save_data()
	data_changed.emit()

func remove_recipe(item_id: String, qty: int = 1) -> bool:
	if qty <= 0 or int(recipes.get(item_id, 0)) < qty:
		return false
	recipes[item_id] = int(recipes.get(item_id, 0)) - qty
	if recipes[item_id] <= 0:
		recipes.erase(item_id)
	save_data()
	data_changed.emit()
	return true

## Recommended storefront token value for a recipe (Σ ingredient token ×10).
func get_recipe_token_value(item_id: String) -> int:
	return int(get_recipe_def(item_id).get("token_value", 0))

## Coin sell value for a recipe (local marketplace).
func get_recipe_sell_value(item_id: String) -> int:
	return int(get_recipe_def(item_id).get("sell_price", 0))

## Sells `qty` of a recipe at its coin sell value. Credits coins (+jewelry sell
## bonus) and XP, mirroring the other sell helpers. Returns true on success.
func sell_recipe(item_id: String, qty: int = 1) -> bool:
	var owned := get_recipe_count(item_id)
	if qty <= 0 or owned < qty:
		return false
	var unit := get_recipe_sell_value(item_id)
	recipes[item_id] = owned - qty
	if recipes[item_id] <= 0:
		recipes.erase(item_id)
	var base_total := unit * qty
	coins += int(base_total * _jewelry_sell_mult())
	award_xp(base_total / 2)  ## handles save + level-up + data_changed
	return true


## ── Recipe boosts (temporary per-player buffs from using a recipe) ──────────
## Delegated to TimedBoostsAndLimits (core/autoloads/timed_boosts_and_limits.gd).
func boost_active(effect: String) -> bool:
	return TimedBoostsAndLimits.boost_active(self, effect)

func boost_value(effect: String) -> float:
	return TimedBoostsAndLimits.boost_value(self, effect)

func consume_boost_use(effect: String) -> bool:
	return TimedBoostsAndLimits.consume_boost_use(self, effect)

func boost_seconds_remaining(effect: String) -> int:
	return TimedBoostsAndLimits.boost_seconds_remaining(self, effect)

func use_recipe(item_id: String, qty: int = 1) -> Dictionary:
	return TimedBoostsAndLimits.use_recipe(self, item_id, qty)

func use_recipe_checked(item_id: String, qty: int = 1) -> Dictionary:
	return await TimedBoostsAndLimits.use_recipe_checked(self, item_id, qty)

## ── WonderStone helpers ─────────────────────────────────────────

func get_wonderstone_count() -> int:
	return wonderstone_count

func add_wonderstone(qty: int = 1, defer: bool = false) -> void:
	if qty <= 0:
		return
	wonderstone_count += qty
	if defer:
		return
	save_data()
	data_changed.emit()

func remove_wonderstone(qty: int = 1) -> bool:
	if qty <= 0 or wonderstone_count < qty:
		return false
	wonderstone_count -= qty
	save_data()
	data_changed.emit()
	return true

## Sells `qty` WonderStones at WONDERSTONE_COIN_VALUE each (+jewelry sell bonus),
## awarding XP. Returns true on success.
func sell_wonderstone(qty: int = 1) -> bool:
	if qty <= 0 or wonderstone_count < qty:
		return false
	wonderstone_count -= qty
	var base_total := WONDERSTONE_COIN_VALUE * qty
	coins += int(base_total * _jewelry_sell_mult())
	award_xp(base_total / 2)  ## handles save + level-up + data_changed
	return true


## ── WonderVessel helpers ────────────────────────────────────────

## Def for a tier (1..10), or {} if out of range.
func get_vessel_def(tier: int) -> Dictionary:
	if tier >= 1 and tier <= WONDERVESSEL_DEFS.size():
		return WONDERVESSEL_DEFS[tier - 1]
	return {}

func get_vessel_count(tier: int) -> int:
	return int(wonder_vessels.get(tier, 0))

## ── Fertilizer bag helpers ──────────────────────────────────────
func get_fertilizer_count(bag_id: String) -> int:
	return int(fertilizer_bags.get(bag_id, 0))

func add_fertilizer(bag_id: String, qty: int = 1) -> void:
	if qty <= 0 or not FertilizerData.is_valid_id(bag_id):
		return
	fertilizer_bags[bag_id] = get_fertilizer_count(bag_id) + qty
	save_data()
	data_changed.emit()

## defer=true (bulk auto-plant): skip the save/emit; the caller saves once.
func remove_fertilizer(bag_id: String, qty: int = 1, defer: bool = false) -> bool:
	if qty <= 0 or get_fertilizer_count(bag_id) < qty:
		return false
	fertilizer_bags[bag_id] = get_fertilizer_count(bag_id) - qty
	if int(fertilizer_bags[bag_id]) <= 0:
		fertilizer_bags.erase(bag_id)
	save_data()
	data_changed.emit()
	return true

## Coins one bag sells for to the game (before jewelry bonus): 10 per suggested
## token, i.e. Basic T1 = 500 … Ultra T10 = 15,000. Same value as net worth.
func get_fertilizer_sell_value(bag_id: String) -> int:
	return FertilizerData.suggested_tokens(bag_id) * 10

## Sells `qty` bags to the game (Marketplace Items tab). Jewelry sell bonus
## applies; XP = half the base value, like WonderVessels.
func sell_fertilizer(bag_id: String, qty: int) -> bool:
	if qty <= 0 or get_fertilizer_count(bag_id) < qty:
		return false
	fertilizer_bags[bag_id] = get_fertilizer_count(bag_id) - qty
	if int(fertilizer_bags[bag_id]) <= 0:
		fertilizer_bags.erase(bag_id)
	var base_total := get_fertilizer_sell_value(bag_id) * qty
	coins += int(base_total * _jewelry_sell_mult())
	award_xp(base_total / 2)  ## handles save + level-up + data_changed
	return true

## Owned bag ids, sorted by kind then tier.
func owned_fertilizer_ids() -> Array[String]:
	var out: Array[String] = []
	for id in FertilizerData.all_ids():
		if get_fertilizer_count(id) > 0:
			out.append(id)
	return out

func add_vessel(tier: int, qty: int = 1) -> void:
	if qty <= 0 or get_vessel_def(tier).is_empty():
		return
	wonder_vessels[tier] = get_vessel_count(tier) + qty
	save_data()
	data_changed.emit()

func remove_vessel(tier: int, qty: int = 1) -> bool:
	if qty <= 0 or get_vessel_count(tier) < qty:
		return false
	wonder_vessels[tier] = get_vessel_count(tier) - qty
	if wonder_vessels[tier] <= 0:
		wonder_vessels.erase(tier)
	save_data()
	data_changed.emit()
	return true

## Token value of a vessel tier = WonderStone token value × 10 × tier.
func get_vessel_token_value(tier: int) -> int:
	return WONDERSTONE_TOKEN_VALUE * 10 * tier

## Coin value of a vessel (for the local marketplace) = WonderStone coin × 10 × tier.
func get_vessel_sell_value(tier: int) -> int:
	return WONDERSTONE_COIN_VALUE * 10 * tier

## Sells `qty` vessels of `tier` at the vessel coin value each (+jewelry sell
## bonus), awarding XP. Returns true on success.
func sell_vessel(tier: int, qty: int = 1) -> bool:
	if qty <= 0 or get_vessel_count(tier) < qty:
		return false
	wonder_vessels[tier] = get_vessel_count(tier) - qty
	if wonder_vessels[tier] <= 0:
		wonder_vessels.erase(tier)
	var base_total := get_vessel_sell_value(tier) * qty
	coins += int(base_total * _jewelry_sell_mult())
	award_xp(base_total / 2)  ## handles save + level-up + data_changed
	return true

## Every BASE resource key a WonderVessel craft consumes X of: all raw gems,
## all polished gems, all crops, all orchard fruits, wood, sticks, iron ore,
## copper ore, gold. (Bars/ingots are a flat 1 each — see vessel_resource_cost.)
func _vessel_base_resource_keys() -> Array:
	var keys: Array = []
	for def in PROSPECTOR_GEM_ORDER:
		keys.append("gem:%s" % str(def["gem_type"]))
	for gt in POLISHABLE_GEMS:
		keys.append("polished:%s" % str(gt))
	for cdef in CROP_DEFS:
		keys.append("crop:%s" % str(cdef["id"]))
	for fid in ORCHARD_FRUIT_IDS:
		keys.append("fruit:%s" % fid)
	keys.append("resource:wood")
	keys.append("resource:stick")
	keys.append("resource:iron_ore")
	keys.append("resource:copper_ore")
	## Note: raw gold is already included as "gem:gold" via PROSPECTOR_GEM_ORDER.
	return keys

## Full input cost for crafting ONE vessel of `tier`:
##   { "coins": X, "wonderstone": X, "<resource_key>": X..., bars: 1 each }
func vessel_resource_cost(tier: int) -> Dictionary:
	var def := get_vessel_def(tier)
	if def.is_empty():
		return {}
	var x := int(def["x"])
	var cost: Dictionary = {"coins": x, "wonderstone": x}
	for key in _vessel_base_resource_keys():
		cost[key] = x
	## One of each refined bar/ingot (flat, not ×X).
	cost["resource:iron_bar"] = 1
	cost["resource:copper_ingot"] = 1
	cost["resource:gold_ingot"] = 1
	return cost

## True if the player can afford one vessel of `tier` (coins + all resources +
## WonderStones). `times` checks affordability for crafting `times` vessels.
func can_craft_vessel(tier: int, times: int = 1) -> bool:
	var cost := vessel_resource_cost(tier)
	if cost.is_empty() or times <= 0:
		return false
	for key in cost:
		var need := int(cost[key]) * times
		var have := 0
		if key == "coins":
			have = coins
		elif key == "wonderstone":
			have = wonderstone_count
		else:
			have = market_count_owned(key)
		if have < need:
			return false
	return true

## Returns the shortfalls for crafting one vessel of `tier`: an Array of
## { key, label, need, have, short } for every input the player lacks (coins,
## WonderStones, each resource). Empty when the tier is already affordable.
func vessel_missing_for_tier(tier: int) -> Array:
	var out: Array = []
	var cost := vessel_resource_cost(tier)
	if cost.is_empty():
		return out
	for key in cost:
		var need := int(cost[key])
		var have := 0
		if key == "coins":
			have = coins
		elif key == "wonderstone":
			have = wonderstone_count
		else:
			have = market_count_owned(key)
		if have < need:
			out.append({
				"key": key,
				"label": _vessel_input_label(key),
				"need": need,
				"have": have,
				"short": need - have,
			})
	return out

## Human label for a vessel input key (coins / wonderstone / canonical item key).
func _vessel_input_label(key: String) -> String:
	if key == "coins":
		return "Coins"
	if key == "wonderstone":
		return "WonderStones"
	return ItemKeyRegistry.display_name(key)

## The lowest vessel tier the player cannot YET afford, or 0 if all tiers are
## affordable. Used to show a "what you're missing for the next tier" hint.
func next_unaffordable_vessel_tier() -> int:
	for tier in range(1, WONDERVESSEL_DEFS.size() + 1):
		if not can_craft_vessel(tier, 1):
			return tier
	return 0

## Crafts `times` vessels of `tier`, deducting all inputs. Returns true on success.
func craft_vessel(tier: int, times: int = 1) -> bool:
	if not can_craft_vessel(tier, times):
		return false
	var cost := vessel_resource_cost(tier)
	for key in cost:
		var amt := int(cost[key]) * times
		if key == "coins":
			coins -= amt
		elif key == "wonderstone":
			wonderstone_count -= amt
		else:
			market_remove_owned(key, amt)
	wonder_vessels[tier] = get_vessel_count(tier) + times
	save_data()
	data_changed.emit()
	return true

## True if an item key may be placed in a WonderVessel (tradeable + not excluded).
func vessel_key_allowed(item_key: String) -> bool:
	if item_key in VESSEL_EXCLUDED_KEYS:
		return false
	## WonderVessels can never duplicate other WonderVessels.
	if item_key.begins_with("%s:" % ItemKeyRegistry.CAT_VESSEL):
		return false
	## Houses can be traded but not duplicated (population must be built).
	if item_key.begins_with("%s:" % ItemKeyRegistry.CAT_HOUSE):
		return false
	return ItemKeyRegistry.is_tradeable(item_key)

## Uses one vessel of `tier` on `adds` = { item_key -> qty }. For each entry the
## player must own >= qty; qty is clamped to the tier cap; distinct types clamped
## to the tier's `types`. Grants the extra copies (original kept) per the tier's
## mode/n. Consumes one vessel. Returns { ok, granted: {item_key -> extra}, error? }.
func use_vessel(tier: int, adds: Dictionary) -> Dictionary:
	var def := get_vessel_def(tier)
	if def.is_empty():
		return {"ok": false, "error": "bad_tier"}
	if get_vessel_count(tier) <= 0:
		return {"ok": false, "error": "none_owned"}
	var cap := int(def["cap"])
	var max_types := int(def["types"])
	var mode := str(def["mode"])
	var n := int(def["n"])

	## Validate + clamp the requested adds.
	var valid: Dictionary = {}
	for key in adds:
		if valid.size() >= max_types:
			break
		if not vessel_key_allowed(key):
			continue
		var want: int = mini(int(adds[key]), cap)
		if want <= 0:
			continue
		if market_count_owned(key) < want:
			return {"ok": false, "error": "not_enough", "item_key": key}
		valid[key] = want
	if valid.is_empty():
		return {"ok": false, "error": "no_items"}

	## Grant the EXTRA copies (the player keeps their originals).
	var granted: Dictionary = {}
	for key in valid:
		var input: int = valid[key]
		var extra := 0
		if mode == "mult":
			extra = input * n  ## output = input*n + input -> extra = input*n
		else:
			extra = n          ## output = input + n -> extra = n
		if extra > 0 and market_add_owned(key, extra):
			granted[key] = extra

	## Consume the vessel.
	wonder_vessels[tier] = get_vessel_count(tier) - 1
	if wonder_vessels[tier] <= 0:
		wonder_vessels.erase(tier)
	save_data()
	data_changed.emit()
	if get_node_or_null("/root/Achievements") != null:
		Achievements.record_wondervessel_used(tier)
	return {"ok": true, "granted": granted}


func get_item_count(item_id: String) -> int:
	return fruits.get(item_id, 0)

## Adds a resource/misc item. Pass defer=true to skip the disk save + signal for
## bulk operations; call flush_bulk_adds() once when done.
func add_item(item_id: String, qty: int = 1, defer: bool = false) -> void:
	if qty <= 0:
		return
	fruits[item_id] = fruits.get(item_id, 0) + qty
	if defer:
		return
	save_data()
	data_changed.emit()

## Persists inventory and emits data_changed once, after a series of deferred
## add_fruit/add_item/add_present calls (see their `defer` param). Cheap no-op to
## call even if nothing was deferred.
func flush_bulk_adds() -> void:
	save_data()
	data_changed.emit()

## Sell-value multiplier for a resource item, chosen by its value group:
##   "misc" -> misc_value prestige, "gem" -> shared gem_profit line.
func get_resource_sell_multiplier(item_id: String) -> float:
	var def := get_resource_def(item_id)
	if def.is_empty():
		return 1.0
	match str(def.get("value_group", "misc")):
		## Ores / bars / ingots ride the gem line — include the guild gem perk.
		"gem":  return get_gem_profit_multiplier() * _guild_gem_perk()
		_:      return get_misc_profit_multiplier()

## Effective per-unit sell value for a resource item (base * prestige mult).
func get_resource_sell_value(item_id: String) -> int:
	var def := get_resource_def(item_id)
	if def.is_empty():
		return 0
	return int(int(def["sell_price"]) * get_resource_sell_multiplier(item_id))


## Effective COIN price of a resource item = base sell value × jewelry sell mult.
## Separate from get_resource_sell_value so coin-derived XP isn't inflated.
func get_resource_sell_price(item_id: String) -> int:
	return int(get_resource_sell_value(item_id) * _jewelry_sell_mult())

func sell_item(item_id: String, qty: int = 1) -> bool:
	var def := get_resource_def(item_id)
	if def.is_empty():
		return false
	var owned := get_item_count(item_id)
	if owned < qty or qty <= 0:
		return false
	var unit_value := get_resource_sell_value(item_id)
	if unit_value <= 0:
		return false
	fruits[item_id] = owned - qty
	if fruits[item_id] <= 0:
		fruits.erase(item_id)
	var base_total := unit_value * qty
	## Coins get the jewelry sell bonus; XP is from the base (pre-jewelry) coins.
	coins += int(base_total * _jewelry_sell_mult())
	## award_xp handles save + level-up + data_changed.
	award_xp(base_total / 2)
	## Mission progress: selling smelted bars credits the SELL_BARS mission.
	if item_id in SMELTED_BAR_IDS and get_node_or_null("/root/MissionBoard") != null:
		MissionBoard.on_bars_sold(qty)
	return true

func sell_all_item(item_id: String) -> int:
	var owned := get_item_count(item_id)
	if owned <= 0:
		return 0
	if sell_item(item_id, owned):
		return owned
	return 0

## ── Presents ────────────────────────────────────────────────────

## Ensures this save has a present variant assigned (0..7). Assigned once, then
## stable. Called before producing a present.
func ensure_present_variant() -> int:
	if present_variant < 0 or present_variant >= PRESENT_COUNT:
		present_variant = randi() % PRESENT_COUNT
		save_data()
	return present_variant

## Grants `qty` presents of THIS save's assigned variant (from the Christmas
## Conifer — the only source). Stored in the generic item store.
func add_present(qty: int = 1, defer: bool = false) -> void:
	if qty <= 0:
		return
	var v := ensure_present_variant()
	var id := present_id(v)
	fruits[id] = fruits.get(id, 0) + qty
	if defer:
		return
	save_data()
	data_changed.emit()
	## Achievement: holding all 8 present variants at once.
	if get_node_or_null("/root/Achievements") != null:
		Achievements.record_presents_checked()

## How many of a given present variant the player owns.
func get_present_count(variant: int) -> int:
	return fruits.get(present_id(variant), 0)

## Sell value of a present (flat; presents aren't prestige-scaled).
func get_present_sell_value() -> int:
	return PRESENT_SELL_VALUE

## Returns the present sprite (AtlasTexture) for a variant 0..7 from the 4x2
## sheet (each cell 64x53). Cached. Returns null if the sheet isn't available.
var _present_sheet: Texture2D = null
var _present_atlas_cache: Dictionary = {}
func get_present_texture(variant: int) -> Texture2D:
	if variant < 0 or variant >= PRESENT_COUNT:
		return null
	if _present_atlas_cache.has(variant):
		return _present_atlas_cache[variant]
	if _present_sheet == null:
		if not ResourceLoader.exists(PRESENT_SHEET_PATH):
			return null
		_present_sheet = load(PRESENT_SHEET_PATH)
	if _present_sheet == null:
		return null
	var cols := 4
	var cell_w := float(_present_sheet.get_width()) / float(cols)     ## 256/4 = 64
	var cell_h := float(_present_sheet.get_height()) / 2.0            ## 106/2 = 53
	var col := variant % cols
	var row := variant / cols
	var atlas := AtlasTexture.new()
	atlas.atlas = _present_sheet
	atlas.region = Rect2(col * cell_w, row * cell_h, cell_w, cell_h)
	_present_atlas_cache[variant] = atlas
	return atlas

## Sells `qty` presents of a variant at PRESENT_SELL_VALUE each. Returns true on
## success. (Presents are flat-valued, not prestige-scaled.)
func sell_present(variant: int, qty: int = 1) -> bool:
	var id := present_id(variant)
	var owned := int(fruits.get(id, 0))
	if owned < qty or qty <= 0:
		return false
	fruits[id] = owned - qty
	if fruits[id] <= 0:
		fruits.erase(id)
	var total := PRESENT_SELL_VALUE * qty
	coins += total
	award_xp(total / 2)
	return true

func sell_all_present(variant: int) -> int:
	var owned := get_present_count(variant)
	if owned <= 0:
		return 0
	if sell_present(variant, owned):
		return owned
	return 0

## USES `qty` presents of a variant: consumes them and grants, per present, one
## random TRADEABLE item — never another present, never the Tractor/Excavator
## (the Excavator isn't a tradeable key; the Tractor is excluded by is_tradeable).
## Returns { used: int, granted: { item_key -> count } } for the UI to summarize.
func use_present(variant: int, qty: int = 1) -> Dictionary:
	var id := present_id(variant)
	var owned := int(fruits.get(id, 0))
	var n: int = mini(maxi(qty, 0), owned)
	if n <= 0:
		return { "used": 0, "granted": {} }

	## Build the reward pool once: every tradeable key except presents.
	var pool: Array = []
	for k in ItemKeyRegistry.all_keys():
		if ItemKeyRegistry.is_tradeable(k) and not is_present_id(ItemKeyRegistry.id_of(k)):
			pool.append(k)
	if pool.is_empty():
		return { "used": 0, "granted": {} }

	## Consume the presents first.
	fruits[id] = owned - n
	if fruits[id] <= 0:
		fruits.erase(id)

	## Grant one random item per present used.
	var granted: Dictionary = {}
	for _i in range(n):
		var key: String = pool[randi() % pool.size()]
		if market_add_owned(key, 1):  ## market_add_owned saves + emits each time
			granted[key] = int(granted.get(key, 0)) + 1
	save_data()
	data_changed.emit()
	return { "used": n, "granted": granted }


## Crafts sticks from wood: consumes 1 wood, yields 2 sticks. `batches` lets the
## player craft multiple at once (clamped to wood owned). Returns sticks made.
func craft_sticks(batches: int = 1) -> int:
	var wood := get_item_count("wood")
	var n: int = mini(maxi(batches, 0), wood)
	if n <= 0:
		return 0
	fruits["wood"] = wood - n
	if fruits["wood"] <= 0:
		fruits.erase("wood")
	fruits["stick"] = fruits.get("stick", 0) + n * 2
	save_data()
	data_changed.emit()
	return n * 2


## ── Cheat Codes ─────────────────────────────────────────────────
## Cheat code definitions and redemption live in `CheatCodes` (scripts/cheat_codes.gd).


## Tracks which codes have been redeemed (persisted in save file).
var redeemed_codes: Array[String] = []
## Server promo codes entered while offline, flushed automatically on reconnect.
var pending_promo_codes: Array[String] = []

## Lifetime coins granted via SlothsCashStash (persisted). Cap is 25,000,000.
const CASH_STASH_LIFETIME_CAP: int = 25_000_000
var cash_stash_lifetime_granted: int = 0


const CHEAT_CODES_UID := "uid://crvbuqtex5oag"
const CHEAT_CODE_ACTIONS_UID := "uid://cwgxh7oiimiy6"

## Attempts to redeem a cheat code. Returns "" on success, or an error string.
func redeem_code(code: String) -> String:
	var cheat_codes: GDScript = load(CHEAT_CODES_UID) as GDScript
	return cheat_codes.redeem(self, code)

## Attempts local redemption first, then falls back to Supabase promo codes.
## Returns {"ok": bool, "message": String}.
func redeem_code_async(code: String) -> Dictionary:
	var cheat_codes: GDScript = load(CHEAT_CODES_UID) as GDScript
	return await cheat_codes.redeem_async(self, code)

func _flush_pending_promo_codes() -> void:
	if pending_promo_codes.is_empty():
		return
	var cheat_codes: GDScript = load(CHEAT_CODES_UID) as GDScript
	await cheat_codes.flush_pending(self)

func redeem_cash_stash(code: String, amount: int) -> int:
	var cheat_actions: GDScript = load(CHEAT_CODE_ACTIONS_UID) as GDScript
	return cheat_actions.redeem_cash_stash(self, code, amount)



## ── Daily Bonus ────────────────────────────────────────────────
## Daily bonus is an EXPONENTIAL curve (reworked from the old linear 1000/day).
## Main reward = DAILY_BONUS_BASE * DAILY_GROWTH_RATE^(day-1), clamped to
## DAILY_BONUS_MAX. The rate is chosen so the main reward grows from the day-1
## base (100,000) to the 1B cap at exactly day 365:
##   DAILY_GROWTH_RATE = (DAILY_BONUS_MAX / DAILY_BONUS_BASE)^(1/364)
##                     = 10000^(1/364) ≈ 1.025626  (about +2.56%/day)
## Reference main-reward points: day1=100,000; day20≈161,730; day60≈444,991;
## day180≈9.27M; day364≈975M; day365=1,000,000,000 (cap). A flat week bonus
## (DAILY_BONUS_WEEK_BONUS per completed 7-day period) is added on top.
const DAILY_BONUS_BASE := 100000           ## Day-1 main reward (coins)
const DAILY_BONUS_MAX := 1_000_000_000      ## Hard cap on the MAIN reward (reached day 365)
const DAILY_BONUS_WEEK_BONUS := 100000      ## Extra flat bonus every completed 7 days
const DAILY_GROWTH_RATE := 1.025625974372752  ## 10000^(1/364); +~2.56% per streak day
const DAILY_RESET_HOURS := 24         ## Hours between claims (resets at 24h)
const DAILY_GRACE_HOURS := 48         ## Hours before streak resets (miss a day = reset)

var daily_streak: int = 0             ## Current consecutive days claimed
var daily_last_claim: float = 0.0     ## Unix timestamp of last daily claim

## ── In-App Notification Settings ────────────────────────────────
## Per-category toggles for the in-app notification banners. Default on.
var notify_daily_bonus: bool = true   ## Banner when the daily bonus is claimable
var notify_garden: bool = true        ## Banner when a garden row is mostly ready
var notify_orchard: bool = true       ## Banner when an orchard tree has fruit ready
var notify_workshop: bool = true      ## Banner when the Workshop saw has polished gems ready
var notify_foundry: bool = true       ## Banner when the Workshop foundry has bars ready
var notify_missions: bool = true      ## Banner when a mission is ready to claim

## Notification thresholds. Saw/foundry/garden: a PERCENT of the total that
## must be ready — 50 (1/2), 75 (3/4) or 100 (Max). Totals (see NotificationWatcher):
##   saw/foundry: items finished out of items in the queue
##   garden:      crops ready out of crops planted (per garden)
## Orchard: a reminder interval in HOURS — 3, 6 or 24 (daily) since the last
## orchard harvest (or the last reminder), while fruit is ready.
const NOTIFY_PCT_OPTIONS: Array[int] = [50, 75, 100]
const NOTIFY_PCT_DEFAULT := 50
const NOTIFY_ORCHARD_HOURS_OPTIONS: Array[int] = [3, 6, 24]
const NOTIFY_ORCHARD_HOURS_DEFAULT := 6
var notify_saw_threshold: int = NOTIFY_PCT_DEFAULT
var notify_foundry_threshold: int = NOTIFY_PCT_DEFAULT
var notify_garden_threshold: int = NOTIFY_PCT_DEFAULT
var notify_orchard_threshold: int = NOTIFY_ORCHARD_HOURS_DEFAULT   ## hours
var notify_orchard_last_alert: float = 0.0   ## unix time of the last orchard reminder

## Daily "message of the day" banner — fires once per day at a random time.
var motd_last_shown_day: int = -1     ## Day index the MOTD was last shown on

## ── Active Campaign Run State ───────────────────────────────────
## Persists gauntlet progress across battle scenes. The battle scene (and its
## GameManager/CampaignManager) is destroyed and recreated on every
## battle→result→battle transition, so the run's progress must live somewhere
## that survives those transitions. Kept in-memory for the session.
var active_campaign: Dictionary = {}  ## { enemy_sequence, current_battle, wins, losses, enemy_count, terrain }

## ── Marketplace Refresh (daily limited) ─────────────────────────
## Players may pay to refresh shop stock a limited number of times per day.
## Base allowance is 3/day; prestige ("Merchant's Ledger") adds more.
const MARKET_REFRESH_COST := 500      ## Coins per refresh (unchanged)
const MARKET_REFRESH_BASE := 3        ## Free-to-buy refreshes per day (base)
## Prestige bonus refreshes per level (index 0 = level 1 ... index 9 = level 10).
## Ranges from +1 at the first prestige level up to +25 at the tenth.
const MARKET_REFRESH_PRESTIGE_BONUS: Array[int] = [1, 4, 7, 10, 13, 16, 19, 22, 24, 25]
var market_refreshes_used: int = 0    ## Refreshes purchased in the current day
var market_refresh_day: int = -1      ## Day index the counter applies to

## ── Mission Board Refresh (daily limited) ───────────────────────
## Players may pay to reroll a single mission a limited number of times per day.
## Base allowance is 3/day (shared across all difficulties); prestige adds more.
const MISSION_REFRESH_COST := 500     ## Coins per mission reroll
const MISSION_REFRESH_BASE := 3       ## Free-to-buy rerolls per day (base)
## Prestige bonus rerolls per level (index 0 = level 1 ... index 9 = level 10).
## Ranges from +1 at the first prestige level up to +25 at the tenth.
const MISSION_REFRESH_PRESTIGE_BONUS: Array[int] = [1, 4, 7, 10, 13, 16, 19, 22, 24, 25]
var mission_refreshes_used: int = 0   ## Mission rerolls purchased in the current day
var mission_refresh_day: int = -1     ## Day index the counter applies to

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

## Stores the result of offline prospector collection on startup (gem_type -> count).
## main.gd reads this to show a popup, then clears it.
var offline_prospector_haul: Dictionary = {}

## XP / level thresholds — scales with level
var xp: int = 0                  ## Current progress XP (can be spent)
var lifetime_xp: int = 0         ## Total XP earned all-time (never decreases)
const XP_BASE := 1000            ## XP needed for level 2 (doubles each level)

## ── Prestige Upgrades ────────────────────────────────────────────
## Guild membership (cached locally; authoritative copy is server-side).
## guild_id   — UUID of the guild this player belongs to, or "" if none.
## guild_role — "leader" | "member" | "" when not in a guild.
var guild_id: String = ""
var guild_role: String = ""

## Each upgrade has 10 levels. Stored as { upgrade_id -> current_level (0-10) }
var prestige_levels: Dictionary = {}

## One-time flag: whether the prestige-repricing migration has run for this save
## (see _migrate_prestige_repricing). Persisted so it only happens once.
var prestige_reprice_migrated: bool = false

## One-time flag: whether the 100B prestige-recalculation migration has run for
## this save (see _migrate_prestige_100b). Persisted so it only happens once.
var prestige_100b_migrated: bool = false

## One-time flag: whether the 100B migration straggler pass has run (catches
## tracks that were missed in the initial 100B migration).
var prestige_100b_v2_migrated: bool = false

## XP cost for each prestige level (index 0 = level 1 cost, index 9 = level 10 cost)
## The ORIGINAL shared prestige curve (10k → 5M). Frozen here purely so the
## one-time repricing migration below can still reconstruct what players paid
## under the very first pricing, independent of later live-curve changes. Do
## NOT use this for live costs — see PRESTIGE_XP_COSTS.
const PRESTIGE_XP_COSTS_LEGACY: Array[int] = [
	10_000, 30_000, 80_000, 200_000, 500_000,
	1_000_000, 1_800_000, 2_800_000, 4_000_000, 5_000_000
]

## Pre-100B override curves, frozen for the level-recalculation migration below.
## These are what the Deep Mine / Orchard / Auto-Collect tracks charged right
## BEFORE the 100B retune, so we can reconstruct exactly what each player paid.
const PRESTIGE_XP_COSTS_DEEP_MINE_LEGACY: Array[int] = [
	1_000_000, 1_500_000, 2_250_000, 3_400_000, 5_000_000,
	7_500_000, 11_000_000, 16_000_000, 24_000_000, 35_000_000
]
const PRESTIGE_XP_COSTS_ORCHARD_LEGACY: Array[int] = [
	500_000, 750_000, 1_100_000, 1_700_000, 2_500_000,
	3_800_000, 5_600_000, 8_400_000, 12_600_000, 19_000_000
]
const PRESTIGE_XP_COSTS_AUTO_COLLECT_LEGACY: Array[int] = [
	10_000_000, 15_000_000, 22_000_000, 33_000_000, 50_000_000,
	75_000_000, 110_000_000, 160_000_000, 240_000_000, 350_000_000
]

## Maps each track to the curve it charged BEFORE the 100B retune. Tracks not
## listed used the shared PRESTIGE_XP_COSTS_LEGACY (10k → 5M). Used only by the
## level-recalculation migration to reconstruct prior spend.
const PRESTIGE_PRE_100B_OVERRIDES: Dictionary = {
	"mine_layers": PRESTIGE_XP_COSTS_DEEP_MINE_LEGACY,
	"mine_multi_layer": PRESTIGE_XP_COSTS_DEEP_MINE_LEGACY,
	"excavator_rows": PRESTIGE_XP_COSTS_DEEP_MINE_LEGACY,
	"mine_auto_collect": PRESTIGE_XP_COSTS_AUTO_COLLECT_LEGACY,
	"fruit_profit": PRESTIGE_XP_COSTS_ORCHARD_LEGACY,
}

## Geometric scale across 10 levels (default for most tracks). Retuned so the
## top level costs 100B XP — a true long-haul goal that keeps mid/high-level
## players (e.g. billions of XP) still working through the tree rather than
## maxing everything at once.
const PRESTIGE_XP_COSTS: Array[int] = [
	1_000_000, 5_000_000, 20_000_000, 75_000_000, 250_000_000,
	800_000_000, 3_000_000_000, 10_000_000_000, 35_000_000_000, 100_000_000_000
]

## Deep Mine prestige tracks are the priciest — start higher and top out at 250B.
const PRESTIGE_XP_COSTS_DEEP_MINE: Array[int] = [
	5_000_000, 20_000_000, 70_000_000, 220_000_000, 650_000_000,
	1_800_000_000, 5_000_000_000, 18_000_000_000, 60_000_000_000, 250_000_000_000
]

## Orchard prestige track(s): a touch cheaper than the default, topping out at 60B.
const PRESTIGE_XP_COSTS_ORCHARD: Array[int] = [
	500_000, 2_500_000, 10_000_000, 40_000_000, 140_000_000,
	450_000_000, 1_600_000_000, 6_000_000_000, 22_000_000_000, 60_000_000_000
]

## Deep Mine auto-collect: the premium unlock — the most expensive track, 300B at max.
const PRESTIGE_XP_COSTS_AUTO_COLLECT: Array[int] = [
	10_000_000, 40_000_000, 130_000_000, 400_000_000, 1_200_000_000,
	3_500_000_000, 10_000_000_000, 30_000_000_000, 90_000_000_000, 300_000_000_000
]

## Per-track cost curve overrides. Tracks not listed use PRESTIGE_XP_COSTS.
const PRESTIGE_COST_OVERRIDES: Dictionary = {
	## Deep Mine
	"mine_layers": PRESTIGE_XP_COSTS_DEEP_MINE,
	"mine_multi_layer": PRESTIGE_XP_COSTS_DEEP_MINE,
	"excavator_rows": PRESTIGE_XP_COSTS_DEEP_MINE,
	"mine_auto_collect": PRESTIGE_XP_COSTS_AUTO_COLLECT,
	## Orchard
	"fruit_profit": PRESTIGE_XP_COSTS_ORCHARD,
}

## Returns the cost curve (Array of 10 XP costs) for a given upgrade id.
func _prestige_cost_curve(upgrade_id: String) -> Array:
	return PRESTIGE_COST_OVERRIDES.get(upgrade_id, PRESTIGE_XP_COSTS)

## XP cost for a specific level index (0-9) of an upgrade, honoring per-track
## curve overrides. Clamps the index to the valid range.
func prestige_cost_for_level(upgrade_id: String, level_index: int) -> int:
	var curve := _prestige_cost_curve(upgrade_id)
	var idx := clampi(level_index, 0, curve.size() - 1)
	return int(curve[idx])


## Cumulative XP cost to own `levels` levels of a track under a given curve
## (sum of curve[0 .. levels-1]).
func _cumulative_prestige_cost(curve: Array, levels: int) -> int:
	var total: int = 0
	var n := clampi(levels, 0, curve.size())
	for i in range(n):
		total += int(curve[i])
	return total


## One-time migration for prestige tracks whose price curve was raised after
## players had already bought levels at the OLD (cheaper) shared price.
##
## Before the repricing, every track used the shared PRESTIGE_XP_COSTS curve.
## For each retuned track we reconstruct what the player actually paid under the
## OLD curve for their current level, then find the highest level that same
## amount buys under the NEW curve. Any excess is refunded to spendable xp, so
## the player effectively re-pays the new price and keeps only the levels they
## could truly afford. Runs exactly once (guarded by prestige_reprice_migrated).
func _migrate_prestige_repricing() -> void:
	if prestige_reprice_migrated:
		return
	## Tracks that were retuned, mapped to the OLD curve they were bought under.
	## (All retuned tracks previously used the shared original curve — see
	## PRESTIGE_XP_COSTS_LEGACY.)
	var retuned_ids := PRESTIGE_COST_OVERRIDES.keys()
	var refund: int = 0
	for id in retuned_ids:
		var current_level: int = int(prestige_levels.get(id, 0))
		if current_level <= 0:
			continue
		var old_curve: Array = PRESTIGE_XP_COSTS_LEGACY
		var new_curve: Array = _prestige_cost_curve(id)
		## What they paid under the old shared price for this level.
		var old_paid: int = _cumulative_prestige_cost(old_curve, current_level)
		## Highest level that same spend now buys under the new (pricier) curve.
		var affordable: int = 0
		while affordable < current_level and _cumulative_prestige_cost(new_curve, affordable + 1) <= old_paid:
			affordable += 1
		if affordable < current_level:
			prestige_levels[id] = affordable
			refund += old_paid - _cumulative_prestige_cost(new_curve, affordable)
	if refund > 0:
		## Return the over-refunded (never actually earned extra) portion to the
		## spendable pool so the player can re-spend it toward the new prices.
		xp += refund
	prestige_reprice_migrated = true


## Returns the curve a track charged BEFORE the 100B retune, so we can
## reconstruct what a player actually paid for their owned levels.
func _prestige_pre_100b_curve(upgrade_id: String) -> Array:
	return PRESTIGE_PRE_100B_OVERRIDES.get(upgrade_id, PRESTIGE_XP_COSTS_LEGACY)


## One-time migration for the 100B prestige retune. Recalculates EVERY prestige
## track against the new (much pricier) curves:
##   1. Reconstruct what the player paid for their current level under the curve
##      that was live BEFORE this retune (per-track; see _prestige_pre_100b_curve).
##   2. Re-apply that spend under the NEW curve, keeping the highest level it
##      still affords.
##   3. Refund any remaining balance to spendable XP so nothing is lost.
## The player's total XP investment is preserved — levels they can no longer
## afford are converted back into spendable XP. Runs exactly once per save.
func _migrate_prestige_100b() -> void:
	if prestige_100b_migrated:
		return
	var refund: int = 0
	for id in PRESTIGE_UPGRADE_IDS:
		var current_level: int = int(prestige_levels.get(id, 0))
		if current_level <= 0:
			continue
		var old_curve: Array = _prestige_pre_100b_curve(id)
		var new_curve: Array = _prestige_cost_curve(id)
		## What the player actually paid for their owned levels (old curve).
		var paid: int = _cumulative_prestige_cost(old_curve, current_level)
		## Highest level that same spend buys under the new (pricier) curve.
		var affordable: int = 0
		while affordable < new_curve.size() and _cumulative_prestige_cost(new_curve, affordable + 1) <= paid:
			affordable += 1
		## Never grant MORE levels than they had (a track could get cheaper for
		## some early levels; we only ever refund, never inflate).
		affordable = mini(affordable, current_level)
		prestige_levels[id] = affordable
		## Refund the leftover balance (their spend minus the re-applied cost).
		refund += paid - _cumulative_prestige_cost(new_curve, affordable)
	if refund > 0:
		xp += refund
	prestige_100b_migrated = true


## Straggler pass: recalculates the five tracks that were missing from
## PRESTIGE_UPGRADE_IDS when the initial 100B migration ran. Identical logic
## to _migrate_prestige_100b but scoped to just the missed IDs. Runs once.
const _PRESTIGE_100B_STRAGGLER_IDS: Array[String] = [
	"fruit_profit", "auto_plant", "xp_boost", "market_refresh", "mission_refresh"
]
func _migrate_prestige_100b_v2() -> void:
	if prestige_100b_v2_migrated:
		return
	var refund: int = 0
	for id in _PRESTIGE_100B_STRAGGLER_IDS:
		var current_level: int = int(prestige_levels.get(id, 0))
		if current_level <= 0:
			continue
		var old_curve: Array = _prestige_pre_100b_curve(id)
		var new_curve: Array = _prestige_cost_curve(id)
		var paid: int = _cumulative_prestige_cost(old_curve, current_level)
		var affordable: int = 0
		while affordable < new_curve.size() and _cumulative_prestige_cost(new_curve, affordable + 1) <= paid:
			affordable += 1
		affordable = mini(affordable, current_level)
		prestige_levels[id] = affordable
		refund += paid - _cumulative_prestige_cost(new_curve, affordable)
	if refund > 0:
		xp += refund
	prestige_100b_v2_migrated = true

const PRESTIGE_UPGRADE_IDS: Array[String] = [
	"crop_time", "safe_tiles", "prospector_time",
	"prospector_cost", "gem_profit", "garden_profit",
	"fruit_profit", "auto_plant", "xp_boost",
	"market_refresh", "mission_refresh",
	"mine_layers", "mine_multi_layer", "excavator_rows", "mine_auto_collect",
	"saw_capacity", "saw_speed", "saw_parallel", "hourglass",
	"foundry_capacity", "foundry_speed", "foundry_parallel", "misc_value",
	"passive_xp", "horse_training_cap", "horse_stable_size"
]

## ── New prestige paths: passive XP + horse training cap + stable size ──────

## Passive XP (Steady Learner): flat XP earned per hour, by prestige level
## (index 0 = level 1). 1/hr at L1 up to 10,000/hr at L10. Granted as raw XP
## (not multiplied by Scholar), offline included.
const PASSIVE_XP_PER_HOUR: Array[int] = [1, 3, 8, 22, 60, 170, 460, 1300, 3600, 10000]

## Player level stops at MAX_LEVEL; XP keeps accumulating past it (it can still
## be spent). XP_HARD_CAP keeps the XP total far below the int64 limit so it
## can never wrap negative (which previously reset players to level 1).
const MAX_LEVEL := 100
const XP_HARD_CAP: int = 1_000_000_000_000_000_000

## Max stat points ONE training session can earn, by level (base 10 at L0).
## L1 = 11 ... L10 = 50. MUST match _horse_prestige_training_bonus (migration 107).
const HORSE_TRAINING_CAP_BY_LEVEL: Array[int] = [11, 13, 16, 19, 23, 27, 32, 38, 44, 50]

## Passive XP credited after an absence of 15+ min, not yet shown to the
## player. main.gd shows it in the offline report popup, then clears it.
var offline_passive_xp: int = 0

## Unix time passive XP was last credited up to (persisted).
var passive_xp_last_ts: float = 0.0

## XP per hour from the passive XP path right now (0 when not owned).
func get_passive_xp_per_hour() -> int:
	var lvl := get_prestige_level("passive_xp")
	if lvl <= 0:
		return 0
	return PASSIVE_XP_PER_HOUR[clampi(lvl, 1, PASSIVE_XP_PER_HOUR.size()) - 1]


## Flat XP per hour (independent of player level or XP, so it never compounds).
func _passive_xp_rate() -> float:
	return float(get_passive_xp_per_hour())

## Per-session training cap from prestige alone (10 when not owned).
func get_prestige_training_cap() -> int:
	var lvl := get_prestige_level("horse_training_cap")
	if lvl <= 0:
		return 10
	return HORSE_TRAINING_CAP_BY_LEVEL[clampi(lvl, 1, HORSE_TRAINING_CAP_BY_LEVEL.size()) - 1]

## Extra stable slots from prestige (+1 per level, +10 at L10).
func get_prestige_stable_bonus() -> int:
	return get_prestige_level("horse_stable_size")

## Credits passive XP earned since the last check (works across app restarts).
## Only whole XP is credited; the leftover fraction carries over. Call often —
## a 60s timer + load + after a prestige checkout.
func accrue_passive_xp() -> void:
	var now := TrustedClock.now()
	var rate: float = _passive_xp_rate()
	if rate <= 0.0 or passive_xp_last_ts <= 0.0 or passive_xp_last_ts > now:
		## Not owned yet / no XP (or clock went backwards): start the clock from now.
		passive_xp_last_ts = now
		return
	var seconds_per_xp: float = 3600.0 / rate
	var elapsed: float = now - passive_xp_last_ts
	## Compute in float and clamp before converting, so a huge rate or a long
	## absence can't overflow the int.
	var earned_f: float = floor(elapsed / seconds_per_xp)
	var room: int = maxi(0, XP_HARD_CAP - xp)
	var earned: int = room if earned_f >= float(room) else int(earned_f)
	if earned <= 0:
		## At the XP cap (or nothing earned yet): keep the clock moving so
		## time doesn't pile up.
		if room <= 0:
			passive_xp_last_ts = now
		return
	## Away for 15+ minutes: remember the gain so main.gd can show a report.
	if elapsed >= 900.0:
		offline_passive_xp += earned
	passive_xp_last_ts += earned * seconds_per_xp
	var old_level := level
	xp += earned
	lifetime_xp = mini(lifetime_xp + earned, XP_HARD_CAP)
	recalculate_level()
	_check_level_up(old_level)
	save_data()
	emit_signal("data_changed")

## Pushes the horse prestige levels to the server (training cap + stable size
## are enforced server-side). Safe to call often; no-op when offline.
func sync_horse_prestige(refresh_stable: bool = true) -> void:
	if get_node_or_null("/root/MarketplaceAccount") == null \
			or not MarketplaceAccount.has_account() \
			or get_node_or_null("/root/SupabaseClient") == null \
			or not SupabaseClient.is_configured():
		return
	var body := {
		"p_device_hash":    MarketplaceAccount._device_hash(),
		"p_training_level": get_prestige_level("horse_training_cap"),
		"p_stable_level":   get_prestige_level("horse_stable_size"),
	}
	## Horseshoe bonus levels (count-based) also raise the training cap of the
	## shoe's stat (migration 111) — they work like the Master Trainer prestige.
	if get_node_or_null("/root/World") != null:
		body["p_copper_level"] = World.horse_racing.horseshoe_level("copper")
		body["p_iron_level"]   = World.horse_racing.horseshoe_level("iron")
	await SupabaseClient.request_json("POST", "/rest/v1/rpc/set_horse_prestige", body)
	## Refresh the stable so the new capacity shows immediately.
	if refresh_stable and get_node_or_null("/root/World") != null \
			and World.horse_racing.has_method("refresh"):
		World.horse_racing.refresh()

## Returns the XP cost to reach the next level for a given upgrade.
## Returns -1 if already at max level (10).
func get_prestige_upgrade_cost(upgrade_id: String) -> int:
	var current: int = prestige_levels.get(upgrade_id, 0)
	if current >= 10:
		return -1
	return int(_prestige_cost_curve(upgrade_id)[current])

## Returns the current level (0-10) for a prestige upgrade.
func get_prestige_level(upgrade_id: String) -> int:
	return prestige_levels.get(upgrade_id, 0)

## ── Prestige respec (all or nothing) ────────────────────────────
## Pay a coin fee to reset EVERY prestige track to 0 and get back all the XP
## spent on them, to reinvest differently. Fee: 5B coins, ×1.3 per respec done.
## Tracks whose level lives on the server can't be refunded locally and keep
## their levels: the Money Gun and the two horse tracks (training cap + stable
## size — lowering those could strand horses / trained stats).
const PRESTIGE_RESPEC_BASE_FEE := 5_000_000_000
const PRESTIGE_RESPEC_FEE_SCALE := 1.3
const PRESTIGE_RESPEC_EXCLUDED: Array[String] = ["money_gun", "horse_training_cap", "horse_stable_size"]
var prestige_respec_count: int = 0

func get_prestige_respec_fee() -> int:
	return int(float(PRESTIGE_RESPEC_BASE_FEE) * pow(PRESTIGE_RESPEC_FEE_SCALE, prestige_respec_count))

## XP you'd get back: the full current-curve cost of every refundable level.
func get_prestige_respec_refund() -> int:
	var total := 0
	for id in prestige_levels:
		if PRESTIGE_RESPEC_EXCLUDED.has(str(id)):
			continue
		total += _cumulative_prestige_cost(_prestige_cost_curve(str(id)), int(prestige_levels[id]))
	return total

## Resets all refundable tracks and refunds their XP. Returns { ok, refund, fee }
## or { ok=false, message }.
func respec_prestige() -> Dictionary:
	var refund := get_prestige_respec_refund()
	if refund <= 0:
		return {"ok": false, "message": "You have no prestige levels to reset."}
	var fee := get_prestige_respec_fee()
	if coins < fee:
		return {"ok": false, "message": "A respec costs %s coins." % format_number(fee)}
	## Bank passive XP at the OLD rate before levels change (as checkout does).
	accrue_passive_xp()
	if xp + refund > XP_HARD_CAP:
		return {"ok": false, "message": "That refund would go over the XP cap. Spend some XP first."}
	coins -= fee
	for id in prestige_levels.keys():
		if not PRESTIGE_RESPEC_EXCLUDED.has(str(id)):
			prestige_levels[id] = 0
	## Refunded XP is spendable again; lifetime XP is unchanged (it was never
	## removed when the levels were bought).
	xp += refund
	prestige_respec_count += 1
	recalculate_level()
	save_data()
	data_changed.emit()
	return {"ok": true, "refund": refund, "fee": fee}

## ── Prestige Multipliers (read these wherever the effect applies) ─

## Crop harvest time multiplier (1.0 = normal, 0.5 = 50% faster at max)
func get_crop_time_multiplier() -> float:
	return 1.0 - get_prestige_level("crop_time") * 0.05

## Safe pre-revealed tiles for expeditions (0 at base)
func get_safe_expedition_tiles() -> int:
	return get_prestige_level("safe_tiles")

## Prospector interval multiplier (1.0 = normal, 0.5 = 50% faster at max)
func get_prospector_time_multiplier() -> float:
	return 1.0 - get_prestige_level("prospector_time") * 0.05

## Prospector price multiplier (1.0 = normal, 0.5 = 50% cheaper at max)
func get_prospector_cost_multiplier() -> float:
	return 1.0 - get_prestige_level("prospector_cost") * 0.05

## Shared sell-price prestige ramp (percent bonus added to sale value).
## Index 0 = level 1 ... index 9 = level 10. Ramps from +25% up to +1000%.
## Used by every "increase sell price" prestige (gems, garden, fruit) so they
## all scale identically.
const SELL_PRICE_PRESTIGE_BONUS_PCT: Array[int] = [25, 75, 150, 250, 375, 525, 700, 850, 950, 1000]

## Returns the sell-price multiplier for a given prestige upgrade id.
## 1.0 at level 0, then 1.0 + (bonus%/100) from the shared ramp above.
func _sell_price_multiplier(upgrade_id: String) -> float:
	var lvl := get_prestige_level(upgrade_id)
	if lvl <= 0:
		return 1.0
	lvl = clampi(lvl, 1, SELL_PRICE_PRESTIGE_BONUS_PCT.size())
	return 1.0 + float(SELL_PRICE_PRESTIGE_BONUS_PCT[lvl - 1]) / 100.0

## Gem sell value multiplier (+25% at L1 up to +1000% at L10).
func get_gem_profit_multiplier() -> float:
	return _sell_price_multiplier("gem_profit")

## Garden harvest reward multiplier (+25% at L1 up to +1000% at L10).
func get_garden_profit_multiplier() -> float:
	return _sell_price_multiplier("garden_profit")

## Orchard fruit sell value multiplier (+25% at L1 up to +1000% at L10).
func get_fruit_profit_multiplier() -> float:
	return _sell_price_multiplier("fruit_profit")

## Misc resource (wood, sticks, and future misc items) sell value multiplier
## (+25% at L1 up to +1000% at L10). Ores/bars use get_gem_profit_multiplier.
func get_misc_profit_multiplier() -> float:
	return _sell_price_multiplier("misc_value")

## Number of rows the Auto-Plant button fills at once (0 = feature locked)
func get_auto_plant_rows() -> int:
	return get_prestige_level("auto_plant")

## The player's chosen number of garden rows to auto-plant (0 = all unlocked).
## Picked in the garden's Auto-Plant "Rows:" dropdown; saved.
var garden_auto_plant_rows: int = 0
## Same for the orchard and the guild garden (each remembered separately).
var orchard_auto_plant_rows: int = 0
var guild_garden_auto_plant_rows: int = 0
## Selected fertilizer bag id shared across Garden and Orchard ("" = off; persisted).
var selected_fertilizer: String = ""
## Selected seed / sapling index in Garden and Orchard (-1 = none; persisted).
var garden_selected_seed: int = -1
var orchard_selected_sapling: int = -1

## Clamps a saved rows pick to 1..unlocked; 0 or above-unlocked means all.
func resolve_auto_plant_rows(pick: int) -> int:
	var max_rows: int = get_auto_plant_rows()
	if pick <= 0 or pick > max_rows:
		return max_rows
	return pick

## XP gain multiplier from Scholar prestige (+25% at L1 up to +1000% at L10).
func get_xp_multiplier() -> float:
	## Scholar prestige × equipped violet_stone "xp_gain" jewelry (multiplicative).
	var mult := _sell_price_multiplier("xp_boost")
	if get_node_or_null("/root/Business") != null:
		mult *= Business.jewelry_bonus.xp_multiplier()
	return mult

## Doubles each level with ±15% random variation (seeded by level so it's consistent per player).
## ── Level and XP Calculation ──────────────────────────────────

## Returns the XP required to level up from a specific level to the next.
func xp_for_level(lvl: int) -> int:
	var base_needed: int = XP_BASE * int(pow(2, mini(lvl - 1, 30))) ## Capped power to prevent int overflow
	var variation_seed: int = (lvl * 7919) % 100
	var variation: float = 0.85 + (variation_seed / 100.0) * 0.30
	return int(base_needed * variation)


## Returns total cumulative XP required from level 1 to reach level `lvl`.
func cumulative_xp_for_level(lvl: int) -> int:
	var total: int = 0
	for l in range(1, lvl):
		total += xp_for_level(l)
	return total


## Returns the total cumulative XP required to reach the next level from current level.
func xp_for_next_level() -> int:
	return cumulative_xp_for_level(level + 1)


## Returns the XP progress within the current level (delta from current level start).
func get_current_level_progress_xp() -> int:
	return maxi(0, xp - cumulative_xp_for_level(level))


## Returns the total unspent XP (which is xp).
func get_total_xp() -> int:
	return xp


## Recalculates player level based on current cumulative xp value.
## Resets level to 1 and levels up step-by-step.
## Triggered after prestige spending and upon game load.
## Does NOT modify lifetime_xp.
func recalculate_level() -> void:
	if xp > XP_HARD_CAP:
		xp = XP_HARD_CAP
	level = 1
	## Walk up one level at a time, adding each level's cost (O(n), stops at
	## MAX_LEVEL — XP beyond that is kept but doesn't raise the level).
	var needed_for_next: int = 0
	while level < MAX_LEVEL:
		needed_for_next += xp_for_level(level)
		if xp >= needed_for_next:
			level += 1
		else:
			break
	## Track the all-time peak so the home screen can show "current/peak".
	peak_level = mini(peak_level, MAX_LEVEL)
	if level > peak_level:
		peak_level = level


## Removes `amount` XP (current and lifetime, floored at 0) and resets the peak
## level to the recalculated level. Used by the SlothXpRollback fix code.
func _rollback_xp(amount: int) -> void:
	xp = maxi(0, xp - amount)
	lifetime_xp = maxi(0, lifetime_xp - amount)
	offline_passive_xp = 0
	recalculate_level()
	peak_level = level
	save_data()
	data_changed.emit()


func recalculate_after_spend() -> void:
	recalculate_level()
	save_data()
	data_changed.emit()


## Attempts to buy a permanent boost using available XP. Returns true if successful.
func buy_permanent_boost(cost: int) -> bool:
	if xp < cost:
		return false
	xp = maxi(0, xp - cost)
	recalculate_level()
	save_data()
	data_changed.emit()
	return true

func _ready() -> void:
	load_data()
	## Collect offline prospector gems and store result for popup
	offline_prospector_haul = collect_prospector_gems()

	## Passive XP prestige: credit offline time now, then every minute.
	accrue_passive_xp()
	var passive_xp_timer := Timer.new()
	passive_xp_timer.wait_time = 60.0
	passive_xp_timer.autostart = true
	passive_xp_timer.timeout.connect(accrue_passive_xp)
	add_child(passive_xp_timer)

	## Defer shop pool checks out of the startup path to avoid redundant synchronous saves.
	LazyLoader.schedule_deferred("ShopPoolRefresh", func() -> void:
		_check_shop_pool_refresh()
		_check_tool_shop_refresh()
	)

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

	## Flush any queued offline promo codes on startup and whenever we reconnect.
	var supa: Node = get_node_or_null("/root/SupabaseClient")
	if supa != null and supa.has_signal("online_status_changed"):
		supa.online_status_changed.connect(func(online: bool):
			if online:
				_flush_pending_promo_codes()
		)
	call_deferred("_flush_pending_promo_codes")

	var tool_timer := Timer.new()
	tool_timer.wait_time = 60.0
	tool_timer.autostart = true
	tool_timer.timeout.connect(_check_tool_shop_refresh)
	add_child(tool_timer)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST \
			or what == NOTIFICATION_WM_GO_BACK_REQUEST \
			or what == NOTIFICATION_APPLICATION_PAUSED:
		flush_save()

## ── Persistence ────────────────────────────────────────────────
## Delegated to PlayerPersistence (core/autoloads/player_persistence.gd).
func mark_dirty() -> void:
	PlayerPersistence.mark_dirty(self)

func flush_save() -> void:
	PlayerPersistence.flush(self)

func save_data() -> void:
	PlayerPersistence.save_data(self)

func _atomic_save(config: ConfigFile, path: String) -> void:
	PlayerPersistence._atomic_save(self, config, path)

func load_data() -> void:
	PlayerPersistence.load_data(self)

func _validate_loaded_data(p_coins: int, p_level: int, p_xp: int, p_storage: int, p_inventory, p_inventory_counts = null) -> bool:
	return PlayerPersistence._validate_loaded_data(self, p_coins, p_level, p_xp, p_storage, p_inventory, p_inventory_counts)

func _try_restore_from_backup() -> bool:
	return PlayerPersistence._try_restore_from_backup(self)

func _handle_corrupted_save() -> void:
	PlayerPersistence._handle_corrupted_save(self)

func _give_starting_inventory() -> void:
	PlayerPersistence._give_starting_inventory(self)

## ── Shop Pool ──────────────────────────────────────────────────


## Checks if the shop pool needs to be refreshed (3hrs elapsed or empty).
## Accumulates multiple restocks if offline for longer than one interval.
func _check_shop_pool_refresh() -> void:
	var now := TrustedClock.now()
	if shop_pool.is_empty():
		_generate_shop_pool()
		mark_dirty()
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
	mark_dirty()
	emit_signal("data_changed")


## Generates a new random shop pool of 50-75 pieces based on rarity weights.
## Adds to existing stock (capped at 1000 per piece type).
func _generate_shop_pool() -> void:
	if shop_pool_timestamp <= 0.0:
		shop_pool_timestamp = TrustedClock.now()

	## Calculate total weight
	var total_weight: int = 0
	for w in SHOP_WEIGHTS.values():
		total_weight += w

	## Determine pool size (random between min and max), scaled up by Carl's
	## Construction shop (Business District) which increases restock stock.
	var pool_size: int = randi_range(SHOP_POOL_MIN, SHOP_POOL_MAX)
	if get_node_or_null("/root/Business") != null \
			and (Business.is_district_loaded() or FileAccess.file_exists("user://business_save.cfg")):
		pool_size = int(pool_size * Business.district.market_stock_multiplier())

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
	var now := TrustedClock.now()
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
	var now := TrustedClock.now()
	if tool_shop_pool.is_empty():
		_generate_tool_shop_pool()
		mark_dirty()
		emit_signal("data_changed")
		return
	var elapsed := now - tool_shop_timestamp
	if elapsed < TOOL_SHOP_REFRESH_INTERVAL:
		return
	var cycles := int(elapsed / TOOL_SHOP_REFRESH_INTERVAL)
	for i in range(cycles):
		_generate_tool_shop_pool()
	tool_shop_timestamp += cycles * TOOL_SHOP_REFRESH_INTERVAL
	mark_dirty()
	emit_signal("data_changed")

func _generate_tool_shop_pool() -> void:
	if tool_shop_timestamp <= 0.0:
		tool_shop_timestamp = TrustedClock.now()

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
	var now := TrustedClock.now()
	return maxf(0.0, TOOL_SHOP_REFRESH_INTERVAL - (now - tool_shop_timestamp))


## ── Daily Bonus ────────────────────────────────────────────────
## Delegated to TimedBoostsAndLimits (core/autoloads/timed_boosts_and_limits.gd).
func can_claim_daily() -> bool:
	return TimedBoostsAndLimits.can_claim_daily(self)

func get_daily_bonus_amount() -> int:
	return TimedBoostsAndLimits.get_daily_bonus_amount(self)

func claim_daily_bonus() -> int:
	return TimedBoostsAndLimits.claim_daily_bonus(self)

## ── Notification Settings ──────────────────────────────────────

## Sets a notification category toggle and persists it.
## category: "daily_bonus" | "garden" | "orchard" | "workshop" | "missions"
func set_notification_enabled(category: String, enabled: bool) -> void:
	match category:
		"daily_bonus": notify_daily_bonus = enabled
		"garden":      notify_garden = enabled
		"orchard":     notify_orchard = enabled
		"workshop":    notify_workshop = enabled
		"foundry":     notify_foundry = enabled
		"missions":    notify_missions = enabled
		_:             return
	save_data()


## A saved percent threshold, or the default if it isn't one of the options.
func _valid_notify_pct(v) -> int:
	var pct := int(v)
	return pct if NOTIFY_PCT_OPTIONS.has(pct) else NOTIFY_PCT_DEFAULT

## Validates a threshold for its category (orchard = hours, others = percent).
func _valid_notify_value(category: String, v) -> int:
	if category == "orchard":
		var hrs := int(v)
		return hrs if NOTIFY_ORCHARD_HOURS_OPTIONS.has(hrs) else NOTIFY_ORCHARD_HOURS_DEFAULT
	return _valid_notify_pct(v)

## Sets the alert threshold for a category and persists it
## (orchard: hours 3/6/24; saw/foundry/garden: percent 50/75/100).
func set_notification_threshold(category: String, value: int) -> void:
	value = _valid_notify_value(category, value)
	match category:
		"workshop": notify_saw_threshold = value
		"foundry":  notify_foundry_threshold = value
		"garden":   notify_garden_threshold = value
		"orchard":  notify_orchard_threshold = value
		_:          return
	save_data()

## Returns the alert threshold for a category (0 if the category has none).
func get_notification_threshold(category: String) -> int:
	match category:
		"workshop": return notify_saw_threshold
		"foundry":  return notify_foundry_threshold
		"garden":   return notify_garden_threshold
		"orchard":  return notify_orchard_threshold
	return 0

## Returns whether a notification category is enabled.
func is_notification_enabled(category: String) -> bool:
	match category:
		"daily_bonus": return notify_daily_bonus
		"garden":      return notify_garden
		"orchard":     return notify_orchard
		"workshop":    return notify_workshop
		"foundry":     return notify_foundry
		"missions":    return notify_missions
	return false


## ── Marketplace & Mission Board Refresh Limits ─────────────────
## Delegated to TimedBoostsAndLimits (core/autoloads/timed_boosts_and_limits.gd).
func get_market_refresh_prestige_bonus() -> int:
	return TimedBoostsAndLimits.get_market_refresh_prestige_bonus(self)

func get_market_refresh_limit() -> int:
	return TimedBoostsAndLimits.get_market_refresh_limit(self)

func get_market_refreshes_remaining() -> int:
	return TimedBoostsAndLimits.get_market_refreshes_remaining(self)

func can_refresh_market() -> bool:
	return TimedBoostsAndLimits.can_refresh_market(self)

func use_market_refresh() -> bool:
	return TimedBoostsAndLimits.use_market_refresh(self)

func get_mission_refresh_prestige_bonus() -> int:
	return TimedBoostsAndLimits.get_mission_refresh_prestige_bonus(self)

func get_mission_refresh_limit() -> int:
	return TimedBoostsAndLimits.get_mission_refresh_limit(self)

func get_mission_refreshes_remaining() -> int:
	return TimedBoostsAndLimits.get_mission_refreshes_remaining(self)

func can_refresh_mission() -> bool:
	return TimedBoostsAndLimits.can_refresh_mission(self)

func use_mission_refresh() -> bool:
	return TimedBoostsAndLimits.use_mission_refresh(self)

func get_daily_streak() -> int:
	return TimedBoostsAndLimits.get_daily_streak(self)

func get_daily_cooldown_remaining() -> float:
	return TimedBoostsAndLimits.get_daily_cooldown_remaining(self)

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

	## Remove `qty` pieces of this type in a single O(n) pass. Rebuilding a
	## filtered array is far cheaper than repeated remove_at() (each of which
	## shifts the tail), which was O(n*qty) and lagged on large sales.
	var new_inventory: Array = []
	var removed := 0
	for item in inventory:
		if removed < qty and int(item.get("type", -1)) == int(piece_type):
			removed += 1
			continue
		new_inventory.append(item)
	inventory = new_inventory

	## Return the sold tiles to the shop pool so the stock reflects what's available.
	shop_pool[int(piece_type)] = mini(shop_pool.get(int(piece_type), 0) + qty, 1000)

	coins += total_revenue
	## Selling anything grants XP = half the coin value.
	## award_xp handles save + level-up + data_changed.
	award_xp(total_revenue / 2)
	return true


## Effective tool BUY price, reduced by the Miners Source shop bonus (Business
## District). Single source so display + purchase match. Neutral when inactive.
func get_tool_buy_price(tool_id: int) -> int:
	if tool_id < 0 or tool_id >= TOOL_DEFS.size():
		return 0
	var base := int(TOOL_DEFS[tool_id].get("price", 0))
	if get_node_or_null("/root/Business") != null:
		base = int(base * Business.district.tool_price_multiplier(tool_id))
	return base


## Per-unit sell value for a tool: half its buy price (rounded down). Permanent
## tools (e.g. Tractor) are not sellable and return 0.
func get_tool_sell_value(tool_id: int) -> int:
	if tool_id < 0 or tool_id >= TOOL_DEFS.size():
		return 0
	var def: Dictionary = TOOL_DEFS[tool_id]
	if bool(def.get("permanent", false)):
		return 0
	return int(def.get("price", 0)) / 2


## Sells `qty` of a non-permanent tool back to the shop at half its buy price.
## Returns the number actually sold (0 if none / permanent / not owned).
func sell_tool(tool_id: int, qty: int = 1) -> int:
	if tool_id < 0 or tool_id >= TOOL_DEFS.size():
		return 0
	if bool(TOOL_DEFS[tool_id].get("permanent", false)):
		return 0  ## Permanent tools (Tractor) can't be sold.
	var owned := get_tool_count(tool_id)
	if owned <= 0 or qty <= 0:
		return 0
	qty = clampi(qty, 1, owned)
	var unit := get_tool_sell_value(tool_id)
	tools[tool_id] = owned - qty
	if tools[tool_id] <= 0:
		tools.erase(tool_id)
	## Return sold tools to the shop pool.
	tool_shop_pool[tool_id] = mini(tool_shop_pool.get(tool_id, 0) + qty, 1000)
	var total_revenue := unit * qty
	coins += total_revenue
	## Selling anything grants XP = half the coin value.
	## award_xp handles save + level-up + data_changed.
	award_xp(total_revenue / 2)
	return qty


## Per-unit sell value for a seed: half its buy price (seed_cost), rounded down.
func get_seed_sell_value(plant_type: int) -> int:
	if get_node_or_null("/root/World") == null:
		return 0
	var def: Dictionary = World.garden.get_plant_def(plant_type)
	if def.is_empty():
		return 0
	return int(def.get("seed_cost", 0)) / 2


## Sells `qty` seeds back to the shop at half the seed's buy price. Removes the
## seeds from the Garden inventory. Returns the number actually sold.
func sell_seed(plant_type: int, qty: int = 1) -> int:
	if get_node_or_null("/root/World") == null:
		return 0
	var owned: int = World.garden.get_seed_count(plant_type)
	if owned <= 0 or qty <= 0:
		return 0
	qty = clampi(qty, 1, owned)
	var unit := get_seed_sell_value(plant_type)
	## add_seeds with a negative amount removes them (it clamps + saves).
	World.garden.add_seeds(plant_type, -qty)
	## Return sold seeds to the seed shop pool.
	World.garden.seed_shop_pool[plant_type] = mini(World.garden.seed_shop_pool.get(plant_type, 0) + qty, 1000)
	var total_revenue := unit * qty
	coins += total_revenue
	award_xp(total_revenue / 2)
	return qty


## Returns the current cost for the next storage upgrade (scales 25% per purchase).
func get_storage_upgrade_cost() -> int:
	return int(STORAGE_UPGRADE_COST * pow(1.25, storage_upgrades))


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

## Profanity filter. MUST mirror _username_error() in migration 099.
## Long, unambiguous words are blocked ANYWHERE in a name.
const PROFANITY_ANYWHERE := [
	"fuck", "shit", "bitch", "cunt", "nigger", "nigga", "retard", "slut", "whore",
	"bastard", "twat", "wank", "bollocks", "pussy", "asshole", "dickhead",
]
## Short words that appear inside normal names ("Cassie", "Scrappy", "Dickens")
## are blocked only as a WHOLE word (split on spaces, underscores and digits).
const PROFANITY_WHOLE_WORD := ["ass", "damn", "dick", "cock", "fag", "piss", "crap"]

## One name for both the game and the online market, so one price: the old
## online-rename price. (name_changes still counts renames but no longer scales.)
const UNIFIED_NAME_CHANGE_COST := 50_000_000


## Returns the current cost for changing the name.
func get_name_change_cost() -> int:
	return UNIFIED_NAME_CHANGE_COST


## Check if a name contains profanity. Returns true if clean.
func is_name_clean(name_text: String) -> bool:
	var lower := name_text.to_lower()
	for word in PROFANITY_ANYWHERE:
		if lower.find(word) >= 0:
			return false
	## Whole-word check: break the name into letter runs.
	var regex := RegEx.new()
	regex.compile("[a-z]+")
	for m in regex.search_all(lower):
		if m.get_string() in PROFANITY_WHOLE_WORD:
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


## Set the player name locally (first time — free, no cost check). Does NOT
## touch the online account; use claim_initial_name() for the full flow.
func set_initial_name(name_text: String) -> String:
	var error := validate_name(name_text)
	if error != "":
		return error
	player_name = name_text.strip_edges()
	has_set_name = true
	save_data()
	emit_signal("data_changed")
	return ""


## Adopts the online account name as the in-game name (online name wins).
func adopt_online_name(online_name: String) -> void:
	var n := online_name.strip_edges()
	if n == "":
		return
	player_name = n
	has_set_name = true
	save_data()
	emit_signal("data_changed")


## First-run (or "your name was taken") flow: validates, then reserves the name
## online by registering this device's account with it. Free. Returns "" on
## success or an error message to show the player.
##   • Online + free name    → account created with that name.
##   • Device already linked → the existing online name is adopted instead.
##   • Taken / not allowed   → error returned; nothing saved.
##   • Offline               → saved locally only; MarketplaceAccount.sync_identity()
##                             registers it next time the game is online.
func claim_initial_name(name_text: String) -> String:
	var error := validate_name(name_text)
	if error != "":
		return error
	var clean := name_text.strip_edges()
	if get_node_or_null("/root/MarketplaceAccount") == null:
		return set_initial_name(clean)
	if MarketplaceAccount.has_account():
		## Already linked to an online name — keep that one.
		var rec: Dictionary = await MarketplaceAccount.reconcile()
		if rec.get("ok", false) and MarketplaceAccount.username != "":
			adopt_online_name(MarketplaceAccount.username)
			MarketplaceAccount.clear_name_change_request()
			return ""
		## Offline: keep the typed name for now; sync_identity() adopts the
		## online name the next time the game is online.
		return set_initial_name(clean)

	var res: Dictionary = await MarketplaceAccount.register_with_name(clean)
	if res.get("ok", false):
		adopt_online_name(str(res.get("username", clean)))
		MarketplaceAccount.clear_name_change_request()
		return ""
	if str(res.get("error_code", "")) == "offline":
		return set_initial_name(clean)  ## reserve online later (option b)
	return str(res.get("error", "That name isn't allowed."))


## Changes the ONE shared name (in-game + online market) for a flat cost.
## Online first: the server must accept the name (it owns uniqueness), then the
## coins are charged and the local name updated. Requires an internet
## connection so the two names can never drift apart. The FreeNameChange cheat
## (MarketplaceAccount.free_name_change) waives the cost once.
## Returns "" on success or an error message.
func change_name(name_text: String) -> String:
	var error := validate_name(name_text)
	if error != "":
		return error
	var clean := name_text.strip_edges()
	if clean == player_name:
		return "That's already your name."
	var free := get_node_or_null("/root/MarketplaceAccount") != null \
		and bool(MarketplaceAccount.free_name_change)
	var cost := 0 if free else get_name_change_cost()
	if coins < cost:
		return "Not enough coins! Need %s." % format_number(cost)
	if get_node_or_null("/root/MarketplaceAccount") == null \
			or get_node_or_null("/root/SupabaseClient") == null \
			or not SupabaseClient.is_configured():
		return "Connect to the internet to change your name."

	var res: Dictionary
	if MarketplaceAccount.has_account():
		res = await MarketplaceAccount.rename(clean)
	else:
		## No online account yet — create one with the new name.
		res = await MarketplaceAccount.register_with_name(clean)
		if not res.get("ok", false) and str(res.get("error_code", "")) == "offline":
			return "Connect to the internet to change your name."
	if not res.get("ok", false):
		return str(res.get("error", "Couldn't change your name."))

	## Server accepted — now charge and update the local copy.
	if free:
		MarketplaceAccount.free_name_change = false
	else:
		coins -= cost
	player_name = str(res.get("username", clean))
	has_set_name = true
	name_changes += 1
	MarketplaceAccount.clear_name_change_request()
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
	award_xp(reward)
	return reward


## Award XP from any successful activity. Checks for level-up.
func award_xp(amount: int) -> void:
	if amount <= 0:
		return
	## Smoothie Rush (Smoothie Bar, 1–99 band): +X% XP while active.
	## Pho Discord badge: ×1.03 on top (DiscordBadges.xp_multiplier).
	var badge_mult := 1.0
	if get_node_or_null("/root/Social") != null:
		badge_mult = Social.discord_badges.xp_multiplier()
	## Rounded to the nearest whole XP, never below 1 (so small awards still
	## feel percentage bonuses).
	var raw_xp := float(amount) * get_xp_multiplier() * (1.0 + boost_value("smoothie_xp")) * badge_mult
	var boosted := int(clampf(roundf(raw_xp), 1.0, float(XP_HARD_CAP)))
	var old_level := level
	xp = mini(xp + boosted, XP_HARD_CAP)
	lifetime_xp = mini(lifetime_xp + boosted, XP_HARD_CAP)
	recalculate_level()
	_check_level_up(old_level)
	save_data()
	emit_signal("data_changed")


## Alias for award_xp
func add_xp(amount: int) -> void:
	award_xp(amount)


## Emitted when player levels up. Includes ALL rewards if multiple levels gained at once.
signal leveled_up(new_level: int, rewards: Array)

func _check_level_up(old_level: int) -> void:
	if level > old_level:
		var total_budget: int = 0
		for l in range(old_level + 1, level + 1):
			total_budget += l * 100
		var all_rewards: Array = _generate_level_rewards_from_budget(total_budget)
		_add_reward_pieces(all_rewards)
		leveled_up.emit(level, all_rewards)

## Adds XP in bulk without running the level-up check on every single item.
func add_xp_batch(amount: int) -> void:
	if amount <= 0:
		return
	var boosted := int(minf(float(amount) * get_xp_multiplier() * (1.0 + boost_value("smoothie_xp")), float(XP_HARD_CAP)))
	xp = mini(xp + boosted, XP_HARD_CAP)
	lifetime_xp = mini(lifetime_xp + boosted, XP_HARD_CAP)


## Runs the level-up check once after a batch of XP has been awarded.
func check_level_up_batch() -> void:
	var old_level := level
	recalculate_level()
	_check_level_up(old_level)
	save_data()
	emit_signal("data_changed")
## Generates random piece rewards worth (level × 100) coins.
## Repeatedly picks a random affordable piece until budget < 10.
func _generate_level_rewards(new_level: int) -> Array:
	return _generate_level_rewards_from_budget(new_level * 100)


## ── Chest reward generation ─────────────────────────────────────
## Delegated to ChestRewardGenerator (core/autoloads/chest_reward_generator.gd).
func _generate_level_rewards_from_budget(budget: int, max_pieces: int = 999, chest_level: int = -1) -> Array:
	return ChestRewardGenerator._generate_level_rewards_from_budget(self, budget, max_pieces, chest_level)

func get_chest_reward_multiplier() -> float:
	return ChestRewardGenerator.get_chest_reward_multiplier(self)

func get_chest_prospector_bonus() -> int:
	return ChestRewardGenerator.get_chest_prospector_bonus(self)

func total_prestige_levels() -> int:
	return ChestRewardGenerator.total_prestige_levels(self)

func get_chest_prestige_coin_mult() -> float:
	return ChestRewardGenerator.get_chest_prestige_coin_mult(self)

func get_chest_prestige_item_mult() -> float:
	return ChestRewardGenerator.get_chest_prestige_item_mult(self)

func _add_reward_pieces(rewards: Array) -> void:
	ChestRewardGenerator._add_reward_pieces(self, rewards)

## ── Inventory helpers ──────────────────────────────────────────

## Default facing direction for a piece type.
## Direction isn't persisted in the save (it only matters in-hand during a
## battle and resets afterwards), so on load we restore each tile to its
## piece definition's default. Matches the logic used by purchase/rewards.
func _default_direction_for(piece_type: int) -> int:
	var def := PieceRegistry.get_def(piece_type as Piece.Type)
	if def:
		return int(def.effect_direction)
	return int(PieceDefinition.Direction.NONE)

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


## Consume a single tile from persistent inventory the moment it is committed
## to the board during a battle. Prefers an entry matching BOTH type and
## direction; falls back to any entry of the same type. Returns true if an
## entry was removed. Persists immediately so the tile can't survive a
## forfeit, quit, or being captured later in the match.
func consume_one_piece(piece_type: int, direction: int = -1) -> bool:
	var removed_index := -1
	## First pass: exact type + direction match.
	if direction >= 0:
		for i in range(inventory.size()):
			if int(inventory[i].get("type", -1)) == piece_type and int(inventory[i].get("direction", -1)) == direction:
				removed_index = i
				break
	## Fallback: first entry of the same type.
	if removed_index == -1:
		for i in range(inventory.size()):
			if int(inventory[i].get("type", -1)) == piece_type:
				removed_index = i
				break
	if removed_index == -1:
		return false
	inventory.remove_at(removed_index)
	save_data()
	emit_signal("data_changed")
	return true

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
	peak_level = DEFAULT_LEVEL
	coins = DEFAULT_COINS
	xp = 0
	diamond_ring_count = 0
	jewelry.clear()
	equipped_ring = ""
	equipped_necklace = ""
	equipped_misc = ""
	money_gun_owned = false
	money_gun_level = 0
	fruits.clear()
	crops.clear()
	redeemed_codes.clear()
	pending_promo_codes.clear()
	inventory.clear()
	gemstones.clear()
	tutorial_completed = false
	tutorial_step_index = -1
	tutorial_home_dismissed = false
	_give_starting_inventory()
	save_data()
	emit_signal("data_changed")
