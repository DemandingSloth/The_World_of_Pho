class_name HotbarConfig
extends RefCounted
## Player-chosen hotbar. Home is always the first button; the player picks the
## other 5 from SCREENS (Settings → 🔧 Customise Hotbar). Stored locally in
## user://hotbar.cfg (a UI preference, so it isn't part of the game save).

const SLOTS := 5
const SAVE_PATH := "user://hotbar.cfg"
const DEFAULT := ["guilds", "marketplace", "mission_board", "garden", "mining"]

## Every screen that can sit on the hotbar, grouped for the picker.
##   id    = ScreenNavigator screen name
##   short = hotbar button text (keep short: 6 buttons share one row)
##   name  = picker label
const SCREENS := [
	{ "group": "🏠 Home", "id": "town",            "short": "Town",      "name": "Town" },
	{ "group": "🏠 Home", "id": "inventory",       "short": "Inventory", "name": "Inventory" },
	{ "group": "🏠 Home", "id": "marketplace",     "short": "Market",    "name": "Marketplace" },
	{ "group": "🏠 Home", "id": "online_marketplace", "short": "Online",  "name": "Online Market" },
	{ "group": "🏠 Home", "id": "achievements",    "short": "Achieve",   "name": "Achievements" },
	{ "group": "🏠 Home", "id": "workshop",        "short": "Workshop",  "name": "Workshop" },
	{ "group": "🏠 Home", "id": "guilds",          "short": "Guild",     "name": "Guild" },
	{ "group": "🏠 Home", "id": "active_bonuses",  "short": "Bonuses",   "name": "Active Bonuses" },
	{ "group": "🏠 Home", "id": "trades",          "short": "Trades",    "name": "Trades" },
	{ "group": "🏠 Home", "id": "notifications",   "short": "Alerts",    "name": "Notifications" },
	{ "group": "🏠 Home", "id": "money_gun",       "short": "Money Gun", "name": "Money Gun" },
	{ "group": "🏠 Home", "id": "equipment",       "short": "Jewelry",   "name": "Jewelry (Equipment)" },
	{ "group": "🏘 Town", "id": "mission_board",   "short": "Missions",  "name": "Mission Board" },
	{ "group": "🏘 Town", "id": "school",          "short": "School",    "name": "School" },
	{ "group": "🏘 Town", "id": "games",           "short": "Games",     "name": "Games", "level": 4 },
	{ "group": "🏘 Town", "id": "prestige",        "short": "Prestige",  "name": "Prestige" },
	{ "group": "🏘 Town", "id": "profile",         "short": "Profile",   "name": "My Profile" },
	{ "group": "🏘 Town", "id": "crowd",           "short": "Crowd",     "name": "The Crowd (players)" },
	{ "group": "🌱 Garden", "id": "garden",        "short": "Garden",    "name": "Garden", "level": 1 },
	{ "group": "🌱 Garden", "id": "orchard",       "short": "Orchard",   "name": "Orchard", "level": 1 },
	{ "group": "⛏ Mines", "id": "mining",          "short": "Mines",     "name": "Mines", "level": 2 },
	{ "group": "⛏ Mines", "id": "gold_panning",    "short": "Panning",   "name": "Gold Panning", "level": 2 },
	{ "group": "⛏ Mines", "id": "prospectors",     "short": "Prospect",  "name": "Prospectors", "level": 10 },
	{ "group": "⛏ Mines", "id": "deep_mine",       "short": "Deep Mine", "name": "Deep Mine", "level": -1 },
	{ "group": "🐴 Equestrian", "id": "equestrian", "short": "Horses",   "name": "Equestrian Center" },
	{ "group": "🐴 Equestrian", "id": "stable",    "short": "Stable",    "name": "Stable" },
	{ "group": "🐴 Equestrian", "id": "pasture",   "short": "Pasture",   "name": "Pasture" },
	{ "group": "🐴 Equestrian", "id": "racetrack", "short": "Races",     "name": "Racetrack" },
	{ "group": "🏢 Business", "id": "business_district", "short": "Business", "name": "Business District", "level": 25 },
	{ "group": "🏢 Business", "id": "business_extras", "short": "Extras", "name": "Business Extras (all shops)", "level": 25 },
	{ "group": "🏢 Business", "id": "lucky_loot",   "short": "Lucky",     "name": "Mini-Games — Lucky's Lucky Loot", "level": 25, "shop": "lucky" },
	{ "group": "🏢 Business", "id": "bank_investments", "short": "Bank",  "name": "Investments — The Bank of Pho", "level": 25, "shop": "bank" },
	{ "group": "🏢 Business", "id": "wood_splitting", "short": "Wood",    "name": "Wood Splitting — Carpenter's Shop", "level": 25, "shop": "carpenter" },
	{ "group": "🏢 Business", "id": "fertilizer",   "short": "Fertilizer", "name": "Fertilizer — Seed Shop", "level": 25, "shop": "seed" },
	{ "group": "🏢 Business", "id": "tool_forge",   "short": "Forge",     "name": "Tool Forge — Miner's Source", "level": 25, "shop": "miners" },
	{ "group": "🏢 Business", "id": "bouquets",     "short": "Bouquets",  "name": "Bouquets — Flower Shop", "level": 25, "shop": "flower" },
	{ "group": "🏢 Business", "id": "houses",       "short": "Houses",    "name": "Houses — Carl's Construction", "level": 25, "shop": "carl" },
	{ "group": "🏢 Business", "id": "farmers",      "short": "Farmers",   "name": "Farmers — Farmer's Stand", "level": 25, "shop": "farmer" },
	{ "group": "🏢 Business", "id": "clam_market",  "short": "Clams",     "name": "Clam Market — The Black Pearl", "level": 25, "shop": "blackpearl" },
	{ "group": "🏢 Business", "id": "fruit_catch",  "short": "Fruit",     "name": "Fruit Catch — Lemonaid Stand", "level": 25, "shop": "lemonaid" },
	{ "group": "🏢 Business", "id": "jeweler_bench", "short": "Jeweler",  "name": "Jeweler's Bench — Jewelers", "level": 25, "shop": "jewelers" },
	{ "group": "🏢 Business", "id": "smoothie_bar", "short": "Smoothies", "name": "Smoothie Bar — Smoothie Shop", "level": 25, "shop": "smoothie" },
]

