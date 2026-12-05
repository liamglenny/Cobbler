extends ScrollContainer
## Properties panel for the selected EditableObject. Put this script on a ScrollContainer;
## the whole interface is built in code, so there is nothing else to set up.
##
## Keep this panel OUTSIDE the panel assigned to EditableObject.viewport_control, otherwise
## clicks on it would count as clicks on the 3D view.

## Folders scanned for materials (see material_library.gd).
@export var material_folders: Array[String] = ["res://materials"]
@export var label_width: float = 105.0
## Swatches shown at the bottom of every colour picker.
@export var colour_presets: Array[Color] = [
	Color.WHITE, Color(0.78, 0.78, 0.78), Color(0.5, 0.5, 0.5), Color(0.2, 0.2, 0.2), Color.BLACK,
	Color(0.9, 0.2, 0.2), Color(0.95, 0.55, 0.15), Color(0.97, 0.85, 0.25), Color(0.4, 0.8, 0.3),
	Color(0.2, 0.7, 0.65), Color(0.25, 0.5, 0.95), Color(0.55, 0.35, 0.9), Color(0.95, 0.45, 0.7),
	Color(0.45, 0.3, 0.2), Color(0.8, 0.7, 0.5),
]

var _target: EditableObject = null
var _refreshing := false
var _rotation_cache := Vector3.ZERO  # Rotation in degrees, as the user last typed it.

var _empty_label: Label
var _content: VBoxContainer

# Object
var _name_edit: LineEdit
var _visible_check: CheckBox
var _shape_option: OptionButton
var _shadow_option: OptionButton

# Transform
var _position_spins: Array[SpinBox] = []
var _rotation_spins: Array[SpinBox] = []
var _size_spins: Array[SpinBox] = []

# Material
var _material_label: Label
var _category_option: OptionButton
var _search_edit: LineEdit
var _material_list: ItemList
var _material_note: Label
var _material_props: VBoxContainer
var _colour_button: ColorPickerButton
var _transparency_slider: HSlider
var _metallic_slider: HSlider
var _roughness_slider: HSlider
var _emission_check: CheckBox
var _emission_colour_button: ColorPickerButton
var _emission_energy_slider: HSlider
var _texture_scale_spin: SpinBox
var _world_tiling_check: CheckBox


func _ready() -> void:
	MaterialLibrary.folders = material_folders
	MaterialLibrary.reload()
	_build_ui()
	_refresh_categories()
	_rebuild_library_list()
	_set_target(null)


func _process(_delta: float) -> void:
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


func _set_target(new_target: EditableObject) -> void:
	_target = new_target
	_empty_label.visible = _target == null
	_content.visible = _target != null
	if _target != null:
		_refresh_all()


func _has_target() -> bool:
	return _target != null and is_instance_valid(_target)


# ================================================================ UI construction

func _build_ui() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	_empty_label = Label.new()
	_empty_label.text = "Select an object to edit its properties."
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_empty_label)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 6)
	root.add_child(_content)

	_build_object_section(_content)
	_build_transform_section(_content)
	_build_material_section(_content)
	_build_snapping_section(root)


