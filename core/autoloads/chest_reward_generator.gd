class_name ChestRewardGenerator
extends RefCounted
## Extracted chest reward generation helpers from PlayerData.

## ── Chest reward generation ─────────────────────────────────────
## Gem tiers used by chest generation.
## Lower: gold, blue_stone, pink_stone
## Middle: violet_stone, black_pearl, emerald
## Upper:  ruby, diamond
const _GEM_LOWER:  Array[String] = ["gold", "blue_stone", "pink_stone"]
const _GEM_MIDDLE: Array[String] = ["violet_stone", "black_pearl", "emerald"]
const _GEM_UPPER:  Array[String] = ["ruby", "diamond"]

## Picks qty random gems from a tier pool (with replacement). Equipped jewelry
## luck (ruby rarer_gems + blue_stone chest_luck, via gem+chest luck) biases the
## pick toward the rarer gem in the tier (pools are ordered common -> rare).
static func _pick_gems(pd: Node, pool: Array[String], qty: int) -> Array:
	var out: Array = []
	## Rarity values (index+1): later in the pool = rarer = higher value.
	var values: Array = []
	var weights: Array = []
	for i in range(pool.size()):
		values.append(i + 1)
		weights.append(1)  ## equal base weight; luck tilts toward higher value
	var use_luck := pd.get_node_or_null("/root/Luck") != null and pd.get_node_or_null("/root/Business") != null
	## Chest gems benefit from BOTH ruby (gem) and blue_stone (chest) luck; take
	## the stronger of the two so either necklace/ring helps chest gem rarity.
	var luck := 1
	if use_luck:
		luck = maxi(Business.jewelry_bonus.gem_roll_luck(), Business.jewelry_bonus.chest_roll_luck())
	for i in range(qty):
		var gt: String
		if use_luck:
			var idx: int = Luck.biased_pick(weights, values, luck)
			gt = pool[clampi(idx, 0, pool.size() - 1)]
		else:
			gt = pool[randi() % pool.size()]
		out.append({"gem_type": gt})
	return out

## Picks count unique (non-repeating) random seed types from the full set,
## then gives each a quantity between qty_min and qty_max.
static func _pick_seeds(pd: Node, count: int, qty_min: int, qty_max: int) -> Array:
	var out: Array = []
	## Only plants whose seeds are unlocked (Flower Shop flowers unlock by pd.level).
	var indices: Array = World.garden.unlocked_plant_types() if pd.get_node_or_null("/root/World") != null else range(9)
	var total: int = indices.size()
	count = mini(count, total)
	indices.shuffle()
	for i in range(count):
		out.append({"seed_type": indices[i], "quantity": randi_range(qty_min, qty_max)})
	return out

## Picks count random (possibly repeating) eligible Pho tile types.
static func _pick_tiles(pd: Node, count: int) -> Array:
	var eligible: Array = [
		Piece.Type.SOLDIER, Piece.Type.SAIL, Piece.Type.WIND, Piece.Type.MAGE,
		Piece.Type.SHIELD, Piece.Type.TREE, Piece.Type.SLEEP, Piece.Type.DRUID,
		Piece.Type.CLERGY, Piece.Type.DOME,
	]
	var out: Array = []
	for i in range(count):
		out.append(eligible[randi() % eligible.size()])
	return out


