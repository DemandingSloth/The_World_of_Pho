class_name TimedBoostsAndLimits
extends RefCounted
## Extracted recipe boosts, daily bonus, and daily refresh limit helpers from PlayerData.

## ── Recipe boosts (temporary per-player buffs from using a recipe) ──────────
## active_boosts: effect_id -> { "value": float, "expires_at": float }  (timed)
##                         OR -> { "value": float, "remaining": int }   (counted)
## Timed boosts expire by wall clock; counted boosts decrement on consume_boost_use.
var active_boosts: Dictionary = {}

signal boosts_changed

## Emits a signal + persists. Pruning happens lazily on read.
static func _boosts_touched(pd: Node) -> void:
	pd.save_data()
	pd.boosts_changed.emit()
	pd.data_changed.emit()

## Removes any timed boost whose expiry has passed. Returns true if any changed.
static func _prune_expired_boosts(pd: Node) -> bool:
	var now := TrustedClock.now()
	var changed := false
	for effect in pd.active_boosts.keys():
		var b: Dictionary = pd.active_boosts[effect]
		if b.has("expires_at") and now >= float(b["expires_at"]):
			pd.active_boosts.erase(effect)
			changed = true
	return changed

## True if the named boost is currently active (prunes expired first).
static func boost_active(pd: Node, effect: String) -> bool:
	if _prune_expired_boosts(pd):
		_boosts_touched(pd)
	if not pd.active_boosts.has(effect):
		return false
	var b: Dictionary = pd.active_boosts[effect]
	if b.has("remaining"):
		return int(b["remaining"]) > 0
	return true

## The magnitude of an active boost, or 0.0 if inactive.
static func boost_value(pd: Node, effect: String) -> float:
	if not boost_active(pd, effect):
		return 0.0
	return float(pd.active_boosts[effect].get("value", 0.0))

## Consumes one "use" of a counted boost (e.g. per race / per Pho game). No-op
## for timed boosts. Returns true if a use was consumed.
static func consume_boost_use(pd: Node, effect: String) -> bool:
	if not boost_active(pd, effect):
		return false
	var b: Dictionary = pd.active_boosts[effect]
	if not b.has("remaining"):
		return false
	b["remaining"] = int(b["remaining"]) - 1
	if int(b["remaining"]) <= 0:
		pd.active_boosts.erase(effect)
	else:
		pd.active_boosts[effect] = b
	_boosts_touched(pd)
	return true

## Seconds left on a timed boost (0 if inactive/counted).
static func boost_seconds_remaining(pd: Node, effect: String) -> int:
	if not boost_active(pd, effect):
		return 0
	var b: Dictionary = pd.active_boosts[effect]
	if not b.has("expires_at"):
		return 0
	return maxi(0, int(float(b["expires_at"]) - TrustedClock.now()))

## Uses `qty` of a recipe: consumes them and (re)applies the recipe's boost.
## Timed boosts REFRESH (restart the duration); counted boosts ADD uses. Using
## more than one at once stacks duration/uses accordingly. Returns a summary:
## { used: int, effect: String, name: String } or { used: 0 } if none/unknown.
static func use_recipe(pd: Node, item_id: String, qty: int = 1) -> Dictionary:
	var def: Dictionary = pd.get_recipe_def(item_id)
	if def.is_empty():
		return {"used": 0}
	var owned: int = pd.get_recipe_count(item_id)
	var n: int = mini(maxi(qty, 0), owned)
	if n <= 0:
		return {"used": 0}
	var boost: Dictionary = def.get("boost", {})
	var effect := str(boost.get("effect", ""))
	if effect == "":
		return {"used": 0}

	## Consume the pd.recipes.
	pd.recipes[item_id] = owned - n
	if pd.recipes[item_id] <= 0:
		pd.recipes.erase(item_id)

	var value := float(boost.get("value", 0.0))
	if boost.has("uses"):
		## Counted boost — add n × uses to the remaining count.
		var add_uses := int(boost["uses"]) * n
		var cur := 0
		if pd.active_boosts.has(effect) and pd.active_boosts[effect].has("remaining"):
			cur = int(pd.active_boosts[effect]["remaining"])
		pd.active_boosts[effect] = {"value": value, "remaining": cur + add_uses}
	else:
		## Timed boost — extend from the later of (now, current expiry) by n × duration.
		var dur := float(boost.get("duration", 0)) * n
		var now := TrustedClock.now()
		var base := now
		if pd.active_boosts.has(effect) and pd.active_boosts[effect].has("expires_at"):
			base = maxf(now, float(pd.active_boosts[effect]["expires_at"]))
		pd.active_boosts[effect] = {"value": value, "expires_at": base + dur}

	_boosts_touched(pd)
	return {"used": n, "effect": effect, "name": str(def.get("name", item_id))}


