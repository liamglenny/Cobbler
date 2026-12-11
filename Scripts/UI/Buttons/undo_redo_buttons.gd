extends Container
## Put this script on the container that holds your Undo and Redo buttons (an HBoxContainer, say).
##
## - Hooks up the two buttons and greys them out when there's nothing to undo / redo.
##   Assign them below, or leave them empty: the first two Button children are used, and any
##   that are missing are created for you.
## - Handles the keyboard shortcuts (Ctrl on Windows / Linux, Command on macOS):
##     Ctrl+Z  undo            Ctrl+Y (or Ctrl+Shift+Z)  redo
##     Ctrl+C  copy            Ctrl+V  paste
##     Ctrl+D  duplicate       Delete / Backspace  delete
##     1  move tool            2  rotate tool            3  scale tool
##   Shortcuts are ignored while you're typing in a text field or number box.

## Emitted when a keyboard shortcut switches tool (0 = move, 1 = rotate, 2 = scale).
## Connect it to your tab buttons so they show the new tool, e.g.
##     toolbar.tool_changed.connect(func(index): tab_bar.current_tab = index)
signal tool_changed(index: int)

@export var undo_button: Button
@export var redo_button: Button
## Optional. Lets copy / duplicate / delete work on a group selected in the hierarchy too.
@export var hierarchy_tree: HierarchyTree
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
	undo_button.focus_mode = Control.FOCUS_NONE  # So Space / Enter don't re-trigger them later.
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


# ---------------------------------------------------------------- keyboard shortcuts

# _input rather than _unhandled_input so the shortcuts still work after clicking a tree or a button.
func _input(event: InputEvent) -> void:
	var key_event := event as InputEventKey
	if key_event == null or not key_event.pressed or key_event.echo:
		return
	if _is_typing() or _is_dragging():
		return

	var handled := true
	if key_event.is_command_or_control_pressed():  # Command on macOS, Ctrl elsewhere.
		if key_event.alt_pressed:
			return
		match key_event.keycode:
			KEY_Z:
				if key_event.shift_pressed:
					EditHistory.redo()
				else:
					EditHistory.undo()
			KEY_Y: EditHistory.redo()
			KEY_C: _copy()
			KEY_V: EditHistory.paste()
			KEY_D: _duplicate()
			_: handled = false
	elif not key_event.alt_pressed:
		match key_event.keycode:
			KEY_DELETE, KEY_BACKSPACE: _delete()
			KEY_1, KEY_KP_1: _set_tool(0)
			KEY_2, KEY_KP_2: _set_tool(1)
			KEY_3, KEY_KP_3: _set_tool(2)
			_: handled = false
	else:
		handled = false

	if handled:
		get_viewport().set_input_as_handled()


func _is_typing() -> bool:
	var focus_owner := get_viewport().gui_get_focus_owner()
	return focus_owner is LineEdit or focus_owner is TextEdit  # Number boxes contain a LineEdit.


func _is_dragging() -> bool:
	var selected := EditableObject.selected
	return is_instance_valid(selected) and selected.is_dragging()


## The selected object, or failing that the group selected in the hierarchy.
func _current_target() -> Node3D:
	if is_instance_valid(EditableObject.selected):
		return EditableObject.selected
	if hierarchy_tree != null:
		return hierarchy_tree.get_selected_node() as Node3D
	return null


func _copy() -> void:
	var target := _current_target()
	if target != null:
		EditHistory.copy_node(target)


func _duplicate() -> void:
	var target := _current_target()
	if target != null:
		EditHistory.duplicate_node(target)


func _delete() -> void:
	var target := _current_target()
	if target != null:
		EditHistory.delete_node(target)


func _set_tool(index: int) -> void:
	EditableObject.set_tool(index)
	tool_changed.emit(index)
	
