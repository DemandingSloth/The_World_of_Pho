class_name Bouquets
extends RefCounted
## Flower Shop extra: flower bouquets in vases.
##
## A bouquet = a vase (tier 1..5, bought at the Marketplace) + a 5-digit flower
## code. Each digit picks a flower from FLOWER_PLANT_TYPES (0 = Sunflower …
## 6 = Zappodills); digits may repeat. Making one uses 10 of the flower for
## EACH slot (a code with two 4s needs 20 Cactus Flowers) plus one vase.
##
## Bouquets are items: key "bouquet:<vase>_<code>" (e.g. bouquet:3_45246),
## stacked per identical bouquet. They can be shown on the profile, gifted /
## traded, kept in the Display Gallery, and sold back to the game for
## (your sell price of all 50 flowers, bonuses included, × 10) + the vase's price.
## Making them needs the Flower Shop at Level 1+ and slotted, unless maxed.
##
## The art is generated: the vase (Assets/business_district/vases/vase_<n>.png,
## or a drawn placeholder) with the flowers' _collected sprites arranged above
## it, each joined to the vase mouth by a brown turtle-drawn stem.

const CAT := "bouquet"
const VASE_CAT := "vase"
const SHOP_ID := "flower"
const SLOTS := 5
const FLOWERS_PER_SLOT := 10
const SELL_MULT := 10

## Digit -> GardenData.PlantType (Sunflower, Lavender, Purple Lotus, Pink
## Clover, Cactus Flower, Violink, Zappodills).
const FLOWER_PLANT_TYPES: Array[int] = [5, 9, 10, 11, 12, 13, 14]

## Vases, tier 1..5 (index 0 unused).
const VASE_NAMES: Array[String] = ["", "Clay Vase", "Glass Vase", "Porcelain Vase", "Crystal Vase", "Golden Vase"]
const VASE_PRICES: Array[int] = [0, 1_000, 10_000, 50_000, 250_000, 1_000_000]
const VASE_COLORS: Array[Color] = [
	Color(1, 1, 1),
	Color(0.72, 0.42, 0.25),   ## clay
	Color(0.55, 0.80, 0.90),   ## glass
	Color(0.92, 0.92, 0.96),   ## porcelain
	Color(0.70, 0.55, 0.95),   ## crystal
	Color(1.00, 0.80, 0.25),   ## gold
]
const VASE_PATH := "res://Assets/business_district/vases/vase_%d.png"
const MAX_VASE := 5

## Art canvas.
const ART_W := 128
const ART_H := 160
const VASE_W := 64
const VASE_H := 96
const FLOWER_PX := 30
const STEM_COLOR := Color(0.42, 0.26, 0.12)

static var _tex_cache: Dictionary = {}
static var _sprite_cache: Dictionary = {}


## ── Flowers ──────────────────────────────────────────────────────

static func flower_count() -> int:
	return FLOWER_PLANT_TYPES.size()

static func flower_plant_type(digit: int) -> int:
	return FLOWER_PLANT_TYPES[clampi(digit, 0, flower_count() - 1)]

static func flower_crop_id(digit: int) -> String:
	for c in PlayerData.CROP_DEFS:
		if int(c["plant_type"]) == flower_plant_type(digit):
			return str(c["id"])
	return ""

static func flower_name(digit: int) -> String:
	var pt := flower_plant_type(digit)
	return str(GardenData.PLANT_DEFS[pt].get("name", "Flower")) if pt < GardenData.PLANT_DEFS.size() else "Flower"

static func flower_base_value(digit: int) -> int:
	return int(PlayerData.get_crop_def(flower_crop_id(digit)).get("base_price", 0))

static func flower_sprite_path(digit: int) -> String:
	return str(PlayerData.get_crop_def(flower_crop_id(digit)).get("sprite", ""))


## ── Ids ──────────────────────────────────────────────────────────

static func make_id(vase: int, code: String) -> String:
	return "%d_%s" % [vase, code]

static func key_for(vase: int, code: String) -> String:
	return "%s:%s" % [CAT, make_id(vase, code)]

