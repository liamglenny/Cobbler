extends Button
## Put this on a Button. Pressing it spawns an editable cube in front of the camera.
## The spawn can be undone with Ctrl+Z (see edit_history.gd).

## Node3D the cubes are added to. Defaults to the current scene's root.
@export var spawn_parent: Node3D
## The transparent panel the 3D scene is viewed through (same one you gave the camera script).
@export var viewport_panel: Control
@export var cube_size: Vector3 = Vector3.ONE
@export var spawn_distance: float = 6.0
@export var fallback_position: Vector3 = Vector3.ZERO  ## Used if no camera is found.
@export var select_on_spawn: bool = true


func _ready() -> void:
	# Register this button with the Aero UI script
	AeroUI.register_button(self)
	
	pressed.connect(_on_pressed)
	if viewport_panel != null:
		EditableObject.viewport_control = viewport_panel


func _on_pressed() -> void:
	var parent: Node = spawn_parent if spawn_parent != null else get_tree().current_scene
	if EditHistory.default_parent == null:
		EditHistory.default_parent = parent

	var mesh := BoxMesh.new()
	mesh.size = cube_size

	var cube := EditableObject.new()
	cube.name = "Cube"
	cube.mesh = mesh
	EditHistory.add_node(cube, parent, -1, "Add Cube")  # Adds it, and selects it.
	cube.global_position = _get_spawn_position(parent)

	if not select_on_spawn:
		EditableObject.deselect_all()


func _get_spawn_position(parent: Node) -> Vector3:
	var camera := parent.get_viewport().get_camera_3d()
	if camera == null:
		return fallback_position
	var spawn_position := camera.global_position - camera.global_basis.z * spawn_distance
	return spawn_position.snapped(Vector3.ONE * EditableObject.move_snap)
	