func _build_object_section(parent: Control) -> void:
	var box := _add_section(parent, "Object")

	_name_edit = LineEdit.new()
	_name_edit.text_submitted.connect(_apply_name)
	_name_edit.focus_exited.connect(func(): _apply_name(_name_edit.text))
	_add_row(box, "Name", _name_edit)

	_shape_option = OptionButton.new()
	for shape_name in ["Cube", "Sphere", "Cylinder", "Cone", "Custom"]:
		_shape_option.add_item(shape_name)
	_shape_option.item_selected.connect(_apply_shape)
	_add_row(box, "Shape", _shape_option)

	_shadow_option = OptionButton.new()
	for shadow_name in ["Off", "On", "Double-sided", "Shadows only"]:
		_shadow_option.add_item(shadow_name)
	_shadow_option.item_selected.connect(_apply_shadow)
	_add_row(box, "Cast shadows", _shadow_option)

	_visible_check = CheckBox.new()
	_visible_check.text = "Visible"
	_visible_check.toggled.connect(_apply_visible)
	box.add_child(_visible_check)

	var buttons := HBoxContainer.new()
	box.add_child(buttons)
	var duplicate_button := Button.new()
	duplicate_button.text = "Duplicate"
	duplicate_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	duplicate_button.pressed.connect(_duplicate_target)
	buttons.add_child(duplicate_button)
	var delete_button := Button.new()
	delete_button.text = "Delete"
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

	_material_label = Label.new()
	_material_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_material_label)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "Search materials..."
	_search_edit.clear_button_enabled = true
	_search_edit.text_changed.connect(func(_text: String): _rebuild_library_list())
	box.add_child(_search_edit)

	var filter_row := HBoxContainer.new()
	box.add_child(filter_row)
	_category_option = OptionButton.new()
	_category_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_category_option.item_selected.connect(func(_index: int): _rebuild_library_list())
	filter_row.add_child(_category_option)
	var reload_button := Button.new()
	reload_button.text = "Reload"
	reload_button.tooltip_text = "Rescan the material folders for new files"
	reload_button.pressed.connect(_reload_library)
	filter_row.add_child(reload_button)

	_material_list = ItemList.new()
	_material_list.custom_minimum_size = Vector2(0, 180)
	_material_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_material_list.allow_reselect = true  # Clicking the current material again resets it.
	_material_list.item_selected.connect(_on_library_item_selected)
	box.add_child(_material_list)

	var clear_button := Button.new()
	clear_button.text = "Clear material (use mesh default)"
	clear_button.pressed.connect(_clear_material)
	box.add_child(clear_button)

	_material_note = Label.new()
	_material_note.text = "This object has a custom material with no editable properties here."
	_material_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_material_note)

	_material_props = VBoxContainer.new()
	_material_props.add_theme_constant_override("separation", 4)
	box.add_child(_material_props)

	_colour_button = _make_colour_button()
	_colour_button.color_changed.connect(_on_colour_changed)
	_add_row(_material_props, "Colour", _colour_button)

	_transparency_slider = _add_slider_row(_material_props, "Transparency", 0.0, 1.0, 0.01, _on_transparency_changed)
	_metallic_slider = _add_slider_row(_material_props, "Metallic", 0.0, 1.0, 0.01, _on_metallic_changed)
	_roughness_slider = _add_slider_row(_material_props, "Roughness", 0.0, 1.0, 0.01, _on_roughness_changed)

	_emission_check = CheckBox.new()
	_emission_check.text = "Emission (glow)"
	_emission_check.toggled.connect(_on_emission_toggled)
	_material_props.add_child(_emission_check)
	_emission_colour_button = _make_colour_button()
	_emission_colour_button.color_changed.connect(_on_emission_colour_changed)
	_add_row(_material_props, "Emission colour", _emission_colour_button)
	_emission_energy_slider = _add_slider_row(_material_props, "Emission energy", 0.0, 16.0, 0.1, _on_emission_energy_changed)

	_texture_scale_spin = _make_spin(0.01, 1000.0, 0.01)
	_texture_scale_spin.value_changed.connect(_on_texture_scale_changed)
	_add_row(_material_props, "Texture scale", _texture_scale_spin)
	_world_tiling_check = CheckBox.new()
	_world_tiling_check.text = "World-space tiling"
	_world_tiling_check.tooltip_text = "Textures keep the same size in the world however big the object is"
	_world_tiling_check.toggled.connect(_on_world_tiling_toggled)
	_material_props.add_child(_world_tiling_check)


func _build_snapping_section(parent: Control) -> void:
	var box := _add_section(parent, "Snapping (0 = off)")
	_add_snap_row(box, "Move (units)", 0.05, EditableObject.move_snap, func(v: float): EditableObject.move_snap = v)
	_add_snap_row(box, "Rotate (degrees)", 1.0, EditableObject.rotate_snap, func(v: float): EditableObject.rotate_snap = v)
	_add_snap_row(box, "Scale (units)", 0.05, EditableObject.scale_snap, func(v: float): EditableObject.scale_snap = v)
	var local_check := CheckBox.new()
	local_check.text = "Use object's own axes (local space)"
	local_check.button_pressed = EditableObject.use_local_space
	local_check.toggled.connect(func(on: bool): EditableObject.use_local_space = on)
	box.add_child(local_check)


# ---------------------------------------------------------------- UI helpers

