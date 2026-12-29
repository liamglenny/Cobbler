extends ScrollContainer
## Inspector panel for the selected EditableObject. Put this script on a ScrollContainer;
## the whole interface is built in code, and it resizes to fit the ScrollContainer's width.
## Every edit made here can be undone (see edit_history.gd).
##
## Keep this panel OUTSIDE the panel assigned to EditableObject.viewport_control, otherwise
## clicks on it would count as clicks on the 3D view.

## Folders scanned for materials (see material_library.gd).
@export var material_folders: Array[String] = ["res://Materials"]
## How much of each row's width the text label takes; the control gets the rest.
@export_range(0.1, 0.7, 0.05) var label_fraction: float = 0.4
## Font size for the whole panel (including its drop-down menus). 0 = use the project's default.
## Can be changed at runtime, e.g. panel.font_size = 18.
@export_range(0, 72, 1, "or_greater") var font_size: int = 14:
	set(value):
		font_size = maxi(value, 0)
		_apply_font_size()
## Text colours, chosen to be readable on a white background.
@export var text_colour: Color = Color(0.13, 0.14, 0.17)
@export var heading_colour: Color = Color(0.1, 0.32, 0.75)
@export var separator_colour: Color = Color(0.75, 0.77, 0.82)
## Swatches shown at the bottom of every colour picker.
@export var colour_presets: Array[Color] = [
	Color.WHITE, Color(0.78, 0.78, 0.78), Color(0.5, 0.5, 0.5), Color(0.2, 0.2, 0.2), Color.BLACK,
	Color(0.9, 0.2, 0.2), Color(0.95, 0.55, 0.15), Color(0.97, 0.85, 0.25), Color(0.4, 0.8, 0.3),
	Color(0.2, 0.7, 0.65), Color(0.25, 0.5, 0.95), Color(0.55, 0.35, 0.9), Color(0.95, 0.45, 0.7),
	Color(0.45, 0.3, 0.2), Color(0.8, 0.7, 0.5),
]

## Material properties that are compared before / after an edit to build one undo step.
const MATERIAL_PROPERTIES := [
	"albedo_color", "transparency", "metallic", "roughness", "emission_enabled", "emission",
	"emission_energy_multiplier", "uv1_scale", "uv1_triplanar", "uv1_world_triplanar",
]

var _target: EditableObject = null
var _library_revision := 0
var _refreshing := false
var _rotation_cache := Vector3.ZERO  # Rotation in degrees, as the user last typed it.

# A "gesture" is one material edit that should become a single undo step, such as dragging a
# slider or choosing a colour, however many tiny changes it is made of.
var _gesture_active := false
var _gesture_manual := false  # Started by a drag / colour popup (ends when that ends), not by one change.
var _gesture_label := ""
var _gesture_target: EditableObject = null
var _gesture_material: Material = null
var _gesture_snapshot := {}

var _empty_label: Label
var _content: VBoxContainer

# Object
var _name_edit: LineEdit
var _visible_check: CheckBox
var _selectable_check: CheckBox
var _shape_option: OptionButton
var _shadow_check: CheckBox

# Transform
var _position_spins: Array[SpinBox] = []
var _rotation_spins: Array[SpinBox] = []
var _size_spins: Array[SpinBox] = []

# Material
var _material_label: Label
var _category_option: OptionButton
var _search_edit: LineEdit
var _material_option: OptionButton
var _material_note: Label
var _material_props: VBoxContainer
var _colour_button: ColorPickerButton
var _keep_color_check: CheckBox
var _transparency_slider: HSlider
var _metallic_slider: HSlider
var _roughness_slider: HSlider
var _emission_check: CheckBox
var _emission_colour_button: ColorPickerButton
var _emission_energy_slider: HSlider
var _texture_scale_spin: SpinBox
var _world_tiling_check: CheckBox


func _ready() -> void:
	_apply_font_size()
	MaterialLibrary.folders = material_folders
	MaterialLibrary.reload()
	_library_revision = MaterialLibrary.revision
	_build_ui()
	_refresh_categories()
	_rebuild_library_list()
	_set_target(null)
	EditHistory.history().version_changed.connect(_on_history_changed)


func _process(_delta: float) -> void:
	if MaterialLibrary.revision != _library_revision:  # Reloaded elsewhere (e.g. the bottom bar).
		_refresh_categories()
		_rebuild_library_list()
		_library_revision = MaterialLibrary.revision
	var selected := EditableObject.selected
	if not is_instance_valid(selected):
		selected = null
	if selected != _target:
		_set_target(selected)
	elif _target != null:
		_refreshing = true
		_refresh_transform()
		_refresh_name(false)
		_refreshing = false


