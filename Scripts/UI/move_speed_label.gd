extends Label
## Shows the fly camera's move speed. Put this script on a Label in the top bar.
## Hold right-click and scroll to change the speed; the label follows.

## The camera to watch. If left empty, the current 3D camera in this label's viewport is used.
@export var camera: FlyCamera
## Printed with the speed substituted for %.1f (one decimal place). Change the wording freely.
@export var text_format: String = "Speed: %.1f"
@export var text_colour: Color = Color(0.13, 0.14, 0.17)
## Font size for the label. 0 = use the project's default.
@export_range(0, 72, 1, "or_greater") var font_size: int = 14:
	set(value):
		font_size = maxi(value, 0)
		_apply_font_size()

var _last_speed := -1.0


func _ready() -> void:
	add_theme_color_override("font_color", text_colour)
	_apply_font_size()
	tooltip_text = "Camera move speed. Hold right-click and scroll to change it."
	mouse_filter = Control.MOUSE_FILTER_PASS  # So the tooltip can show.
	_update_text(true)


func _process(_delta: float) -> void:
	_update_text(false)


func _update_text(force: bool) -> void:
	var fly_camera := camera
	if fly_camera == null:
		fly_camera = get_viewport().get_camera_3d() as FlyCamera
	if fly_camera == null:
		if force:
			text = text_format % 0.0
		return
	if force or not is_equal_approx(fly_camera.move_speed, _last_speed):
		_last_speed = fly_camera.move_speed
		text = text_format % _last_speed


func _apply_font_size() -> void:
	if font_size > 0:
		add_theme_font_size_override("font_size", font_size)
	else:
		remove_theme_font_size_override("font_size")
