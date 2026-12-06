extends Node
## Player-to-player trades — autoload `Trades` (server: migration 121).
##
## Items only. The server holds traded items in its own trade tables (never the
## marketplace escrow). Items you take back, items returned by a cancel, and the
## other player's items after a completed trade all wait in your "trade claims"
## until claim() pulls them into your game.
##
## Each trade (from your point of view):
##   { id, status, version, i_started, partner_id, partner_name,
##     my_accepted, their_accepted, my_items:[{key,qty}], their_items:[{key,qty}] }

const MAX_OPEN := 5
const POLL_SECONDS := 60.0

signal trades_changed

var open_trades: Array = []
var _busy_claim := false
var _has_initial_snapshot := false
var _last_trades: Dictionary = {}  ## trade_id -> {their_items_sig, their_accepted}


func _ready() -> void:
	var t := Timer.new()
	t.wait_time = POLL_SECONDS
	t.autostart = true
	t.timeout.connect(func(): refresh())
	add_child(t)
	call_deferred("refresh")


func available() -> bool:
	return get_node_or_null("/root/MarketplaceAccount") != null and MarketplaceAccount.has_account() \
		and get_node_or_null("/root/SupabaseClient") != null and SupabaseClient.is_configured()


func open_count() -> int:
	return open_trades.size()

## Trades where the other player has accepted and you haven't yet.
func waiting_on_me_count() -> int:
	var n := 0
	for t in open_trades:
		if bool(t.get("their_accepted", false)) and not bool(t.get("my_accepted", false)):
			n += 1
	return n

func get_trade(trade_id: String) -> Dictionary:
	for t in open_trades:
		if str(t.get("id", "")) == trade_id:
			return t
	return {}


## ── Value (BASE coin value, no bonuses — fair for both players) ──

func side_value(items: Array) -> int:
	var total := 0
	for e in items:
		if e is Dictionary:
			total += int(e.get("qty", 0)) * Profiles.base_value(str(e.get("key", "")))
	return total


## ── Server calls ─────────────────────────────────────────────────

## Refreshes the open-trade list (and collects any waiting items).
func refresh() -> Dictionary:
	if not available():
		return {"ok": false, "error": "offline"}
	var res := await _rpc("trade_list", {"p_device_hash": MarketplaceAccount._device_hash()})
	if not res.get("ok", false):
		return res
	var data: Dictionary = res["data"] if res["data"] is Dictionary else {}
	var rows = data.get("trades", [])
	open_trades = rows if rows is Array else []
	_notify_trade_changes()
	trades_changed.emit()
	if int(data.get("claims_waiting", 0)) > 0:
		await claim()
	return {"ok": true}

func _notify_trade_changes() -> void:
	var next_snapshot: Dictionary = {}
	var gn := get_node_or_null("/root/GameNotification")
	for t in open_trades:
		if not (t is Dictionary):
			continue
		var tid := str(t.get("id", ""))
		if tid == "":
			continue
		var partner := str(t.get("partner_name", "Someone"))
		var their_items: Array = t.get("their_items", []) if t.get("their_items", []) is Array else []
		var their_sig := str(their_items)
		var their_accepted := bool(t.get("their_accepted", false))
		next_snapshot[tid] = {
			"their_items_sig": their_sig,
			"their_accepted": their_accepted,
		}
		if not _has_initial_snapshot or gn == null:
			continue
		if not _last_trades.has(tid):
			if not bool(t.get("i_started", false)):
				gn.show_message("🤝 New Trade Request", "%s wants to trade with you!" % partner, "", "trades")
			continue
		var prev: Dictionary = _last_trades[tid]
		if their_sig != str(prev.get("their_items_sig", "")):
			gn.show_message("📦 Trade Updated", "%s updated their offer." % partner, "", "trades")
		elif their_accepted and not bool(prev.get("their_accepted", false)):
			gn.show_message("✅ Trade Accepted", "%s accepted the trade!" % partner, "", "trades")
	_last_trades = next_snapshot
	_has_initial_snapshot = true


## Opens (or reopens) a trade with another player. Returns { ok, trade }.
func open_with(partner_id: String) -> Dictionary:
	if not available():
		return {"ok": false, "message": "You need an online account to trade."}
	var res := await _rpc("trade_open", {"p_device_hash": MarketplaceAccount._device_hash(), "p_partner_id": partner_id})
	if not res.get("ok", false):
		return {"ok": false, "message": message_for(str(res.get("error", "")))}
	await refresh()
	return {"ok": true, "trade": res["data"].get("trade", {})}

