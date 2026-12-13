extends HBoxContainer
## Grid step settings for the top bar. Put this script on an HBoxContainer; it builds its own
## controls in a 2 x 2 grid:
##
##     Move  [ 0.50 ]    Rotate [ 15° ]
##     Scale [ 0.25 ]    [ ] Local space
##
## The values live in EditableObject.move_snap / rotate_snap / scale_snap / use_local_space,
## so they apply everywhere. A step of 0 turns snapping off for that tool. If the values are
## changed from code, the boxes follow.

## Font size for the controls. 0 = use the project's default.
@export_range(0, 72, 1, "or_greater") var font_size: int = 14:
	set(value):
		font_size = maxi(value, 0)
		_apply_font_size()
@export var text_colour: Color = Color(0.13, 0.14, 0.17)
## Space between the two columns, in pixels.
@export var gap: int = 12
## Space between the two rows, in pixels.
@export var row_gap: int = 4

var _move_spin: SpinBox
var _rotate_spin: SpinBox
var _scale_spin: SpinBox
var _local_check: CheckBox
var _labels: Array[Label] = []  # Move, Rotate, Scale


func _ready() -> void:
	_apply_font_size()

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", gap)
	grid.add_theme_constant_override("v_separation", row_gap)
	add_child(grid)

	# Added in this order, a 2-column grid fills as: Move, Rotate / Scale, Local space.
	_move_spin = _add_snap(grid, "Move", "Move step in world units. 0 = no snapping.", EditableObject.move_snap, 0.25, "")
	_move_spin.value_changed.connect(func(v: float): EditableObject.move_snap = v)

	_rotate_spin = _add_snap(grid, "Rotate", "Rotate step in degrees. 0 = no snapping.", EditableObject.rotate_snap, 5.0, "°")
	_rotate_spin.value_changed.connect(func(v: float): EditableObject.rotate_snap = v)

	_scale_spin = _add_snap(grid, "Scale", "Scale step in world units. 0 = no snapping.", EditableObject.scale_snap, 0.25, "")
	_scale_spin.value_changed.connect(func(v: float): EditableObject.scale_snap = v)

	_local_check = _make_check("Local space")
	_local_check.tooltip_text = "Move and rotate along the object's own axes"
	_local_check.button_pressed = EditableObject.use_local_space
	_local_check.toggled.connect(func(on: bool): EditableObject.use_local_space = on)
	grid.add_child(_local_check)

	_align_labels.call_deferred()


func _process(_delta: float) -> void:
	_sync(_move_spin, EditableObject.move_snap)
	_sync(_rotate_spin, EditableObject.rotate_snap)
	_sync(_scale_spin, EditableObject.scale_snap)
	_local_check.set_pressed_no_signal(EditableObject.use_local_space)


func _sync(spin: SpinBox, value: float) -> void:
	if not spin.get_line_edit().has_focus():  # Don't fight someone who is typing.
		spin.set_value_no_signal(value)


## Adds a cell holding a text label followed by a number box, and returns the number box.
func _add_snap(grid: GridContainer, text: String, tooltip: String, start_value: float, arrow_step: float, suffix: String) -> SpinBox:
	var cell := HBoxContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(cell)

	var label := Label.new()
	label.text = text
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.add_theme_color_override("font_color", text_colour)
	cell.add_child(label)
	_labels.append(label)

	var spin := SpinBox.new()
	spin.min_value = 0.0
	spin.max_value = 100000.0
	spin.step = 0.01
	spin.custom_arrow_step = arrow_step
	spin.suffix = suffix
	spin.tooltip_text = tooltip
	spin.select_all_on_focus = true
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.value = start_value
	AeroUI.register_control(spin)
	spin.get_line_edit().add_theme_constant_override("minimum_character_width", 5)  # Scales with the font.
	# Let go of the keyboard after Enter, so shortcuts like 1 / 2 / 3 work again straight away.
	spin.get_line_edit().text_submitted.connect(func(_text: String): spin.get_line_edit().release_focus())
	cell.add_child(spin)
	return spin


## "Move" and "Scale" share a column, so give them the same width to line their boxes up.
func _align_labels() -> void:
	if _labels.size() < 3:
		return
	var column := [_labels[0], _labels[2]]
	for label in column:
		label.custom_minimum_size.x = 0.0
	var width := maxf(_labels[0].get_minimum_size().x, _labels[2].get_minimum_size().x)
	for label in column:
		label.custom_minimum_size.x = width


func _make_check(text: String) -> CheckBox:
	var check := CheckBox.new()
	check.text = text
	AeroUI.register_control(check)  # Glossy Aero checkbox icons.
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_focus_color", "font_disabled_color"]:
		check.add_theme_color_override(key, text_colour)
	return check


## Uses a Theme on this node, so every control inside follows the size.
func _apply_font_size() -> void:
	if theme == null:
		theme = Theme.new()
	theme.default_font_size = font_size if font_size > 0 else -1
	if is_node_ready():
		_align_labels.call_deferred()  # Label widths change with the font.
