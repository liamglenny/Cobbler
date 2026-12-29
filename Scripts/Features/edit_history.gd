class_name EditHistory
extends RefCounted
## Undo / redo, copy / paste, and the add / delete / move operations that feed them.
## Everything that changes the scene should go through here so it can be undone:
##
##   EditHistory.add_node(node, parent)               add something (selects it if it's an EditableObject)
##   EditHistory.delete_node(node)                    remove something (undo brings it back)
##   EditHistory.move_node(node, parent, index)       reparent / reorder
##   EditHistory.duplicate_node(node)                 copy next to the original
##   EditHistory.copy_node(node) / EditHistory.paste()
##   EditHistory.record_transform(label, node, old_transform)       a transform that was already changed
##   EditHistory.record_property(label, object, "property", old_value, new_value)
##
## For several changes in one undo step: begin(label), then set_property(...) / set_meta_value(...),
## then commit_applied() if the changes are already made, or commit() to make them now.

const MAX_STEPS := 200
const MERGE_WINDOW_MSEC := 800

## Where new objects go when there's nothing better, e.g. the original parent of a pasted object is gone.
static var default_parent: Node = null

static var _history: UndoRedo = null
static var _clipboard_nodes: Array[Node3D] = []
static var _clipboard_parents: Array[Node] = []
static var _paste_count := 0
static var _last_merge_key := ""
static var _last_merge_msec := 0


## The underlying UndoRedo. Connect to its `version_changed` signal to react to any undo / redo / new edit.
static func history() -> UndoRedo:
	if _history == null:
		_history = UndoRedo.new()
		_history.set("max_steps", MAX_STEPS)
		var scene_tree := Engine.get_main_loop() as SceneTree
		if scene_tree != null:
			scene_tree.root.tree_exiting.connect(_free_history)
	return _history


static func _free_history() -> void:
	if _history != null and not _history.is_class("RefCounted"):
		_history.free()  # UndoRedo is a plain Object in Godot 4, so it has to be freed by hand.
	_history = null
	for clip in _clipboard_nodes:
		if is_instance_valid(clip):
			clip.free()
	_clipboard_nodes.clear()
	_clipboard_parents.clear()


# ---------------------------------------------------------------- undo / redo

static func can_undo() -> bool:
	return history().has_undo()


static func can_redo() -> bool:
	return history().has_redo()


static func undo() -> void:
	_last_merge_key = ""
	if history().has_undo():
		history().undo()


static func redo() -> void:
	_last_merge_key = ""
	if history().has_redo():
		history().redo()


## Forgets all history, e.g. after loading a new scene.
static func clear() -> void:
	history().clear_history()


## Name of the step that undo would revert ("" if none).
static func undo_label() -> String:
	return history().get_current_action_name() if history().has_undo() else ""


## Name of the step that redo would re-apply ("" if none).
static func redo_label() -> String:
	var undo_redo := history()
	if not undo_redo.has_redo():
		return ""
	return undo_redo.get_action_name(undo_redo.get_current_action() + 1)


# ---------------------------------------------------------------- recording

static func begin(label: String) -> void:
	_last_merge_key = ""
	history().create_action(label)


static func set_property(object: Object, property: StringName, old_value: Variant, new_value: Variant) -> void:
	var undo_redo := history()
	undo_redo.add_do_property(object, property, new_value)
	undo_redo.add_undo_property(object, property, old_value)


## Records a change to object metadata. Use null for "no such metadata".
static func set_meta_value(object: Object, key: String, old_value: Variant, new_value: Variant) -> void:
	var undo_redo := history()
	undo_redo.add_do_method(_apply_meta.bind(object, key, new_value))
	undo_redo.add_undo_method(_apply_meta.bind(object, key, old_value))


## Finishes an action whose changes have already been made.
static func commit_applied() -> void:
	history().commit_action(false)


## Finishes an action and makes its changes now.
static func commit() -> void:
	history().commit_action(true)


static func record_property(label: String, object: Object, property: StringName, old_value: Variant, new_value: Variant) -> void:
	if old_value == new_value:
		return
	begin(label)
	set_property(object, property, old_value, new_value)
	commit_applied()


## Gives an object a new material (null = none) as one undo step. `id` and `material_name` are the
## library identity kept on the object; pass null for both when clearing.
static func assign_material(object: EditableObject, new_material: Material, id: Variant, material_name: Variant, label: String = "Change Material") -> void:
	var old_material := object.material_override
	if new_material is BaseMaterial3D and old_material is BaseMaterial3D and object.get_meta("keep_color_on_material_change", true):
		new_material.albedo_color = old_material.albedo_color
	var old_id = object.get_meta("material_id", null)
	var old_name = object.get_meta("material_name", null)
	begin(label)
	set_property(object, "material_override", old_material, new_material)
	set_meta_value(object, "material_id", old_id, id)
	set_meta_value(object, "material_name", old_name, material_name)
	commit()