## "3_45246" -> [3, "45246"]; invalid -> [0, ""].
static func parse_id(id: String) -> Array:
	var idx := id.find("_")
	if idx <= 0:
		return [0, ""]
	var v_s := id.substr(0, idx)
	var code := id.substr(idx + 1)
	if not v_s.is_valid_int():
		return [0, ""]
	var vase := int(v_s)
	if vase < 1 or vase > MAX_VASE or not is_valid_code(code):
		return [0, ""]
	return [vase, code]

static func is_valid_id(id: String) -> bool:
	return int(parse_id(id)[0]) > 0

static func is_valid_code(code: String) -> bool:
	if code.length() != SLOTS:
		return false
	for ch in code:
		if not ch.is_valid_int() or int(ch) < 0 or int(ch) >= flower_count():
			return false
	return true

static func display_name_for_id(id: String) -> String:
	var p := parse_id(id)
	if int(p[0]) <= 0:
		return "Bouquet"
	return "Bouquet in a %s" % VASE_NAMES[int(p[0])]

## "Cactus Flower, Violink, Pink Clover, Cactus Flower, Zappodills"
static func flowers_text(code: String) -> String:
	var names: Array[String] = []
	for ch in code:
		names.append(flower_name(int(ch)))
	return ", ".join(names)


## ── Vases ────────────────────────────────────────────────────────

static func vase_key(tier: int) -> String:
	return "%s:%d" % [VASE_CAT, tier]

static func is_valid_vase_id(id: String) -> bool:
	return id.is_valid_int() and int(id) >= 1 and int(id) <= MAX_VASE

static func vase_count(tier: int) -> int:
	return int(PlayerData.vases.get(tier, 0))

static func vase_display_name(id: String) -> String:
	return VASE_NAMES[int(id)] if is_valid_vase_id(id) else "Vase"

## Buys `qty` vases at the Marketplace. Returns { ok } or { ok=false, message }.
static func buy_vase(tier: int, qty: int = 1) -> Dictionary:
	if tier < 1 or tier > MAX_VASE or qty <= 0:
		return {"ok": false, "message": "Pick a vase."}
	var cost := VASE_PRICES[tier] * qty
	if PlayerData.coins < cost:
		return {"ok": false, "message": "Not enough coins."}
	PlayerData.coins -= cost
	PlayerData.vases[tier] = vase_count(tier) + qty
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	return {"ok": true}


## ── Making / values ──────────────────────────────────────────────

## crop_id -> flowers needed for a code (10 per slot, repeats add up).
static func requirements(code: String) -> Dictionary:
	var need: Dictionary = {}
	for ch in code:
		var cid := flower_crop_id(int(ch))
		need[cid] = int(need.get(cid, 0)) + FLOWERS_PER_SLOT
	return need

static func shop_level() -> int:
	return Business.district.get_level(SHOP_ID)

static func unlocked() -> bool:
	return shop_level() >= 1

## Making bouquets works while the Flower Shop is slotted, or any time once maxed.
static func can_make_now() -> bool:
	return unlocked() and Business.district.is_bonus_active(SHOP_ID)

## Uses the flowers + one vase and adds the bouquet. Returns { ok, id } or
## { ok=false, message }.
static func make(vase: int, code: String) -> Dictionary:
	if not unlocked():
		return {"ok": false, "message": "Bouquets unlock at Flower Shop Level 1."}
	if not Business.district.is_bonus_active(SHOP_ID):
		return {"ok": false, "message": "Put the Flower Shop in a district slot (or max it) to make bouquets."}
	if vase < 1 or vase > MAX_VASE or vase_count(vase) <= 0:
		return {"ok": false, "message": "You need a %s. Buy one at the Marketplace." % VASE_NAMES[clampi(vase, 1, MAX_VASE)]}
	if not is_valid_code(code):
		return {"ok": false, "message": "Pick a flower for all %d slots." % SLOTS}
	var need := requirements(code)
	for cid in need:
		if PlayerData.get_crop_count(str(cid)) < int(need[cid]):
			return {"ok": false, "message": "You need %d %s." % [int(need[cid]),
				str(PlayerData.get_crop_def(str(cid)).get("name", cid))]}
	for cid in need:
		PlayerData.crops[cid] = PlayerData.get_crop_count(str(cid)) - int(need[cid])
		if int(PlayerData.crops[cid]) <= 0:
			PlayerData.crops.erase(cid)
	PlayerData.vases[vase] = vase_count(vase) - 1
	if int(PlayerData.vases[vase]) <= 0:
		PlayerData.vases.erase(vase)
	var id := make_id(vase, code)
	PlayerData.bouquets[id] = int(PlayerData.bouquets.get(id, 0)) + 1
	PlayerData.save_data()
	PlayerData.data_changed.emit()
	return {"ok": true, "id": id}