## Main chest/pd.level-reward generator.
## chest_level: 0-9 (chest index, display Lv.1-10). -1 = non-chest pd.level-up reward.
## Non-chest callers (pd.level-up rewards) use the old budget path below.
static func _generate_level_rewards_from_budget(pd: Node, budget: int, max_pieces: int = 999, chest_level: int = -1) -> Array:
	## ── Non-chest pd.level-up rewards: legacy budget path ───────────
	if chest_level < 0:
		return _generate_legacy_budget_rewards(pd, budget)

	## ── Chest rewards: explicit per-pd.level spec ───────────────────
	var rewards: Array = []

	## Determine whether prospectors are eligible for this chest.
	var prospectors_eligible := false
	if pd.level >= 20:
		for gdef in pd.PROSPECTOR_GEM_ORDER:
			if pd.get_prospector_count(str(gdef["gem_type"])) > 0:
				prospectors_eligible = true
				break

	## Fixed coin reward (boosted by Bank of Pho if active).
	var base_coins: int = [
		1000, 2000, 3000, 4000, 7000, 9000, 10000, 12000, 15000, 20000
	][clampi(chest_level, 0, 9)]
	var coin_reward := base_coins
	if pd.get_node_or_null("/root/Business") != null:
		coin_reward = int(coin_reward * Business.district.coin_reward_multiplier())
	rewards.append({"type": "coins", "amount": coin_reward})

	## Per-pd.level reward table.  Each entry:
	##   tiles_min/max, seed_types, seed_qty_min/max,
	##   lower_min/max, middle_min/max, upper_min/max, prosp_min/max
	## 0 means that category is not awarded at this pd.level.
	var spec: Array = [
		## Lv1  tiles 0-1, 2 seed types 1-2, lower 0-1
		{"t":[0,1], "st":2, "sq":[1,2],   "lo":[0,1], "mi":[0,0], "up":[0,0], "pr":[0,0]},
		## Lv2  tiles 0-1, 3 seed types 1-4, lower 0-2
		{"t":[0,1], "st":3, "sq":[1,4],   "lo":[0,2], "mi":[0,0], "up":[0,0], "pr":[0,0]},
		## Lv3  tiles 0-2, 3 seed types 2-6, lower 0-2
		{"t":[0,2], "st":3, "sq":[2,6],   "lo":[0,2], "mi":[0,0], "up":[0,0], "pr":[0,0]},
		## Lv4  tiles 0-3, 4 seed types 5-7, lower 0-2, middle 0-1
		{"t":[0,3], "st":4, "sq":[5,7],   "lo":[0,2], "mi":[0,1], "up":[0,0], "pr":[0,0]},
		## Lv5  tiles 1-4, 4 seed types 7-10, lower 1-3, middle 0-2
		{"t":[1,4], "st":4, "sq":[7,10],  "lo":[1,3], "mi":[0,2], "up":[0,0], "pr":[0,0]},
		## Lv6  tiles 2-4, 5 seed types 8-12, lower 1-3, middle 0-3
		{"t":[2,4], "st":5, "sq":[8,12],  "lo":[1,3], "mi":[0,3], "up":[0,0], "pr":[0,0]},
		## Lv7  tiles 3-5, 6 seed types 10-17, middle 1-4, upper 0-1
		{"t":[3,5], "st":6, "sq":[10,17], "lo":[0,0], "mi":[1,4], "up":[0,1], "pr":[0,0]},
		## Lv8  tiles 4-6, 7 seed types 15-22, middle 2-5, upper 1-2, prosp 0-1
		{"t":[4,6], "st":7, "sq":[15,22], "lo":[0,0], "mi":[2,5], "up":[1,2], "pr":[0,1]},
		## Lv9  tiles 5-7, 8 seed types 20-25, middle 3-6, upper 1-3, prosp 1-2
		{"t":[5,7], "st":8, "sq":[20,25], "lo":[0,0], "mi":[3,6], "up":[1,3], "pr":[1,2]},
		## Lv10 tiles 7-8, 9 seed types 25-50, lower 1-10, middle 1-5, upper 2-3, prosp 2-4
		{"t":[7,8], "st":9, "sq":[25,50], "lo":[1,10], "mi":[1,5], "up":[2,3], "pr":[2,4]},
	]
	var s: Dictionary = spec[clampi(chest_level, 0, 9)]

	## Pho tiles
	var tile_count := randi_range(int(s["t"][0]), int(s["t"][1]))
	rewards.append_array(_pick_tiles(pd, tile_count))

	## Seeds
	rewards.append_array(_pick_seeds(pd, int(s["st"]), int(s["sq"][0]), int(s["sq"][1])))

	## Gems
	var lo: Array = s["lo"]; var lo_n := randi_range(int(lo[0]), int(lo[1]))
	var mi: Array = s["mi"]; var mi_n := randi_range(int(mi[0]), int(mi[1]))
	var up: Array = s["up"]; var up_n := randi_range(int(up[0]), int(up[1]))
	if lo_n > 0: rewards.append_array(_pick_gems(pd, _GEM_LOWER,  lo_n))
	if mi_n > 0: rewards.append_array(_pick_gems(pd, _GEM_MIDDLE, mi_n))
	if up_n > 0: rewards.append_array(_pick_gems(pd, _GEM_UPPER,  up_n))

	## Prospectors (only if unlocked at pd.level 20+ and owned)
	var pr: Array = s["pr"]; var pr_n := randi_range(int(pr[0]), int(pr[1]))
	if pr_n > 0 and prospectors_eligible:
		var pt: String = str(pd.PROSPECTOR_GEM_ORDER[randi() % pd.PROSPECTOR_GEM_ORDER.size()]["gem_type"])
		rewards.append({"type": "prospector", "gem_type": pt, "quantity": pr_n})

	## WonderStone: the top (Lv.10, index 9) chest has a 50% chance to include
	## 1–20 WonderStones.
	if chest_level == 9 and randf() < 0.5:
		rewards.append({"type": "material", "item_id": "wonderstone", "quantity": randi_range(1, 20)})

	rewards.append_array(_chest_extras(pd, chest_level))

	return _cap_prospector_rewards(pd, _apply_chest_multiplier(pd, rewards))


