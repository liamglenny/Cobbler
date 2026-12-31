class_name HierarchyTree
extends Tree
## Explorer-style hierarchy for everything under your object container.
## Put this script on a Tree node and assign `container`.
##
## - Click a row to select (and the 3D object, if it's an EditableObject). Selecting in 3D highlights the row.
## - Double-click or F2 renames. Delete key deletes. Right-click for New Group / Rename / Delete.
## - Drag a row onto another row to make it a child, or between rows to reorder / change parent.
##   Reparenting keeps the object's position in the world.
## - Any Node3D under the container is listed; plain Node3Ds act as groups/folders.
##
## Keep this Tree OUTSIDE the panel you assigned to EditableObject.viewport_control,
## otherwise clicks on the tree would count as clicks on the 3D view.

## The node whose children are shown (your object container).
@export var container: Node3D
## If off, objects can only be dropped into groups (plain Node3D), not into other objects.
@export var allow_parenting_under_objects: bool = true

var _items: Dictionary = {}          # Node -> TreeItem
var _collapsed: Dictionary = {}      # instance id -> bool
var _building := false
var _syncing := false
var _rebuild_queued := false
var _last_selection_version := -1
var _tree_sync_queued := false
var _pending_select: Node = null

var _menu: PopupMenu
var _rename_edit: LineEdit
var _rename_node: Node = null
var _object_icon: Texture2D
var _group_icon: Texture2D


func _ready() -> void:
	hide_root = true
	select_mode = Tree.SELECT_MULTI
	allow_rmb_select = true
	drop_mode_flags = Tree.DROP_MODE_ON_ITEM | Tree.DROP_MODE_INBETWEEN

	_object_icon = _make_icon(Color(0.45, 0.7, 1.0), true)
	_group_icon = _make_icon(Color(1.0, 0.8, 0.3), false)

	_rename_edit = LineEdit.new()
	_rename_edit.hide()
	_rename_edit.text_submitted.connect(_commit_rename)
	_rename_edit.focus_exited.connect(func(): _commit_rename(_rename_edit.text))
	_rename_edit.gui_input.connect(_on_rename_gui_input)
	add_child(_rename_edit)

	_menu = PopupMenu.new()
	_menu.add_item("New Group", 0)
	_menu.add_item("Rename (F2)", 1)
	_menu.add_item("Delete (Del)", 2)
	_menu.id_pressed.connect(_on_menu_id_pressed)
	add_child(_menu)

	multi_selected.connect(_on_multi_selected)
	item_activated.connect(rename_selected)
	item_collapsed.connect(_on_item_collapsed)
	item_mouse_selected.connect(_on_item_mouse_selected)
	empty_clicked.connect(_on_empty_clicked)

	get_tree().node_added.connect(_on_tree_node_changed)
	get_tree().node_removed.connect(_on_tree_node_changed)

	if container != null and EditHistory.default_parent == null:
		EditHistory.default_parent = container
	EditHistory.history().version_changed.connect(_queue_rebuild)  # Undo / redo can reorder rows.

	_queue_rebuild()


func _exit_tree() -> void:
	var scene_tree := get_tree()
	if scene_tree.node_added.is_connected(_on_tree_node_changed):
		scene_tree.node_added.disconnect(_on_tree_node_changed)
	if scene_tree.node_removed.is_connected(_on_tree_node_changed):
		scene_tree.node_removed.disconnect(_on_tree_node_changed)


func _process(_delta: float) -> void:
	# Mirror selection made in the 3D view.
	if EditableObject.selection_version == _last_selection_version:
		return
	_last_selection_version = EditableObject.selection_version
	var selected_objs := EditableObject.get_selected_objects()
	if not selected_objs.is_empty():
		_select_rows(selected_objs, EditableObject.selected)
	else:
		var nodes := get_selected_nodes()
		var has_group := false
		for n in nodes:
			if not (n is EditableObject):
				has_group = true
				break
		if not has_group:
			_syncing = true
			deselect_all()
			_syncing = false


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F2:
				rename_selected()
				accept_event()
			KEY_DELETE:
				delete_selected()
				accept_event()


# ---------------------------------------------------------------- public actions

## The node whose row is selected in the tree (null if none).
func get_selected_node() -> Node:
	return _node_of(get_selected())


## All nodes whose rows are selected in the tree.
func get_selected_nodes() -> Array[Node]:
	var result: Array[Node] = []
	var item := get_next_selected(null)
	while item != null:
		var node := _node_of(item)
		if node != null:
			result.append(node)
		item = get_next_selected(item)
	return result


