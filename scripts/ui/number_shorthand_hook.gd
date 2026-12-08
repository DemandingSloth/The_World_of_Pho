extends Node
## Autoload: NumberShorthandHook
## Makes every SpinBox in the game accept shorthand amounts (50k, 5.5m, 3b...).
## See NumberShorthand for the rules.
##
## SpinBox reads its text with its own Expression parser, which can't handle
## suffixes. Its handlers are connected DEFERRED, so ours run first: just
## before the SpinBox reads the text (Enter pressed, or editing ends), we
## replace the shorthand with plain digits, or with the current value if the
## text is invalid.


func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node is SpinBox:
		_hook_spin(node as SpinBox)


func _hook_spin(spin: SpinBox) -> void:
	var le := spin.get_line_edit()
	if le == null or le.has_meta("_number_shorthand"):
		return
	le.set_meta("_number_shorthand", true)
	if le.placeholder_text.is_empty():
		le.placeholder_text = NumberShorthand.PLACEHOLDER
	le.gui_input.connect(_on_spin_gui_input.bind(spin))
	le.editing_toggled.connect(_on_spin_editing_toggled.bind(spin))


func _on_spin_gui_input(event: InputEvent, spin: SpinBox) -> void:
	if event is InputEventKey and event.pressed and event.is_action("ui_text_submit"):
		_normalize_spin_text(spin)


func _on_spin_editing_toggled(toggled_on: bool, spin: SpinBox) -> void:
	if not toggled_on:
		_normalize_spin_text(spin)


func _normalize_spin_text(spin: SpinBox) -> void:
	if not is_instance_valid(spin):
		return
	var le := spin.get_line_edit()
	if le.text.strip_edges().is_empty():
		return  ## SpinBox reverts empty text itself
	var v = NumberShorthand.parse(le.text)
	if v == null:
		le.text = str(int(spin.value))  ## invalid: keep the current value
	else:
		le.text = str(v)
