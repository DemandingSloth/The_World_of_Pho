extends Node
## Autoload: BankInvest
## The Bank of Pho's Investments (a Business Extra).
##
##   COIN investments  — stored on this device (coins are local). Saved to
##                       user://bank_investments.cfg.
##   TOKEN investments — stored on the server (migration 118), because
##                       marketplace tokens are server-side.
##
## Rules (rates/caps live in BusinessDistrict, mirrored server-side):
##   * Locked until maturity, no early withdrawal. Month = 30 days.
##   * Terms 1 / 3 / 6 months; rate is locked in when the investment starts.
##   * Coin + token investments share one "running at once" limit.
##   * Investing and collecting require the Bank active (slotted) or maxed;
##     running investments keep maturing when it isn't.

signal investments_changed

const SAVE_PATH := "user://bank_investments.cfg"
const CURRENCY_COINS := "coins"
const CURRENCY_TOKENS := "tokens"

## Local coin investments: Array of { id, principal, months, rate_pct,
## total_pct, payout, started_at, matures_at }.
var coin_investments: Array = []
## Cached server token investments (same shape), refreshed by refresh_tokens().
var token_investments: Array = []


func _ready() -> void:
	_load()
	call_deferred("refresh_tokens")
	## Clam Market dividends: collect them in the background (on launch, then
	## hourly checks that only reach the server once per new UTC month) and
	## announce them as a notification, so players don't have to open the screen.
	call_deferred("_check_clam_dividends")
	var t := Timer.new()
	t.wait_time = 3600.0
	t.autostart = true
	t.timeout.connect(func(): _check_clam_dividends())
	add_child(t)


## ── Clam Market dividend notifications ──────────────────────────
var _clam_checked_month := ""
var _clam_checking := false

func _check_clam_dividends() -> void:
	if _clam_checking or not ClamMarket.unlocked():
		return
	if get_node_or_null("/root/MarketplaceAccount") == null or not MarketplaceAccount.has_account():
		return
	var d := Time.get_datetime_dict_from_system(true)   ## UTC
	var month := "%04d-%02d" % [int(d["year"]), int(d["month"])]
	if month == _clam_checked_month:
		return
	_clam_checking = true
	var res: Dictionary = await ClamMarket.status()
	_clam_checking = false
	if not res.get("ok", false):
		return   ## offline etc. — try again next hour
	_clam_checked_month = month
	var paid := int(res.get("paid", 0))
	if paid > 0 and get_node_or_null("/root/GameNotification") != null:
		GameNotification.show_message("🦪 Clam Market dividends",
			"+%s marketplace tokens paid for last month. Tap to see your stocks." % PlayerData.format_number(paid),
			"", "clam_market")


## ── Queries ──────────────────────────────────────────────────────

## Every running/uncollected investment, coins + tokens, soonest maturity first.
## Each entry gets a "currency" field.
func all_investments() -> Array:
	var out: Array = []
	for inv in coin_investments:
		var e: Dictionary = inv.duplicate()
		e["currency"] = CURRENCY_COINS
		out.append(e)
	for inv in token_investments:
		var e: Dictionary = inv.duplicate()
		e["currency"] = CURRENCY_TOKENS
		out.append(e)
	out.sort_custom(func(a, b): return float(a["matures_at"]) < float(b["matures_at"]))
	return out


func running_count() -> int:
	return coin_investments.size() + token_investments.size()


func slots_left() -> int:
	return maxi(0, BusinessDistrict.bank_max_investments() - running_count())


func is_matured(inv: Dictionary) -> bool:
	return TrustedClock.now() >= float(inv.get("matures_at", 0.0))


func seconds_left(inv: Dictionary) -> float:
	return maxf(0.0, float(inv.get("matures_at", 0.0)) - TrustedClock.now())


## ── Invest ───────────────────────────────────────────────────────

## Starts an investment. Returns { ok } or { ok=false, message }.
func invest(currency: String, amount: int, months: int) -> Dictionary:
	if not BusinessDistrict.bank_investments_unlocked():
		return _err("Reach Bank of Pho Level 1 to invest.")
	if not BusinessDistrict.bank_usable():
		return _err("Put The Bank of Pho in a district slot (or max it) to invest.")
	if not BusinessDistrict.BANK_TERMS.has(months):
		return _err("Pick a 1, 3 or 6 month term.")
	if amount <= 0:
		return _err("Enter an amount greater than zero.")
	if slots_left() <= 0:
		return _err("You already have the most investments running for your Bank level.")
	if currency == CURRENCY_COINS:
		return _invest_coins(amount, months)
	if currency == CURRENCY_TOKENS:
		return await _invest_tokens(amount, months)
	return _err("Unknown currency.")


func _invest_coins(amount: int, months: int) -> Dictionary:
	var cap := BusinessDistrict.bank_coin_cap()
	if amount > cap:
		return _err("Max coin investment at your Bank level is %s." % PlayerData.format_number(cap))
	if PlayerData.coins < amount:
		return _err("Not enough coins.")
	var now := TrustedClock.now()
	var rate := BusinessDistrict.bank_monthly_rate()
	var total := BusinessDistrict.bank_total_rate(months)
	PlayerData.coins -= amount
	coin_investments.append({
		"id":         "c%d_%d" % [int(now), randi()],
		"principal":  amount,
		"months":     months,
		"rate_pct":   rate,
		"total_pct":  total,
		"payout":     BusinessDistrict.bank_payout(amount, months),
		"started_at": now,
		"matures_at": now + BusinessDistrict.BANK_MONTH_SECONDS * float(months),
	})
	_save()
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	investments_changed.emit()
	return {"ok": true}