## Uses a Theme on this node, so every control inside the panel follows the size.
func _apply_font_size() -> void:
	if theme == null:
		theme = Theme.new()
	theme.default_font_size = font_size if font_size > 0 else -1


func _set_target(new_target: EditableObject) -> void:
	_end_gesture()
	_target = new_target
	_empty_label.visible = _target == null
	_content.visible = _target != null
	if _target != null:
		_refresh_all(true)


func _has_target() -> bool:
	return _target != null and is_instance_valid(_target)


## Undo / redo (or any other recorded edit) happened: show the object's current state.
func _on_history_changed() -> void:
	if _has_target() and _target.is_inside_tree():
		_refresh_all(false)


# ================================================================ UI construction

func _build_ui() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	_empty_label = _make_label("Select an object to edit its properties.")
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_empty_label)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 6)
	root.add_child(_content)

	_build_object_section(_content)
	_build_transform_section(_content)
	_build_material_section(_content)


func _build_object_section(parent: Control) -> void:
	var box := _add_section(parent, "Object")

	_name_edit = LineEdit.new()
	AeroUI.register_control(_name_edit)
	_name_edit.text_submitted.connect(_apply_name)
	_name_edit.focus_exited.connect(func(): _apply_name(_name_edit.text))
	_add_row(box, "Name", _name_edit)

	_shape_option = _make_option_button()
	for shape_name in ["Cube", "Sphere", "Cylinder", "Cone", "Wedge", "Corner Wedge", "Pyramid", "Custom"]:
		_shape_option.add_item(shape_name)
	_shape_option.item_selected.connect(_apply_shape)
	_add_row(box, "Shape", _shape_option)

	_shadow_check = _make_check("Cast shadows")
	_shadow_check.toggled.connect(_apply_shadow)
	box.add_child(_shadow_check)

	_visible_check = _make_check("Visible")
	_visible_check.toggled.connect(_apply_visible)
	box.add_child(_visible_check)

	_selectable_check = _make_check("Selectable")
	_selectable_check.toggled.connect(_apply_selectable)
	box.add_child(_selectable_check)

	var buttons := HBoxContainer.new()
	box.add_child(buttons)
	var duplicate_button := Button.new()
	duplicate_button.text = "Duplicate"
	duplicate_button.clip_text = true
	AeroUI.register_button(duplicate_button)
	duplicate_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	duplicate_button.pressed.connect(_duplicate_target)
	buttons.add_child(duplicate_button)
	var delete_button := Button.new()
	delete_button.text = "Delete"
	delete_button.clip_text = true
	AeroUI.register_button(delete_button)
	delete_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	delete_button.pressed.connect(_delete_target)
	buttons.add_child(delete_button)


func _build_transform_section(parent: Control) -> void:
	var box := _add_section(parent, "Transform")
	_position_spins = _add_vector_row(box, "Position", 0.01, 0.1, _on_position_axis)
	_rotation_spins = _add_vector_row(box, "Rotation (degrees)", 0.1, 1.0, _on_rotation_axis)
	_size_spins = _add_vector_row(box, "Size", 0.01, 0.1, _on_size_axis)


