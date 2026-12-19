extends Node

## Autoload: World
## Lazy-initialized hub for World feature subsystems (Garden, Orchard, DeepMine, Workshop, HorseRacing).
## Child nodes are only instantiated on first property access so players who
## never open a given feature pay zero startup cost.

signal garden_ready(garden_node: Node)

const GARDEN_UID := "uid://dmjq0io8t2ocf"
const ORCHARD_UID := "uid://dch4twkb8swb4"
const DEEP_MINE_UID := "uid://bd3wta0kcejy3"
const WORKSHOP_UID := "uid://c1vq2157qixtr"
const HORSE_RACING_UID := "uid://xusxxumeuxeo"

var _garden: Node = null
var _orchard: Node = null
var _deep_mine: Node = null
var _workshop: Node = null
var _horse_racing: Node = null

var garden: Node:
	get:
		if _garden == null:
			var script: GDScript = load(GARDEN_UID) as GDScript
			_garden = script.new()
			_garden.name = "Garden"
			add_child(_garden)
			garden_ready.emit(_garden)
		return _garden

var orchard: Node:
	get:
		if _orchard == null:
			var script: GDScript = load(ORCHARD_UID) as GDScript
			_orchard = script.new()
			_orchard.name = "Orchard"
			add_child(_orchard)
		return _orchard

var deep_mine: Node:
	get:
		if _deep_mine == null:
			var script: GDScript = load(DEEP_MINE_UID) as GDScript
			_deep_mine = script.new()
			_deep_mine.name = "DeepMine"
			add_child(_deep_mine)
		return _deep_mine

var workshop: Node:
	get:
		if _workshop == null:
			var script: GDScript = load(WORKSHOP_UID) as GDScript
			_workshop = script.new()
			_workshop.name = "Workshop"
			add_child(_workshop)
		return _workshop

var horse_racing: Node:
	get:
		if _horse_racing == null:
			var script: GDScript = load(HORSE_RACING_UID) as GDScript
			_horse_racing = script.new()
			_horse_racing.name = "HorseRacing"
			add_child(_horse_racing)
		return _horse_racing

func is_garden_loaded() -> bool:
	return _garden != null and is_instance_valid(_garden)

func is_orchard_loaded() -> bool:
	return _orchard != null and is_instance_valid(_orchard)

func is_workshop_loaded() -> bool:
	return _workshop != null and is_instance_valid(_workshop)