const SHOP_NAMES := {
	"lucky": "Lucky's", "bank": "Bank", "carpenter": "Carpenter's", "seed": "Seed Shop",
	"miners": "Miner's Source", "flower": "Flower Shop", "carl": "Carl's",
	"farmer": "Farmer's Stand", "blackpearl": "Black Pearl", "lemonaid": "Lemonaid Stand",
	"jewelers": "Jewelers", "smoothie": "Smoothie Shop",
}

static var _cached: Array = []


static func entry(id: String) -> Dictionary:
	for e in SCREENS:
		if e["id"] == id:
			return e
	return {}


## Player level needed for a screen (0 = none).
static func required_level(e: Dictionary) -> int:
	var lv := int(e.get("level", 0))
	if lv == -1:
		return DeepMineData.UNLOCK_LEVEL
	return lv


## "" when the screen can be opened now, otherwise a short lock reason.
static func lock_reason(id: String) -> String:
	var e := entry(id)
	if e.is_empty():
		return "🔒"
	var need := required_level(e)
	if PlayerData.level < need:
		return "🔒 Lv.%d" % need
	var shop := str(e.get("shop", ""))
	if shop != "" and BusinessDistrict.get_level(shop) < 1:
		return "🔒 %s Lv.1" % SHOP_NAMES.get(shop, shop)
	return ""