## Recipe effects whose benefit is paid by the SERVER. They must be activated
## online first (the server records the window), then consumed locally.
const SERVER_BOOST_EFFECTS := ["traders_tongue"]


## UI entry point for using pd.recipes. Server-backed boosts (Trader's Tongue)
## open their window on the server BEFORE the recipe is consumed — so going
## offline never wastes a recipe — and the local timer is synced to the
## server's end time. All other pd.recipes behave exactly like use_recipe(pd).
## Returns use_recipe's summary, or { used: 0, error: String } on failure.
static func use_recipe_checked(pd: Node, item_id: String, qty: int = 1) -> Dictionary:
	var def: Dictionary = pd.get_recipe_def(item_id)
	var effect := str((def.get("boost", {}) as Dictionary).get("effect", ""))
	if not effect in pd.SERVER_BOOST_EFFECTS:
		return use_recipe(pd, item_id, qty)

	var n: int = mini(maxi(qty, 0), pd.get_recipe_count(item_id))
	if n <= 0:
		return {"used": 0}
	if pd.get_node_or_null("/root/MarketplaceAccount") == null \
			or not MarketplaceAccount.has_account():
		return {"used": 0, "error": "Connect to the internet to use this recipe — its boost applies to online missions."}

	var res: Dictionary = await MarketplaceAccount.activate_mission_boost(n)
	if not res.get("ok", false):
		return {"used": 0, "error": str(res.get("error", "Couldn't activate the boost."))}

	var summary := use_recipe(pd, item_id, n)
	## Match the local countdown to the server's authoritative end time.
	if int(summary.get("used", 0)) > 0 and pd.active_boosts.has(effect):
		pd.active_boosts[effect]["expires_at"] = float(res.get("boost_until", 0.0))
		_boosts_touched(pd)
	return summary



## ── Daily Bonus ────────────────────────────────────────────────

## Returns true if the player can claim today's daily bonus.
static func can_claim_daily(pd: Node) -> bool:
	if pd.daily_last_claim == 0.0:
		return true  ## Never claimed
	var now := TrustedClock.now()
	if pd.daily_last_claim > now + 300.0:
		pd.daily_last_claim = now
		pd.save_data()
	var hours_since_claim: float = (now - pd.daily_last_claim) / 3600.0
	return hours_since_claim >= pd.DAILY_RESET_HOURS


## Returns the reward amount for the current streak day (next claim).
## Reward the player will get for their NEXT claim (see _daily_reward_for_day
## for the exponential curve + week bonus).
static func get_daily_bonus_amount(pd: Node) -> int:
	return _daily_reward_for_day(pd, pd.daily_streak + 1)


