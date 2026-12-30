class_name EditableObject
extends MeshInstance3D
## Makes a MeshInstance3D selectable and editable with move / rotate / scale tools.
## Left click the object to select it, click empty space (over the viewport panel) to deselect.
##
## Tool indices: 0 = move, 1 = rotate, 2 = scale. Change tool from your tab buttons with:
##     EditableObject.set_tool(index)
##
## Snapping (set from anywhere, e.g. UI callbacks). Use 0 to turn snapping off:
##     EditableObject.move_snap = 1.0       # world units
##     EditableObject.rotate_snap = 45.0    # degrees
##     EditableObject.scale_snap = 0.5      # world units of size change
##
## Also required once: tell it which Control the 3D scene is seen through, so clicks on other
## UI (buttons etc.) don't select/deselect things:
##     EditableObject.viewport_control = $Path/To/TransparentPanel

const GROUP := "editable_object"

# ---- Shared settings -------------------------------------------------------
static var current_tool: int = 0
static var use_local_space: bool = false  ## Move/rotate along the object's own axes.
static var move_snap: float = 0.5
static var rotate_snap: float = 15.0
static var scale_snap: float = 0.25
static var min_size: float = 0.05
static var gizmo_screen_size: float = 0.15  ## Handle size relative to distance from the camera.
static var outline_color: Color = Color(0.784, 0.588, 0.196, 1.0)
static var outline_width: float = 0.0035  ## Thickness as a fraction of viewport height.
static var viewport_control: Control = null

# ---- Object settings -------------------------------------------------------
@export var selectable: bool = true  ## When false, the object can only be selected in the hierarchy.

# ---- Shared state ----------------------------------------------------------
static var selected: EditableObject = null  ## Primary (most recently selected) object.
static var selected_objects: Array[EditableObject] = []
static var selection_version: int = 0
static var _click_frame: int = -1
static var _outline_mask_material: ShaderMaterial = null
static var _outline_hull_material: ShaderMaterial = null

var _gizmo: TransformGizmo = null
var _outline_mask: MeshInstance3D = null
var _outline_hull: MeshInstance3D = null
var _outline_source_mesh: Mesh = null
var _outline_baked_scale := Vector3.ZERO
var _outline_base_positions := PackedVector3Array()
var _outline_base_normals := PackedVector3Array()
var _outline_tri_indices := PackedInt32Array()
var _outline_vert_groups := PackedInt32Array()
var _outline_group_count := 0
var _uv_source_mesh: Mesh = null
var _uv_baked_scale := Vector3.ZERO
var _uv_shape_type := ""
var _uv_base_positions := PackedVector3Array()
var _uv_base_normals := PackedVector3Array()
var _uv_tri_indices := PackedInt32Array()

var _dragging := false
var _drag_handle: TransformGizmo.Handle = null
var _drag_origin := Vector3.ZERO
var _drag_axis := Vector3.RIGHT
var _drag_start_pos := Vector3.ZERO
var _drag_start_transform := Transform3D.IDENTITY
var _drag_start_basis := Basis.IDENTITY
var _drag_start_scale := Vector3.ONE
var _drag_start_t := 0.0
var _drag_start_vec := Vector3.RIGHT
var _drag_items: Array[Dictionary] = []


static func set_tool(index: int) -> void:
	current_tool = clampi(index, 0, 2)


static func get_selected_objects() -> Array[EditableObject]:
	_prune_selection()
	return selected_objects


static func is_object_selected(object: EditableObject) -> bool:
	return object != null and selected_objects.has(object)


static func is_any_dragging() -> bool:
	return is_instance_valid(selected) and selected._dragging


static func deselect_all() -> void:
	if selected_objects.is_empty() and not is_instance_valid(selected):
		return
	var copy := selected_objects.duplicate()
	selected_objects.clear()
	selected = null
	for object in copy:
		if is_instance_valid(object):
			object._clear_selection_visuals()
	selection_version += 1