## Random chest extras: recipes, fertilizer bags and WonderVessels. Each rolls
## on its own (recipes/fertilizer: 10% on a Lv.1 chest up to 50% on Lv.10;
## WonderVessels: flat VESSEL_CHEST_CHANCE), so a chest has some, all or none.
const VESSEL_CHEST_CHANCE := 0.10

static func _chest_extras(pd: Node, chest_level: int) -> Array:
	var cl := clampi(chest_level, 0, 9)
	var chance := 0.10 + 0.40 * float(cl) / 9.0
	var out: Array = []

	## Recipes: 1–3 random food recipes.
	if randf() < chance:
		var rids: Array = pd.recipe_ids()
		if not rids.is_empty():
			for i in randi_range(1, 3):
				out.append({"type": "item", "key": ItemKeyRegistry.item_key(rids[randi() % rids.size()]), "quantity": 1})

	## Fertilizer: 1–3 bags of a random kind; tier = chest pd.level (Lv.1 → tier 1).
	if randf() < chance:
		var kind := randi() % FertilizerData.KIND_IDS.size()
		var bag := FertilizerData.bag_id(kind, mini(cl + 1, FertilizerData.MAX_TIER))
		out.append({"type": "item", "key": ItemKeyRegistry.fertilizer_key(bag), "quantity": randi_range(1, 3)})

	## WonderVessels (never multiplied): flat 10% chance on every chest pd.level.
	## A Lv.N chest gives tiers 1..N, weighted toward the low tiers. Usually
	## 1 vessel, 2 only 10% of the time.
	if randf() < VESSEL_CHEST_CHANCE:
		var max_tier := cl + 1
		var n := 2 if randf() < 0.10 else 1
		for i in n:
			var total := max_tier * (max_tier + 1) / 2
			var roll := randi() % total
			var tier := 1
			for t in range(1, max_tier + 1):
				roll -= max_tier - t + 1
				if roll < 0:
					tier = t
					break
			out.append({"type": "item", "key": ItemKeyRegistry.vessel_key(tier), "quantity": 1})
	return out


## Prospectors need housing: a chest never gives more prospectors than you have
## free population for (rewards with no room are dropped).
static func _cap_prospector_rewards(pd: Node, rewards: Array) -> Array:
	if pd.get_node_or_null("/root/Population") == null:
		return rewards
	var room := Population.free_space()
	var out: Array = []
	for r in rewards:
		if r is Dictionary and str(r.get("type", "")) == "prospector":
			var q := mini(int(r.get("quantity", 1)), room)
			if q <= 0:
				continue
			room -= q
			r["quantity"] = q
		out.append(r)
	return out


## Chest reward multiplier: (pd.level + peak_level) / 2, never below 1.
static func get_chest_reward_multiplier(pd: Node) -> float:
	return maxf(1.0, (float(pd.level) + float(maxi(pd.peak_level, pd.level))) / 2.0)


## Flat bonus added to a chest's prospector quantity (NOT multiplied): +1 per
## CHEST_PROSPECTOR_BONUS_LEVEL_STEP levels of peak pd.level, capped at
## CHEST_PROSPECTOR_BONUS_MAX. With the defaults: Lv.20 = +1, 40 = +2, 60 = +3,
## 80 = +4, 100 = +5. Uses peak_level so prestige can't lower it.
const CHEST_PROSPECTOR_BONUS_LEVEL_STEP := 20
const CHEST_PROSPECTOR_BONUS_MAX := 5

static func get_chest_prospector_bonus(pd: Node) -> int:
	var lvl: int = maxi(pd.peak_level, pd.level)
	return clampi(lvl / CHEST_PROSPECTOR_BONUS_LEVEL_STEP, 0, CHEST_PROSPECTOR_BONUS_MAX)