func _build_material_section(parent: Control) -> void:
	var box := _add_section(parent, "Material")

	_material_label = _make_label()
	_material_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_material_label)

	_search_edit = LineEdit.new()
	AeroUI.register_control(_search_edit)
	_search_edit.placeholder_text = "Search materials..."
	_search_edit.clear_button_enabled = true
	_search_edit.text_changed.connect(func(_text: String): _rebuild_library_list())
	box.add_child(_search_edit)

	var filter_row := HBoxContainer.new()
	box.add_child(filter_row)
	_category_option = _make_option_button()
	_category_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_category_option.item_selected.connect(func(_index: int): _rebuild_library_list())
	filter_row.add_child(_category_option)
	var reload_button := Button.new()
	reload_button.text = "Reload"
	reload_button.clip_text = true
	AeroUI.register_button(reload_button)
	reload_button.tooltip_text = "Rescan the material folders for new files"
	reload_button.pressed.connect(_reload_library)
	filter_row.add_child(reload_button)

	_material_option = _make_option_button()
	_material_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_material_option.item_selected.connect(_on_library_item_selected)
	box.add_child(_material_option)

	var clear_button := Button.new()
	clear_button.text = "Clear material"
	clear_button.clip_text = true
	AeroUI.register_button(clear_button)
	clear_button.tooltip_text = "Remove the material and use the mesh's own"
	clear_button.pressed.connect(_clear_material)
	box.add_child(clear_button)

	_material_note = _make_label("This object has a custom material with no editable properties here.")
	_material_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_material_note)

	_material_props = VBoxContainer.new()
	_material_props.add_theme_constant_override("separation", 4)
	box.add_child(_material_props)

	_colour_button = _make_colour_button("Edit Colour")
	_colour_button.color_changed.connect(_on_colour_changed)
	_add_row(_material_props, "Colour", _colour_button)

	_keep_color_check = _make_check("Keep colour")
	_keep_color_check.tooltip_text = "Preserve the object's current colour when picking a different material"
	_keep_color_check.toggled.connect(_on_keep_color_toggled)
	_material_props.add_child(_keep_color_check)

	_transparency_slider = _add_slider_row(_material_props, "Transparency", 0.0, 1.0, 0.01, _on_transparency_changed)
	_metallic_slider = _add_slider_row(_material_props, "Metallic", 0.0, 1.0, 0.01, _on_metallic_changed)
	_roughness_slider = _add_slider_row(_material_props, "Roughness", 0.0, 1.0, 0.01, _on_roughness_changed)

	_emission_check = _make_check("Emission (glow)")
	_emission_check.toggled.connect(_on_emission_toggled)
	_material_props.add_child(_emission_check)
	_emission_colour_button = _make_colour_button("Edit Glow Colour")
	_emission_colour_button.color_changed.connect(_on_emission_colour_changed)
	_add_row(_material_props, "Glow colour", _emission_colour_button)
	_emission_energy_slider = _add_slider_row(_material_props, "Glow energy", 0.0, 16.0, 0.1, _on_emission_energy_changed)

	_texture_scale_spin = _make_spin(0.01, 1000.0, 0.01)
	_texture_scale_spin.value_changed.connect(_on_texture_scale_changed)
	_add_row(_material_props, "Texture scale", _texture_scale_spin)
	_world_tiling_check = _make_check("World-space tiling")
	_world_tiling_check.tooltip_text = "Textures keep the same size in the world however big the object is"
	_world_tiling_check.toggled.connect(_on_world_tiling_toggled)
	_material_props.add_child(_world_tiling_check)


# ---------------------------------------------------------------- UI helpers

func _make_label(text: String = "") -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", text_colour)
	return label


func _make_check(text: String) -> CheckBox:
	var check := CheckBox.new()
	check.text = text
	check.clip_text = true  # Lets the panel shrink instead of growing to fit the text.
	AeroUI.register_control(check)  # Glossy Aero checkbox icons.
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_focus_color", "font_disabled_color"]:
		check.add_theme_color_override(key, text_colour)
	return check


func _make_option_button() -> OptionButton:
	var option := OptionButton.new()
	option.fit_to_longest_item = false  # Otherwise the button is as wide as its longest entry.
	option.clip_text = true
	AeroUI.register_control(option)  # Also themes the drop-down list.
	return option