static func set_selected_objects(objects: Array) -> void:
	var next: Array[EditableObject] = []
	for item in objects:
		var object := item as EditableObject
		if is_instance_valid(object) and object.is_inside_tree() and not next.has(object):
			next.append(object)

	# Skip work if selection is unchanged.
	if next.size() == selected_objects.size():
		var same := true
		for i in next.size():
			if next[i] != selected_objects[i]:
				same = false
				break
		if same:
			return

	var old_primary := selected
	var old_all := selected_objects.duplicate()
	if is_instance_valid(old_primary) and old_primary._dragging:
		old_primary._end_drag()

	selected_objects = next
	selected = next[next.size() - 1] if not next.is_empty() else null

	for object in old_all:
		if is_instance_valid(object) and not next.has(object):
			object._clear_selection_visuals()
		elif is_instance_valid(object) and object != selected:
			object._destroy_gizmo()

	for object in next:
		object._ensure_outline()
	if is_instance_valid(selected):
		selected._ensure_gizmo()
		selected._update_gizmo()
	selection_version += 1


static func _prune_selection() -> void:
	var pruned: Array[EditableObject] = []
	var changed := false
	for object in selected_objects:
		if is_instance_valid(object) and object.is_inside_tree():
			pruned.append(object)
		else:
			changed = true
	if changed:
		selected_objects = pruned
		if not is_instance_valid(selected) or not selected_objects.has(selected):
			selected = selected_objects[selected_objects.size() - 1] if not selected_objects.is_empty() else null
			if is_instance_valid(selected):
				selected._ensure_gizmo()
				selected._update_gizmo()
		selection_version += 1


static func _selection_center() -> Vector3:
	_prune_selection()
	if selected_objects.is_empty():
		return Vector3.ZERO
	var total := Vector3.ZERO
	for object in selected_objects:
		total += object.global_position
	return total / float(selected_objects.size())


func _ready() -> void:
	add_to_group(GROUP)
	_update_tiled_uvs()


func _exit_tree() -> void:
	if selected_objects.has(self) or selected == self:
		_deselect()


func is_dragging() -> bool:
	return _dragging


func select(additive: bool = false) -> void:
	if additive:
		var next := get_selected_objects().duplicate()
		next.erase(self)
		next.append(self)  # Make this the primary selected object.
		set_selected_objects(next)
	else:
		set_selected_objects([self])


func toggle_select() -> void:
	var next := get_selected_objects().duplicate()
	if next.has(self):
		next.erase(self)
	else:
		next.append(self)
	set_selected_objects(next)


func _deselect() -> void:
	var next := selected_objects.duplicate()
	next.erase(self)
	var was_primary := (selected == self)
	_clear_selection_visuals()
	selected_objects.clear()
	for object in next:
		if is_instance_valid(object) and object.is_inside_tree():
			selected_objects.append(object)
	if was_primary:
		selected = selected_objects[selected_objects.size() - 1] if not selected_objects.is_empty() else null
		if is_instance_valid(selected):
			selected._ensure_gizmo()
			selected._update_gizmo()
	selection_version += 1


func _clear_selection_visuals() -> void:
	_dragging = false
	_drag_handle = null
	_drag_items.clear()
	_destroy_gizmo()
	_destroy_outline()


func _ensure_gizmo() -> void:
	if _gizmo != null:
		return
	_gizmo = TransformGizmo.new()
	_gizmo.top_level = true
	add_child(_gizmo)
	_gizmo.set_tool(current_tool)


func _destroy_gizmo() -> void:
	if _gizmo != null:
		_gizmo.queue_free()
		_gizmo = null


func _process(_delta: float) -> void:
	_update_tiled_uvs()
	if not is_object_selected(self):
		return
	_update_outline()
	if selected != self or _gizmo == null:
		return
	if _dragging and _drag_handle.tool_index != current_tool:
		_end_drag()
	_gizmo.set_tool(current_tool)
	_update_gizmo()


# ---------------------------------------------------------------- input

# _input (not _unhandled_input) so a Control covering the screen can't swallow the clicks.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_on_left_pressed(event.shift_pressed or event.is_command_or_control_pressed())
		elif _dragging:
			_end_drag()
	elif event is InputEventMouseMotion and selected == self:
		if _dragging:
			_update_drag()
		elif _gizmo != null:
			var handle: TransformGizmo.Handle = null
			if _pointer_allowed():
				handle = _gizmo.pick(_ray_origin(), _ray_dir())
			_gizmo.set_highlighted(handle)
	elif event is InputEventKey and event.keycode == KEY_SHIFT and not event.echo and selected == self:
		if _dragging and _drag_handle != null and _drag_handle.tool_index == TransformGizmo.Tool.SCALE:
			_update_drag()