## Sell value: (YOUR sell price of all 50 flowers, with every selling bonus —
## prestige, Flower Shop, guild, jewelry) × 10 + the vase's price. Computed live,
## so it always matches what selling pays right now.
static func sell_value(id: String) -> int:
	return _value(id, 2)

## Same, but with each flower's sell value BEFORE the jewelry bonus (XP basis,
## matching how crop sales award XP).
static func sell_value_pre_jewelry(id: String) -> int:
	return _value(id, 1)

## No bonuses at all (base flower values). Used for trades.
static func base_value(id: String) -> int:
	return _value(id, 0)

## mode 0 = base, 1 = bonuses without jewelry, 2 = all bonuses.
static func _value(id: String, mode: int) -> int:
	var p := parse_id(id)
	if int(p[0]) <= 0:
		return 0
	var flowers := 0
	for ch in str(p[1]):
		var cid := flower_crop_id(int(ch))
		var unit: int
		match mode:
			2: unit = PlayerData.get_crop_sell_price(cid)
			1: unit = PlayerData.get_crop_sell_value(cid)
			_: unit = flower_base_value(int(ch))
		flowers += unit * FLOWERS_PER_SLOT
	return flowers * SELL_MULT + VASE_PRICES[int(p[0])]

static func count(id: String) -> int:
	return int(PlayerData.bouquets.get(id, 0))

static func owned_ids() -> Array[String]:
	var out: Array[String] = []
	for id in PlayerData.bouquets:
		if int(PlayerData.bouquets[id]) > 0:
			out.append(str(id))
	out.sort()
	return out

## Sells `qty` bouquets back to the game (coins + XP). Returns how many sold.
static func sell(id: String, qty: int) -> int:
	qty = mini(qty, count(id))
	if qty <= 0:
		return 0
	PlayerData.bouquets[id] = count(id) - qty
	if int(PlayerData.bouquets[id]) <= 0:
		PlayerData.bouquets.erase(id)
	## Price worked out at the moment of sale, with the bonuses active now.
	PlayerData.coins += sell_value(id) * qty
	## XP from the pre-jewelry value, like crop sales.
	PlayerData.award_xp(sell_value_pre_jewelry(id) * qty / 2)   ## saves + emits
	return qty


## ── Art ──────────────────────────────────────────────────────────

## The bouquet picture (ART_W × ART_H). Cached per id.
static func texture(id: String) -> Texture2D:
	if _tex_cache.has(id):
		return _tex_cache[id]
	var p := parse_id(id)
	if int(p[0]) <= 0:
		return null
	var img := render(int(p[0]), str(p[1]))
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[id] = tex
	return tex

## Small icon for lists / dropdowns (48 px tall).
static func icon(id: String) -> Texture2D:
	var ck := "icon_" + id
	if _tex_cache.has(ck):
		return _tex_cache[ck]
	var p := parse_id(id)
	if int(p[0]) <= 0:
		return null
	var img := render(int(p[0]), str(p[1]))
	img.resize(int(48.0 * ART_W / ART_H), 48, Image.INTERPOLATE_BILINEAR)
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[ck] = tex
	return tex

static func vase_icon(tier: int) -> Texture2D:
	var ck := "vase_%d" % tier
	if _tex_cache.has(ck):
		return _tex_cache[ck]
	var img := _vase_image(tier)
	img.resize(32, 48, Image.INTERPOLATE_BILINEAR)
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[ck] = tex
	return tex

