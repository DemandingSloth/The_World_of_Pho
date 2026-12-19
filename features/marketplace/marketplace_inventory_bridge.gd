class_name MarketplaceInventoryBridge
extends RefCounted
## Extracted marketplace inventory bridge helpers from PlayerData.

## ── Marketplace pd.inventory bridge (by canonical item-key) ────────
## Used by the online marketplace to count/remove/add items uniformly across all
## stores (gems, resources, crops, fruit, tiles, pd.tools, diamond ring), keyed by
## the ItemKeyRegistry canonical string (e.g. "gem:diamond", "tile:pawn").

## How many of a canonical item-key the player currently owns locally.
static func market_count_owned(pd: Node, item_key: String) -> int:
	var parts := ItemKeyRegistry.split_key(item_key)
	var cat: String = parts[0]
	var id: String = parts[1]
	match cat:
		"gem":      return pd.get_gem_count(id)
		"resource": return pd.get_item_count(id)
		"crop":     return pd.get_crop_count(id)
		"fruit":    return pd.get_fruit_count(id)
		"item":
			if pd.is_recipe_id(id):
				return pd.get_recipe_count(id)
			return pd.get_jewelry_count(id) if pd.is_jewelry_id(id) else 0
		"tile":
			var pt := _piece_type_from_key_id(pd, id)
			return pd.count_in_inventory(pt) if pt != -1 else 0
		"tool":
			var tid := _tool_id_from_key_id(pd, id)
			return pd.get_tool_count(tid) if tid != -1 else 0
		"seed":
			var pt := _plant_type_from_key_id(pd, id)
			if pt != -1 and pd.get_node_or_null("/root/World") != null:
				return World.garden.get_seed_count(pt)
			return 0
		"polished":
			return pd.get_polished_gem_count(id)
		"present":
			return pd.get_present_count(int(id)) if id.is_valid_int() else 0
		"sapling":
			var tt := _tree_type_from_key_id(pd, id)
			if tt != -1 and pd.get_node_or_null("/root/World") != null:
				return World.orchard.get_sapling_count(tt)
			return 0
		"material":
			return pd.wonderstone_count if id == "wonderstone" else 0
		"vessel":
			return pd.get_vessel_count(int(id)) if id.is_valid_int() else 0
		"fertilizer":
			return pd.get_fertilizer_count(id)
		"ttool":
			return int(pd.tiered_tools.get(id, 0))
		"bouquet":
			return int(pd.bouquets.get(id, 0))
		"vase":
			return int(pd.vases.get(int(id), 0)) if id.is_valid_int() else 0
		"house":
			## Only EMPTY houses count as tradeable stock (see Population).
			if pd.get_node_or_null("/root/Population") != null:
				return Population.sellable_houses(Population.tier_from_id(id))
			return 0
	return 0

## Remaining LOCAL storage space for an item key, or -1 if the category is
## uncapped (gems, resources, crops, fruit, polished, pd.tools, presents, diamond
## ring, AND seeds/saplings). Only Pho tiles are capped — they share the
## pd.inventory slot pool (MAX_INVENTORY). The online marketplace (buy clamp +
## escrow claim) uses this so a capped store can't be overfilled.
static func market_storage_space_for(pd: Node, item_key: String) -> int:
	match ItemKeyRegistry.category_of(item_key):
		"tile":
			return maxi(pd.MAX_INVENTORY - pd.get_inventory_size(), 0)
		## Seeds and saplings are UNCAPPED now — treat as unlimited (-1) so the
		## online market buy-clamp and escrow claim never gate them. (Tiles above
		## remain capped by MAX_INVENTORY.)
		_:
			return -1  ## uncapped

