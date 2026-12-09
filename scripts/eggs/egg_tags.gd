class_name EggTags
extends RefCounted
## Egg hatch tags (for the upcoming egg system).
##
## Every egg gets a hidden random tag character when it's created. An egg only
## hatches for a player whose TAG is within the neighbour radius of the egg's.
##
## Player tag: the last character of the username, after stripping trailing
## spaces, lowercased (case never matters). A last character outside the
## alphabet below counts as "_".
##
## Alphabet (circular): a..z, then 0..9, then _, and _ wraps back to a. So "_"
## sits between "9" and "a", and "z" sits between "y" and "0".
##
## Neighbour radius: 0 = exact match only. Every source adds up, so they stack:
##   Smoothie Shop "Kindred Code" boost  +1  (Smoothies.egg_tag_neighbor_radius)
##   Moon Turtle Discord badge           +1  (DiscordBadges.egg_tag_neighbor_radius)
## Example: user "tony" (tag y) with radius 1 hatches x, y, z; radius 2 hatches
## w, x, y, z, 0. Add any new source to neighbor_radius() below.

const ALPHABET := "abcdefghijklmnopqrstuvwxyz0123456789_"
const FALLBACK_TAG := "_"


## Random tag for a newly created egg.
static func random_tag() -> String:
	return ALPHABET[randi() % ALPHABET.length()]


## The tag for a username (see the rules above).
static func tag_for_username(username: String) -> String:
	var s := username.strip_edges(false, true).to_lower()
	if s.is_empty():
		return FALLBACK_TAG
	var c := s.right(1)
	return c if ALPHABET.contains(c) else FALLBACK_TAG


## The current player's tag (online username, else the local player name —
## the same name The Crowd shows).
static func player_tag() -> String:
	var uname := ""
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root.get_node_or_null("MarketplaceAccount") != null:
		uname = str(tree.root.get_node("MarketplaceAccount").username)
	if uname.strip_edges().is_empty() and tree != null and tree.root.get_node_or_null("PlayerData") != null:
		uname = str(tree.root.get_node("PlayerData").player_name)
	return tag_for_username(uname)


## Total neighbour radius from every source (they stack).
static func neighbor_radius() -> int:
	var r := 0
	r += Smoothies.egg_tag_neighbor_radius()
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root.get_node_or_null("DiscordBadges") != null:
		r += int(tree.root.get_node("DiscordBadges").egg_tag_neighbor_radius())
	return maxi(0, r)


## Steps between two tags around the circular alphabet (0 = same), or -1 if
## either isn't a valid tag.
static func distance(a: String, b: String) -> int:
	var ia := ALPHABET.find(a.to_lower())
	var ib := ALPHABET.find(b.to_lower())
	if a.length() != 1 or b.length() != 1 or ia == -1 or ib == -1:
		return -1
	var d := absi(ia - ib)
	return mini(d, ALPHABET.length() - d)


## True if an egg with `egg_tag` can hatch for the current player.
static func can_hatch(egg_tag: String) -> bool:
	return can_hatch_for(egg_tag, player_tag(), neighbor_radius())


## Pure check, for tests or other players: tag within radius of the player's.
static func can_hatch_for(egg_tag: String, player_tag_char: String, radius: int) -> bool:
	var d := distance(egg_tag, player_tag_char)
	return d != -1 and d <= maxi(0, radius)
