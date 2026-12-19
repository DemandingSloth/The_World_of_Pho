class_name ClamMarket
extends RefCounted
## The Black Pearl extra: the Clam Market (migration 122, server-authoritative).
##
## Invest marketplace tokens in five stocks that track how much of something
## exists in the whole game. Dividends are paid for each calendar month (UTC)
## and credited on your next visit on/after the 1st:
##     (time-weighted share of the month) × base rate × index
## base rate by Black Pearl level: 1% (L1) / 1.5% (L5) / 2% (L10) / 3% (L15).
## Stocks unlock for buying at L1 (Tokens, Benjamins), L5 (Horses, Market
## Inventory) and L10 (Guild Stockpile).
## index = the stock's count at month end ÷ its count when you bought in
## (clamped 0.5–2.0). Withdraw any time for exactly what you put in.
## Investing needs Black Pearl Level 1+ and the shop slotted (or maxed).
## Total invested by everyone unlocks global bonuses to horse cup prizes and
## Benjamin printing (1B +10%, 5B +20%, 25B +35%, 100B +50%).

const SHOP_ID := "blackpearl"
const STOCKS: Array[String] = ["tokens", "benjamins", "horses", "market", "stockpile"]
const STOCK_NAMES := {
	"tokens": "🎟 Tokens",
	"benjamins": "💵 Benjamins",
	"horses": "🐴 Horses",
	"market": "🛒 Market Inventory",
	"stockpile": "📦 Guild Stockpile",
}
const STOCK_DESC := {
	"tokens": "Every marketplace token in the game (wallets, bank, guild banks, invested).",
	"benjamins": "Every Benjamin in player wallets. Rushes spend them down.",
	"horses": "Every active horse. Retiring to the pasture lowers it.",
	"market": "Every item listed on the Online Market or held waiting to be claimed.",
	"stockpile": "Every item in every guild stockpile.",
}
const THRESHOLDS: Array[int] = [1_000_000_000, 5_000_000_000, 25_000_000_000, 100_000_000_000]
const BONUS_PCT: Array[int] = [10, 20, 35, 50]
## Mirrors migration 122 (the server is authoritative).
const STOCK_UNLOCK_LEVEL := {"tokens": 1, "benjamins": 1, "horses": 5, "market": 5, "stockpile": 10}

## Base dividend % per month for a Black Pearl level.
static func base_rate_pct(level: int) -> float:
	if level >= 15: return 3.0
	if level >= 10: return 2.0
	if level >= 5: return 1.5
	if level >= 1: return 1.0
	return 0.0

static func stock_unlocked(stock: String) -> bool:
	return shop_level() >= int(STOCK_UNLOCK_LEVEL.get(stock, 99))


static func shop_level() -> int:
	return Business.district.get_level(SHOP_ID)

static func unlocked() -> bool:
	return shop_level() >= 1

static func can_invest_now() -> bool:
	return unlocked() and Business.district.is_bonus_active(SHOP_ID)

static func stock_name(id: String) -> String:
	return str(STOCK_NAMES.get(id, id))


## Settles any finished months and returns the state (see migration 122).
static func status() -> Dictionary:
	return await _rpc("clam_status", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_level": shop_level()})

static func invest(stock: String, amount: int) -> Dictionary:
	if not unlocked():
		return {"ok": false, "message": "The Clam Market opens at Black Pearl Level 1."}
	if not Business.district.is_bonus_active(SHOP_ID):
		return {"ok": false, "message": "Put The Black Pearl in a district slot (or max it) to invest."}
	if not stock_unlocked(stock):
		return {"ok": false, "message": "%s unlocks at Black Pearl Level %d." % [stock_name(stock), int(STOCK_UNLOCK_LEVEL.get(stock, 99))]}
	return await _rpc("clam_invest", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_stock": stock, "p_amount": amount, "p_level": shop_level(), "p_active": true})

static func withdraw(stock: String, amount: int) -> Dictionary:
	return await _rpc("clam_withdraw", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_stock": stock, "p_amount": amount})


static func _rpc(fn: String, body: Dictionary) -> Dictionary:
	if Engine.get_main_loop() == null:
		return {"ok": false, "message": "No connection."}
	var root := (Engine.get_main_loop() as SceneTree).root
	if root.get_node_or_null("SupabaseClient") == null \
			or not MarketplaceAccount.has_account():
		return {"ok": false, "message": "An online account and connection are needed for the Clam Market."}
	var was_configured := SupabaseClient.is_configured()
	var res: Dictionary = await SupabaseClient.call_rpc("ClamMarket", fn, body)
	if not res.get("ok", false):
		if not was_configured:
			return {"ok": false, "message": "An online account and connection are needed for the Clam Market."}
		if not res.has("status") and res.has("error"):
			return {"ok": false, "message": _message(str(res["error"]))}
		return {"ok": false, "message": "Couldn't reach the Clam Market. Try again."}
	var data = res.get("data", null)
	if not (data is Dictionary):
		return {"ok": false, "message": "Unexpected reply from the server."}
	if data.has("balance"):
		var b := int(data["balance"])
		if b != MarketplaceAccount.token_balance:
			MarketplaceAccount.token_balance = b
			MarketplaceAccount.token_balance_changed.emit(b)
			MarketplaceAccount._save_local()
	var out: Dictionary = data.duplicate()
	out["ok"] = true
	return out


static func _message(code: String) -> String:
	match code:
		"account_not_found":   return "An online account is needed for the Clam Market."
		"clam_locked":         return "The Clam Market opens at Black Pearl Level 1."
		"clam_inactive":       return "Put The Black Pearl in a district slot (or max it) to invest."
		"bad_stock":           return "Pick a stock."
		"bad_amount":          return "Enter an amount greater than zero."
		"insufficient_tokens": return "Not enough marketplace tokens."
		"not_enough_invested": return "You don't have that many tokens in this stock."
		"stock_locked":        return "That stock unlocks at a higher Black Pearl level."
		_:                     return "Error: %s" % code