func _on_left_pressed(toggle_modifier: bool = false) -> void:
	# Every EditableObject receives the click; only the first one per frame does the work.
	var frame := Engine.get_process_frames()
	if frame == _click_frame:
		return
	_click_frame = frame

	if get_viewport().get_camera_3d() == null or not _pointer_allowed():
		return
	var origin := _ray_origin()
	var direction := _ray_dir()

	# 1. Handles of the selected object take priority.
	if is_instance_valid(selected) and selected._gizmo != null:
		var handle := selected._gizmo.pick(origin, direction)
		if handle != null:
			selected._begin_drag(handle)
			get_viewport().set_input_as_handled()
			return

	# 2. Otherwise select the nearest object under the cursor, or deselect.
	var best: EditableObject = null
	var best_distance := INF
	for node in get_tree().get_nodes_in_group(GROUP):
		var object := node as EditableObject
		if object == null or not object.selectable:
			continue
		var distance := object._ray_hit_distance(origin, direction)
		if distance < best_distance:
			best_distance = distance
			best = object

	if best != null:
		if toggle_modifier:
			best.toggle_select()
		else:
			best.select()
		get_viewport().set_input_as_handled()
	elif not toggle_modifier and not selected_objects.is_empty():
		deselect_all()


## True if the mouse is over the 3D view rather than some other UI element.
func _pointer_allowed() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	if hovered == null:
		return true
	if viewport_control == null:
		return false
	return hovered == viewport_control or viewport_control.is_ancestor_of(hovered)


# ---------------------------------------------------------------- picking helpers

func _ray_origin() -> Vector3:
	var camera := get_viewport().get_camera_3d()
	return camera.project_ray_origin(get_viewport().get_mouse_position())


func _ray_dir() -> Vector3:
	var camera := get_viewport().get_camera_3d()
	return camera.project_ray_normal(get_viewport().get_mouse_position())


## Distance from the ray origin to where the ray enters this object's bounding box (INF if missed).
func _ray_hit_distance(origin: Vector3, direction: Vector3) -> float:
	var inverse := global_transform.affine_inverse()
	var hit = get_aabb().intersects_ray(inverse * origin, inverse.basis * direction)
	if hit == null:
		return INF
	var local_point: Vector3 = hit
	return origin.distance_to(global_transform * local_point)


# ---------------------------------------------------------------- gizmo

func _update_gizmo() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or _gizmo == null:
		return
	var center := _selection_center()
	var s: float
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		s = camera.size * gizmo_screen_size
	else:
		s = camera.global_position.distance_to(center) * gizmo_screen_size
	s = maxf(s, 0.001)

	# Scale handles always follow the object's own axes, since scale is applied in local space.
	var rotation_basis := Basis.IDENTITY
	if use_local_space or current_tool == TransformGizmo.Tool.SCALE:
		rotation_basis = global_basis.orthonormalized()
	_gizmo.global_transform = Transform3D(rotation_basis * Basis.from_scale(Vector3.ONE * s), center)
	_update_outline()


# ---------------------------------------------------------------- dragging

func _begin_drag(handle: TransformGizmo.Handle) -> void:
	_drag_handle = handle
	_drag_origin = _gizmo.global_position
	_drag_axis = _gizmo.world_axis(handle)
	_drag_start_pos = global_position
	_drag_start_transform = global_transform
	_drag_start_basis = global_basis.orthonormalized()
	_drag_start_scale = global_basis.get_scale()

	_drag_items.clear()
	for object in get_selected_objects():
		_drag_items.append({
			"object": object,
			"start_pos": object.global_position,
			"start_transform": object.global_transform,
			"start_basis": object.global_basis.orthonormalized(),
			"start_scale": object.global_basis.get_scale(),
			"aabb_size": object.get_aabb().size,
		})

	var ray_origin := _ray_origin()
	var ray_dir := _ray_dir()
	if handle.tool_index == TransformGizmo.Tool.ROTATE:
		var hit = Plane(_drag_axis, _drag_origin).intersects_ray(ray_origin, ray_dir)
		if hit == null:
			return
		var point: Vector3 = hit
		var offset := point - _drag_origin
		if offset.length() < 0.001:
			return
		_drag_start_vec = offset.normalized()
	else:
		_drag_start_t = TransformGizmo.closest_param_on_line(ray_origin, ray_dir, _drag_origin, _drag_axis)
		if is_nan(_drag_start_t):
			return
	_dragging = true
	_gizmo.set_highlighted(handle)


