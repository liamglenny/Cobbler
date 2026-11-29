class_name TransformGizmo
extends Node3D
## Move / rotate / scale handles, generated entirely in code (no assets needed).
## Everything is built at unit size; the owner scales this node every frame so the
## handles keep a constant size on screen. Handles are picked with ray math, not physics.

enum Tool { MOVE = 0, ROTATE = 1, SCALE = 2 }

const AXES := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
const AXIS_COLORS := [Color(0.95, 0.25, 0.25), Color(0.3, 0.85, 0.3), Color(0.3, 0.5, 1.0)]
const HIGHLIGHT_COLOR := Color(1.0, 0.9, 0.2)

# Picking volumes in gizmo units: x = start along axis, y = end along axis, z = pick radius.
const MOVE_PICK := Vector3(0.15, 1.0, 0.12)
const SCALE_PICK := Vector3(0.25, 0.88, 0.12)
const RING_RADIUS := 1.0
const RING_PICK := 0.1


class Handle extends RefCounted:
	var tool_index: int
	var axis: int  ## 0 = X, 1 = Y, 2 = Z (in the gizmo's own space)
	var axis_sign: float = 1.0
	var color: Color
	var root: Node3D
	var materials: Array[StandardMaterial3D] = []


var handles: Array[Handle] = []

var _tool: int = -1
var _highlighted: Handle = null


func _ready() -> void:
	for i in 3:
		_build_move_handle(i)
		_build_ring_handle(i)
		_build_scale_handle(i, 1.0)
		_build_scale_handle(i, -1.0)
	set_tool(Tool.MOVE)


func set_tool(tool_index: int) -> void:
	if tool_index == _tool:
		return
	_tool = tool_index
	for h in handles:
		h.root.visible = (h.tool_index == _tool)


func set_highlighted(handle: Handle) -> void:
	if handle == _highlighted:
		return
	if _highlighted != null:
		_tint(_highlighted, _highlighted.color)
	_highlighted = handle
	if handle != null:
		_tint(handle, HIGHLIGHT_COLOR)


## Direction of a handle's axis in world space (unit length, includes the +/- sign).
func world_axis(handle: Handle) -> Vector3:
	return (global_basis * AXES[handle.axis]).normalized() * handle.axis_sign


## Returns the handle of the current tool under the given world-space ray, or null.
func pick(ray_origin: Vector3, ray_dir: Vector3) -> Handle:
	var best: Handle = null
	var best_depth := INF
	var s := global_basis.x.length()
	for h in handles:
		if h.tool_index != _tool:
			continue
		var depth := INF
		if h.tool_index == Tool.ROTATE:
			depth = _pick_ring(h, ray_origin, ray_dir, s)
		else:
			depth = _pick_segment(h, ray_origin, ray_dir, s)
		if depth < best_depth:
			best_depth = depth
			best = h
	return best


## Parameter along a line (line_origin + line_dir * t) that is closest to a ray.
## Both directions must be unit length. Returns NAN if the ray is nearly parallel to the line.
static func closest_param_on_line(ray_origin: Vector3, ray_dir: Vector3, line_origin: Vector3, line_dir: Vector3) -> float:
	var w0 := ray_origin - line_origin
	var b := ray_dir.dot(line_dir)
	var d := ray_dir.dot(w0)
	var e := line_dir.dot(w0)
	var denom := 1.0 - b * b
	if denom < 0.002:
		return NAN
	return (e - b * d) / denom


# ---------------------------------------------------------------- picking

func _pick_segment(h: Handle, ray_origin: Vector3, ray_dir: Vector3, s: float) -> float:
	var spec: Vector3 = MOVE_PICK if h.tool_index == Tool.MOVE else SCALE_PICK
	var axis_dir := world_axis(h)
	var center := global_position
	var t := closest_param_on_line(ray_origin, ray_dir, center, axis_dir)
	if is_nan(t):
		t = (spec.x + spec.y) * 0.5 * s
	t = clampf(t, spec.x * s, spec.y * s)
	var point := center + axis_dir * t
	var to_point := point - ray_origin
	var depth := to_point.dot(ray_dir)
	if depth <= 0.0 or to_point.cross(ray_dir).length() > spec.z * s:
		return INF
	return depth


func _pick_ring(h: Handle, ray_origin: Vector3, ray_dir: Vector3, s: float) -> float:
	var center := global_position
	var hit = Plane(world_axis(h), center).intersects_ray(ray_origin, ray_dir)
	if hit == null:
		return INF
	var point: Vector3 = hit
	if absf((point - center).length() - RING_RADIUS * s) > RING_PICK * s:
		return INF
	return (point - ray_origin).dot(ray_dir)


# ---------------------------------------------------------------- building

func _build_move_handle(axis: int) -> void:
	var h := _new_handle(Tool.MOVE, axis, 1.0)
	_add_part(h, _cylinder(0.02, 0.02, 0.75), 0.375)
	_add_part(h, _cylinder(0.0, 0.08, 0.25), 0.875)  # cone tip


func _build_ring_handle(axis: int) -> void:
	var h := _new_handle(Tool.ROTATE, axis, 1.0)
	var torus := TorusMesh.new()
	torus.inner_radius = RING_RADIUS - 0.02
	torus.outer_radius = RING_RADIUS + 0.02
	torus.rings = 64
	torus.ring_segments = 6
	_add_part(h, torus, 0.0)


func _build_scale_handle(axis: int, axis_sign: float) -> void:
	var h := _new_handle(Tool.SCALE, axis, axis_sign)
	_add_part(h, _cylinder(0.015, 0.015, 0.7), 0.35)
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 0.14
	_add_part(h, box, 0.78)


func _new_handle(tool_index: int, axis: int, axis_sign: float) -> Handle:
	var h := Handle.new()
	h.tool_index = tool_index
	h.axis = axis
	h.axis_sign = axis_sign
	h.color = AXIS_COLORS[axis]
	h.root = Node3D.new()
	h.root.basis = _basis_with_y(AXES[axis] * axis_sign)
	h.root.visible = false
	add_child(h.root)
	handles.append(h)
	return h


func _add_part(h: Handle, mesh: Mesh, y_offset: float) -> void:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = true  # always draw on top of the object
	material.render_priority = 100
	material.albedo_color = h.color
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.position = Vector3(0.0, y_offset, 0.0)
	h.root.add_child(instance)
	h.materials.append(material)


func _cylinder(top_radius: float, bottom_radius: float, height: float) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_radius
	mesh.bottom_radius = bottom_radius
	mesh.height = height
	mesh.radial_segments = 12
	mesh.rings = 1
	return mesh


func _tint(h: Handle, color: Color) -> void:
	for material in h.materials:
		material.albedo_color = color


## A basis whose Y axis points along `axis` (CylinderMesh and TorusMesh are built around Y).
static func _basis_with_y(axis: Vector3) -> Basis:
	var helper := Vector3.RIGHT if absf(axis.dot(Vector3.UP)) > 0.99 else Vector3.UP
	var x := helper.cross(axis).normalized()
	var z := x.cross(axis).normalized()
	return Basis(x, axis, z)
	