func _add_section(parent: Control, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	parent.add_child(box)
	box.add_child(HSeparator.new())
	var header := Label.new()
	header.text = title
	header.add_theme_color_override("font_color", Color(0.7, 0.8, 1.0))
	box.add_child(header)
	return box


func _add_row(parent: Control, text: String, control: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size.x = label_width
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)


func _make_spin(min_value: float, max_value: float, step: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = min_value
	spin.max_value = max_value
	spin.step = step
	spin.select_all_on_focus = true
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return spin


## A label with X / Y / Z number fields underneath. `on_axis_changed` is called as (axis, value).
func _add_vector_row(parent: Control, text: String, step: float, arrow_step: float, on_axis_changed: Callable) -> Array[SpinBox]:
	var label := Label.new()
	label.text = text
	parent.add_child(label)
	var row := HBoxContainer.new()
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
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var value_label := Label.new()
	value_label.custom_minimum_size.x = 42
	value_label.text = "0.00"
	slider.set_meta("value_label", value_label)
	slider.value_changed.connect(_on_slider_changed.bind(slider, on_change))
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


func _make_colour_button() -> ColorPickerButton:
	var button := ColorPickerButton.new()
	button.edit_alpha = false  # Transparency has its own slider.
	button.custom_minimum_size = Vector2(0, 26)
	for preset in colour_presets:
		button.get_picker().add_preset(preset)
	return button


func _add_snap_row(parent: Control, text: String, step: float, start_value: float, on_change: Callable) -> void:
	var spin := _make_spin(0.0, 100000.0, step)
	spin.value = start_value
	spin.value_changed.connect(on_change)
	_add_row(parent, text, spin)


# ================================================================ refreshing the UI from the object

func _refresh_all() -> void:
	_refreshing = true
	_refresh_name(true)
	_visible_check.set_pressed_no_signal(_target.visible)
	_shape_option.select(_shape_index_of(_target.mesh))
	_shadow_option.select(int(_target.cast_shadow))
	_rotation_cache = _rad_to_deg_vec(_target.global_basis.orthonormalized().get_euler())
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
	_set_slider(_transparency_slider, 1.0 - view.albedo_color.a if has_alpha else 0.0)
	_set_slider(_metallic_slider, view.metallic)
	_set_slider(_roughness_slider, view.roughness)
	_emission_check.set_pressed_no_signal(view.emission_enabled)
	_emission_colour_button.color = view.emission
	_set_slider(_emission_energy_slider, view.emission_energy_multiplier)
	_texture_scale_spin.set_value_no_signal(view.uv1_scale.x)
	_world_tiling_check.set_pressed_no_signal(view.uv1_triplanar and view.uv1_world_triplanar)

	_select_current_in_list()
	_refreshing = was_refreshing


func _refresh_material_label() -> void:
	var material_name := "None (mesh default)"
	if _target.material_override != null:
		material_name = String(_target.get_meta("material_name", "Custom"))
	_material_label.text = "Material: " + material_name


func _select_current_in_list() -> void:
	_material_list.deselect_all()
	var id: String = _target.get_meta("material_id", "")
	if id == "":
		return
	for index in _material_list.item_count:
		if _material_list.get_item_metadata(index) == id:
			_material_list.select(index)
			_material_list.ensure_current_is_visible()
			return


# ================================================================ applying edits to the object

func _apply_name(new_name: String) -> void:
	if _refreshing or not _has_target():
		return
	var clean := new_name.strip_edges().validate_node_name()
	if clean != "" and clean != String(_target.name):
		_target.name = clean  # Godot adds a number if a sibling already uses the name.
	_name_edit.release_focus()
	_refresh_name(true)


func _apply_visible(on: bool) -> void:
	if not _refreshing and _has_target():
		_target.visible = on


func _apply_shadow(index: int) -> void:
	if not _refreshing and _has_target():
		_target.cast_shadow = index as GeometryInstance3D.ShadowCastingSetting


func _apply_shape(index: int) -> void:
	if _refreshing or not _has_target():
		return
	if index > 3:  # "Custom" can't be chosen, it just describes imported meshes.
		_shape_option.select(_shape_index_of(_target.mesh))
		return
	var current_size := _get_world_size()
	_target.mesh = _make_shape_mesh(index)
	_apply_world_size(current_size)  # Keep the object the same size when the shape changes.


func _on_position_axis(axis: int, value: float) -> void:
	var new_position := _target.global_position
	new_position[axis] = value
	_target.global_position = new_position


func _on_rotation_axis(axis: int, value: float) -> void:
	_rotation_cache[axis] = value
	var scale_vector := _target.global_basis.get_scale()
	_target.global_basis = Basis.from_euler(_deg_to_rad_vec(_rotation_cache)) * Basis.from_scale(scale_vector)


func _on_size_axis(axis: int, value: float) -> void:
	var new_size := _get_world_size()
	new_size[axis] = value
	_apply_world_size(new_size)


# ---------------------------------------------------------------- material edits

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
	if _refreshing:
		return
	var edited_material := _edit_material()
	if edited_material != null:
		colour.a = edited_material.albedo_color.a
		edited_material.albedo_color = colour


func _on_transparency_changed(value: float) -> void:
	var edited_material := _edit_material()
	if edited_material == null:
		return
	var colour := edited_material.albedo_color
	colour.a = 1.0 - value
	edited_material.albedo_color = colour
	if value > 0.0:
		edited_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	elif edited_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA:
		edited_material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED


func _on_metallic_changed(value: float) -> void:
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.metallic = value


func _on_roughness_changed(value: float) -> void:
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.roughness = value


func _on_emission_toggled(on: bool) -> void:
	if _refreshing:
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.emission_enabled = on


func _on_emission_colour_changed(colour: Color) -> void:
	if _refreshing:
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.emission = colour


func _on_emission_energy_changed(value: float) -> void:
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.emission_energy_multiplier = value


func _on_texture_scale_changed(value: float) -> void:
	if _refreshing:
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.uv1_scale = Vector3.ONE * value


func _on_world_tiling_toggled(on: bool) -> void:
	if _refreshing:
		return
	var edited_material := _edit_material()
	if edited_material != null:
		edited_material.uv1_triplanar = on
		edited_material.uv1_world_triplanar = on


# ---------------------------------------------------------------- material library

func _refresh_categories() -> void:
	_category_option.clear()
	_category_option.add_item("All categories")
	_category_option.set_item_metadata(0, "*")
	for category in MaterialLibrary.get_categories():
		_category_option.add_item("General" if category == "" else category)
		_category_option.set_item_metadata(_category_option.item_count - 1, category)


func _rebuild_library_list() -> void:
	_material_list.clear()
	var wanted_category: String = _category_option.get_item_metadata(maxi(_category_option.selected, 0))
	var filter := _search_edit.text.strip_edges().to_lower()
	for entry in MaterialLibrary.get_entries():
		if wanted_category != "*" and entry["category"] != wanted_category:
			continue
		if filter != "" and not String(entry["name"]).to_lower().contains(filter):
			continue
		var index := _material_list.add_item(entry["name"])
		_material_list.set_item_metadata(index, entry["id"])
		_material_list.set_item_tooltip(index, "%s / %s" % [entry["category"] if entry["category"] != "" else "General", entry["name"]])
	if _has_target():
		_select_current_in_list()


func _reload_library() -> void:
	var previous: String = _category_option.get_item_metadata(maxi(_category_option.selected, 0))
	MaterialLibrary.reload()
	_refresh_categories()
	for index in _category_option.item_count:  # Keep the same category selected if it still exists.
		if _category_option.get_item_metadata(index) == previous:
			_category_option.select(index)
	_rebuild_library_list()


func _on_library_item_selected(index: int) -> void:
	if not _has_target():
		return
	var id: String = _material_list.get_item_metadata(index)
	var new_material := MaterialLibrary.create_material(id)
	if new_material == null:
		push_warning("Could not create material: " + id)
		return
	_target.material_override = new_material  # A fresh copy, so edits only affect this object.
	_target.set_meta("material_id", id)
	_target.set_meta("material_name", _material_list.get_item_text(index))
	_refresh_material()


func _clear_material() -> void:
	if not _has_target():
		return
	_target.material_override = null
	_target.remove_meta("material_id")
	_target.remove_meta("material_name")
	_refresh_material()


# ================================================================ actions

func _duplicate_target() -> void:
	if not _has_target() or _target.get_parent() == null:
		return
	var source := _target
	var copy := EditableObject.new()
	copy.name = source.name
	if source.mesh != null:
		copy.mesh = source.mesh.duplicate() as Mesh
	if source.material_override != null:
		copy.material_override = source.material_override.duplicate() as Material
	copy.cast_shadow = source.cast_shadow
	copy.visible = source.visible
	for key in ["material_id", "material_name"]:
		if source.has_meta(key):
			copy.set_meta(key, source.get_meta(key))
	source.get_parent().add_child(copy, true)
	copy.global_transform = source.global_transform
	copy.global_position += Vector3.RIGHT * maxf(_get_world_size().x, 0.5)
	copy.select()


func _delete_target() -> void:
	if not _has_target():
		return
	var doomed := _target
	EditableObject.deselect_all()
	doomed.queue_free()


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
	return 4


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
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	return box


func _deg_to_rad_vec(v: Vector3) -> Vector3:
	return Vector3(deg_to_rad(v.x), deg_to_rad(v.y), deg_to_rad(v.z))


func _rad_to_deg_vec(v: Vector3) -> Vector3:
	return Vector3(rad_to_deg(v.x), rad_to_deg(v.y), rad_to_deg(v.z))
