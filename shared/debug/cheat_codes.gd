class_name CheatCodes
extends RefCounted
## Central registry and redemption logic for local QA/debug codes and
## Supabase-backed unique/giveaway promo codes.
##
## Player-facing giveaway codes live in Supabase (`public.promo_codes`) and are
## redeemed via `redeem_async()`. Only internal QA/debug utilities remain here.

const _BUSINESS_FILL_CODES: Dictionary = {
	"SlothsFlowerFill": ["flower", "crop:sunflower"],
	"SlothsFarmerFill": ["farmer", "crop:beans"],
	"SlothsSmoothieFill": ["smoothie", "crop:grapes"],
	"SlothsLemonaidFill": ["lemonaid", "fruit:lemon"],
	"SlothsMinersFill": ["miners", "tool:shovel"],
	"SlothsJewelersFill": ["jewelers", "polished:blue_stone"],
	"SlothsLuckyFill": ["lucky", "polished:emerald"],
	"SlothsBlackPearlFill": ["blackpearl", "polished:black_pearl"],
	"SlothsValentineFill": ["valentine", "polished:pink_stone"],
	"SlothsCarpenterFill": ["carpenter", "resource:stick"],
	"SlothsCarlFill": ["carl", "resource:timber"],
	"SlothsBankFill": ["bank", "resource:gold_ingot"],
}


## ── Local QA / Debug Registry ────────────────────────────────────────────────

static func _register(registry: Dictionary, code: String, category: String, description: String, repeatable: bool, action: Callable, enabled: bool = true) -> void:
	registry[code.to_lower()] = {
		"code": code,
		"category": category,
		"description": description,
		"repeatable": repeatable,
		"enabled": enabled,
		"action": action,
	}


## Builds the local QA/debug code registry bound to the given PlayerData instance.
## Keyed by lowercase code for case-insensitive lookup.
static func build_registry(pd) -> Dictionary:
	var reg: Dictionary = {}

	_register(reg, "SlothXpRollback", "qa", "Removes 10T XP (Steady Learner fix)", false, func(): pd._rollback_xp(10_000_000_000_000))
	_register(reg, "SlothsFreshStart", "qa", "Resets redeemed cheat codes", false, func(): CheatCodeActions.sloths_fresh_start(pd))

	# Money Gun alpha cheats (server-authoritative; repeatable)
	_register(reg, "SlothPrintsMoney", "debug", "Grants the Money Gun", true, func(): pd._cheat_grant_money_gun())
	_register(reg, "SlothMakeItRain", "debug", "Grants 10 Benjamins", true, func(): pd._cheat_grant_benjamins(10))

	# Debug / QA utilities (repeatable)
	_register(reg, "SlothPingMarket", "debug", "Pings Supabase marketplace backend", true, func(): CheatCodeActions.debug_ping_marketplace(pd))
	_register(reg, "SlothRegisterMarket", "debug", "Registers/fetches marketplace account", true, func(): CheatCodeActions.debug_register_marketplace(pd))
	_register(reg, "SlothListTest", "debug", "Lists 1 Iron Bar at 100 tokens", true, func(): CheatCodeActions.debug_list_test(pd))
	_register(reg, "FreeNameChange", "qa", "Next online name change is free", true, func(): CheatCodeActions.grant_free_name_change(pd))
	_register(reg, "SlothValentine", "qa", "Shows a random Valentine's Valor banner", true, func(): CheatCodeActions.debug_valentine_message(pd))
	_register(reg, "SlothsAgedOrchard", "qa", "Replaces orchard with ~6-month-old trees", true, func(): pd._cheat_generate_aged_orchard())
	_register(reg, "SlothsXp14to25", "qa", "Grants XP from level 14 to 25", true, func(): pd._cheat_grant_level_span_xp(14, 25))
	_register(reg, "SlothsPlayTokens", "qa", "Grants +5 Lucky Play Tokens (admin)", true, func(): pd._cheat_grant_play_tokens(5))

	# Business fill codes (one-time per save; 50,000 of an accepted item)
	if pd.has_method("_cheat_fill_shop"):
		for code in _BUSINESS_FILL_CODES:
			var pair: Array = _BUSINESS_FILL_CODES[code]
			var shop_id: String = pair[0]
			var item_key: String = pair[1]
			_register(reg, code, "business", "Grants 50,000 %s for %s" % [item_key, shop_id], false, pd._cheat_fill_shop.bind(shop_id, item_key))
		_register(reg, "SlothsSeedFill", "business", "Grants 50,000 bean seeds for seed shop", false, func(): pd._cheat_fill_shop("seed", ItemKeyRegistry.seed_key(0)))

	return reg


