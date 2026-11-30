extends Node
## Autoload: LuckyLoot
## Client side of the Lucky's Lucky Loot prize machines (migration 114).
##
## Everything authoritative lives on the server: the Play Token balance, the
## three prize pools, the random rolls and stock. This node caches them for the
## UI, reports the player's token rate (from their LOCAL Lucky business level),
## and grants won prizes into the local inventory EXACTLY ONCE:
##   win returned by lucky_play / lucky_get_unclaimed
##     -> granted locally + its id saved to an applied-id set (persisted)
##     -> lucky_mark_claimed on the server
## If the app dies between the grant and the mark, the applied-id set stops a
## second grant on the next claim pass.

signal tokens_changed(balance: int)
signal prizes_changed(machine: String)
signal admin_changed(is_admin: bool)
## Emitted after a win is granted (from a play or a catch-up claim).
signal prize_granted(item_key: String, qty: int)

const MACHINES: Array[String] = ["wheel", "claw", "gumball"]
const MACHINE_NAMES := {
	"wheel":   "Wheel Spin",
	"claw":    "Claw Machine",
	"gumball": "Gumball Machine",
}
const MACHINE_ICONS := {"wheel": "🎡", "claw": "🦾", "gumball": "🍬"}

## Wheel: 12 spaces, even spaces (0,2,..,10) are prize slots 0..5.
const WHEEL_SPACES := 12
const WHEEL_PRIZE_SLOTS := 6

## Special prize key for coins (not an ItemKeyRegistry key).
const COINS_KEY := "coins"

const _APPLIED_SAVE_PATH := "user://lucky_wins_applied.cfg"
const SYNC_INTERVAL := 120.0

var token_balance: int = 0
var is_admin: bool = false
## machine -> Array of { id, item_key, qty_per_win, stock (-1 = unlimited), slot (-1 = none) }
var prizes: Dictionary = {"wheel": [], "claw": [], "gumball": []}

var _applied_ids: Dictionary = {}
var _claiming := false
## Unlock-bonus tiers the server has already confirmed (persisted).
var _bonus_tiers_done: Dictionary = {}
var _claiming_bonus := false
## item_key -> Texture2D (or null).
var _texture_cache: Dictionary = {}


func _ready() -> void:
	_load_applied()
	var t := Timer.new()
	t.wait_time = SYNC_INTERVAL
	t.autostart = true
	t.timeout.connect(_on_sync_timer)
	add_child(t)
	call_deferred("_startup")


func _startup() -> void:
	if get_node_or_null("/root/BusinessDistrict") != null:
		BusinessDistrict.business_updated.connect(func(): claim_unlock_bonuses())
	if not _online_ready():
		return
	await sync_tokens()
	await claim_unlock_bonuses()
	await claim_pending()
	await refresh_admin()


## ── Unlock bonuses ───────────────────────────────────────────────

## Tokens granted the first time each machine tier unlocks (Lucky L1 / L5 / L10).
const UNLOCK_BONUS_TOKENS := 5

## Claims the +5 Play Token bonus for every tier unlocked so far. The server
## grants each tier at most once per account; tiers already confirmed are
## remembered locally so we don't ask again.
func claim_unlock_bonuses() -> void:
	if _claiming_bonus or get_node_or_null("/root/BusinessDistrict") == null or not _online_ready():
		return
	_claiming_bonus = true
	var tiers: int = BusinessDistrict.lucky_feature_slots()   ## 0..3 tiers unlocked
	for tier in range(1, tiers + 1):
		if _bonus_tiers_done.has(tier):
			continue
		var res := await _rpc("lucky_claim_unlock_bonus", {
			"p_device_hash": _device_hash(),
			"p_tier":        tier,
		})
		if not res.get("ok", false):
			break   ## offline / error: retry on the next trigger
		_bonus_tiers_done[tier] = true
		_save_applied()
		_set_balance(int(res["data"].get("balance", token_balance)))
		if bool(res["data"].get("granted", false)) and get_node_or_null("/root/GameNotification") != null:
			GameNotification.show_message("🎟 +%d Play Tokens" % UNLOCK_BONUS_TOKENS,
				"A new prize machine tier unlocked — here are %d Play Tokens to try it out!" % UNLOCK_BONUS_TOKENS)
	_claiming_bonus = false