## Reward for a given streak day. EXPONENTIAL main reward that grows from the
## day-1 base (100,000) at DAILY_GROWTH_RATE per day, hard-capped at
## DAILY_BONUS_MAX (1B) which it reaches on day 365; plus a flat week bonus
## (DAILY_BONUS_WEEK_BONUS) for each completed 7-day period, added on top of the
## capped main reward.
##   Day 1  = 100,000 (+0 week)        Day 7  ≈ 117k   + 100,000 week
##   Day 14 ≈ 139k    + 200,000 week   Day 365 = 1,000,000,000 + week bonus
static func _daily_reward_for_day(pd: Node, day: int) -> int:
	if day < 1:
		day = 1
	## Main reward: base * rate^(day-1), clamped to the 1B cap (day >= 365).
	var main: float = pd.DAILY_BONUS_BASE * pow(pd.DAILY_GROWTH_RATE, day - 1)
	var reward := int(round(min(main, float(pd.DAILY_BONUS_MAX))))
	## Equipped black_pearl "daily_bonus" jewelry scales the MAIN reward only
	## (the flat week bonus stays a stable floor). Null-safe.
	if pd.get_node_or_null("/root/Business") != null:
		reward = int(round(reward * Business.jewelry_bonus.daily_bonus_multiplier()))
	## Extra flat bonus for each completed 7-day period of the streak.
	reward += pd.DAILY_BONUS_WEEK_BONUS * int(day / 7)
	return reward


## Claims the daily bonus. Returns the pd.coins awarded, or 0 if not available.
static func claim_daily_bonus(pd: Node) -> int:
	if not can_claim_daily(pd):
		return 0

	var now := TrustedClock.now()

	## Check if streak should reset (missed more than DAILY_GRACE_HOURS)
	if pd.daily_last_claim > 0.0:
		var hours_since_claim: float = (now - pd.daily_last_claim) / 3600.0
		if hours_since_claim >= pd.DAILY_GRACE_HOURS:
			pd.daily_streak = 0  ## Streak broken — reset

	pd.daily_streak += 1
	pd.daily_last_claim = now
	if pd.get_node_or_null("/root/GameNotification") != null:
		GameNotification.remove_matching("🎁 Daily Bonus Ready", "home")

	var reward := _daily_reward_for_day(pd, pd.daily_streak)

	pd.coins += reward
	pd.save_data()
	pd.data_changed.emit()
	if pd.get_node_or_null("/root/Achievements") != null:
		Achievements.record_daily_streak(pd.daily_streak)
	return reward



## ── Marketplace Refresh Limit ──────────────────────────────────

## Integer day index (UTC-based) used to reset the daily refresh counter.
static func _current_day_index(pd: Node) -> int:
	return int(TrustedClock.now() / 86400.0)

## Resets the daily refresh counter when the calendar day changes.
static func _roll_over_market_refresh_day(pd: Node) -> void:
	var today := _current_day_index(pd)
	if pd.market_refresh_day != today:
		pd.market_refresh_day = today
		pd.market_refreshes_used = 0

## Total prestige bonus refreshes granted at the player's current level.
static func get_market_refresh_prestige_bonus(pd: Node) -> int:
	var lvl: int = pd.get_prestige_level("market_refresh")
	if lvl <= 0:
		return 0
	lvl = clampi(lvl, 1, pd.MARKET_REFRESH_PRESTIGE_BONUS.size())
	return pd.MARKET_REFRESH_PRESTIGE_BONUS[lvl - 1]

## Total refreshes allowed today (base + prestige bonus).
static func get_market_refresh_limit(pd: Node) -> int:
	return pd.MARKET_REFRESH_BASE + get_market_refresh_prestige_bonus(pd)

## Refreshes remaining today.
static func get_market_refreshes_remaining(pd: Node) -> int:
	_roll_over_market_refresh_day(pd)
	return maxi(0, get_market_refresh_limit(pd) - pd.market_refreshes_used)

## True if the player can pay for another refresh today (has budget and allowance).
static func can_refresh_market(pd: Node) -> bool:
	return pd.coins >= pd.MARKET_REFRESH_COST and get_market_refreshes_remaining(pd) > 0

## Consumes one daily refresh allowance. Returns true if allowed.
## Does NOT deduct pd.coins — the caller handles the coin cost.
static func use_market_refresh(pd: Node) -> bool:
	_roll_over_market_refresh_day(pd)
	if get_market_refreshes_remaining(pd) <= 0:
		return false
	pd.market_refreshes_used += 1
	return true