## Rounds a scaled amount; the fractional part is resolved randomly so small
## quantities still average out to the exact multiplier.
static func _scale_amount(pd: Node, amount: int, mult: float) -> int:
	var scaled: float = float(amount) * mult
	var whole: int = int(floor(scaled))
	if randf() < scaled - float(whole):
		whole += 1
	return whole


## Total prestige levels bought across every upgrade track.
static func total_prestige_levels(pd: Node) -> int:
	var n := 0
	for id in pd.prestige_levels:
		n += maxi(0, int(pd.prestige_levels[id]))
	return n

## Chest prestige multipliers: pd.coins ×(1 + prestige levels). The item mult is
## no longer used by chests (items aren't scaled) but is kept for reference.
static func get_chest_prestige_coin_mult(pd: Node) -> float:
	return 1.0 + float(total_prestige_levels(pd))

static func get_chest_prestige_item_mult(pd: Node) -> float:
	return maxf(1.0, 1.0 + float(total_prestige_levels(pd)) / 2.0)


## Only pd.coins are multiplied: get_chest_reward_multiplier(pd) (pd.level) ×
## get_chest_prestige_coin_mult(pd) (1 + prestige levels unlocked). Every item
## reward (tiles, gems, seeds, saplings, resources, WonderStones, recipes,
## fertilizer, WonderVessels) keeps its base amount.
## Prospectors still get the flat get_chest_prospector_bonus(pd).
static func _apply_chest_multiplier(pd: Node, rewards: Array) -> Array:
	var coin_mult: float = get_chest_reward_multiplier(pd) * get_chest_prestige_coin_mult(pd)
	for r in rewards:
		if r is Dictionary and str(r.get("type", "")) == "coins":
			r["amount"] = int(round(float(r["amount"]) * coin_mult))
		elif r is Dictionary and str(r.get("type", "")) == "prospector":
			## Prospectors get a small ADDITIVE bonus (not a multiplier).
			r["quantity"] = int(r.get("quantity", 1)) + get_chest_prospector_bonus(pd)
	return rewards


## Legacy budget-based generator, used only for non-chest pd.level-up rewards
## (chest_level < 0). Kept exactly as it was so pd.level-up rewards are unaffected.
static func _generate_legacy_budget_rewards(pd: Node, budget: int) -> Array:
	var rewards: Array = []
	var pieces_awarded: int = 0
	var eligible: Array = [
		Piece.Type.SOLDIER, Piece.Type.SAIL, Piece.Type.WIND, Piece.Type.MAGE,
		Piece.Type.SHIELD, Piece.Type.TREE, Piece.Type.SLEEP, Piece.Type.DRUID,
		Piece.Type.CLERGY, Piece.Type.DOME,
	]
	var gem_types: Array = ["gold", "blue_stone", "pink_stone", "violet_stone", "black_pearl", "emerald", "ruby", "diamond"]
	var gem_values: Dictionary = {
		"gold": 50, "blue_stone": 75, "pink_stone": 75, "violet_stone": 100,
		"black_pearl": 150, "emerald": 200, "ruby": 300, "diamond": 500,
	}
	var base_coins: int = budget * 10
	var bonus_pct: float = randf_range(0.30, 0.50)
	var coin_reward := maxi(10000, int(base_coins * (1.0 + bonus_pct)))
	rewards.append({"type": "coins", "amount": coin_reward})
	var rolls := 0
	const MAX_REWARD_ROLLS := 200
	while budget >= 1 and rolls < MAX_REWARD_ROLLS:
		rolls += 1
		var roll := randi() % 100
		if roll < 25:
			if pieces_awarded >= 999:
				roll = 50 + (randi() % 50)
			else:
				var affordable: Array = []
				for pt in eligible:
					if pd.get_piece_price(pt) <= budget:
						affordable.append(pt)
				if affordable.is_empty():
					break
				var chosen: Piece.Type = affordable[randi() % affordable.size()] as Piece.Type
				rewards.append(chosen)
				budget -= pd.get_piece_price(chosen)
				pieces_awarded += 1
				continue
		if roll < 75:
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
			var unlocked_pts: Array = World.garden.unlocked_plant_types() if pd.get_node_or_null("/root/World") != null else range(9)
			var seed_type: int = int(unlocked_pts[randi() % unlocked_pts.size()])
			var seed_def: Dictionary = GardenData.PLANT_DEFS[seed_type]
			var seed_cost: int = maxi(int(seed_def["seed_cost"]), 1)
			var max_qty := mini(5, int(budget / seed_cost))
			if max_qty <= 0:
				break
			var qty := randi_range(1, max_qty)
			rewards.append({"seed_type": seed_type, "quantity": qty})
			budget -= seed_cost * qty
	return rewards