func _add_section(parent: Control, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	parent.add_child(box)

	var separator := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = separator_colour
	line.thickness = 1
	separator.add_theme_stylebox_override("separator", line)
	box.add_child(separator)

	var header := _make_label(title)
	header.add_theme_color_override("font_color", heading_colour)
	box.add_child(header)
	return box


## A text label on the left and a control on the right, sharing the row by `label_fraction`.
func _add_row(parent: Control, text: String, control: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)

	var label := _make_label(text)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.tooltip_text = text
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_stretch_ratio = label_fraction
	row.add_child(label)

	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_stretch_ratio = 1.0 - label_fraction
	row.add_child(control)


func _make_spin(min_value: float, max_value: float, step: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = min_value
	spin.max_value = max_value
	spin.step = step
	spin.select_all_on_focus = true
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	AeroUI.register_control(spin)
	spin.get_line_edit().add_theme_constant_override("minimum_character_width", 6)  # Scales with the font.
	# Let go of the keyboard after Enter, so shortcuts like 1 / 2 / 3 work again straight away.
	spin.get_line_edit().text_submitted.connect(func(_text: String): spin.get_line_edit().release_focus())
	return spin


## A label with X / Y / Z number fields underneath. The fields wrap onto separate lines if the
## panel gets very narrow. `on_axis_changed` is called as (axis, value).
func _add_vector_row(parent: Control, text: String, step: float, arrow_step: float, on_axis_changed: Callable) -> Array[SpinBox]:
	parent.add_child(_make_label(text))
	var row := HFlowContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	var spins: Array[SpinBox] = []
	for axis in 3:
		var spin := _make_spin(-100000.0, 100000.0, step)
		spin.prefix = ["X", "Y", "Z"][axis]
		spin.custom_arrow_step = arrow_step
		spin.value_changed.connect(_on_vector_spin.bind(axis, on_axis_changed))
		row.add_child(spin)
		spins.append(spin)
	return spins


func _on_vector_spin(value: float, axis: int, callback: Callable) -> void:
	if not _refreshing and _has_target():
		callback.call(axis, value)


func _add_slider_row(parent: Control, text: String, min_value: float, max_value: float, step: float, on_change: Callable) -> HSlider:
	var box := HBoxContainer.new()
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.custom_minimum_size.x = 40
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var value_label := _make_label("0.00")
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	slider.set_meta("value_label", value_label)
	slider.value_changed.connect(_on_slider_changed.bind(slider, on_change))
	# Dragging the slider is one undo step, not one per tiny movement.
	slider.drag_started.connect(_start_manual_gesture.bind("Edit " + text))
	slider.drag_ended.connect(func(_changed: bool): _end_manual_gesture())
	box.add_child(slider)
	box.add_child(value_label)
	_add_row(parent, text, box)
	return slider


func _on_slider_changed(value: float, slider: HSlider, on_change: Callable) -> void:
	(slider.get_meta("value_label") as Label).text = "%.2f" % value
	if not _refreshing and _has_target():
		on_change.call(value)


func _set_slider(slider: HSlider, value: float) -> void:
	slider.set_value_no_signal(value)
	(slider.get_meta("value_label") as Label).text = "%.2f" % value


func _make_colour_button(undo_label: String) -> ColorPickerButton:
	var button := ColorPickerButton.new()
	button.edit_alpha = false  # Transparency has its own slider.
	button.text = " "  # Gives the button a text-sized height that follows the font size.
	AeroUI.register_control(button)  # Also themes the colour picker popup.
	for preset in colour_presets:
		button.get_picker().add_preset(preset)
	# Everything done while the picker is open is one undo step.
	button.pressed.connect(_start_manual_gesture.bind(undo_label))
	button.popup_closed.connect(_end_manual_gesture)
	return button


# ================================================================ refreshing the UI from the object

func _refresh_all(force_name: bool) -> void:
	_refreshing = true
	_refresh_name(force_name)
	_visible_check.set_pressed_no_signal(_target.visible)
	_selectable_check.set_pressed_no_signal(_target.selectable)
	_shadow_check.set_pressed_no_signal(_target.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	_shape_option.select(_shape_index_of(_target.mesh))
	_refresh_transform()
	_refreshing = false
	_refresh_material()


func _refresh_name(force: bool) -> void:
	var current_name := String(_target.name)
	if (force or not _name_edit.has_focus()) and _name_edit.text != current_name:
		_name_edit.text = current_name


func _refresh_transform() -> void:
	_set_spins(_position_spins, _target.global_position)

	# Show rotation the way the user typed it. Converting a rotation back to Euler angles can
	# give a different-looking but equivalent answer (e.g. X = 100 becomes X = 80, Y = 180, Z = 180).
	var rotation_basis := _target.global_basis.orthonormalized()
	if not rotation_basis.is_equal_approx(Basis.from_euler(_deg_to_rad_vec(_rotation_cache))):
		_rotation_cache = _rad_to_deg_vec(rotation_basis.get_euler())
	_set_spins(_rotation_spins, _rotation_cache)

	_set_spins(_size_spins, _get_world_size())


func _set_spins(spins: Array[SpinBox], value: Vector3) -> void:
	for axis in 3:
		var spin := spins[axis]
		if not spin.get_line_edit().has_focus():  # Don't fight someone who is typing.
			spin.set_value_no_signal(value[axis])


func _refresh_material() -> void:
	var was_refreshing := _refreshing
	_refreshing = true

	var current := _target.material_override
	var editable := current == null or current is BaseMaterial3D
	_material_props.visible = editable
	_material_note.visible = not editable
	_refresh_material_label()

	var view := current as BaseMaterial3D
	if view == null:
		view = StandardMaterial3D.new()  # Shows the defaults while no material is set.

	var has_alpha := view.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	_colour_button.color = Color(view.albedo_color, 1.0)
	_keep_color_check.set_pressed_no_signal(_target.get_meta("keep_color_on_material_change", true))
	_set_slider(_transparency_slider, 1.0 - view.albedo_color.a if has_alpha else 0.0)
	_set_slider(_metallic_slider, view.metallic)
	_set_slider(_roughness_slider, view.roughness)
	_emission_check.set_pressed_no_signal(view.emission_enabled)
	_emission_colour_button.color = view.emission
	_set_slider(_emission_energy_slider, view.emission_energy_multiplier)
	_texture_scale_spin.set_value_no_signal(view.uv1_scale.x)
	_world_tiling_check.set_pressed_no_signal(view.uv1_triplanar and view.uv1_world_triplanar)

	_select_current_in_dropdown()
	_refreshing = was_refreshing


func _refresh_material_label() -> void:
	var material_name := "None (mesh default)"
	if _target.material_override != null:
		material_name = String(_target.get_meta("material_name", "Custom"))
	_material_label.text = "Material: " + material_name


## Shows the object's library material in the dropdown, or a prompt if it has none (or it's filtered out).
func _select_current_in_dropdown() -> void:
	if _has_target():
		var id: String = _target.get_meta("material_id", "")
		if id != "":
			for index in _material_option.item_count:
				if _material_option.get_item_metadata(index) == id:
					_material_option.select(index)
					return
	_material_option.select(-1)
	_material_option.text = "Choose a material..."


# ================================================================ applying edits to the object

func _apply_name(new_name: String) -> void:
	if _refreshing or not _has_target():
		return
	var clean := new_name.strip_edges().validate_node_name()
	if clean != "" and clean != String(_target.name):
		var old_name := _target.name
		_target.name = clean  # Godot adds a number if a sibling already uses the name.
		EditHistory.record_property("Rename", _target, "name", old_name, _target.name)
	_name_edit.release_focus()
	_refresh_name(true)


func _apply_visible(on: bool) -> void:
	if _refreshing or not _has_target():
		return
	_target.visible = on
	EditHistory.record_property("Toggle Visibility", _target, "visible", not on, on)


func _apply_selectable(on: bool) -> void:
	if _refreshing or not _has_target():
		return
	_target.selectable = on
	EditHistory.record_property("Toggle Selectable", _target, "selectable", not on, on)


func _apply_shadow(on: bool) -> void:
	if _refreshing or not _has_target():
		return
	var old_setting := _target.cast_shadow
	var new_setting := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_target.cast_shadow = new_setting
	EditHistory.record_property("Toggle Shadows", _target, "cast_shadow", old_setting, new_setting)


func _apply_shape(index: int) -> void:
	if _refreshing or not _has_target():
		return
	if index > 6:  # "Custom" can't be chosen, it just describes imported meshes.
		_shape_option.select(_shape_index_of(_target.mesh))
		return
	var old_mesh := _target.mesh
	var old_transform := _target.global_transform
	var current_size := _get_world_size()
	_target.mesh = _make_shape_mesh(index)
	_apply_world_size(current_size)  # Keep the object the same size when the shape changes.

	EditHistory.begin("Change Shape")
	EditHistory.set_property(_target, "mesh", old_mesh, _target.mesh)
	EditHistory.set_property(_target, "global_transform", old_transform, _target.global_transform)
	EditHistory.commit_applied()


func _on_position_axis(axis: int, value: float) -> void:
	var old_transform := _target.global_transform
	var new_position := _target.global_position
	new_position[axis] = value
	_target.global_position = new_position
	EditHistory.record_transform("Edit Position", _target, old_transform, true)


func _on_rotation_axis(axis: int, value: float) -> void:
	var old_transform := _target.global_transform
	_rotation_cache[axis] = value
	var scale_vector := _target.global_basis.get_scale()
	_target.global_basis = Basis.from_euler(_deg_to_rad_vec(_rotation_cache)) * Basis.from_scale(scale_vector)
	EditHistory.record_transform("Edit Rotation", _target, old_transform, true)


func _on_size_axis(axis: int, value: float) -> void:
	var old_transform := _target.global_transform
	var new_size := _get_world_size()
	new_size[axis] = value
	_apply_world_size(new_size)
	EditHistory.record_transform("Edit Size", _target, old_transform, true)


# ---------------------------------------------------------------- material edits and undo "gestures"

func _start_manual_gesture(label: String) -> void:
	if not _refreshing and _has_target() and not _gesture_active:
		_begin_gesture(label, true)


func _end_manual_gesture() -> void:
	if _gesture_active and _gesture_manual:
		_end_gesture()


## Starts a gesture for a single change (a checkbox, a typed number) unless a drag / popup one is running.
## Returns false if the edit shouldn't go ahead.
func _begin_edit(label: String) -> bool:
	if _refreshing or not _has_target():
		return false
	if not _gesture_active:
		_begin_gesture(label, false)
	return true


func _end_edit() -> void:
	if _gesture_active and not _gesture_manual:
		_end_gesture()


func _begin_gesture(label: String, manual: bool) -> void:
	_gesture_active = true
	_gesture_manual = manual
	_gesture_label = label
	_gesture_target = _target
	_gesture_material = _target.material_override
	_gesture_snapshot = {}
	var base := _gesture_material as BaseMaterial3D
	if base != null:
		for property in MATERIAL_PROPERTIES:
			_gesture_snapshot[property] = base.get(property)


## Compares the material with how it was when the gesture began and records the difference
## as one undo step.
func _end_gesture() -> void:
	if not _gesture_active:
		return
	_gesture_active = false
	var target := _gesture_target
	_gesture_target = null
	if not is_instance_valid(target):
		return

	var current := target.material_override
	if current != _gesture_material:
		# The edit had to create a material first.
		EditHistory.begin(_gesture_label)
		EditHistory.set_property(target, "material_override", _gesture_material, current)
		EditHistory.set_meta_value(target, "material_name", null, target.get_meta("material_name", null))
		EditHistory.commit_applied()
		return

	var base := current as BaseMaterial3D
	if base == null:
		return
	var changes := {}
	for property in _gesture_snapshot:
		var now = base.get(property)
		if now != _gesture_snapshot[property]:
			changes[property] = now
	if changes.is_empty():
		return
	EditHistory.begin(_gesture_label)
	for property in changes:
		EditHistory.set_property(base, property, _gesture_snapshot[property], changes[property])
	EditHistory.commit_applied()


## The object's BaseMaterial3D, creating a plain one first if it has none.
## Returns null if it uses some other kind of material (e.g. a shader).
func _edit_material() -> BaseMaterial3D:
	if not _has_target():
		return null
	if _target.material_override == null:
		_target.material_override = StandardMaterial3D.new()
		_target.set_meta("material_name", "Custom")
		_refresh_material_label()
	return _target.material_override as BaseMaterial3D


func _on_colour_changed(colour: Color) -> void:
	if not _begin_edit("Edit Colour"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		colour.a = edited_material.albedo_color.a
		edited_material.albedo_color = colour
	_end_edit()


func _on_keep_color_toggled(on: bool) -> void:
	if _refreshing or not _has_target():
		return
	var old_value: bool = _target.get_meta("keep_color_on_material_change", true)
	EditHistory.begin("Toggle Keep Colour")
	EditHistory.set_meta_value(_target, "keep_color_on_material_change", old_value, on)
	EditHistory.commit()


func _on_transparency_changed(value: float) -> void:
	if not _begin_edit("Edit Transparency"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		var colour := edited_material.albedo_color
		colour.a = 1.0 - value
		edited_material.albedo_color = colour
		if value > 0.0:
			edited_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		elif edited_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA:
			edited_material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	_end_edit()


func _on_metallic_changed(value: float) -> void:
	if not _begin_edit("Edit Metallic"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.metallic = value
	_end_edit()


func _on_roughness_changed(value: float) -> void:
	if not _begin_edit("Edit Roughness"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.roughness = value
	_end_edit()


func _on_emission_toggled(on: bool) -> void:
	if not _begin_edit("Toggle Glow"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.emission_enabled = on
	_end_edit()


func _on_emission_colour_changed(colour: Color) -> void:
	if not _begin_edit("Edit Glow Colour"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.emission = colour
	_end_edit()


func _on_emission_energy_changed(value: float) -> void:
	if not _begin_edit("Edit Glow Energy"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.emission_energy_multiplier = value
	_end_edit()


func _on_texture_scale_changed(value: float) -> void:
	if not _begin_edit("Edit Texture Scale"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.uv1_scale = Vector3.ONE * value
	_end_edit()


func _on_world_tiling_toggled(on: bool) -> void:
	if not _begin_edit("Toggle World-space Tiling"):
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.uv1_triplanar = on
		edited_material.uv1_world_triplanar = on
	_end_edit()


# ---------------------------------------------------------------- material library

func _refresh_categories() -> void:
	_category_option.clear()
	_category_option.add_item("All categories")
	_category_option.set_item_metadata(0, "*")
	for category in MaterialLibrary.get_categories():
		_category_option.add_item("General" if category == "" else category)
		_category_option.set_item_metadata(_category_option.item_count - 1, category)


func _rebuild_library_list() -> void:
	_material_option.clear()
	var wanted_category: String = _category_option.get_item_metadata(maxi(_category_option.selected, 0))
	var filter := _search_edit.text.strip_edges().to_lower()
	for entry in MaterialLibrary.get_entries():
		if wanted_category != "*" and entry["category"] != wanted_category:
			continue
		if filter != "" and not String(entry["name"]).to_lower().contains(filter):
			continue
		_material_option.add_item(entry["name"])
		var index := _material_option.item_count - 1
		_material_option.set_item_metadata(index, entry["id"])
		_material_option.set_item_tooltip(index, "%s / %s" % [entry["category"] if entry["category"] != "" else "General", entry["name"]])
	_select_current_in_dropdown()


func _reload_library() -> void:
	var previous: String = _category_option.get_item_metadata(maxi(_category_option.selected, 0))
	MaterialLibrary.reload()
	_refresh_categories()
	for index in _category_option.item_count:  # Keep the same category selected if it still exists.
		if _category_option.get_item_metadata(index) == previous:
			_category_option.select(index)
	_rebuild_library_list()
	_library_revision = MaterialLibrary.revision  # So the change isn't handled a second time in _process.


func _on_library_item_selected(index: int) -> void:
	if not _has_target():
		return
	var id: String = _material_option.get_item_metadata(index)
	var new_material := MaterialLibrary.create_material(id)
	if new_material == null:
		push_warning("Could not create material: " + id)
		return
	var new_name := _material_option.get_item_text(index)
	_change_material(new_material, id, new_name, "Change Material")


func _clear_material() -> void:
	if _has_target() and _target.material_override != null:
		_change_material(null, null, null, "Clear Material")


## Swaps the object's material (a fresh copy, so edits only affect this object) as one undo step.
## `id` and `material_name` are null when clearing.
func _change_material(new_material: Material, id: Variant, material_name: Variant, label: String) -> void:
	_end_gesture()
	EditHistory.assign_material(_target, new_material, id, material_name, label)
	_refresh_material()


# ================================================================ actions

func _duplicate_target() -> void:
	if _has_target():
		EditHistory.duplicate_node(_target)


func _delete_target() -> void:
	if _has_target():
		EditHistory.delete_node(_target)


# ================================================================ maths / shape helpers

## World-space size: the mesh's bounding box times the object's scale.
func _get_world_size() -> Vector3:
	return _target.get_aabb().size * _target.global_basis.get_scale()


func _apply_world_size(world_size: Vector3) -> void:
	var mesh_size := _target.get_aabb().size
	var new_scale := Vector3.ONE
	for axis in 3:
		new_scale[axis] = maxf(world_size[axis], EditableObject.min_size) / maxf(mesh_size[axis], 0.0001)
	_target.global_basis = _target.global_basis.orthonormalized() * Basis.from_scale(new_scale)


func _shape_index_of(mesh: Mesh) -> int:
	if mesh is BoxMesh:
		return 0
	if mesh is SphereMesh:
		return 1
	if mesh is CylinderMesh:
		return 3 if (mesh as CylinderMesh).top_radius < 0.001 else 2
	if mesh != null and mesh.has_meta("shape_type"):
		match String(mesh.get_meta("shape_type")):
			"wedge":
				return 4
			"corner_wedge":
				return 5
			"pyramid":
				return 6
	return 7


## All shapes are 1 x 1 x 1 so that "size" means the same thing whichever shape is used.
func _make_shape_mesh(index: int) -> Mesh:
	match index:
		1:
			var sphere := SphereMesh.new()
			sphere.radius = 0.5
			sphere.height = 1.0
			return sphere
		2, 3:
			var cylinder := CylinderMesh.new()
			cylinder.top_radius = 0.0 if index == 3 else 0.5
			cylinder.bottom_radius = 0.5
			cylinder.height = 1.0
			return cylinder
		4:
			return _make_wedge_mesh()
		5:
			return _make_corner_wedge_mesh()
		6:
			return _make_pyramid_mesh()
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	return box


func _make_wedge_mesh() -> ArrayMesh:
	var blb := Vector3(-0.5, -0.5, 0.5)
	var brb := Vector3(0.5, -0.5, 0.5)
	var blf := Vector3(-0.5, -0.5, -0.5)
	var brf := Vector3(0.5, -0.5, -0.5)
	var tlb := Vector3(-0.5, 0.5, 0.5)
	var trb := Vector3(0.5, 0.5, 0.5)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()

	# Bottom, back, slope, left, right (clockwise front faces).
	_append_quad(verts, norms, uvs, blb, brb, brf, blf, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0))
	_append_quad(verts, norms, uvs, blb, tlb, trb, brb, Vector2(0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1))
	_append_quad(verts, norms, uvs, blf, brf, trb, tlb, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0))
	_append_tri(verts, norms, uvs, blf, tlb, blb, Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
	_append_tri(verts, norms, uvs, brf, brb, trb, Vector2(1, 1), Vector2(0, 1), Vector2(0, 0))
	return _commit_shape_mesh(verts, norms, uvs, "wedge")


func _make_corner_wedge_mesh() -> ArrayMesh:
	var blf := Vector3(-0.5, -0.5, -0.5)
	var brf := Vector3(0.5, -0.5, -0.5)
	var brb := Vector3(0.5, -0.5, 0.5)
	var blb := Vector3(-0.5, -0.5, 0.5)
	var trb := Vector3(0.5, 0.5, 0.5)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()

	# Bottom, back, right, front slope, left slope (clockwise front faces).
	_append_quad(verts, norms, uvs, blb, brb, brf, blf, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0))
	_append_tri(verts, norms, uvs, blb, trb, brb, Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
	_append_tri(verts, norms, uvs, brf, brb, trb, Vector2(1, 1), Vector2(0, 1), Vector2(0, 0))
	_append_tri(verts, norms, uvs, blf, brf, trb, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
	_append_tri(verts, norms, uvs, blf, trb, blb, Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
	return _commit_shape_mesh(verts, norms, uvs, "corner_wedge")


func _make_pyramid_mesh() -> ArrayMesh:
	var blf := Vector3(-0.5, -0.5, -0.5)
	var brf := Vector3(0.5, -0.5, -0.5)
	var brb := Vector3(0.5, -0.5, 0.5)
	var blb := Vector3(-0.5, -0.5, 0.5)
	var apex := Vector3(0.0, 0.5, 0.0)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()

	# Bottom and four triangular sides (clockwise front faces).
	_append_quad(verts, norms, uvs, blb, brb, brf, blf, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0))
	_append_tri(verts, norms, uvs, blf, brf, apex, Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0))
	_append_tri(verts, norms, uvs, brf, brb, apex, Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0))
	_append_tri(verts, norms, uvs, brb, blb, apex, Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0))
	_append_tri(verts, norms, uvs, blb, blf, apex, Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0))
	return _commit_shape_mesh(verts, norms, uvs, "pyramid")


func _append_quad(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	a: Vector3, b: Vector3, c: Vector3, d: Vector3,
	uv_a: Vector2, uv_b: Vector2, uv_c: Vector2, uv_d: Vector2
) -> void:
	_append_tri(verts, norms, uvs, a, b, c, uv_a, uv_b, uv_c)
	_append_tri(verts, norms, uvs, a, c, d, uv_a, uv_c, uv_d)


func _append_tri(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	a: Vector3, b: Vector3, c: Vector3,
	uv_a: Vector2, uv_b: Vector2, uv_c: Vector2
) -> void:
	var face_normal := (c - a).cross(b - a).normalized()
	verts.append(a)
	verts.append(b)
	verts.append(c)
	norms.append(face_normal)
	norms.append(face_normal)
	norms.append(face_normal)
	uvs.append(uv_a)
	uvs.append(uv_b)
	uvs.append(uv_c)


func _commit_shape_mesh(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	shape_type: String
) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var shape_mesh := ArrayMesh.new()
	shape_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	shape_mesh.set_meta("shape_type", shape_type)
	return shape_mesh


func _deg_to_rad_vec(v: Vector3) -> Vector3:
	return Vector3(deg_to_rad(v.x), deg_to_rad(v.y), deg_to_rad(v.z))


func _rad_to_deg_vec(v: Vector3) -> Vector3:
	return Vector3(rad_to_deg(v.x), rad_to_deg(v.y), rad_to_deg(v.z))
