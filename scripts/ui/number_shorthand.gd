class_name NumberShorthand
extends RefCounted
## Parses shorthand amounts typed into number fields, e.g. 50k, 5.5m, 3b.
##
## Suffixes (k/m/b/t ignore case; q/Q and s/S are case-sensitive):
##   k = thousand, m = million, b = billion, t = trillion,
##   q = quadrillion, Q = quintillion, s = sextillion, S = septillion
## Commas, spaces and underscores are ignored ("5,351,000" works).
## Decimals must land on a whole number: 5.351m = 5,351,000 and 5.5k = 5,500,
## but 1.2345k (1,234.5) is rejected as invalid. The math is done on the digits
## (no floating point), so it's exact.
## Values above the largest whole number the game can hold
## (9,223,372,036,854,775,807, about 9.2Q) come back as that maximum; the
## field's own max then clamps it. 1s and 1S are always above it.
##
## SpinBoxes are hooked automatically by the NumberShorthandHook autoload.
## Plain LineEdit number fields call NumberShorthand.parse() where they read
## their text.

const PLACEHOLDER := "e.g. 50k, 5.5m"

const _SUFFIX_ZEROS := {
	"k": 3, "K": 3,
	"m": 6, "M": 6,
	"b": 9, "B": 9,
	"t": 12, "T": 12,
	"q": 15, "Q": 18,
	"s": 21, "S": 24,
}
const _INT_MAX := 9223372036854775807
const _INT_MAX_STR := "9223372036854775807"


## Parses `text` into a whole number. Returns `invalid_value` (null by default)
## if the text isn't a valid amount.
static func parse(text: String, invalid_value: Variant = null) -> Variant:
	var s := text.strip_edges().replace(",", "").replace(" ", "").replace("_", "")
	if s.is_empty():
		return invalid_value
	var negative := false
	if s.begins_with("-"):
		negative = true
		s = s.substr(1)
	var zeros := 0
	var last := s.right(1)
	if _SUFFIX_ZEROS.has(last):
		zeros = int(_SUFFIX_ZEROS[last])
		s = s.left(s.length() - 1)
	var whole := s
	var frac := ""
	var dot := s.find(".")
	if dot != -1:
		whole = s.left(dot)
		frac = s.substr(dot + 1)
	if (whole + frac).is_empty() or not _all_digits(whole) or not _all_digits(frac):
		return invalid_value
	frac = frac.rstrip("0")
	if frac.length() > zeros:
		return invalid_value  ## not a whole number (e.g. 1.2345k, or 5.5 with no suffix)
	var digits := (whole + frac + "0".repeat(zeros - frac.length())).lstrip("0")
	var value := 0
	if digits.length() > _INT_MAX_STR.length() \
			or (digits.length() == _INT_MAX_STR.length() and digits > _INT_MAX_STR):
		value = _INT_MAX
	elif not digits.is_empty():
		value = digits.to_int()
	return -value if negative else value


static func _all_digits(s: String) -> bool:
	for c in s:
		if c < "0" or c > "9":
			return false
	return true