## Coin reward for a chest by its pd.level index (0-9, displayed as Lv.1-10).
##   Lv.5-7 (index 4-6): ~100k-300k, ramping up across the tier.
##   Lv.8-10 (index 7-9): ~500k-1m, ramping up across the tier.
## Low chests (index 0-3) don't use this — they keep the budget-based reward.
static func _coin_reward_for_chest_level(pd: Node, chest_level: int) -> int:
	match chest_level:
		4:  return randi_range(100_000, 160_000)   ## Lv.5
		5:  return randi_range(160_000, 230_000)   ## Lv.6
		6:  return randi_range(230_000, 300_000)   ## Lv.7
		7:  return randi_range(500_000, 660_000)   ## Lv.8
		8:  return randi_range(660_000, 830_000)   ## Lv.9
		_:  return randi_range(830_000, 1_000_000) ## Lv.10+


## Returns the max Pho tiles a chest of a given pd.level (0-9) can award.
## Matches the per-pd.level spec in _generate_level_rewards_from_budget.
static func get_chest_piece_cap(chest_level: int) -> int:
	## Max tiles per pd.level (0-9):  1,1,2,3,4,4,5,6,7,8
	var caps: Array[int] = [1, 1, 2, 3, 4, 4, 5, 6, 7, 8]
	return caps[clampi(chest_level, 0, caps.size() - 1)]


## Adds reward pieces directly to pd.inventory. Overflow converts to pd.coins (sell value).
## Also handles seed rewards, gemstone rewards, and coin rewards.
static func _add_reward_pieces(pd: Node, rewards: Array) -> void:
	var overflow_coins: int = 0
	for reward in rewards:
		if reward is Dictionary and reward.has("type") and reward["type"] == "coins":
			## Direct coin reward
			pd.coins += int(reward["amount"])
			continue
		if reward is Dictionary and reward.has("seed_type"):
			## Seed reward — seeds are UNCAPPED, add the full amount.
			if pd.get_node_or_null("/root/World") != null:
				World.garden.add_seeds(int(reward["seed_type"]), int(reward["quantity"]))
			continue
		if reward is Dictionary and reward.get("type", "") == "sapling":
			## Sapling reward — saplings are UNCAPPED, add the full amount.
			if pd.get_node_or_null("/root/World") != null:
				World.orchard.add_saplings(int(reward["tree_type"]), int(reward.get("quantity", 1)))
			continue
		if reward is Dictionary and reward.get("type", "") == "prospector":
			## Prospector reward (top-tier chest bonus) — granted for free.
			pd.add_prospectors(str(reward["gem_type"]), int(reward.get("quantity", 1)))
			continue
		if reward is Dictionary and reward.get("type", "") == "material":
			## Rare material (WonderStone) reward.
			if str(reward.get("item_id", "")) == "wonderstone":
				pd.add_wonderstone(int(reward.get("quantity", 1)), true)
			continue
		if reward is Dictionary and reward.get("type", "") == "resource":
			## Resource item reward (wood/ore/bar...).
			pd.add_item(str(reward.get("item_id", "")), int(reward.get("quantity", 1)), true)
			continue
		if reward is Dictionary and reward.get("type", "") == "item":
			## Item-key reward: recipe (item:), fertilizer bag, WonderVessel.
			pd.market_add_owned(str(reward.get("key", "")), int(reward.get("quantity", 1)))
			continue
		if reward is Dictionary and reward.has("gem_type"):
			## Gemstone reward — route through add_gemstones so MissionBoard is notified
			pd.add_gemstones(str(reward["gem_type"]), maxi(1, int(reward.get("quantity", 1))))
			continue
		## Piece reward (raw Piece.Type enum value)
		var piece_type = reward
		if pd.inventory.size() >= pd.MAX_INVENTORY:
			## Convert to pd.coins at sell value (half buy price)
			overflow_coins += pd.get_piece_price(piece_type as Piece.Type) / 2
			continue
		var def := PieceRegistry.get_def(piece_type as Piece.Type)
		var dir := int(PieceDefinition.Direction.NONE)
		if def:
			dir = int(def.effect_direction)
		pd.inventory.append({"type": int(piece_type), "direction": dir})
	if overflow_coins > 0:
		pd.coins += overflow_coins
	pd.save_data()