## Removes `qty` of a canonical item-key from local pd.inventory (no coins/XP).
## Returns true if the full amount was removed. Called ONLY after the server
## confirms the listing (server-authoritative escrow).
static func market_remove_owned(pd: Node, item_key: String, qty: int) -> bool:
	if qty <= 0:
		return false
	## Safety net: never let a non-tradeable item (e.g. the unique Tractor) leave
	## pd.inventory into a listing, even if a bad/old client requests it.
	if not ItemKeyRegistry.is_tradeable(item_key):
		return false
	if market_count_owned(pd, item_key) < qty:
		return false
	var parts := ItemKeyRegistry.split_key(item_key)
	var cat: String = parts[0]
	var id: String = parts[1]
	match cat:
		"gem":
			pd.gemstones[id] = pd.get_gem_count(id) - qty
			if pd.gemstones[id] <= 0:
				pd.gemstones.erase(id)
		"resource", "fruit":
			pd.fruits[id] = pd.fruits.get(id, 0) - qty
			if pd.fruits[id] <= 0:
				pd.fruits.erase(id)
		"crop":
			pd.crops[id] = pd.crops.get(id, 0) - qty
			if pd.crops[id] <= 0:
				pd.crops.erase(id)
		"item":
			## Food pd.recipes route to their own store; jewelry (incl. diamond_ring
			## legacy counter) otherwise. remove_* save + emit internally.
			if pd.is_recipe_id(id):
				if not pd.remove_recipe(id, qty):
					return false
			elif pd.is_jewelry_id(id):
				if not pd.remove_jewelry(id, qty):
					return false
			else:
				return false
		"tile":
			var pt := _piece_type_from_key_id(pd, id)
			if pt == -1:
				return false
			_market_remove_tiles(pd, pt, qty)
		"tool":
			var tid := _tool_id_from_key_id(pd, id)
			if tid == -1:
				return false
			pd.tools[tid] = pd.get_tool_count(tid) - qty
			if pd.tools[tid] <= 0:
				pd.tools.erase(tid)
		"seed":
			var pt := _plant_type_from_key_id(pd, id)
			if pt == -1 or pd.get_node_or_null("/root/World") == null:
				return false
			## add_seeds with a negative amount removes + clamps + saves.
			World.garden.add_seeds(pt, -qty)
		"polished":
			pd.polished_gems[id] = pd.get_polished_gem_count(id) - qty
			if pd.polished_gems[id] <= 0:
				pd.polished_gems.erase(id)
		"present":
			if not id.is_valid_int():
				return false
			var pid: String = pd.present_id(int(id))
			pd.fruits[pid] = int(pd.fruits.get(pid, 0)) - qty
			if pd.fruits[pid] <= 0:
				pd.fruits.erase(pid)
		"sapling":
			var tt := _tree_type_from_key_id(pd, id)
			if tt == -1 or pd.get_node_or_null("/root/World") == null:
				return false
			## Payout-free removal (coins/XP are NOT credited for listing).
			World.orchard.remove_saplings(tt, qty)
		"material":
			if id != "wonderstone" or pd.wonderstone_count < qty:
				return false
			pd.wonderstone_count -= qty
		"vessel":
			if not id.is_valid_int() or pd.get_vessel_count(int(id)) < qty:
				return false
			var vt := int(id)
			pd.wonder_vessels[vt] = pd.get_vessel_count(vt) - qty
			if pd.wonder_vessels[vt] <= 0:
				pd.wonder_vessels.erase(vt)
		"fertilizer":
			if pd.get_fertilizer_count(id) < qty:
				return false
			pd.fertilizer_bags[id] = pd.get_fertilizer_count(id) - qty
			if int(pd.fertilizer_bags[id]) <= 0:
				pd.fertilizer_bags.erase(id)
		"ttool":
			var tth := int(pd.tiered_tools.get(id, 0))
			if tth < qty:
				return false
			if tth - qty <= 0:
				pd.tiered_tools.erase(id)
			else:
				pd.tiered_tools[id] = tth - qty
		"bouquet":
			var bh := int(pd.bouquets.get(id, 0))
			if bh < qty:
				return false
			if bh - qty <= 0:
				pd.bouquets.erase(id)
			else:
				pd.bouquets[id] = bh - qty
		"vase":
			if not id.is_valid_int():
				return false
			var vh := int(pd.vases.get(int(id), 0))
			if vh < qty:
				return false
			if vh - qty <= 0:
				pd.vases.erase(int(id))
			else:
				pd.vases[int(id)] = vh - qty
		"house":
			## Houses save in Population's own file (saves + emits there).
			if pd.get_node_or_null("/root/Population") == null:
				return false
			if not Population.remove_houses(Population.tier_from_id(id), qty):
				return false
		_:
			return false
	pd.save_data()
	pd.data_changed.emit()
	return true

