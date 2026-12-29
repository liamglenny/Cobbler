extends Node
## Handles global editor keyboard shortcuts (Ctrl on Windows / Linux, Command on macOS):
##   Ctrl+Z  undo            Ctrl+Y (or Ctrl+Shift+Z)  redo
##   Ctrl+C  copy            Ctrl+V  paste
##   Ctrl+D  duplicate       Delete / Backspace  delete
##   1  move tool            2  rotate tool            3  scale tool
## Shortcuts are ignored while typing in a text field or dragging an object.

## Optional. Lets copy / duplicate / delete work on a group selected in the hierarchy too.
@export var hierarchy_tree: HierarchyTree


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
			KEY_1, KEY_KP_1: EditableObject.set_tool(0)
			KEY_2, KEY_KP_2: EditableObject.set_tool(1)
			KEY_3, KEY_KP_3: EditableObject.set_tool(2)
			_: handled = false
	else:
		handled = false

	if handled:
		get_viewport().set_input_as_handled()


func _is_typing() -> bool:
	var focus_owner := get_viewport().gui_get_focus_owner()
	return focus_owner is LineEdit or focus_owner is TextEdit  # Number boxes contain a LineEdit.


func _is_dragging() -> bool:
	return EditableObject.is_any_dragging()


## Selected objects, or failing that the rows selected in the hierarchy.
func _current_targets() -> Array[Node3D]:
	var selected_objs := EditableObject.get_selected_objects()
	if not selected_objs.is_empty():
		var result: Array[Node3D] = []
		for obj in selected_objs:
			result.append(obj)
		return result
	if hierarchy_tree != null:
		var result: Array[Node3D] = []
		for node in hierarchy_tree.get_selected_nodes():
			if node is Node3D:
				result.append(node as Node3D)
		return result
	return []


func _copy() -> void:
	var targets := _current_targets()
	if not targets.is_empty():
		EditHistory.copy_nodes(targets)


func _duplicate() -> void:
	var targets := _current_targets()
	if not targets.is_empty():
		EditHistory.duplicate_nodes(targets)


func _delete() -> void:
	var targets := _current_targets()
	if not targets.is_empty():
		EditHistory.delete_nodes(targets)