static func _log_debug(pd, message: String, data: Dictionary = {}, severity: String = "info") -> void:
	if pd != null and pd.has_node("/root/DebugRecorder"):
		pd.get_node("/root/DebugRecorder").record_event("action", message, data, severity)


## Attempts synchronous redemption against the local QA/debug registry.
## Returns "" on success, or an error message string on failure.
static func redeem(pd, raw_code: String) -> String:
	var key := raw_code.strip_edges().to_lower()
	if key.is_empty():
		_log_debug(pd, "Cheat code rejected: empty input", {}, "warn")
		return "Invalid code."
	var reg := build_registry(pd)
	if not reg.has(key):
		_log_debug(pd, "Cheat code rejected: '%s' (not found)" % raw_code.strip_edges(), {"code": raw_code.strip_edges()}, "warn")
		return "Invalid code."
	var entry: Dictionary = reg[key]
	if not bool(entry.get("enabled", true)):
		_log_debug(pd, "Cheat code rejected: '%s' (disabled)" % raw_code.strip_edges(), {"code": raw_code.strip_edges()}, "warn")
		return "Code is currently disabled."
	var canonical_code: String = entry["code"]
	if bool(entry.get("repeatable", false)):
		var repeat_fn: Callable = entry["action"]
		repeat_fn.call()
		_log_debug(pd, "Cheat code redeemed: '%s'" % canonical_code, {"code": canonical_code})
		return ""
	if canonical_code in pd.redeemed_codes:
		_log_debug(pd, "Cheat code rejected: '%s' (already redeemed)" % canonical_code, {"code": canonical_code}, "warn")
		return "Code already redeemed."
	var reward_fn: Callable = entry["action"]
	reward_fn.call()
	pd.redeemed_codes.append(canonical_code)
	pd.save_data()
	_log_debug(pd, "Cheat code redeemed: '%s'" % canonical_code, {"code": canonical_code})
	return ""


static var _flushing: bool = false


## Attempts local QA/debug redemption first; if not found locally, queries
## Supabase's `redeem_promo_code` RPC for server-backed unique/giveaway codes.
## When offline or unreachable, queues the code in `pd.pending_promo_codes`
## so it redeems automatically once online.
## Returns {"ok": bool, "message": String, "queued": bool (optional)}.
static func redeem_async(pd, raw_code: String) -> Dictionary:
	var trimmed := raw_code.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "message": "Invalid code."}

	var local_reg := build_registry(pd)
	if local_reg.has(trimmed.to_lower()):
		var err := redeem(pd, trimmed)
		if err == "":
			return {"ok": true, "message": "✅ Code redeemed!"}
		return {"ok": false, "message": err}

	var supa: Node = pd.get_node_or_null("/root/SupabaseClient")
	if supa == null or not supa.is_configured():
		_log_debug(pd, "Promo/cheat code rejected: '%s' (not found)" % trimmed, {"code": trimmed}, "warn")
		return {"ok": false, "message": "Invalid code."}

	if not supa.is_online():
		_enqueue_pending(pd, trimmed)
		_log_debug(pd, "Promo code queued offline: '%s'" % trimmed, {"code": trimmed})
		return {"ok": true, "queued": true, "message": "⏳ Offline — code queued and will redeem automatically when online."}

	var res: Dictionary = await _call_redeem_rpc(pd, supa, trimmed)
	if not res.get("ok", false):
		_enqueue_pending(pd, trimmed)
		_log_debug(pd, "Promo code queued (RPC unreachable): '%s'" % trimmed, {"code": trimmed}, "warn")
		return {"ok": true, "queued": true, "message": "⏳ Offline — code queued and will redeem automatically when online."}

	var data = res.get("data", {})
	if not (data is Dictionary) or not bool(data.get("ok", false)):
		var err_msg := str(data.get("error", "Invalid code.")) if data is Dictionary else "Invalid code."
		_log_debug(pd, "Promo/cheat code rejected: '%s' (%s)" % [trimmed, err_msg], {"code": trimmed, "error": err_msg}, "warn")
		return {"ok": false, "message": err_msg}

	var reward_type := str(data.get("reward_type", ""))
	var raw_payload = data.get("reward_payload", {})
	var payload: Dictionary = raw_payload if raw_payload is Dictionary else {}
	if not _apply_promo_reward(pd, reward_type, payload):
		_log_debug(pd, "Promo code reward unsupported: '%s' (%s)" % [trimmed, reward_type], {"code": trimmed, "reward_type": reward_type}, "error")
		return {"ok": false, "message": "Reward type '%s' requires a newer game version." % reward_type}

	var label := str(data.get("label", "")).strip_edges()
	var msg := "✅ %s" % label if label != "" else "✅ Code redeemed!"
	_log_debug(pd, "Promo code redeemed: '%s'" % trimmed, {"code": trimmed, "reward_type": reward_type})
	return {"ok": true, "message": msg}