func _invest_tokens(amount: int, months: int) -> Dictionary:
	if not BusinessDistrict.bank_tokens_unlocked():
		return _err("Token investments unlock at Bank of Pho Level 5.")
	var cap := BusinessDistrict.bank_token_cap()
	if amount > cap:
		return _err("Max token investment at your Bank level is %s." % PlayerData.format_number(cap))
	if MarketplaceAccount.token_balance < amount:
		return _err("Not enough marketplace tokens.")
	var res := await _rpc("bank_token_invest", {
		"p_device_hash": _device_hash(),
		"p_amount":      amount,
		"p_months":      months,
		"p_bank_level":  BusinessDistrict.get_level("bank"),
		"p_luck":        Luck.get_luck() if get_node_or_null("/root/Luck") != null else 1,
		"p_active":      BusinessDistrict.bank_usable(),
	})
	if not res.get("ok", false):
		return _err(_message(str(res.get("error", "unknown"))))
	_set_token_balance(int(res["data"].get("balance", MarketplaceAccount.token_balance)))
	await refresh_tokens()
	return {"ok": true}


## ── Collect ──────────────────────────────────────────────────────

## Collects one matured investment (principal + interest).
func collect(inv: Dictionary) -> Dictionary:
	if not BusinessDistrict.bank_usable():
		return _err("Put The Bank of Pho back in a district slot (or max it) to collect.")
	if not is_matured(inv):
		return _err("This investment hasn't matured yet.")
	if str(inv.get("currency", "")) == CURRENCY_COINS:
		for i in range(coin_investments.size()):
			if str(coin_investments[i]["id"]) == str(inv["id"]):
				var payout := int(coin_investments[i]["payout"])
				coin_investments.remove_at(i)
				PlayerData.coins += payout
				_save()
				PlayerData.save_data()
				PlayerData.data_changed.emit()
				investments_changed.emit()
				Profiles.record_best("bank_payout_coins", payout)
				return {"ok": true, "payout": payout}
		return _err("Investment not found.")
	var res := await _rpc("bank_token_claim", {
		"p_device_hash":   _device_hash(),
		"p_investment_id": str(inv["id"]),
		"p_active":        BusinessDistrict.bank_usable(),
	})
	if not res.get("ok", false):
		return _err(_message(str(res.get("error", "unknown"))))
	_set_token_balance(int(res["data"].get("balance", MarketplaceAccount.token_balance)))
	await refresh_tokens()
	var tpay := int(res["data"].get("payout", 0))
	Profiles.record_best("bank_payout_tokens", tpay)
	return {"ok": true, "payout": tpay}


## ── Server token list ────────────────────────────────────────────

func refresh_tokens() -> void:
	if get_node_or_null("/root/MarketplaceAccount") == null or not MarketplaceAccount.has_account():
		return
	var res := await _rpc("bank_token_list", {"p_device_hash": _device_hash()})
	if not res.get("ok", false):
		return
	var out: Array = []
	var raw = res["data"].get("investments", [])
	if raw is Array:
		for r in raw:
			if not (r is Dictionary):
				continue
			out.append({
				"id":         str(r.get("id", "")),
				"principal":  int(r.get("principal", 0)),
				"months":     int(r.get("months", 1)),
				"rate_pct":   float(r.get("rate_pct", 0.0)),
				"total_pct":  float(r.get("total_pct", 0.0)),
				"payout":     int(r.get("payout", 0)),
				"started_at": float(r.get("started_at", 0.0)),
				"matures_at": float(r.get("matures_at", 0.0)),
			})
	token_investments = out
	investments_changed.emit()


## ── Persistence (coin investments) ───────────────────────────────

func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("bank", "coin_investments", coin_investments)
	cfg.save(SAVE_PATH)


func _load() -> void:
	coin_investments = []
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		return
	var raw = cfg.get_value("bank", "coin_investments", [])
	if raw is Array:
		for inv in raw:
			if inv is Dictionary and inv.has("matures_at") and inv.has("payout"):
				coin_investments.append(inv)


## ── Helpers ──────────────────────────────────────────────────────

func _set_token_balance(b: int) -> void:
	if b != MarketplaceAccount.token_balance:
		MarketplaceAccount.token_balance = b
		MarketplaceAccount.token_balance_changed.emit(b)
		MarketplaceAccount._save_local()


func _rpc(fn: String, body: Variant = null) -> Dictionary:
	if get_node_or_null("/root/SupabaseClient") == null or not SupabaseClient.is_configured():
		return {"ok": false, "error": "offline"}
	var res := await SupabaseClient.request_json("POST", "/rest/v1/rpc/%s" % fn, body)
	if not res.get("ok", false):
		return res
	var data = res.get("data", null)
	if data is Dictionary and data.has("error"):
		return {"ok": false, "error": str(data["error"])}
	if not (data is Dictionary):
		data = {}
	return {"ok": true, "data": data}


func _device_hash() -> String:
	return MarketplaceAccount._device_hash()


func _err(msg: String) -> Dictionary:
	return {"ok": false, "message": msg}


func _message(code: String) -> String:
	match code:
		"offline":             return "No connection."
		"account_not_found":   return "Online account required for token investments."
		"bank_inactive":       return "Put The Bank of Pho in a district slot (or max it) first."
		"tokens_locked":       return "Token investments unlock at Bank of Pho Level 5."
		"bad_term":            return "Pick a 1, 3 or 6 month term."
		"bad_amount":          return "Enter an amount greater than zero."
		"over_cap":            return "That's over the max for your Bank level."
		"too_many":            return "You already have the most token investments running."
		"insufficient_tokens": return "Not enough marketplace tokens."
		"not_found":           return "Investment not found."
		"not_matured":         return "This investment hasn't matured yet."
		"already_claimed":     return "Already collected."
		_:                     return "Error: %s" % code
