extends Node

## Autoload: Business
## Lazy-initialized hub for all Business subsystems.
## Child nodes are only instantiated on first property access so players who
## never open Business features pay zero startup cost.

const JEWELRY_BONUS_UID := "uid://c30vt0iu4p6hc"
const BUSINESS_DISTRICT_UID := "uid://ddweqnygfylw7"
const LUCKY_LOOT_UID := "uid://bsdrd65hojva2"
const BANK_INVEST_UID := "uid://chwmlg186l4hg"
const MONEY_GUN_UID := "uid://dcdehi8x5f8ph"

var _jewelry_bonus: Node = null
var _district: Node = null
var _lucky_loot: Node = null
var _bank_invest: Node = null
var _money_gun: Node = null

var jewelry_bonus: Node:
	get:
		if _jewelry_bonus == null:
			var script: GDScript = load(JEWELRY_BONUS_UID) as GDScript
			_jewelry_bonus = script.new()
			_jewelry_bonus.name = "JewelryBonus"
			add_child(_jewelry_bonus)
		return _jewelry_bonus

var district: Node:
	get:
		if _district == null:
			var script: GDScript = load(BUSINESS_DISTRICT_UID) as GDScript
			_district = script.new()
			_district.name = "BusinessDistrict"
			add_child(_district)
		return _district

var lucky_loot: Node:
	get:
		if _lucky_loot == null:
			var script: GDScript = load(LUCKY_LOOT_UID) as GDScript
			_lucky_loot = script.new()
			_lucky_loot.name = "LuckyLoot"
			add_child(_lucky_loot)
		return _lucky_loot

var bank_invest: Node:
	get:
		if _bank_invest == null:
			var script: GDScript = load(BANK_INVEST_UID) as GDScript
			_bank_invest = script.new()
			_bank_invest.name = "BankInvest"
			add_child(_bank_invest)
		return _bank_invest

var money_gun: Node:
	get:
		if _money_gun == null:
			var script: GDScript = load(MONEY_GUN_UID) as GDScript
			_money_gun = script.new()
			_money_gun.name = "MoneyGun"
			add_child(_money_gun)
		return _money_gun

func is_district_loaded() -> bool:
	return _district != null and is_instance_valid(_district)