## ── Mission Board Refresh Limit ────────────────────────────────

## Resets the daily mission-reroll counter when the calendar day changes.
static func _roll_over_mission_refresh_day(pd: Node) -> void:
	var today := _current_day_index(pd)
	if pd.mission_refresh_day != today:
		pd.mission_refresh_day = today
		pd.mission_refreshes_used = 0

## Total prestige bonus mission rerolls granted at the player's current level.
static func get_mission_refresh_prestige_bonus(pd: Node) -> int:
	var lvl: int = pd.get_prestige_level("mission_refresh")
	if lvl <= 0:
		return 0
	lvl = clampi(lvl, 1, pd.MISSION_REFRESH_PRESTIGE_BONUS.size())
	return pd.MISSION_REFRESH_PRESTIGE_BONUS[lvl - 1]

## Total mission rerolls allowed today (base + prestige bonus).
static func get_mission_refresh_limit(pd: Node) -> int:
	return pd.MISSION_REFRESH_BASE + get_mission_refresh_prestige_bonus(pd)

## Mission rerolls remaining today.
static func get_mission_refreshes_remaining(pd: Node) -> int:
	_roll_over_mission_refresh_day(pd)
	return maxi(0, get_mission_refresh_limit(pd) - pd.mission_refreshes_used)

## True if the player can pay for another mission reroll today.
static func can_refresh_mission(pd: Node) -> bool:
	return pd.coins >= pd.MISSION_REFRESH_COST and get_mission_refreshes_remaining(pd) > 0

## Consumes one daily mission-reroll allowance. Returns true if allowed.
## Does NOT deduct pd.coins — the caller handles the coin cost.
static func use_mission_refresh(pd: Node) -> bool:
	_roll_over_mission_refresh_day(pd)
	if get_mission_refreshes_remaining(pd) <= 0:
		return false
	pd.mission_refreshes_used += 1
	return true


## Returns the current daily streak.
static func get_daily_streak(pd: Node) -> int:
	return pd.daily_streak


## Returns seconds until next daily bonus is available (0 if claimable now).
static func get_daily_cooldown_remaining(pd: Node) -> float:
	if pd.daily_last_claim == 0.0:
		return 0.0
	var now := TrustedClock.now()
	if pd.daily_last_claim > now + 300.0:
		pd.daily_last_claim = now
		pd.save_data()
	var elapsed: float = now - pd.daily_last_claim
	var remaining: float = (pd.DAILY_RESET_HOURS * 3600.0) - elapsed
	return maxf(0.0, remaining)


static func to_dict(pd: Node) -> Dictionary:
	return {
		"active_boosts": pd.active_boosts,
		"boost_use_counts": pd.boost_use_counts,
		"daily_last_claim": pd.daily_last_claim,
		"daily_streak": pd.daily_streak,
		"market_refresh_day": pd.market_refresh_day,
		"market_refreshes_used": pd.market_refreshes_used,
		"mission_refresh_day": pd.mission_refresh_day,
		"mission_refreshes_used": pd.mission_refreshes_used,
	}


static func from_dict(pd: Node, data: Dictionary) -> void:
	var ab = data.get("active_boosts", {})
	pd.active_boosts = ab if ab is Dictionary else {}
	var buc = data.get("boost_use_counts", {})
	pd.boost_use_counts = buc if buc is Dictionary else {}
	pd.daily_last_claim = int(data.get("daily_last_claim", 0))
	pd.daily_streak = int(data.get("daily_streak", 0))
	pd.market_refresh_day = int(data.get("market_refresh_day", -1))
	pd.market_refreshes_used = int(data.get("market_refreshes_used", 0))
	pd.mission_refresh_day = int(data.get("mission_refresh_day", -1))
	pd.mission_refreshes_used = int(data.get("mission_refreshes_used", 0))