## Puts `qty` of `key` into the trade. The item leaves your inventory only after
## the server accepts it.
func add_item(trade_id: String, key: String, qty: int) -> Dictionary:
	if qty <= 0:
		return {"ok": false, "message": "Pick an amount."}
	if not ItemKeyRegistry.is_tradeable(key):
		return {"ok": false, "message": "That item can't be traded."}
	if PlayerData.market_count_owned(key) < qty:
		return {"ok": false, "message": "You don't have that many."}
	var res := await _rpc("trade_add_item", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_trade_id": trade_id, "p_item_key": key, "p_qty": qty})
	if not res.get("ok", false):
		return {"ok": false, "message": message_for(str(res.get("error", "")))}
	if not PlayerData.market_remove_owned(key, qty):
		## Couldn't take it out locally (it changed meanwhile) — undo on the server.
		await _rpc("trade_remove_item", {"p_device_hash": MarketplaceAccount._device_hash(),
			"p_trade_id": trade_id, "p_item_key": key, "p_qty": qty})
		await refresh()
		return {"ok": false, "message": "Couldn't move that item into the trade."}
	await refresh()
	return {"ok": true}

## Takes `qty` of your own `key` back out of the trade (returned to your game).
func remove_item(trade_id: String, key: String, qty: int) -> Dictionary:
	var res := await _rpc("trade_remove_item", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_trade_id": trade_id, "p_item_key": key, "p_qty": qty})
	if not res.get("ok", false):
		return {"ok": false, "message": message_for(str(res.get("error", "")))}
	await refresh()
	return {"ok": true}

## Accept / un-accept. `version` must be the one you looked at. Returns
## { ok, completed }.
func set_accept(trade_id: String, version: int, accept: bool) -> Dictionary:
	var res := await _rpc("trade_set_accept", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_trade_id": trade_id, "p_version": version, "p_accept": accept})
	if not res.get("ok", false):
		await refresh()
		return {"ok": false, "message": message_for(str(res.get("error", "")))}
	var completed := bool(res["data"].get("completed", false))
	await refresh()
	return {"ok": true, "completed": completed}

func cancel(trade_id: String) -> Dictionary:
	var res := await _rpc("trade_cancel", {"p_device_hash": MarketplaceAccount._device_hash(), "p_trade_id": trade_id})
	if not res.get("ok", false):
		return {"ok": false, "message": message_for(str(res.get("error", "")))}
	await refresh()
	return {"ok": true}

## Pulls every waiting trade item into the local game (two-phase, so nothing is
## lost): peek → add locally → remember what was added (saved) → ack the server
## → forget. If the game closes after adding but before the ack, the saved
## "pending ack" is sent on the next claim instead of adding the items again.
## Items that fail to add locally are never acked, so they stay waiting.
## Returns the items added.
func claim() -> Array:
	if _busy_claim or not available():
		return []
	_busy_claim = true
	var got: Array = []
	## 1. Finish an ack left over from last time (those items are already added).
	if not PlayerData.trade_pending_ack.is_empty():
		if not await _ack(PlayerData.trade_pending_ack):
			_busy_claim = false
			return []   ## try again later; never add those items twice
	## 2. Peek and add. Keys = null lists everything waiting (bouquets can't be
	## enumerated in all_keys()). Anything this build doesn't know fails
	## market_add_owned, so it's never acked and keeps waiting for an update.
	var res := await _rpc("trade_claim_peek", {"p_device_hash": MarketplaceAccount._device_hash(),
		"p_supported_keys": null})
	if res.get("ok", false) and res["data"] is Dictionary:
		var items = res["data"].get("items", [])
		if items is Array:
			for e in items:
				if e is Dictionary and int(e.get("qty", 0)) > 0 \
						and PlayerData.market_add_owned(str(e.get("key", "")), int(e.get("qty", 0))):
					got.append({"key": str(e["key"]), "qty": int(e["qty"])})
	## 3. Remember, then ack.
	if not got.is_empty():
		PlayerData.trade_pending_ack = got.duplicate(true)
		PlayerData.save_data()
		await _ack(got)
	_busy_claim = false
	if not got.is_empty() and get_node_or_null("/root/GameNotification") != null:
		var parts: Array[String] = []
		for e in got:
			parts.append("%s × %s" % [PlayerData.format_number(int(e["qty"])), ItemKeyRegistry.display_name(str(e["key"]))])
		GameNotification.show_message("🤝 Trade items received", ", ".join(parts))
	return got


## Tells the server these claims were added locally; clears the saved pending
## list on success. Returns true on success.
func _ack(items: Array) -> bool:
	var res := await _rpc("trade_claim_ack", {"p_device_hash": MarketplaceAccount._device_hash(), "p_items": items})
	if not res.get("ok", false):
		return false
	PlayerData.trade_pending_ack = []
	PlayerData.save_data()
	return true


func message_for(code: String) -> String:
	match code:
		"too_many_trades":         return "You already have %d open trades. Finish or cancel one before starting another." % MAX_OPEN
		"partner_too_many_trades": return "That player already has %d open trades. Try again later." % MAX_OPEN
		"self_trade":              return "You can't trade with yourself."
		"partner_not_found":       return "That player couldn't be found."
		"not_open":                return "This trade is already finished."
		"not_found":               return "This trade no longer exists."
		"untradeable":             return "That item can't be traded."
		"version_changed":         return "The trade changed — check the items again before accepting."
		"not_enough_in_trade":     return "That item isn't in the trade any more."
		"account_not_found":       return "You need an online account to trade."
		"offline":                 return "Can't reach the server right now."
	return "Something went wrong (%s)." % code


func _rpc(fn: String, body: Variant) -> Dictionary:
	if get_node_or_null("/root/SupabaseClient") == null or not SupabaseClient.is_configured():
		return {"ok": false, "error": "offline"}
	var res := await SupabaseClient.request_json("POST", "/rest/v1/rpc/%s" % fn, body)
	if not res.get("ok", false):
		return {"ok": false, "error": "offline"}
	var data = res.get("data", null)
	if data is Dictionary and data.has("error"):
		return {"ok": false, "error": str(data["error"]), "data": data}
	return {"ok": true, "data": data}
