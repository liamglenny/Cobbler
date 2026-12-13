extends Container

@export var undo_button: Button
@export var redo_button: Button
## Optional. Where pasted objects go if the place they were copied from no longer exists.
@export var default_parent: Node3D

var _command_name := "Cmd" if OS.get_name() == "macOS" else "Ctrl"


func _ready() -> void:
	# Register both buttons with the Aero UI script
	AeroUI.register_button(undo_button)
	AeroUI.register_button(redo_button)
	
	if default_parent != null:
		EditHistory.default_parent = default_parent
	_resolve_buttons()
	undo_button.pressed.connect(EditHistory.undo)
	redo_button.pressed.connect(EditHistory.redo)
	EditHistory.history().version_changed.connect(_refresh_buttons)
	_refresh_buttons()


func _resolve_buttons() -> void:
	var spare: Array[Button] = []
	for child in get_children():
		if child is Button and child != undo_button and child != redo_button:
			spare.append(child)
	if undo_button == null:
		if spare.is_empty():
			undo_button = _create_button("Undo")
		else:
			undo_button = spare.pop_front()
	if redo_button == null:
		if spare.is_empty():
			redo_button = _create_button("Redo")
		else:
			redo_button = spare.pop_front()
	undo_button.focus_mode = Control.FOCUS_NONE
	redo_button.focus_mode = Control.FOCUS_NONE


func _create_button(button_text: String) -> Button:
	var button := Button.new()
	button.text = button_text
	add_child(button)
	return button


func _refresh_buttons() -> void:
	undo_button.disabled = not EditHistory.can_undo()
	redo_button.disabled = not EditHistory.can_redo()
	undo_button.tooltip_text = _describe("Undo", EditHistory.undo_label(), "Z")
	redo_button.tooltip_text = _describe("Redo", EditHistory.redo_label(), "Y")


func _describe(verb: String, step_name: String, key: String) -> String:
	var text := verb if step_name == "" else "%s %s" % [verb, step_name]
	return "%s (%s+%s)" % [text, _command_name, key]
