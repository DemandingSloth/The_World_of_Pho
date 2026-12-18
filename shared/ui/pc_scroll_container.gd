class_name PcScrollContainer
extends ScrollContainer
## A ScrollContainer for screens people use with a mouse.
##
## The project turns mouse input into touch input (emulate_touch_from_mouse),
## so a normal ScrollContainer starts drag-scrolling the moment you press and
## move the mouse. That fights with dropdowns and buttons on PC. On a computer
## this container ignores those emulated touch events: scroll with the mouse
## wheel (or the scrollbar). On a real touch device (Android, iOS, or a phone
## browser) it behaves exactly like a normal ScrollContainer.


static func is_touch_platform() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


func _gui_input(event: InputEvent) -> void:
	if is_touch_platform():
		return
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		## accept_event() also stops the built-in drag-to-scroll handling.
		accept_event()