## Creates an empty Node3D group. It goes inside the selected group, next to the selected
## object, or at the top of the container if nothing is selected.
func create_group(group_name: String = "Group") -> Node3D:
	if container == null:
		return null
	var parent: Node = container
	var selected_node := _node_of(get_selected())
	if selected_node != null:
		parent = selected_node.get_parent() if selected_node is EditableObject else selected_node
	var group := Node3D.new()
	group.name = group_name
	EditHistory.add_node(group, parent, -1, "New Group")
	_pending_select = group
	_queue_rebuild()
	return group


func delete_selected() -> void:
	var nodes := get_selected_nodes()
	nodes.erase(container)
	if nodes.is_empty():
		return
	EditHistory.delete_nodes(nodes)
	_queue_rebuild()


func rename_selected() -> void:
	var node := _node_of(get_selected())
	if node == null or not _items.has(node):
		return
	var rect := get_item_area_rect(_items[node], 0)
	_rename_node = node
	_rename_edit.position = rect.position
	_rename_edit.size = Vector2(maxf(rect.size.x, 140.0), rect.size.y)
	_rename_edit.text = String(node.name)
	_rename_edit.show()
	_rename_edit.grab_focus()
	_rename_edit.select_all()


# ---------------------------------------------------------------- building

func _queue_rebuild() -> void:
	if _rebuild_queued:
		return
	_rebuild_queued = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_queued = false
	if container == null or not is_instance_valid(container):
		return
	_building = true
	clear()
	_items.clear()
	_add_children(container, create_item())
	_building = false

	if is_instance_valid(_pending_select) and _items.has(_pending_select):
		EditableObject.deselect_all()
		_select_row(_pending_select)
	_pending_select = null
	_last_selection_version = -1  # Forces _process to re-sync the selection highlight.


func _add_children(node: Node, parent_item: TreeItem) -> void:
	for child in node.get_children():
		if not _is_listable(child) or child.is_queued_for_deletion():
			continue
		var item := create_item(parent_item)
		item.set_text(0, String(child.name))
		item.set_icon(0, _object_icon if child is EditableObject else _group_icon)
		item.set_metadata(0, child)
		item.collapsed = _collapsed.get(child.get_instance_id(), false)
		_items[child] = item
		if not child.renamed.is_connected(_queue_rebuild):
			child.renamed.connect(_queue_rebuild)
		_add_children(child, item)


## Type filter: gizmo and outline helper nodes must never show up in the tree.
func _is_listable(node: Node) -> bool:
	return node is Node3D and not node is TransformGizmo and not node.has_meta("editor_helper")


func _is_under_container(node: Node) -> bool:
	if container == null or not _is_listable(node):
		return false
	var ancestor := node.get_parent()
	while ancestor != null:
		if ancestor == container:
			return true
		if not _is_listable(ancestor):
			return false
		ancestor = ancestor.get_parent()
	return false


func _on_tree_node_changed(node: Node) -> void:
	if _is_under_container(node):
		_queue_rebuild()


func _node_of(item: TreeItem) -> Node:
	if item == null:
		return null
	var meta = item.get_metadata(0)
	if not is_instance_valid(meta):
		return null
	return meta as Node


func _select_row(node: Node) -> void:
	_select_rows([node], node)


func _select_rows(nodes: Array, scroll_to: Node = null) -> void:
	_syncing = true
	deselect_all()
	for node in nodes:
		var item: TreeItem = _items.get(node)
		if item == null:
			continue
		var ancestor := item.get_parent()
		while ancestor != null:
			ancestor.collapsed = false
			ancestor = ancestor.get_parent()
		item.select(0)
	if scroll_to != null and _items.has(scroll_to):
		scroll_to_item(_items[scroll_to])
	_syncing = false


# ---------------------------------------------------------------- selection / signals

func _on_multi_selected(_item: TreeItem, _column: int, _selected: bool) -> void:
	if _syncing or _building or _tree_sync_queued:
		return
	_tree_sync_queued = true
	_sync_from_tree.call_deferred()


func _sync_from_tree() -> void:
	_tree_sync_queued = false
	if _syncing:
		return
	var objects: Array[EditableObject] = []
	for node in get_selected_nodes():
		if node is EditableObject:
			objects.append(node as EditableObject)
	EditableObject.set_selected_objects(objects)
	_last_selection_version = EditableObject.selection_version