## Admin-only (server-checked): adds Play Tokens to your own balance.
func admin_grant_tokens(amount: int) -> Dictionary:
	var res := await _rpc("lucky_admin_grant_tokens", {
		"p_device_hash": _device_hash(),
		"p_amount":      amount,
	})
	if res.get("ok", false):
		_set_balance(int(res["data"].get("balance", token_balance)))
		return {"ok": true, "balance": token_balance}
	return _friendly(res)


func _on_sync_timer() -> void:
	if _online_ready():
		await sync_tokens()


## ── Tokens ───────────────────────────────────────────────────────

## Current token rate from the local Lucky business (0 when inactive).
func tokens_per_day() -> int:
	if get_node_or_null("/root/BusinessDistrict") == null:
		return 0
	return BusinessDistrict.lucky_tokens_per_day()


## Accrues + fetches the server balance. Returns { ok, balance } or error.
func sync_tokens() -> Dictionary:
	var res := await _rpc("lucky_sync_tokens", {
		"p_device_hash":  _device_hash(),
		"p_rate_per_day": tokens_per_day(),
	})
	if res.get("ok", false):
		_set_balance(int(res["data"].get("balance", token_balance)))
		return {"ok": true, "balance": token_balance}
	return _friendly(res)


func _set_balance(b: int) -> void:
	if b != token_balance:
		token_balance = b
		tokens_changed.emit(token_balance)


## ── Prize pools ──────────────────────────────────────────────────

func refresh_prizes(machine: String) -> Dictionary:
	var res := await _rpc("lucky_get_prizes", {
		"p_device_hash": _device_hash(),
		"p_machine":     machine,
	})
	if not res.get("ok", false):
		return _friendly(res)
	var out: Array = []
	var raw = res["data"].get("prizes", [])
	if raw is Array:
		for p in raw:
			if not (p is Dictionary):
				continue
			out.append({
				"id":          str(p.get("id", "")),
				"item_key":    str(p.get("item_key", "")),
				"qty_per_win": int(p.get("qty_per_win", 1)),
				"stock":       -1 if p.get("stock") == null else int(p["stock"]),
				"slot":        -1 if p.get("slot") == null else int(p["slot"]),
			})
	prizes[machine] = out
	prizes_changed.emit(machine)
	return {"ok": true, "prizes": out}


## Wheel prize in slot 0..5, or {} if that slot is unset (lands as empty).
func wheel_prize_for_slot(slot: int) -> Dictionary:
	for p in prizes.get("wheel", []):
		if int(p.get("slot", -1)) == slot:
			return p
	return {}


## In-stock entries for claw / gumball.
func stocked_prizes(machine: String) -> Array:
	var out: Array = []
	for p in prizes.get(machine, []):
		if int(p.get("stock", 0)) > 0:
			out.append(p)
	return out


## ── Play ─────────────────────────────────────────────────────────

## Plays one round (costs 1 token server-side). For the claw, pass the prize the
## claw was over and whether the timing hit. On a win the prize is granted
## locally before returning. Returns:
##   { ok, won, space (wheel 0..11, else -1), item_key, qty, balance }
##   or { ok=false, error, message }.
func play(machine: String, claw_prize_id: String = "", claw_hit: bool = false) -> Dictionary:
	if get_node_or_null("/root/BusinessDistrict") != null and not BusinessDistrict.lucky_machines_usable():
		return {"ok": false, "error": "shop_inactive", "message": _message("shop_inactive")}
	var body := {
		"p_device_hash":  _device_hash(),
		"p_machine":      machine,
		"p_rate_per_day": tokens_per_day(),
		"p_claw_hit":     claw_hit,
	}
	if claw_prize_id != "":
		body["p_claw_prize_id"] = claw_prize_id
	var res := await _rpc("lucky_play", body)
	if not res.get("ok", false):
		var f := _friendly(res)
		## Errors still report the balance (e.g. no_tokens) — keep it fresh.
		var data = res.get("raw", {})
		if data is Dictionary and data.has("balance"):
			_set_balance(int(data["balance"]))
		return f
	var d: Dictionary = res["data"]
	_set_balance(int(d.get("balance", token_balance)))
	var out := {
		"ok": true,
		"won": bool(d.get("won", false)),
		"space": -1 if d.get("space") == null else int(d["space"]),
		"item_key": "",
		"qty": 0,
		"balance": token_balance,
	}
	var win = d.get("win", null)
	if out["won"] and win is Dictionary:
		out["item_key"] = str(win.get("item_key", ""))
		out["qty"] = int(win.get("qty", 0))
		if _apply_win(win):
			_mark_claimed([str(win.get("id", ""))])
	## Stock changed (claw/gumball) — refresh the pool in the background.
	if machine != "wheel":
		refresh_prizes(machine)
	return out