## Draws the full bouquet into a new image. A partial code (fewer than 5 valid
## digits, used for the live preview) draws just those flowers.
static func render(vase: int, code: String) -> Image:
	var img := Image.create(ART_W, ART_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var mouth := Vector2(ART_W / 2.0, float(ART_H - VASE_H) + 6.0)
	var digits: Array[int] = []
	for ch in code:
		if ch.is_valid_int() and int(ch) < flower_count():
			digits.append(int(ch))
	var spots := _flower_spots(digits.size(), mouth)
	## 1. Stems (turtle) — drawn first so the vase covers their base.
	for i in range(digits.size()):
		_turtle_stem(img, mouth + Vector2(0, 14), spots[i], i, digits.size())
	## 2. Vase.
	var v := _vase_image(vase)
	var vpos := Vector2i(int(ART_W / 2.0 - VASE_W / 2.0), ART_H - VASE_H)
	img.blend_rect(v, Rect2i(0, 0, v.get_width(), v.get_height()), vpos)
	## 3. Flowers on top, centred on the stem ends, tilted outward.
	for i in range(digits.size()):
		var s := _rotated_flower(digits[i], _tilt_deg(i, digits.size()))
		if s == null:
			continue
		var at := Vector2i(int(spots[i].x - s.get_width() / 2.0), int(spots[i].y - s.get_height() / 2.0))
		img.blend_rect(s, Rect2i(0, 0, s.get_width(), s.get_height()), at)
	return img

## Flower centres fanned in an arc above the vase mouth (middle one highest).
static func _flower_spots(n: int, mouth: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if n <= 0:
		return out
	for i in range(n):
		var t := 0.5 if n == 1 else float(i) / float(n - 1)
		var ang := deg_to_rad(lerpf(205.0, 335.0, t))   ## left .. right, pointing up
		var r := 46.0 + (8.0 if i % 2 == 0 else 0.0)
		out.append(mouth + Vector2(cos(ang), sin(ang)) * r)
	return out

## Outward tilt (degrees, + = clockwise / leaning right) for flower i of n.
## With 5 flowers: -45, -25, 0, +25, +45. Fewer flowers (preview) follow the
## same curve by position.
static func _tilt_deg(i: int, n: int) -> float:
	if n <= 1:
		return 0.0
	var u := float(i) / float(n - 1) * 2.0 - 1.0   ## -1 (left) .. +1 (right)
	var a := absf(u)
	var deg := a * 50.0 if a <= 0.5 else 25.0 + (a - 0.5) * 40.0
	return deg * signf(u)

## A flower sprite rotated by `deg` (nearest-neighbour, keeps pixel art crisp),
## on a canvas big enough for the rotated corners. Cached.
static func _rotated_flower(digit: int, deg: float) -> Image:
	var src := _flower_image(digit)
	if src == null or is_zero_approx(deg):
		return src
	var ck := "flower_%d_rot_%d" % [digit, int(round(deg))]
	if _sprite_cache.has(ck):
		return _sprite_cache[ck]
	var sw := src.get_width()
	var sh := src.get_height()
	var side := int(ceil(sqrt(float(sw * sw + sh * sh)))) + 1
	var out := Image.create(side, side, false, Image.FORMAT_RGBA8)
	out.fill(Color(0, 0, 0, 0))
	var th := deg_to_rad(deg)
	var c := cos(th)
	var s := sin(th)
	var scx := sw / 2.0
	var scy := sh / 2.0
	var dc := side / 2.0
	for y in range(side):
		for x in range(side):
			## Inverse-map each output pixel back into the source sprite.
			var dx := float(x) + 0.5 - dc
			var dy := float(y) + 0.5 - dc
			var sx := int(floor(c * dx + s * dy + scx))
			var sy := int(floor(-s * dx + c * dy + scy))
			if sx >= 0 and sy >= 0 and sx < sw and sy < sh:
				out.set_pixel(x, y, src.get_pixel(sx, sy))
	_sprite_cache[ck] = out
	return out

## Turtle graphics: start at the vase mouth heading straight up, then each step
## turn a little toward the flower and move forward, drawing a 3 px brown line —
## a gently curved stem. Stops when it reaches the flower.
static func _turtle_stem(img: Image, start: Vector2, target: Vector2, i: int, n: int) -> void:
	var pos := start
	var heading := -PI / 2.0 + (float(i) - float(n - 1) / 2.0) * 0.12   ## slight fan at the base
	var step := 2.0
	for _k in range(200):
		var to := target - pos
		if to.length() <= step:
			break
		var want := to.angle()
		heading = lerp_angle(heading, want, 0.12)
		var next := pos + Vector2(cos(heading), sin(heading)) * step
		_line(img, pos, next, STEM_COLOR, 3)
		pos = next

static func _line(img: Image, a: Vector2, b: Vector2, c: Color, width: int) -> void:
	var steps := int(ceil(a.distance_to(b))) + 1
	for s in range(steps + 1):
		var p := a.lerp(b, float(s) / float(maxi(steps, 1)))
		for dx in range(-(width / 2), width - width / 2):
			for dy in range(-(width / 2), width - width / 2):
				var x := int(round(p.x)) + dx
				var y := int(round(p.y)) + dy
				if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
					img.set_pixel(x, y, c)

## A flower's _collected sprite scaled (nearest, pixel-art) so its longest
## side is FLOWER_PX.
static func _flower_image(digit: int) -> Image:
	var ck := "flower_%d" % digit
	if _sprite_cache.has(ck):
		return _sprite_cache[ck]
	var path := flower_sprite_path(digit)
	if path == "" or not ResourceLoader.exists(path):
		return null
	var tex: Texture2D = load(path)
	if tex == null:
		return null
	var img: Image = tex.get_image().duplicate() as Image
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var longest := maxi(img.get_width(), img.get_height())
	var sc := float(FLOWER_PX) / float(maxi(longest, 1))
	img.resize(maxi(1, int(round(img.get_width() * sc))), maxi(1, int(round(img.get_height() * sc))),
		Image.INTERPOLATE_NEAREST)
	_sprite_cache[ck] = img
	return img

## The vase picture (VASE_W × VASE_H): your sprite if the file exists,
## otherwise a drawn placeholder in the vase's color.
static func _vase_image(tier: int) -> Image:
	var ck := "vase_img_%d" % tier
	if _sprite_cache.has(ck):
		return (_sprite_cache[ck] as Image).duplicate() as Image
	var img: Image = null
	var path := VASE_PATH % tier
	if ResourceLoader.exists(path):
		var tex: Texture2D = load(path)
		if tex != null:
			img = tex.get_image().duplicate() as Image
			if img.is_compressed():
				img.decompress()
			img.convert(Image.FORMAT_RGBA8)
			img.resize(VASE_W, VASE_H, Image.INTERPOLATE_NEAREST)
	if img == null:
		img = _placeholder_vase(tier)
	_sprite_cache[ck] = img
	return img.duplicate() as Image

## Simple drawn vase: narrow neck, round belly, flat foot, with an outline and
## a highlight stripe. Color by tier.
static func _placeholder_vase(tier: int) -> Image:
	var img := Image.create(VASE_W, VASE_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var base: Color = VASE_COLORS[clampi(tier, 1, MAX_VASE)]
	var dark := base.darkened(0.45)
	var light := base.lightened(0.35)
	var cx := VASE_W / 2.0
	for y in range(VASE_H):
		var t := float(y) / float(VASE_H - 1)
		var half: float
		if t < 0.08:
			half = 13.0                                    ## lip
		elif t < 0.25:
			half = lerpf(10.0, 12.0, (t - 0.08) / 0.17)    ## neck
		elif t < 0.85:
			half = 12.0 + 18.0 * sin((t - 0.25) / 0.60 * PI)  ## belly
		else:
			half = lerpf(14.0, 11.0, (t - 0.85) / 0.15)    ## foot
		for x in range(VASE_W):
			var dx := absf(float(x) + 0.5 - cx)
			if dx > half:
				continue
			var c := base
			if dx > half - 1.5 or y == 0 or y == VASE_H - 1:
				c = dark                                   ## outline
			elif float(x) < cx - half * 0.35 and float(x) > cx - half * 0.6:
				c = light                                  ## highlight
			if tier == MAX_VASE and (y % 12 == 6) and dx < half - 2.0:
				c = base.lightened(0.5)                    ## gold bands
			img.set_pixel(x, y, c)
	return img