## Adds `qty` of a canonical item-key to local pd.inventory (no coins/XP). Used when
## claiming purchased/returned items out of server escrow into the local save.
## Pass defer=true to skip pd.save_data() + pd.data_changed.emit() during bulk
## operations; call flush_bulk_adds() once when done.
static func market_add_owned(pd: Node, item_key: String, qty: int, defer: bool = false) -> bool:
	if qty <= 0:
		return false
	## Safety net: refuse to add a non-tradeable/unique item (e.g. a second
	## Tractor). Should be unreachable now that listing is guarded, but protects
	## buyers if a bad legacy listing is claimed.
	if not ItemKeyRegistry.is_tradeable(item_key):
		return false
	var parts := ItemKeyRegistry.split_key(item_key)
	var cat: String = parts[0]
	var id: String = parts[1]
	match cat:
		"gem":
			pd.gemstones[id] = pd.get_gem_count(id) + qty
		"resource", "fruit":
			pd.fruits[id] = pd.fruits.get(id, 0) + qty
		"crop":
			pd.crops[id] = pd.crops.get(id, 0) + qty
		"item":
			## Food pd.recipes -> pd.recipes store; jewelry -> jewelry dict (diamond_ring
			## keeps its legacy counter).
			if pd.is_recipe_id(id):
				pd.recipes[id] = int(pd.recipes.get(id, 0)) + qty
			elif pd.is_jewelry_id(id):
				if id == "diamond_ring":
					pd.diamond_ring_count += qty
				else:
					pd.jewelry[id] = int(pd.jewelry.get(id, 0)) + qty
			else:
				return false
		"tile":
			var pt := _piece_type_from_key_id(pd, id)
			if pt == -1:
				return false
			for i in range(qty):
				pd.inventory.append({"type": int(pt), "direction": 0})
		"tool":
			var tid := _tool_id_from_key_id(pd, id)
			if tid == -1:
				return false
			pd.tools[tid] = pd.get_tool_count(tid) + qty
		"seed":
			var pt := _plant_type_from_key_id(pd, id)
			if pt == -1 or pd.get_node_or_null("/root/World") == null:
				return false
			World.garden.add_seeds(pt, qty)
		"polished":
			pd.polished_gems[id] = pd.get_polished_gem_count(id) + qty
		"present":
			if not id.is_valid_int():
				return false
			## Buying/claiming a present variant adds it directly — this does NOT
			## touch present_variant (that's only your Conifer's produced type).
			var pid: String = pd.present_id(int(id))
			pd.fruits[pid] = int(pd.fruits.get(pid, 0)) + qty
			## Achievement: holding all 8 present variants at once.
			if pd.get_node_or_null("/root/Achievements") != null:
				Achievements.record_presents_checked()
		"sapling":
			var tt := _tree_type_from_key_id(pd, id)
			if tt == -1 or pd.get_node_or_null("/root/World") == null:
				return false
			World.orchard.add_saplings(tt, qty)
		"material":
			if id != "wonderstone":
				return false
			pd.wonderstone_count += qty
		"vessel":
			if not id.is_valid_int():
				return false
			var vt := int(id)
			pd.wonder_vessels[vt] = pd.get_vessel_count(vt) + qty
		"fertilizer":
			if not FertilizerData.is_valid_id(id):
				return false
			pd.fertilizer_bags[id] = pd.get_fertilizer_count(id) + qty
		"ttool":
			if not TieredTools.is_valid_id(id):
				return false
			pd.tiered_tools[id] = int(pd.tiered_tools.get(id, 0)) + qty
		"bouquet":
			if not Bouquets.is_valid_id(id):
				return false
			pd.bouquets[id] = int(pd.bouquets.get(id, 0)) + qty
		"vase":
			if not Bouquets.is_valid_vase_id(id):
				return false
			pd.vases[int(id)] = int(pd.vases.get(int(id), 0)) + qty
		"house":
			if pd.get_node_or_null("/root/Population") == null:
				return false
			if not Population.add_houses(Population.tier_from_id(id), qty):
				return false
		_:
			return false
	if not defer:
		pd.save_data()
		pd.data_changed.emit()
	return true

## Removes `count` tiles of a piece type from the pd.inventory array (no payout).
## Single O(n) filtered rebuild rather than repeated remove_at().
static func _market_remove_tiles(pd: Node, piece_type: int, count: int) -> void:
	var new_inventory: Array = []
	var removed := 0
	for item in pd.inventory:
		if removed < count and int(item.get("type", -1)) == int(piece_type):
			removed += 1
			continue
		new_inventory.append(item)
	pd.inventory = new_inventory

## Maps a tile key id (Piece.Type name, lowercased) back to the enum int, or -1.
static func _piece_type_from_key_id(pd: Node, name: String) -> int:
	var names := Piece.Type.keys()
	for i in range(names.size()):
		if str(names[i]).to_lower() == name:
			return i
	return -1

## Maps a tool key slug back to the TOOL_DEFS int id, or -1.
static func _tool_id_from_key_id(pd: Node, slug: String) -> int:
	for tid in ItemKeyRegistry.TOOL_SLUGS:
		if str(ItemKeyRegistry.TOOL_SLUGS[tid]) == slug:
			return int(tid)
	return -1

## Maps a seed key id (GardenData.PlantType name, lowercased) back to the enum
## int, or -1. Seeds live in the Garden autoload, not PlayerData.
static func _plant_type_from_key_id(pd: Node, name: String) -> int:
	if pd.get_node_or_null("/root/World") == null:
		return -1
	var names = World.garden.PlantType.keys()
	for i in range(names.size()):
		if str(names[i]).to_lower() == name:
			return i
	return -1

## Maps a sapling key id (Orchard TREE_DEFS stable id, e.g. "plum") back to the
## TreeType int (index into TREE_DEFS), or -1. Saplings live in Orchard.
static func _tree_type_from_key_id(pd: Node, tree_id: String) -> int:
	if pd.get_node_or_null("/root/World") == null:
		return -1
	for i in range(World.orchard.TREE_DEFS.size()):
		if str(World.orchard.TREE_DEFS[i].get("id", "")) == tree_id:
			return i
	return -1