## Finishes a drag and records it as one undo step.
func _end_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	var handle := _drag_handle
	_drag_handle = null
	var items := _drag_items.duplicate()
	_drag_items.clear()
	if handle == null:
		return
	var label := "Move"
	if handle.tool_index == TransformGizmo.Tool.ROTATE:
		label = "Rotate"
	elif handle.tool_index == TransformGizmo.Tool.SCALE:
		label = "Scale"
	var entries: Array = []
	for item in items:
		var object: EditableObject = item["object"]
		if is_instance_valid(object):
			entries.append({"node": object, "old_transform": item["start_transform"]})
	EditHistory.record_transforms(label, entries)


func _update_drag() -> void:
	var ray_origin := _ray_origin()
	var ray_dir := _ray_dir()

	match _drag_handle.tool_index:
		TransformGizmo.Tool.MOVE:
			var t := TransformGizmo.closest_param_on_line(ray_origin, ray_dir, _drag_origin, _drag_axis)
			if is_nan(t):
				return
			var delta := snappedf(t - _drag_start_t, move_snap)
			for item in _drag_items:
				var object: EditableObject = item["object"]
				if is_instance_valid(object):
					object.global_position = (item["start_pos"] as Vector3) + _drag_axis * delta

		TransformGizmo.Tool.ROTATE:
			var hit = Plane(_drag_axis, _drag_origin).intersects_ray(ray_origin, ray_dir)
			if hit == null:
				return
			var point: Vector3 = hit
			var offset := point - _drag_origin
			if offset.length() < 0.001:
				return
			var angle := _drag_start_vec.signed_angle_to(offset.normalized(), _drag_axis)
			angle = snappedf(angle, deg_to_rad(rotate_snap))
			var rot := Basis(_drag_axis, angle)
			for item in _drag_items:
				var object: EditableObject = item["object"]
				if is_instance_valid(object):
					var start_pos: Vector3 = item["start_pos"]
					object.global_basis = rot * (item["start_basis"] as Basis) * Basis.from_scale(item["start_scale"] as Vector3)
					object.global_position = _drag_origin + rot * (start_pos - _drag_origin)

		TransformGizmo.Tool.SCALE:
			var t := TransformGizmo.closest_param_on_line(ray_origin, ray_dir, _drag_origin, _drag_axis)
			if is_nan(t):
				return
			var index := _drag_handle.axis
			var aabb_size := get_aabb().size
			var unit := maxf(aabb_size[index], 0.0001)
			var start_size := _drag_start_scale[index] * unit
			var new_size := maxf(start_size + snappedf(t - _drag_start_t, scale_snap), min_size)
			var multi := _drag_items.size() > 1
			if Input.is_key_pressed(KEY_SHIFT):
				# Uniform scaling keeps proportions around the selection center.
				var min_factor := 0.0
				for item in _drag_items:
					var item_aabb: Vector3 = item["aabb_size"]
					var item_scale: Vector3 = item["start_scale"]
					for axis in 3:
						var axis_start := maxf(item_scale[axis] * maxf(item_aabb[axis], 0.0001), 0.0001)
						min_factor = maxf(min_factor, min_size / axis_start)
				var factor := maxf(new_size / maxf(start_size, 0.0001), min_factor)
				for item in _drag_items:
					var object: EditableObject = item["object"]
					if is_instance_valid(object):
						var start_pos: Vector3 = item["start_pos"]
						object.global_basis = (item["start_basis"] as Basis) * Basis.from_scale((item["start_scale"] as Vector3) * factor)
						object.global_position = _drag_origin + (start_pos - _drag_origin) * factor
			elif multi:
				# Multi-object axis scaling grows each object and its offset along the dragged axis.
				var min_factor := 0.0
				for item in _drag_items:
					var item_aabb: Vector3 = item["aabb_size"]
					var item_scale: Vector3 = item["start_scale"]
					var axis_start := maxf(item_scale[index] * maxf(item_aabb[index], 0.0001), 0.0001)
					min_factor = maxf(min_factor, min_size / axis_start)
				var factor := maxf(new_size / maxf(start_size, 0.0001), min_factor)
				for item in _drag_items:
					var object: EditableObject = item["object"]
					if is_instance_valid(object):
						var start_pos: Vector3 = item["start_pos"]
						var item_scale: Vector3 = item["start_scale"]
						var new_scale := item_scale
						new_scale[index] = item_scale[index] * factor
						object.global_basis = (item["start_basis"] as Basis) * Basis.from_scale(new_scale)
						var rel := start_pos - _drag_origin
						var along := rel.dot(_drag_axis)
						object.global_position = start_pos + _drag_axis * (along * (factor - 1.0))
			else:
				# The face under the handle follows the mouse; the opposite face stays put.
				var grown := new_size - start_size
				var new_scale := _drag_start_scale
				new_scale[index] = new_size / unit
				global_basis = _drag_start_basis * Basis.from_scale(new_scale)
				global_position = _drag_start_pos + _drag_axis * (grown * 0.5)

	_update_gizmo()
	for item in _drag_items:
		var object: EditableObject = item["object"]
		if is_instance_valid(object) and object != self:
			object._update_outline()


