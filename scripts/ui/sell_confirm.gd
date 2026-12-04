class_name SellConfirm
extends CanvasLayer
## Yes/No confirmation shown before ANY sale back to the game, so a stray tap
## can't sell items by accident. Usage (inside a screen):
##     if not await SellConfirm.ask(self, "Sell 25 × Beans for 375 coins?"):
##         return

signal answered(ok: bool)

var _done := false
var _title := "Confirm sale"
var _ok_text := "Sell"


## Shows the prompt over `host` and returns true if the player taps OK (Sell).
## `title` / `ok_text` let other features (e.g. trades) reuse the same prompt.
static func ask(host: Node, text: String, title: String = "Confirm sale", ok_text: String = "Sell") -> bool:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return false
	var dlg := SellConfirm.new()
	dlg._title = title
	dlg._ok_text = ok_text
	dlg._build(text)
	host.add_child(dlg)
	var ok: bool = await dlg.answered
	if is_instance_valid(dlg):
		dlg.queue_free()
	return ok


## Standard prompt text: "Sell 25 × Beans for 375 coins?" (coins optional).
static func text_for(qty: int, item_name: String, coins: int = -1) -> String:
	var t := "Sell %s × %s" % [PlayerData.format_number(qty), item_name]
	if coins >= 0:
		t += " for %s coins" % PlayerData.format_number(coins)
	return t + "?"


func _build(text: String) -> void:
	layer = 100
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.12, 0.12, 0.17)
	ps.set_corner_radius_all(8)
	ps.content_margin_left = 14; ps.content_margin_right = 14
	ps.content_margin_top = 12; ps.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", ps)
	panel.custom_minimum_size = Vector2(300, 0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var title := Label.new()
	title.text = _title
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	box.add_child(title)
	var msg := Label.new()
	msg.text = text
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.custom_minimum_size = Vector2(270, 0)
	msg.add_theme_font_size_override("font_size", 13)
	msg.add_theme_color_override("font_color", Color(0.92, 0.92, 0.92))
	box.add_child(msg)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var no := Button.new()
	no.text = "Cancel"
	no.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	no.custom_minimum_size = Vector2(0, 44)
	no.pressed.connect(func(): _finish(false))
	row.add_child(no)
	var yes := Button.new()
	yes.text = _ok_text
	yes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	yes.custom_minimum_size = Vector2(0, 44)
	yes.pressed.connect(func(): _finish(true))
	row.add_child(yes)
	box.add_child(row)


func _finish(ok: bool) -> void:
	if _done:
		return
	_done = true
	answered.emit(ok)


## If the screen closes while the prompt is up, treat it as Cancel so the
## awaiting caller never hangs.
func _exit_tree() -> void:
	_finish(false)
