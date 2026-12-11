class_name FlyCamera
extends Camera3D
## Roblox Studio-style fly camera.
## Move with WASD, go up/down, and hold right mouse button to look around.
## Hold Shift to move slower, Ctrl to move faster.
## While holding right mouse button, the scroll wheel adjusts the base speed.
## WASD / up / down only move the camera while right mouse button is held.
##
## Requires input map actions:
## move_forward, move_backward, move_left, move_right, move_up, move_down

@export var move_speed: float = 16.0
@export var min_speed: float = 1.0
@export var max_speed: float = 200.0
@export var scroll_speed_step: float = 1.15  ## Multiplier applied per scroll tick.
@export var slow_multiplier: float = 0.25    ## Applied while holding Shift.
@export var fast_multiplier: float = 3.0     ## Applied while holding Ctrl.
@export var mouse_sensitivity: float = 0.003
## Optional. If set, right click only starts looking when pressed inside this Control's rect.
@export var look_area: Control

var _looking: bool = false
var _yaw: float = 0.0
var _pitch: float = 0.0
var _saved_mouse_pos: Vector2 = Vector2.ZERO
var _warp_target: Vector2 = Vector2.ZERO
var _correction_frames: int = 0


func _ready() -> void:
	_yaw = rotation.y
	_pitch = rotation.x


# Uses _input (not _unhandled_input) so UI Control nodes can't swallow the mouse events.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_RIGHT:
				if not event.pressed:
					_set_looking(false)  # Always release, even if the cursor left the panel.
				elif _is_over_look_area(event.position):
					_set_looking(true)
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed and _looking:  # Only while right-click is held, so panels can still scroll.
					move_speed = minf(move_speed * scroll_speed_step, max_speed)
					get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed and _looking:
					move_speed = maxf(move_speed / scroll_speed_step, min_speed)
					get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _looking:
		_yaw -= event.relative.x * mouse_sensitivity
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, -PI / 2.0 + 0.01, PI / 2.0 - 0.01)
		rotation = Vector3(_pitch, _yaw, 0.0)


func _process(delta: float) -> void:
	_correct_cursor_drift()
	if not _looking:
		return

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_backward")
	var direction := global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)

	# Vertical movement along world up/down.
	direction += Vector3.UP * Input.get_axis("move_down", "move_up")

	if direction.is_zero_approx():
		return

	var speed := move_speed
	if Input.is_physical_key_pressed(KEY_SHIFT):
		speed *= slow_multiplier
	elif Input.is_physical_key_pressed(KEY_CTRL):
		speed *= fast_multiplier

	global_position += direction.normalized() * speed * delta


## Some Linux setups (notably Wayland/XWayland) land the cursor a few pixels off after
## warp_mouse. Measure the error once and compensate so the cursor doesn't drift.
func _correct_cursor_drift() -> void:
	if _correction_frames <= 0:
		return
	_correction_frames -= 1
	if _correction_frames > 0:
		return
	var error := _saved_mouse_pos - get_viewport().get_mouse_position()
	if error.length() >= 1.0:
		_warp_target += error
		Input.warp_mouse(_warp_target)


func _is_over_look_area(screen_pos: Vector2) -> bool:
	if look_area == null:
		return true
	return look_area.is_visible_in_tree() and look_area.get_global_rect().has_point(screen_pos)


func _set_looking(value: bool) -> void:
	if value == _looking:
		return
	_looking = value
	if value:
		_saved_mouse_pos = get_viewport().get_mouse_position()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_warp_target = _saved_mouse_pos
		Input.warp_mouse(_warp_target)
		_correction_frames = 2  # Check where the cursor really landed in a couple of frames.


func _notification(what: int) -> void:
	# Make sure the cursor isn't left hidden if the window loses focus mid-drag.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and _looking:
		_set_looking(false)