# ---------------------------------------------------------------- tiled UVs

## Updates local-space planar UVs for flat-faced shapes (cube, wedge, corner wedge, pyramid)
## so textures rotate with the object, stay clean on slopes, and don't stretch when scaled.
func _update_tiled_uvs() -> void:
	var current_scale := Vector3(
		global_basis.x.length(),
		global_basis.y.length(),
		global_basis.z.length()
	)
	if mesh == _uv_source_mesh and current_scale.is_equal_approx(_uv_baked_scale):
		return
	var shape_type := _metric_uv_shape_type(mesh)
	if shape_type == "":
		_uv_source_mesh = mesh
		_uv_baked_scale = current_scale
		_uv_shape_type = ""
		_uv_base_positions.clear()
		_uv_base_normals.clear()
		_uv_tri_indices.clear()
		return
	if mesh != _uv_source_mesh or shape_type != _uv_shape_type:
		_cache_uv_source(mesh, shape_type)
	_uv_baked_scale = current_scale
	var updated := _build_tiled_uv_mesh(current_scale, _uv_shape_type)
	if updated != null:
		mesh = updated
		_uv_source_mesh = updated


static func _metric_uv_shape_type(source_mesh: Mesh) -> String:
	if source_mesh == null:
		return ""
	if source_mesh is BoxMesh:
		return "box"
	if source_mesh is ArrayMesh and source_mesh.has_meta("shape_type"):
		var tag := String(source_mesh.get_meta("shape_type"))
		if tag in ["box", "wedge", "corner_wedge", "pyramid"]:
			return tag
	return ""


func _cache_uv_source(source_mesh: Mesh, shape_type: String) -> void:
	_uv_shape_type = shape_type
	_uv_base_positions.clear()
	_uv_base_normals.clear()
	_uv_tri_indices.clear()
	if source_mesh.get_surface_count() == 0:
		return
	var arrays := source_mesh.surface_get_arrays(0)
	if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
		return
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	_uv_base_positions = positions
	_uv_base_normals = normals
	var raw_indices = arrays[Mesh.ARRAY_INDEX]
	if raw_indices != null and raw_indices.size() > 0:
		_uv_tri_indices = raw_indices
	else:
		_uv_tri_indices.resize(positions.size())
		for i in positions.size():
			_uv_tri_indices[i] = i