## Gives every object in `objects` a fresh copy of library material `id` (or null when clearing)
## as a single undo step.
static func assign_material_multi(objects: Array, id: Variant, material_name: Variant, label: String = "Change Material") -> void:
	var valid: Array[EditableObject] = []
	for item in objects:
		var obj := item as EditableObject
		if is_instance_valid(obj):
			if id == null and obj.material_override == null:
				continue
			valid.append(obj)
	if valid.is_empty():
		return

	var pending: Array[Dictionary] = []
	for obj in valid:
		var new_material: Material = null
		if id != null:
			new_material = MaterialLibrary.create_material(String(id))
			if new_material == null:
				push_warning("Could not create material: " + String(id))
				continue
			if new_material is BaseMaterial3D and obj.material_override is BaseMaterial3D and obj.get_meta("keep_color_on_material_change", true):
				new_material.albedo_color = (obj.material_override as BaseMaterial3D).albedo_color
		pending.append({
			"object": obj,
			"old_material": obj.material_override,
			"new_material": new_material,
			"old_id": obj.get_meta("material_id", null),
			"old_name": obj.get_meta("material_name", null),
		})
	if pending.is_empty():
		return

	begin(label)
	for entry in pending:
		var obj: EditableObject = entry["object"]
		set_property(obj, "material_override", entry["old_material"], entry["new_material"])
		set_meta_value(obj, "material_id", entry["old_id"], id)
		set_meta_value(obj, "material_name", entry["old_name"], material_name)
	commit()


## Records that `node` was moved / rotated / scaled from `old_transform` to where it is now.
## With `merge`, quick repeated edits of the same thing (e.g. clicking a number's arrows) become one step.
static func record_transform(label: String, node: Node3D, old_transform: Transform3D, merge: bool = false) -> void:
	record_transforms(label, [{"node": node, "old_transform": old_transform}], merge)


## Records transform changes for one or more nodes as a single undo step.
## Each entry is a Dictionary with "node": Node3D and "old_transform": Transform3D.
static func record_transforms(label: String, entries: Array, merge: bool = false) -> void:
	var changed: Array[Dictionary] = []
	var ids: PackedStringArray = []
	for entry in entries:
		var node: Node3D = entry["node"]
		if not is_instance_valid(node):
			continue
		var old_transform: Transform3D = entry["old_transform"]
		var new_transform := node.global_transform
		if not new_transform.is_equal_approx(old_transform):
			changed.append({"node": node, "old_transform": old_transform, "new_transform": new_transform})
			ids.append(str(node.get_instance_id()))
	if changed.is_empty():
		return
	var key := "%s:%s" % [",".join(ids), label]
	var now := Time.get_ticks_msec()
	var merging := merge and key == _last_merge_key and now - _last_merge_msec < MERGE_WINDOW_MSEC
	history().create_action(label, UndoRedo.MERGE_ENDS if merging else UndoRedo.MERGE_DISABLE)
	for entry in changed:
		set_property(entry["node"], "global_transform", entry["old_transform"], entry["new_transform"])
	commit_applied()
	_last_merge_key = key if merge else ""
	_last_merge_msec = now


# ---------------------------------------------------------------- adding / removing / moving nodes

## Adds a node that isn't in the scene yet. index -1 = last child.
static func add_node(node: Node, parent: Node, index: int = -1, label: String = "Add") -> void:
	begin(label)
	var undo_redo := history()
	undo_redo.add_do_method(_attach.bind(node, parent, index))
	undo_redo.add_do_reference(node)  # Freed if this step is thrown away while undone.
	undo_redo.add_undo_method(_detach.bind(node))
	commit()


## Removes a node (and everything under it) from the scene. Undo puts it back.
static func delete_node(node: Node, label: String = "Delete") -> void:
	delete_nodes([node], label)