## The 5 chosen screen ids, in hotbar order.
static func selected() -> Array:
	if not _cached.is_empty():
		return _cached.duplicate()
	var cfg := ConfigFile.new()
	var out: Array = []
	if cfg.load(SAVE_PATH) == OK:
		for id in cfg.get_value("hotbar", "slots", []):
			if not entry(str(id)).is_empty() and not out.has(str(id)) and out.size() < SLOTS:
				out.append(str(id))
	else:
		out = DEFAULT.duplicate()
	_cached = out
	return out.duplicate()


static func save(ids: Array) -> void:
	_cached = ids.duplicate()
	var cfg := ConfigFile.new()
	cfg.set_value("hotbar", "slots", ids)
	cfg.save(SAVE_PATH)


## Opens the picker window as a child of `parent` (e.g. the Settings popup).
## Each tick saves straight away and refreshes the top bar.
static func open_picker(parent: Node) -> void:
	var chosen: Array = selected()
	## Host on the root viewport so it embeds like the Settings popup (a Window
	## parented to another Window opens as a separate OS window on desktop).
	var host: Window = parent.get_tree().root

	var win := Window.new()
	win.title = "Customise Hotbar"
	var vp := host.get_visible_rect().size
	win.size = Vector2i(int(min(vp.x - 20.0, 380.0)), int(min(vp.y - 60.0, 600.0)))
	win.unresizable = true
	win.always_on_top = true
	win.close_requested.connect(win.queue_free)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	win.add_child(panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	panel.add_child(outer)

	var info := Label.new()
	info.text = "Home is always first. Tick 5 screens for the other hotbar buttons."
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.add_theme_font_size_override("font_size", 12)
	outer.add_child(info)

	var count_lbl := Label.new()
	count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_lbl.add_theme_font_size_override("font_size", 13)
	count_lbl.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	outer.add_child(count_lbl)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 2)
	scroll.add_child(list)

	var boxes := {}   ## id -> CheckBox
	var refresh := func():
		count_lbl.text = "Selected: %d / %d" % [chosen.size(), SLOTS]
		for id in boxes:
			var cb: CheckBox = boxes[id]
			var e := entry(id)
			var lock := lock_reason(id)
			var slot := chosen.find(id)
			cb.set_pressed_no_signal(slot >= 0)
			## Locked screens are greyed out, but one already on the hotbar
			## can still be unticked.
			cb.disabled = lock != "" and slot < 0
			cb.text = str(e["name"])
			if slot >= 0:
				cb.text = "%d. %s" % [slot + 1, cb.text]
			if lock != "":
				cb.text += "  " + lock
			cb.modulate = Color(0.55, 0.55, 0.55) if lock != "" else Color.WHITE

	var last_group := ""
	for e in SCREENS:
		if e["group"] != last_group:
			last_group = e["group"]
			var g := Label.new()
			g.text = last_group
			g.add_theme_font_size_override("font_size", 13)
			g.add_theme_color_override("font_color", Color(0.55, 0.95, 0.55))
			list.add_child(g)
		var id: String = e["id"]
		var cb := CheckBox.new()
		cb.add_theme_font_size_override("font_size", 12)
		cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.toggled.connect(func(on: bool):
			if on and not chosen.has(id):
				if chosen.size() >= SLOTS:
					cb.set_pressed_no_signal(false)
					var warn := AcceptDialog.new()
					warn.title = "Hotbar full"
					warn.dialog_text = "You already have %d screens picked. Untick one first." % SLOTS
					warn.always_on_top = true
					warn.confirmed.connect(warn.queue_free)
					warn.canceled.connect(warn.queue_free)
					host.add_child(warn)
					warn.popup_centered()
					return
				chosen.append(id)
			elif not on:
				chosen.erase(id)
			save(chosen)
			host.get_tree().call_group("top_bar", "apply_hotbar")
			refresh.call())
		boxes[id] = cb
		list.add_child(cb)
	refresh.call()

	var close := Button.new()
	close.text = "Done"
	close.custom_minimum_size.y = 40
	close.pressed.connect(win.queue_free)
	outer.add_child(close)

	host.add_child(win)
	win.popup_centered()