## ── Claiming wins (exactly once) ─────────────────────────────────

## Grants any unclaimed wins (e.g. a play whose reply was lost) and marks them.
func claim_pending() -> void:
	if _claiming:
		return
	_claiming = true
	var res := await _rpc("lucky_get_unclaimed", {"p_device_hash": _device_hash()})
	if res.get("ok", false):
		var ids: Array = []
		var raw = res["data"].get("wins", [])
		if raw is Array:
			for w in raw:
				if w is Dictionary:
					_apply_win(w)
					ids.append(str(w.get("id", "")))
		if not ids.is_empty():
			await _mark_claimed(ids)
	_claiming = false


## Grants a win locally unless its id was already applied. Returns true if the
## win is now applied (newly or previously), so it's safe to mark claimed.
func _apply_win(win: Dictionary) -> bool:
	var wid := str(win.get("id", ""))
	if wid == "":
		return false
	if _applied_ids.has(wid):
		return true
	var key := str(win.get("item_key", ""))
	var qty := int(win.get("qty", 0))
	if not grant_item(key, qty):
		push_warning("LuckyLoot: could not grant %s x%d (win %s)" % [key, qty, wid])
		## Still record it so a bad prize key can't retry forever.
	_applied_ids[wid] = true
	_save_applied()
	prize_granted.emit(key, qty)
	return true


func _mark_claimed(ids: Array) -> void:
	if ids.is_empty():
		return
	await _rpc("lucky_mark_claimed", {"p_device_hash": _device_hash(), "p_win_ids": ids})


## Creates `qty` of a prize in the local inventory (coins or any tradeable item).
func grant_item(item_key: String, qty: int) -> bool:
	if qty <= 0:
		return false
	var ok := false
	if item_key == COINS_KEY:
		PlayerData.coins += qty
		ok = true
	else:
		ok = PlayerData.market_add_owned(item_key, qty)
	if ok:
		PlayerData.save_data()
		PlayerData.data_changed.emit()
	return ok


## ── Admin ────────────────────────────────────────────────────────

func refresh_admin() -> void:
	var res := await _rpc("lucky_is_admin", {"p_device_hash": _device_hash()})
	var v: bool = bool(res.get("ok", false)) and bool(res["data"].get("is_admin", false))
	if v != is_admin:
		is_admin = v
		admin_changed.emit(is_admin)


## Adds (prize_id "") or edits a prize. Wheel: slot 0..5 (stock ignored).
## Claw/gumball: stock >= 0 (slot ignored).
func admin_upsert_prize(machine: String, prize_id: String, item_key: String,
		qty_per_win: int, stock: int, slot: int) -> Dictionary:
	var body := {
		"p_device_hash": _device_hash(),
		"p_machine":     machine,
		"p_prize_id":    null if prize_id == "" else prize_id,
		"p_item_key":    item_key,
		"p_qty_per_win": qty_per_win,
		"p_stock":       stock,
		"p_slot":        slot,
	}
	var res := await _rpc("lucky_admin_upsert_prize", body)
	if res.get("ok", false):
		await refresh_prizes(machine)
		return {"ok": true}
	return _friendly(res)