func _build_tiled_uv_mesh(object_scale: Vector3, shape_type: String) -> ArrayMesh:
	var vert_count := _uv_base_positions.size()
	if vert_count == 0 or _uv_tri_indices.size() < 3:
		return null
	var sx := maxf(object_scale.x, 0.0001)
	var sy := maxf(object_scale.y, 0.0001)
	var sz := maxf(object_scale.z, 0.0001)
	var has_normals := _uv_base_normals.size() == vert_count

	var uvs := PackedVector2Array()
	uvs.resize(vert_count)
	@warning_ignore("integer_division")
	var tri_count := _uv_tri_indices.size() / 3
	for t in tri_count:
		var i0 := _uv_tri_indices[t * 3]
		var i1 := _uv_tri_indices[t * 3 + 1]
		var i2 := _uv_tri_indices[t * 3 + 2]
		var b0 := _uv_base_positions[i0]
		var b1 := _uv_base_positions[i1]
		var b2 := _uv_base_positions[i2]
		var p0 := Vector3(b0.x * sx, b0.y * sy, b0.z * sz)
		var p1 := Vector3(b1.x * sx, b1.y * sy, b1.z * sz)
		var p2 := Vector3(b2.x * sx, b2.y * sy, b2.z * sz)
		var n := (p2 - p0).cross(p1 - p0)
		if n.length_squared() < 1e-12:
			continue
		n = n.normalized()
		if has_normals:
			var avg_src_n := (_uv_base_normals[i0] + _uv_base_normals[i1] + _uv_base_normals[i2]) / 3.0
			var expected := Vector3(avg_src_n.x / sx, avg_src_n.y / sy, avg_src_n.z / sz)
			if n.dot(expected) < 0.0:
				n = -n
		var tangent: Vector3
		var bitangent: Vector3
		if absf(n.y) > 0.99:
			tangent = Vector3.RIGHT
			bitangent = Vector3.BACK if n.y > 0.0 else Vector3.FORWARD
		else:
			tangent = n.cross(Vector3.UP).normalized()
			bitangent = n.cross(tangent).normalized()
		uvs[i0] = Vector2(p0.dot(tangent), p0.dot(bitangent))
		uvs[i1] = Vector2(p1.dot(tangent), p1.dot(bitangent))
		uvs[i2] = Vector2(p2.dot(tangent), p2.dot(bitangent))

	var out_arrays := []
	out_arrays.resize(Mesh.ARRAY_MAX)
	out_arrays[Mesh.ARRAY_VERTEX] = _uv_base_positions
	if has_normals:
		out_arrays[Mesh.ARRAY_NORMAL] = _uv_base_normals
	out_arrays[Mesh.ARRAY_TEX_UV] = uvs
	out_arrays[Mesh.ARRAY_INDEX] = _uv_tri_indices
	var tiled_mesh := ArrayMesh.new()
	tiled_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arrays)
	tiled_mesh.set_meta("shape_type", shape_type)
	return tiled_mesh


# ---------------------------------------------------------------- outline

func _ensure_outline() -> void:
	if _outline_mask != null and _outline_hull != null:
		return
	_outline_mask = MeshInstance3D.new()
	_outline_mask.top_level = true
	_outline_mask.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_outline_mask.set_meta("editor_helper", true)
	_outline_mask.material_override = _get_outline_mask_material()
	add_child(_outline_mask)

	_outline_hull = MeshInstance3D.new()
	_outline_hull.top_level = true
	_outline_hull.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_outline_hull.set_meta("editor_helper", true)
	_outline_hull.material_override = _get_outline_hull_material()
	add_child(_outline_hull)


func _destroy_outline() -> void:
	if _outline_mask != null:
		_outline_mask.queue_free()
		_outline_mask = null
	if _outline_hull != null:
		_outline_hull.queue_free()
		_outline_hull = null
	_outline_source_mesh = null
	_outline_baked_scale = Vector3.ZERO
	_outline_base_positions.clear()
	_outline_base_normals.clear()
	_outline_tri_indices.clear()
	_outline_vert_groups.clear()
	_outline_group_count = 0