## Flushes any queued offline promo codes once Supabase is reachable.
static func flush_pending(pd) -> void:
	if _flushing or pd.pending_promo_codes.is_empty():
		return
	var supa: Node = pd.get_node_or_null("/root/SupabaseClient")
	if supa == null or not supa.is_configured():
		return

	_flushing = true
	var snapshot: Array[String] = pd.pending_promo_codes.duplicate()
	var notif: Node = pd.get_node_or_null("/root/GameNotification")

	for code in snapshot:
		var res: Dictionary = await _call_redeem_rpc(pd, supa, code)
		if not res.get("ok", false):
			break  # Still offline; keep remaining codes queued.

		pd.pending_promo_codes.erase(code)
		pd.save_data()

		var data = res.get("data", {})
		if data is Dictionary and bool(data.get("ok", false)):
			var reward_type := str(data.get("reward_type", ""))
			var raw_payload = data.get("reward_payload", {})
			var payload: Dictionary = raw_payload if raw_payload is Dictionary else {}
			if _apply_promo_reward(pd, reward_type, payload):
				var label := str(data.get("label", "")).strip_edges()
				if notif != null:
					notif.show_message("Code Redeemed ✅", label if label != "" else code)
			elif notif != null:
				notif.show_message("Code Update Needed", "%s requires a newer game version." % code)
		elif notif != null:
			var err_msg := str(data.get("error", "Invalid code.")) if data is Dictionary else "Invalid code."
			notif.show_message("Code Not Valid ❌", "%s — %s" % [code, err_msg])

	_flushing = false


static func _enqueue_pending(pd, raw_code: String) -> void:
	var norm := raw_code.strip_edges().to_upper()
	if norm == "" or norm in pd.pending_promo_codes:
		return
	pd.pending_promo_codes.append(norm)
	pd.save_data()


static func _call_redeem_rpc(pd, supa: Node, code: String) -> Dictionary:
	var redeemer_id := ""
	var username := str(pd.player_name)
	var market: Node = pd.get_node_or_null("/root/MarketplaceAccount")
	if market != null and str(market.account_id) != "":
		redeemer_id = str(market.account_id)
		if str(market.username) != "":
			username = str(market.username)
	else:
		redeemer_id = OS.get_unique_id()
		if redeemer_id == "":
			redeemer_id = "player:%s" % pd.player_name

	return await supa.request_json(
		"POST",
		"/rest/v1/rpc/redeem_promo_code",
		{
			"p_code": code,
			"p_redeemer_id": redeemer_id,
			"p_username": username,
		}
	)


## Applies a server-returned promo reward to `pd`. Returns false if `reward_type`
## is unrecognized.
static func _apply_promo_reward(pd, reward_type: String, payload: Dictionary) -> bool:
	match reward_type:
		"coins":
			CheatCodeActions.grant_cash(pd, int(payload.get("amount", 0)))
		"shovels":
			pd._grant_shovels(int(payload.get("qty", 1)))
		"tool":
			pd.add_tool(int(payload.get("tool_id", 0)), int(payload.get("qty", 1)))
		"starter_pack":
			pd._grant_starter_pack()
		"seeds":
			pd._grant_seeds(int(payload.get("plant_type", 0)), int(payload.get("qty", 256)))
		"saplings":
			pd._grant_saplings(int(payload.get("tree_type", 0)), int(payload.get("qty", 10)))
		"all_saplings":
			pd._grant_all_saplings(int(payload.get("qty", 10)))
		"items":
			var item_ids: Array = payload.get("item_ids", [])
			pd._grant_items(item_ids, int(payload.get("qty", 10)))
		"jewelry":
			var j_ids: Array = pd.jewelry_ids() if bool(payload.get("all", false)) else payload.get("item_ids", [])
			pd._grant_jewelry(j_ids, int(payload.get("qty", 1)))
		"recipes":
			var r_ids: Array = pd.recipe_ids() if bool(payload.get("all", false)) else payload.get("recipe_ids", [])
			var r_qty: int = int(payload.get("qty", 10))
			for r_id in r_ids:
				pd.add_recipe(str(r_id), r_qty)
		"wonderstone":
			pd._grant_wonderstone(int(payload.get("qty", 20)))
		"vessel":
			pd._grant_vessel(int(payload.get("tier", 1)))
		"vessel_set":
			pd._grant_vessel_set()
		"present":
			pd.add_present(int(payload.get("qty", 1)))
		_:
			return false
	return true
