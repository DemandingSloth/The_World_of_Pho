class_name CheatCodeActions
extends RefCounted
## Extracted cheat code & debug action helpers from PlayerData.

const CHEAT_SHOP_FILL_QTY: int = 50_000


static func debug_list_test(pd: Node) -> void:
	if pd.get_node_or_null("/root/MarketplaceAccount") == null:
		return
	_run_list_test(pd)


static func _run_list_test(pd: Node) -> void:
	var before: int = pd.market_count_owned("resource:iron_bar")
	if before < 1:
		if pd.get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("List test", "No Iron Bars — use IronStack first.")
		return
	var res: Dictionary = await MarketplaceAccount.list_and_deduct("resource:iron_bar", 1, 100, 3)
	if pd.get_node_or_null("/root/GameNotification") == null:
		return
	if res.get("ok", false):
		var after: int = pd.market_count_owned("resource:iron_bar")
		GameNotification.show_message("Listed ✅", "Iron Bar listed. Local: %d → %d" % [before, after])
	else:
		GameNotification.show_message("List failed ❌", str(res.get("error", "unknown")))


static func debug_register_marketplace(pd: Node) -> void:
	if pd.get_node_or_null("/root/MarketplaceAccount") == null:
		if pd.get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("Marketplace", "MarketplaceAccount autoload not found.")
		return
	_run_marketplace_register(pd)


static func _run_marketplace_register(pd: Node) -> void:
	var res: Dictionary = await MarketplaceAccount.register_with_name(pd.player_name)
	if res.get("ok", false) and MarketplaceAccount.username != "" \
			and MarketplaceAccount.username != pd.player_name:
		pd.adopt_online_name(MarketplaceAccount.username)
	if pd.get_node_or_null("/root/GameNotification") == null:
		return
	if res.get("ok", false):
		if bool(res.get("created", false)):
			GameNotification.show_message("Marketplace ✅", "Account created: %s" % MarketplaceAccount.username)
		else:
			GameNotification.show_message("Marketplace ✅", "Signed in as %s (%s tokens)" % [
				MarketplaceAccount.username, pd.format_number(MarketplaceAccount.token_balance)])
	else:
		GameNotification.show_message("Marketplace ❌", str(res.get("error", "Registration failed")))


static func debug_valentine_message(pd: Node) -> void:
	if pd.get_node_or_null("/root/GameNotification") == null:
		return
	var msg: String = "You are exactly where you belong, moving through life with a grace all your own."
	if pd.get_node_or_null("/root/BusinessDistrict") != null \
			and not BusinessDistrict.VALENTINE_MESSAGES.is_empty():
		var pool: Array = BusinessDistrict.VALENTINE_MESSAGES
		msg = str(pool[randi() % pool.size()])
	GameNotification.show_message("💚 The Valentine's Valor", msg)


static func grant_free_name_change(pd: Node) -> void:
	if pd.get_node_or_null("/root/MarketplaceAccount") != null:
		MarketplaceAccount.free_name_change = true
	if pd.get_node_or_null("/root/GameNotification") != null:
		GameNotification.show_message("Free Name Change",
			"Your next name change is free. Open Settings → Change Name.")


static func debug_ping_marketplace(pd: Node) -> void:
	if pd.get_node_or_null("/root/SupabaseClient") == null:
		if pd.get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("Marketplace", "SupabaseClient autoload not found.")
		return
	if not SupabaseClient.is_configured():
		if pd.get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("Marketplace not configured", SupabaseClient.debug_status())
		return
	_run_marketplace_ping(pd)


static func _run_marketplace_ping(pd: Node) -> void:
	var res: Dictionary = await SupabaseClient.ping()
	if pd.get_node_or_null("/root/GameNotification") == null:
		return
	if res.get("ok", false):
		GameNotification.show_message("Marketplace ✅", "Connected to Supabase (status %d)." % int(res.get("status", 0)))
	else:
		GameNotification.show_message("Marketplace ❌", str(res.get("error", "Unknown error")))


static func sloths_fresh_start(pd: Node) -> String:
	pd.redeemed_codes = [] as Array[String]
	pd.save_data()
	return "Codes Reset."


static func redeem_cash_stash(pd: Node, code: String, amount: int) -> int:
	if code != "SlothsCashStash":
		return -1
	if pd.cash_stash_lifetime_granted >= pd.CASH_STASH_LIFETIME_CAP:
		return -1
	if amount < 1 or amount > 5_000_000:
		return -1
	var actual: int = mini(amount, pd.CASH_STASH_LIFETIME_CAP - pd.cash_stash_lifetime_granted)
	pd.cash_stash_lifetime_granted += actual
	grant_cash(pd, actual)
	pd.save_data()
	return actual


static func grant_cash(pd: Node, amount: int) -> void:
	var rewards: Array = []
	pd.coins += amount
	rewards.append({"type": "coins", "amount": amount})
	pd.save_data()
	pd.data_changed.emit()
	ChestPopup.enqueue(pd.get_tree(), 5, rewards, "Fat Stacks of Cash", "Spend Wisely")


static func to_dict(pd: Node) -> Dictionary:
	return {
		"redeemed_codes": pd.redeemed_codes,
		"pending_promo_codes": pd.pending_promo_codes,
		"cash_stash_lifetime_granted": pd.cash_stash_lifetime_granted,
	}


static func from_dict(pd: Node, data: Dictionary) -> void:
	var loaded_codes = data.get("redeemed_codes", [])
	pd.redeemed_codes = [] as Array[String]
	if loaded_codes is Array:
		for c in loaded_codes:
			pd.redeemed_codes.append(str(c))
	var loaded_pending = data.get("pending_promo_codes", [])
	pd.pending_promo_codes = [] as Array[String]
	if loaded_pending is Array:
		for c in loaded_pending:
			pd.pending_promo_codes.append(str(c))
	pd.cash_stash_lifetime_granted = int(data.get("cash_stash_lifetime_granted", 0))