func _update_outline() -> void:
	if _outline_mask == null or _outline_hull == null:
		return
	var show_outline := is_visible_in_tree() and mesh != null
	_outline_mask.visible = show_outline
	_outline_hull.visible = show_outline
	if not show_outline:
		return

	var hull_mat := _get_outline_hull_material()
	hull_mat.set_shader_parameter("outline_color", outline_color)
	hull_mat.set_shader_parameter("outline_width", outline_width)

	var current_scale := Vector3(
		global_basis.x.length(),
		global_basis.y.length(),
		global_basis.z.length()
	)
	if mesh != _outline_source_mesh:
		_outline_source_mesh = mesh
		_outline_mask.mesh = mesh
		_cache_outline_source(mesh)
		_outline_baked_scale = current_scale
		_outline_hull.mesh = _build_outline_mesh(current_scale)
	elif not current_scale.is_equal_approx(_outline_baked_scale):
		_outline_baked_scale = current_scale
		_outline_hull.mesh = _build_outline_mesh(current_scale)

	_outline_mask.global_transform = global_transform
	_outline_hull.global_transform = Transform3D(global_basis.orthonormalized(), global_position)
	if _outline_hull.mesh == null:
		_outline_mask.visible = false
		_outline_hull.visible = false


func _cache_outline_source(source_mesh: Mesh) -> void:
	_outline_base_positions.clear()
	_outline_base_normals.clear()
	_outline_tri_indices.clear()
	_outline_vert_groups.clear()
	_outline_group_count = 0

	var group_lookup := {}
	var vert_offset := 0
	for surface_idx in source_mesh.get_surface_count():
		if source_mesh is ArrayMesh and (source_mesh as ArrayMesh).surface_get_primitive_type(surface_idx) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arrays := source_mesh.surface_get_arrays(surface_idx)
		if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
			continue
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if positions.is_empty():
			continue
		var has_normals: bool = arrays[Mesh.ARRAY_NORMAL] != null and arrays[Mesh.ARRAY_NORMAL].size() == positions.size()
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if has_normals else PackedVector3Array()

		for i in positions.size():
			var p := positions[i]
			_outline_base_positions.append(p)
			_outline_base_normals.append(normals[i] if has_normals else Vector3.ZERO)
			var key := Vector3i((p * 10000.0).round())
			var group_id: int
			if group_lookup.has(key):
				group_id = group_lookup[key]
			else:
				group_id = _outline_group_count
				group_lookup[key] = group_id
				_outline_group_count += 1
			_outline_vert_groups.append(group_id)

		var raw_indices = arrays[Mesh.ARRAY_INDEX]
		if raw_indices != null and raw_indices.size() > 0:
			var indices: PackedInt32Array = raw_indices
			for idx in indices:
				_outline_tri_indices.append(idx + vert_offset)
		else:
			for i in positions.size():
				_outline_tri_indices.append(i + vert_offset)
		vert_offset += positions.size()