func _on_item_collapsed(item: TreeItem) -> void:
	if _building:
		return
	var node := _node_of(item)
	if node != null:
		_collapsed[node.get_instance_id()] = item.collapsed


func _on_item_mouse_selected(mouse_position: Vector2, mouse_button_index: int) -> void:
	if mouse_button_index == MOUSE_BUTTON_RIGHT:
		_show_menu(mouse_position, true)


func _on_empty_clicked(click_position: Vector2, mouse_button_index: int) -> void:
	if mouse_button_index == MOUSE_BUTTON_RIGHT:
		_show_menu(click_position, false)
	elif mouse_button_index == MOUSE_BUTTON_LEFT:
		deselect_all()
		EditableObject.deselect_all()


func _show_menu(local_position: Vector2, has_item: bool) -> void:
	_menu.set_item_disabled(1, not has_item)
	_menu.set_item_disabled(2, not has_item)
	var window_position := get_global_rect().position + local_position
	_menu.popup_on_parent(Rect2i(Vector2i(window_position), Vector2i.ZERO))


func _on_menu_id_pressed(id: int) -> void:
	match id:
		0: create_group()
		1: rename_selected()
		2: delete_selected()


# ---------------------------------------------------------------- renaming

func _commit_rename(new_text: String) -> void:
	var node := _rename_node
	_rename_node = null
	_rename_edit.hide()
	if not is_instance_valid(node):
		return
	var clean := new_text.strip_edges().validate_node_name()
	if clean != "":
		var old_name := node.name
		node.name = clean  # Godot adds a number if a sibling already uses the name.
		EditHistory.record_property("Rename", node, "name", old_name, node.name)
	_queue_rebuild()


func _on_rename_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_rename_node = null  # Cancel: focus loss will find nothing to commit.
		_rename_edit.hide()
		_rename_edit.accept_event()


# ---------------------------------------------------------------- drag and drop

func _get_drag_data(at_position: Vector2) -> Variant:
	var node := _node_of(get_item_at_position(at_position))
	if node == null:
		return null
	var preview := Label.new()
	preview.text = String(node.name)
	set_drag_preview(preview)
	return {"hierarchy_node": node}


func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary and data.has("hierarchy_node")):
		return false
	var dragged = data["hierarchy_node"]
	if not is_instance_valid(dragged):
		return false
	return not _resolve_drop(at_position, dragged).is_empty()


func _drop_data(at_position: Vector2, data: Variant) -> void:
	var dragged = data["hierarchy_node"]
	if not is_instance_valid(dragged):
		return
	var drop := _resolve_drop(at_position, dragged)
	if drop.is_empty():
		return
	var parent: Node = drop["parent"]
	var index: int = drop["index"]
	if dragged.get_parent() == parent and dragged.get_index() < index:
		index -= 1  # The dragged row leaves its old slot before it's inserted.
	EditHistory.move_node(dragged, parent, index)  # Keeps the world transform and the selection.
	_queue_rebuild()


## Works out which node the dragged row would end up under, and at which child index.
## Returns {} if the drop isn't allowed.
func _resolve_drop(at_position: Vector2, dragged: Node) -> Dictionary:
	if container == null:
		return {}
	var parent: Node
	var index: int
	var target_item := get_item_at_position(at_position)
	if target_item == null:
		parent = container
		index = container.get_child_count()
	else:
		var target := _node_of(target_item)
		if target == null:
			return {}
		match get_drop_section_at_position(at_position):
			0:  # On the row: become its child.
				parent = target
				index = target.get_child_count()
			-1:  # Above the row.
				parent = target.get_parent()
				index = target.get_index()
			_:  # Below the row.
				parent = target.get_parent()
				index = target.get_index() + 1

	if parent == null or parent == dragged or dragged.is_ancestor_of(parent):
		return {}
	if not allow_parenting_under_objects and parent is EditableObject:
		return {}
	return {"parent": parent, "index": index}


# ---------------------------------------------------------------- icons

func _make_icon(color: Color, filled: bool) -> Texture2D:
	var icon_size := 14
	var image := Image.create_empty(icon_size, icon_size, false, Image.FORMAT_RGBA8)
	for x in icon_size:
		for y in icon_size:
			var on_edge := x < 2 or y < 2 or x >= icon_size - 2 or y >= icon_size - 2
			if filled or on_edge:
				image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)
	
