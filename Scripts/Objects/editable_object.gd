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
static var viewport_control: Control = null

# ---- Shared state ----------------------------------------------------------
static var selected: EditableObject = null
static var _click_frame: int = -1
static var _highlight_material: StandardMaterial3D = null

var _gizmo: TransformGizmo = null
var _previous_overlay: Material = null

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


static func set_tool(index: int) -> void:
	current_tool = clampi(index, 0, 2)


static func deselect_all() -> void:
	if is_instance_valid(selected):
		selected._deselect()


func _ready() -> void:
	add_to_group(GROUP)


func _exit_tree() -> void:
	if selected == self:
		_deselect()


func is_dragging() -> bool:
	return _dragging


func select() -> void:
	if selected == self:
		return
	if is_instance_valid(selected):
		selected._deselect()
	selected = self
	_previous_overlay = material_overlay
	material_overlay = _get_highlight_material()
	_gizmo = TransformGizmo.new()
	_gizmo.top_level = true
	add_child(_gizmo)
	_gizmo.set_tool(current_tool)
	_update_gizmo()


func _deselect() -> void:
	_dragging = false
	_drag_handle = null
	if _gizmo != null:
		_gizmo.queue_free()
		_gizmo = null
	material_overlay = _previous_overlay
	if selected == self:
		selected = null


func _process(_delta: float) -> void:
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
			_on_left_pressed()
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


func _on_left_pressed() -> void:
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
		if object == null:
			continue
		var distance := object._ray_hit_distance(origin, direction)
		if distance < best_distance:
			best_distance = distance
			best = object

	if best != null:
		best.select()
		get_viewport().set_input_as_handled()
	elif is_instance_valid(selected):
		selected._deselect()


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
	var s: float
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		s = camera.size * gizmo_screen_size
	else:
		s = camera.global_position.distance_to(global_position) * gizmo_screen_size
	s = maxf(s, 0.001)

	# Scale handles always follow the object's own axes, since scale is applied in local space.
	var rotation_basis := Basis.IDENTITY
	if use_local_space or current_tool == TransformGizmo.Tool.SCALE:
		rotation_basis = global_basis.orthonormalized()
	_gizmo.global_transform = Transform3D(rotation_basis * Basis.from_scale(Vector3.ONE * s), global_position)


# ---------------------------------------------------------------- dragging

func _begin_drag(handle: TransformGizmo.Handle) -> void:
	_drag_handle = handle
	_drag_origin = global_position
	_drag_axis = _gizmo.world_axis(handle)
	_drag_start_pos = global_position
	_drag_start_transform = global_transform
	_drag_start_basis = global_basis.orthonormalized()
	_drag_start_scale = global_basis.get_scale()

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
	if handle == null:
		return
	var label := "Move"
	if handle.tool_index == TransformGizmo.Tool.ROTATE:
		label = "Rotate"
	elif handle.tool_index == TransformGizmo.Tool.SCALE:
		label = "Scale"
	EditHistory.record_transform(label, self, _drag_start_transform)


func _update_drag() -> void:
	var ray_origin := _ray_origin()
	var ray_dir := _ray_dir()

	match _drag_handle.tool_index:
		TransformGizmo.Tool.MOVE:
			var t := TransformGizmo.closest_param_on_line(ray_origin, ray_dir, _drag_origin, _drag_axis)
			if is_nan(t):
				return
			var delta := snappedf(t - _drag_start_t, move_snap)
			global_position = _drag_start_pos + _drag_axis * delta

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
			global_basis = Basis(_drag_axis, angle) * _drag_start_basis * Basis.from_scale(_drag_start_scale)

		TransformGizmo.Tool.SCALE:
			var t := TransformGizmo.closest_param_on_line(ray_origin, ray_dir, _drag_origin, _drag_axis)
			if is_nan(t):
				return
			# The face under the handle follows the mouse; the opposite face stays put.
			var index := _drag_handle.axis
			var unit := maxf(get_aabb().size[index], 0.0001)
			var start_size := _drag_start_scale[index] * unit
			var new_size := maxf(start_size + snappedf(t - _drag_start_t, scale_snap), min_size)
			var grown := new_size - start_size
			var new_scale := _drag_start_scale
			new_scale[index] = new_size / unit
			global_basis = _drag_start_basis * Basis.from_scale(new_scale)
			global_position = _drag_start_pos + _drag_axis * (grown * 0.5)

	_update_gizmo()


static func _get_highlight_material() -> StandardMaterial3D:
	if _highlight_material == null:
		_highlight_material = StandardMaterial3D.new()
		_highlight_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_highlight_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_highlight_material.albedo_color = Color(1.0, 0.85, 0.2, 0.25)
	return _highlight_material
	