## Removes one or more nodes (skipping any whose ancestor is also being deleted) as one undo step.
static func delete_nodes(nodes: Array, label: String = "Delete") -> void:
	var roots := _filter_top_level(nodes)
	var valid: Array[Dictionary] = []
	for node in roots:
		var parent := node.get_parent()
		if parent != null:
			valid.append({"node": node, "parent": parent, "index": node.get_index()})
	if valid.is_empty():
		return
	# Sort by index ascending when re-attaching so undo restores sibling order.
	valid.sort_custom(func(a, b): return a["index"] < b["index"])
	begin(label)
	var undo_redo := history()
	for entry in valid:
		var node: Node = entry["node"]
		undo_redo.add_do_method(_detach.bind(node))
		undo_redo.add_undo_method(_attach.bind(node, entry["parent"], entry["index"], false))
		undo_redo.add_undo_reference(node)  # Kept alive while deleted, freed if the step falls out of history.
	var to_select: Array[EditableObject] = []
	for entry in valid:
		if entry["node"] is EditableObject:
			to_select.append(entry["node"] as EditableObject)
	if not to_select.is_empty():
		undo_redo.add_undo_method(EditableObject.set_selected_objects.bind(to_select))
	commit()


## Moves a node under `new_parent` at child position `new_index`, keeping its place in the world.
static func move_node(node: Node, new_parent: Node, new_index: int, label: String = "Move in Hierarchy") -> void:
	var old_parent := node.get_parent()
	var old_index := node.get_index()
	if old_parent == null or (old_parent == new_parent and old_index == new_index):
		return
	begin(label)
	var undo_redo := history()
	undo_redo.add_do_method(_move.bind(node, new_parent, new_index))
	undo_redo.add_undo_method(_move.bind(node, old_parent, old_index))
	commit()


static func _attach(node: Node, parent: Node, index: int, auto_select: bool = true) -> void:
	if not is_instance_valid(node) or not is_instance_valid(parent):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	parent.add_child(node, true)
	if index >= 0:
		parent.move_child(node, mini(index, parent.get_child_count() - 1))
	if auto_select and node is EditableObject:
		(node as EditableObject).select()


static func _detach(node: Node) -> void:
	if is_instance_valid(node) and node.get_parent() != null:
		node.get_parent().remove_child(node)  # EditableObject deselects itself when it leaves the tree.


static func _move(node: Node, parent: Node, index: int) -> void:
	if not is_instance_valid(node) or not is_instance_valid(parent):
		return
	var was_selected := node is EditableObject and EditableObject.is_object_selected(node as EditableObject)
	var was_primary := node is EditableObject and EditableObject.selected == node
	if node.get_parent() != parent:
		node.reparent(parent, true)  # true = keep the world transform
	parent.move_child(node, clampi(index, 0, parent.get_child_count() - 1))
	if was_selected:  # Leaving the tree deselects it, so restore that.
		if EditableObject.selected_objects.is_empty() or was_primary:
			(node as EditableObject).select(not EditableObject.selected_objects.is_empty())
		else:
			var next := EditableObject.selected_objects.duplicate()
			if not next.has(node):
				next.insert(0, node)
				EditableObject.set_selected_objects(next)


static func _apply_meta(object: Object, key: String, value: Variant) -> void:
	if not is_instance_valid(object):
		return
	if value == null:
		object.remove_meta(key)
	else:
		object.set_meta(key, value)


# ---------------------------------------------------------------- copy / paste / duplicate

static func has_clipboard() -> bool:
	return not _clipboard_nodes.is_empty()


## Remembers a copy of `node` (and what's under it) as it is right now.
static func copy_node(node: Node3D) -> void:
	copy_nodes([node])


## Remembers copies of one or more nodes (skipping descendants of already-copied nodes).
static func copy_nodes(nodes: Array) -> void:
	var roots := _filter_top_level(nodes)
	var copied: Array[Node3D] = []
	var parents: Array[Node] = []
	for root in roots:
		if not (root is Node3D):
			continue
		var copy := clone_node(root as Node3D)
		if copy != null:
			copied.append(copy)
			parents.append(root.get_parent())
	if copied.is_empty():
		return
	for old in _clipboard_nodes:
		if is_instance_valid(old):
			old.free()
	_clipboard_nodes = copied
	_clipboard_parents = parents
	_paste_count = 0


## Pastes the clipboard next to where it was copied from. Each paste is nudged a bit further
## along so copies don't sit exactly on top of each other.
static func paste() -> Array[Node3D]:
	if _clipboard_nodes.is_empty():
		return []
	var pasted_list: Array[Node3D] = []
	var entries: Array[Dictionary] = []
	_paste_count += 1
	var nudge := Vector3(1.0, 0.0, 1.0) * _nudge_distance() * _paste_count
	for i in _clipboard_nodes.size():
		var clip := _clipboard_nodes[i]
		if not is_instance_valid(clip):
			continue
		var parent: Node = _clipboard_parents[i] if i < _clipboard_parents.size() else null
		if not is_instance_valid(parent) or not parent.is_inside_tree():
			parent = _fallback_parent()
		if parent == null:
			continue
		var pasted := clone_node(clip)
		if pasted == null:
			continue
		pasted.position += nudge
		pasted_list.append(pasted)
		entries.append({"node": pasted, "parent": parent})
	if entries.is_empty():
		return []
	begin("Paste")
	var undo_redo := history()
	var to_select: Array[EditableObject] = []
	for entry in entries:
		var node: Node3D = entry["node"]
		undo_redo.add_do_method(_attach.bind(node, entry["parent"], -1, false))
		undo_redo.add_do_reference(node)
		undo_redo.add_undo_method(_detach.bind(node))
		if node is EditableObject:
			to_select.append(node as EditableObject)
	if not to_select.is_empty():
		undo_redo.add_do_method(EditableObject.set_selected_objects.bind(to_select))
	commit()
	return pasted_list