func _build_outline_mesh(object_scale: Vector3) -> ArrayMesh:
	var vert_count := _outline_base_positions.size()
	if _outline_tri_indices.size() < 3 or vert_count == 0 or _outline_group_count == 0:
		return null

	var sx := maxf(object_scale.x, 0.0001)
	var sy := maxf(object_scale.y, 0.0001)
	var sz := maxf(object_scale.z, 0.0001)
	var scaled_positions := PackedVector3Array()
	scaled_positions.resize(vert_count)
	for i in vert_count:
		var p := _outline_base_positions[i]
		scaled_positions[i] = Vector3(p.x * sx, p.y * sy, p.z * sz)

	# Accumulate angle-weighted face normals and distinct face normals per welded corner
	# so sharp-edged meshes (boxes, cylinders, cones) and non-uniform scales extrude cleanly.
	var group_sums := PackedVector3Array()
	group_sums.resize(_outline_group_count)
	group_sums.fill(Vector3.ZERO)
	var group_unique: Array = []
	group_unique.resize(_outline_group_count)
	for g in _outline_group_count:
		group_unique[g] = []

	@warning_ignore("integer_division")
	var tri_count := _outline_tri_indices.size() / 3
	for t in tri_count:
		var i0 := _outline_tri_indices[t * 3]
		var i1 := _outline_tri_indices[t * 3 + 1]
		var i2 := _outline_tri_indices[t * 3 + 2]
		var p0 := scaled_positions[i0]
		var p1 := scaled_positions[i1]
		var p2 := scaled_positions[i2]
		# Godot front faces use clockwise winding, so (p2 - p0) x (p1 - p0) points outward.
		var face_normal := (p2 - p0).cross(p1 - p0)
		if face_normal.length_squared() < 1e-12:
			continue
		face_normal = face_normal.normalized()

		var avg_src_n := (_outline_base_normals[i0] + _outline_base_normals[i1] + _outline_base_normals[i2]) / 3.0
		if avg_src_n.length_squared() > 1e-12:
			var expected := Vector3(avg_src_n.x / sx, avg_src_n.y / sy, avg_src_n.z / sz)
			if face_normal.dot(expected) < 0.0:
				face_normal = -face_normal

		var e01 := p1 - p0
		var e02 := p2 - p0
		var e12 := p2 - p1
		var corners := [i0, i1, i2]
		var angles := [
			e01.angle_to(e02),
			(-e01).angle_to(e12),
			(-e02).angle_to(-e12),
		]
		for c in 3:
			var g := _outline_vert_groups[corners[c]]
			group_sums[g] += face_normal * angles[c]
			var unique: Array = group_unique[g]
			var is_duplicate := false
			for existing_n in unique:
				if (existing_n as Vector3).dot(face_normal) > 0.999:
					is_duplicate = true
					break
			if not is_duplicate:
				unique.append(face_normal)

	var group_dirs := PackedVector3Array()
	group_dirs.resize(_outline_group_count)
	var group_min_dots := PackedFloat32Array()
	group_min_dots.resize(_outline_group_count)
	for g in _outline_group_count:
		var unique: Array = group_unique[g]
		var avg := group_sums[g]
		if avg.length_squared() < 1e-12:
			avg = unique[0] if not unique.is_empty() else Vector3.UP
		avg = avg.normalized()
		var min_dot := 1.0
		for existing_n in unique:
			min_dot = minf(min_dot, avg.dot(existing_n as Vector3))
		group_dirs[g] = avg
		group_min_dots[g] = clampf(min_dot, 0.25, 1.0)

	var out_normals := PackedVector3Array()
	out_normals.resize(vert_count)
	var out_colors := PackedColorArray()
	out_colors.resize(vert_count)
	for i in vert_count:
		var g := _outline_vert_groups[i]
		out_normals[i] = group_dirs[g]
		out_colors[i] = Color(group_min_dots[g], 0.0, 0.0, 1.0)

	var out_arrays := []
	out_arrays.resize(Mesh.ARRAY_MAX)
	out_arrays[Mesh.ARRAY_VERTEX] = scaled_positions
	out_arrays[Mesh.ARRAY_NORMAL] = out_normals
	out_arrays[Mesh.ARRAY_COLOR] = out_colors
	out_arrays[Mesh.ARRAY_INDEX] = _outline_tri_indices
	var outline_mesh := ArrayMesh.new()
	outline_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arrays)
	return outline_mesh


static func _get_outline_mask_material() -> ShaderMaterial:
	if _outline_mask_material == null:
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled;
stencil_mode write, compare_always, 1;

void fragment() {
	ALPHA = 0.0;
}
"""
		_outline_mask_material = ShaderMaterial.new()
		_outline_mask_material.shader = shader
		_outline_mask_material.render_priority = 50
	return _outline_mask_material


static func _get_outline_hull_material() -> ShaderMaterial:
	if _outline_hull_material == null:
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled;
stencil_mode read, compare_not_equal, 1;

uniform vec4 outline_color : source_color = vec4(0.29, 0.66, 0.91, 1.0);
uniform float outline_width = 0.0035;

void vertex() {
	float dist = PROJECTION_MATRIX[3][3] == 0.0
		? clamp(-(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z, 0.05, 1000.0)
		: 1.0;
	float screen_world_height = (2.0 / max(abs(PROJECTION_MATRIX[1][1]), 0.001)) * dist;
	float miter = 1.0 / max(COLOR.r, 0.25);
	VERTEX += NORMAL * (screen_world_height * outline_width * miter);
}

void fragment() {
	ALBEDO = outline_color.rgb;
	ALPHA = outline_color.a;
}
"""
		_outline_hull_material = ShaderMaterial.new()
		_outline_hull_material.shader = shader
		_outline_hull_material.render_priority = 51
	return _outline_hull_material
	