func admin_remove_prize(machine: String, prize_id: String) -> Dictionary:
	var res := await _rpc("lucky_admin_remove_prize", {
		"p_device_hash": _device_hash(),
		"p_prize_id":    prize_id,
	})
	if res.get("ok", false):
		await refresh_prizes(machine)
		return {"ok": true}
	return _friendly(res)


## Every key the admin can offer as a prize: coins + all tradeable items.
func prize_item_keys() -> Array[String]:
	var out: Array[String] = [COINS_KEY]
	for k in ItemKeyRegistry.all_keys():
		if ItemKeyRegistry.is_tradeable(k):
			out.append(k)
	return out


## ── Display helpers ──────────────────────────────────────────────

func item_name(item_key: String) -> String:
	if item_key == COINS_KEY:
		return "Coins"
	return ItemKeyRegistry.display_name(item_key)


## Prize icon for a key. Cached so each icon is loaded once and stays alive
## while the machines show it.
func item_texture(item_key: String) -> Texture2D:
	if _texture_cache.has(item_key):
		return _texture_cache[item_key]
	var tex: Texture2D = null
	if item_key == COINS_KEY:
		var p := "res://Assets/coin.png"
		if ResourceLoader.exists(p):
			tex = load(p) as Texture2D
	else:
		tex = ItemKeyRegistry.get_texture(item_key)
	_texture_cache[item_key] = tex
	return tex


## "1,000× Coconut"
func prize_label(item_key: String, qty: int) -> String:
	return "%s× %s" % [PlayerData.format_number(qty), item_name(item_key)]


## ── Private ──────────────────────────────────────────────────────

func _online_ready() -> bool:
	return get_node_or_null("/root/MarketplaceAccount") != null \
		and MarketplaceAccount.has_account() \
		and get_node_or_null("/root/SupabaseClient") != null \
		and SupabaseClient.is_configured()


func _rpc(fn: String, body: Variant = null) -> Dictionary:
	if get_node_or_null("/root/SupabaseClient") == null or not SupabaseClient.is_configured():
		return {"ok": false, "error": "offline"}
	var res := await SupabaseClient.request_json("POST", "/rest/v1/rpc/%s" % fn, body)
	if not res.get("ok", false):
		return res
	var data = res.get("data", null)
	if data is Dictionary and data.has("error"):
		return {"ok": false, "error": str(data["error"]), "raw": data}
	if not (data is Dictionary):
		data = {}
	return {"ok": true, "data": data}


func _device_hash() -> String:
	return MarketplaceAccount._device_hash()


func _load_applied() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_APPLIED_SAVE_PATH) != OK:
		return
	if cfg.has_section("applied"):
		for k in cfg.get_section_keys("applied"):
			_applied_ids[k] = true
	for t in cfg.get_value("bonus", "tiers_done", []):
		_bonus_tiers_done[int(t)] = true


func _save_applied() -> void:
	var cfg := ConfigFile.new()
	for k in _applied_ids.keys():
		cfg.set_value("applied", str(k), true)
	cfg.set_value("bonus", "tiers_done", _bonus_tiers_done.keys())
	cfg.save(_APPLIED_SAVE_PATH)


func _friendly(res: Dictionary) -> Dictionary:
	var code := str(res.get("error", "unknown"))
	return {"ok": false, "error": code, "message": _message(code)}


func _message(code: String) -> String:
	match code:
		"offline":           return "No connection."
		"account_not_found": return "Online account required."
		"not_admin":         return "Only the prize manager can do that."
		"no_tokens":         return "You're out of Play Tokens."
		"shop_inactive":     return "Lucky's Lucky Loot must be in a district slot (or maxed) to play."
		"machine_empty":     return "This machine is empty — check back after it's restocked."
		"prize_gone":        return "Someone just grabbed that one! No token spent."
		"bad_item":          return "That item can't be a prize."
		"bad_qty":           return "Enter a quantity greater than zero."
		"bad_stock":         return "Enter a stock of 0 or more."
		"bad_slot":          return "Pick a wheel slot (1–6)."
		"prize_not_found":   return "That prize no longer exists."
		_:                   return "Error: %s" % code