## Puts a copy right after the original (and selects it).
static func duplicate_node(node: Node3D) -> Node3D:
	var copies := duplicate_nodes([node])
	return copies[0] if not copies.is_empty() else null


## Duplicates one or more nodes in a single undo step and selects the copies.
static func duplicate_nodes(nodes: Array, label: String = "Duplicate") -> Array[Node3D]:
	var roots := _filter_top_level(nodes)
	var entries: Array[Dictionary] = []
	var copies: Array[Node3D] = []
	var nudge := Vector3(1.0, 0.0, 1.0) * _nudge_distance()
	for root in roots:
		if not (root is Node3D):
			continue
		var parent := root.get_parent()
		if parent == null:
			continue
		var copy := clone_node(root as Node3D)
		if copy == null:
			continue
		copy.position += nudge
		copies.append(copy)
		entries.append({"node": copy, "parent": parent, "index": root.get_index() + 1})
	if entries.is_empty():
		return []
	# Attach higher indices first so each copy lands right after its own original sibling.
	entries.sort_custom(func(a, b): return a["index"] > b["index"])
	begin(label)
	var undo_redo := history()
	var to_select: Array[EditableObject] = []
	for entry in entries:
		var node: Node3D = entry["node"]
		undo_redo.add_do_method(_attach.bind(node, entry["parent"], entry["index"], false))
		undo_redo.add_do_reference(node)
		undo_redo.add_undo_method(_detach.bind(node))
		if node is EditableObject:
			to_select.append(node as EditableObject)
	if not to_select.is_empty():
		undo_redo.add_do_method(EditableObject.set_selected_objects.bind(to_select))
	commit()
	return copies


## A detached copy of a node and its children (never the transform gizmo or outline helpers).
static func clone_node(source: Node3D) -> Node3D:
	if source is TransformGizmo or source.has_meta("editor_helper"):
		return null
	var copy: Node3D
	if source is EditableObject:
		var original := source as EditableObject
		var new_object := EditableObject.new()
		if original.mesh != null:
			new_object.mesh = original.mesh.duplicate() as Mesh
		if original.material_override != null:
			new_object.material_override = original.material_override.duplicate() as Material
		new_object.cast_shadow = original.cast_shadow
		new_object.selectable = original.selectable
		for key in ["material_id", "material_name"]:
			if original.has_meta(key):
				new_object.set_meta(key, original.get_meta(key))
		copy = new_object
	elif source.get_class() == "Node3D":
		copy = Node3D.new()
	else:
		# Some other kind of node: let Godot copy it (and its children) as it is.
		copy = source.duplicate() as Node3D
		_strip_gizmos(copy)
		return copy

	copy.name = source.name
	copy.visible = source.visible
	copy.transform = source.transform
	for child in source.get_children():
		if child is Node3D and not child is TransformGizmo and not child.has_meta("editor_helper"):
			var child_copy := clone_node(child as Node3D)
			if child_copy != null:
				copy.add_child(child_copy)
	return copy


static func _strip_gizmos(node: Node) -> void:
	for child in node.get_children():
		if child is TransformGizmo or child.has_meta("editor_helper"):
			node.remove_child(child)
			child.free()
		else:
			_strip_gizmos(child)


static func _filter_top_level(nodes: Array) -> Array[Node]:
	var unique: Array[Node] = []
	for item in nodes:
		var node := item as Node
		if is_instance_valid(node) and not unique.has(node):
			unique.append(node)
	var result: Array[Node] = []
	for node in unique:
		var covered := false
		for other in unique:
			if other != node and other.is_ancestor_of(node):
				covered = true
				break
		if not covered:
			result.append(node)
	return result


static func _nudge_distance() -> float:
	return maxf(EditableObject.move_snap, 0.5)


static func _fallback_parent() -> Node:
	if is_instance_valid(default_parent) and default_parent.is_inside_tree():
		return default_parent
	var scene_tree := Engine.get_main_loop() as SceneTree
	return scene_tree.current_scene if scene_tree != null else null
