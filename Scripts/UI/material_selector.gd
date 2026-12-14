extends HBoxContainer
## Visual material picker for the bottom bar. Put this script on an HBoxContainer; it builds its
## own controls, laid out to fit a very short bar (about 46 px high):
##
##   [ search       ] [Reload]  |  [preview] Name  [preview] Name  [preview] Name  ...
##   [ category   v ] [Clear ]  |
##
## Click a preview to give the selected object that material (Ctrl+Z undoes it).
## The strip scrolls with the mouse wheel.
##
## Previews are drawn on demand, only for the materials currently on screen, so large libraries
## stay quick to open. The materials come from material_library.gd (the same list as the
## properties panel), and the preview matching the selected object's material is highlighted.

## Folders to scan. Leave empty to use whatever the properties panel (or the library) already uses.
@export var material_folders: Array[String] = []
## Size of each preview picture in pixels. A tile is this plus twice the padding, tall.
@export var thumbnail_size: int = 32
## Space around the picture inside each tile.
@export var tile_padding: int = 3
## Show each material's name beside its picture. Turn off to fit many more previews (names stay
## available as tooltips).
@export var show_names: bool = true
## Width given to the name beside each picture.
@export var name_width: int = 64
## Number of rows in the strip. Raise it if your bottom bar is taller; the materials run down, then across.
@export_range(1, 8) var rows: int = 1
## Width of the search / category boxes on the left.
@export var side_width: int = 150
## Show the strip's scroll bar. It's hidden by default because it would eat into a short bar.
@export var show_scrollbar: bool = false
## Resolution the previews are drawn at (they're scaled to the thumbnail size).
@export var preview_resolution: int = 128
## Font size for the whole selector. 0 = use the project's default.
@export_range(0, 72, 1, "or_greater") var font_size: int = 11:
	set(value):
		font_size = maxi(value, 0)
		_apply_font_size()
## Colour of the "no materials" message, chosen to be readable on a white background.
@export var text_colour: Color = Color(0.13, 0.14, 0.17)

const FORCE_REFRESH := "\n"  # Can never be a real material id.

var _search_edit: LineEdit
var _category_option: OptionButton
var _scroll: ScrollContainer
var _grid: GridContainer

var _tiles_by_id: Dictionary = {}       # material id -> tile button
var _previews: Dictionary = {}          # material id -> Texture2D (or null if it couldn't be drawn)
var _pending_tiles: Array[Button] = []  # tiles still waiting for a preview
var _queue: Array[Button] = []          # tiles on screen, waiting to be drawn
var _rendering := false

var _viewport: SubViewport
var _sphere: MeshInstance3D

var _scan_timer := 0.0
var _seen_revision := -1
var _had_target := false
var _shown_id := FORCE_REFRESH


func _ready() -> void:
	_apply_font_size()
	if not material_folders.is_empty():
		MaterialLibrary.folders = material_folders
		MaterialLibrary.reload()
	_build_ui()
	_build_preview_scene()
	_refresh_categories()
	_rebuild_tiles()


func _process(delta: float) -> void:
	if MaterialLibrary.revision != _seen_revision:  # Reloaded from here or from the properties panel.
		_refresh_categories()
		_rebuild_tiles()
	_sync_selection()

	_scan_timer -= delta
	if _scan_timer <= 0.0:
		_scan_timer = 0.15
		_queue_visible_previews()


# ================================================================ UI

func _build_ui() -> void:
	add_theme_constant_override("separation", 6)

	# Search box above the category menu.
	var filters := VBoxContainer.new()
	filters.custom_minimum_size.x = side_width
	filters.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	filters.add_theme_constant_override("separation", 2)
	add_child(filters)

	_search_edit = LineEdit.new()
	AeroUI.register_control(_search_edit)
	_search_edit.placeholder_text = "Search materials..."
	_search_edit.clear_button_enabled = true
	_search_edit.text_changed.connect(func(_text: String): _rebuild_tiles())
	filters.add_child(_search_edit)

	_category_option = OptionButton.new()
	_category_option.fit_to_longest_item = false  # Otherwise it's as wide as its longest entry.
	_category_option.clip_text = true
	AeroUI.register_control(_category_option)
	_category_option.item_selected.connect(func(_index: int): _rebuild_tiles())
	filters.add_child(_category_option)

	# Reload stacked above Clear.
	var actions := VBoxContainer.new()
	actions.custom_minimum_size.x = 52
	actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	actions.add_theme_constant_override("separation", 2)
	add_child(actions)

	var reload_button := Button.new()
	reload_button.text = "Reload"
	reload_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	AeroUI.register_button(reload_button)
	reload_button.tooltip_text = "Rescan the material folders for new files"
	reload_button.pressed.connect(_reload_library)
	actions.add_child(reload_button)

	var clear_button := Button.new()
	clear_button.text = "Clear"
	clear_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	AeroUI.register_button(clear_button)
	clear_button.tooltip_text = "Remove the selected object's material"
	clear_button.pressed.connect(_clear_material)
	actions.add_child(clear_button)

	# Trim the controls' built-in top / bottom padding so two of them fit on top of each other.
	# (Done after AeroUI registration so the Aero styleboxes are the ones being trimmed.)
	_make_compact(_search_edit, "LineEdit", ["normal", "focus", "read_only"])
	_make_compact(_category_option, "OptionButton", ["normal", "hover", "pressed", "focus", "disabled"])
	for button in [reload_button, clear_button]:
		_make_compact(button, "Button", ["normal", "hover", "pressed", "focus", "disabled"])

	add_child(VSeparator.new())

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_SHRINK_CENTER  # Sits in the middle of the bar.
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if show_scrollbar else ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.gui_input.connect(_on_scroll_gui_input)
	add_child(_scroll)

	_grid = GridContainer.new()
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	_scroll.add_child(_grid)


## Copies a control's styles with less padding around its content.
func _make_compact(control: Control, type_name: String, style_names: Array) -> void:
	for style_name in style_names:
		if not control.has_theme_stylebox(style_name, type_name):
			continue
		var compact := control.get_theme_stylebox(style_name, type_name).duplicate() as StyleBox
		compact.content_margin_top = 1.0
		compact.content_margin_bottom = 1.0
		if control is Button:
			compact.content_margin_left = 6.0
			compact.content_margin_right = 6.0
		control.add_theme_stylebox_override(style_name, compact)


## The mouse wheel scrolls the strip sideways.
func _on_scroll_gui_input(event: InputEvent) -> void:
	var mouse_event := event as InputEventMouseButton
	if mouse_event == null or not mouse_event.pressed:
		return
	var step := int(_tile_size().x)
	if mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_scroll.scroll_horizontal += step
		_scroll.accept_event()
	elif mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_scroll.scroll_horizontal -= step
		_scroll.accept_event()


func _refresh_categories() -> void:
	var previous: String = "*"
	if _category_option.item_count > 0:
		previous = _category_option.get_item_metadata(maxi(_category_option.selected, 0))
	_category_option.clear()
	_category_option.add_item("All categories")
	_category_option.set_item_metadata(0, "*")
	for category in MaterialLibrary.get_categories():
		_category_option.add_item("General" if category == "" else category)
		var index := _category_option.item_count - 1
		_category_option.set_item_metadata(index, category)
		if category == previous:
			_category_option.select(index)  # Keep the same category if it still exists.


## Builds the strip of preview tiles for whatever the search and category currently allow.
func _rebuild_tiles() -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_tiles_by_id.clear()
	_pending_tiles.clear()
	_queue.clear()

	var wanted_category: String = _category_option.get_item_metadata(maxi(_category_option.selected, 0))
	var filter := _search_edit.text.strip_edges().to_lower()
	var entries: Array[Dictionary] = []
	for entry in MaterialLibrary.get_entries():
		if wanted_category != "*" and entry["category"] != wanted_category:
			continue
		if filter != "" and not String(entry["name"]).to_lower().contains(filter):
			continue
		entries.append(entry)
	_seen_revision = MaterialLibrary.revision  # After get_entries(), which may have reloaded.

	if entries.is_empty():
		var message := Label.new()
		message.text = "No materials found. Add files to the materials folder, then press Reload."
		message.add_theme_color_override("font_color", text_colour)
		_grid.columns = 1
		_grid.add_child(message)
	else:
		# Materials run down the rows first, then across, like a file browser.
		var row_count := maxi(rows, 1)
		var columns := ceili(float(entries.size()) / row_count)
		_grid.columns = columns
		for row in row_count:
			for column in columns:
				var index := column * row_count + row
				if index < entries.size():
					_grid.add_child(_make_tile(entries[index]))
				else:
					_grid.add_child(Control.new())  # Keeps the last column lined up.

	_shown_id = FORCE_REFRESH


func _tile_size() -> Vector2:
	var width := thumbnail_size + tile_padding * 2
	if show_names:
		width += name_width + 4
	return Vector2(width, thumbnail_size + tile_padding * 2)


func _make_tile(entry: Dictionary) -> Button:
	var id: String = entry["id"]
	var tile := Button.new()
	tile.toggle_mode = true
	AeroUI.register_button(tile)
	tile.custom_minimum_size = _tile_size()
	tile.tooltip_text = "%s / %s" % [entry["category"] if entry["category"] != "" else "General", entry["name"]]
	tile.set_meta("material_id", id)
	tile.set_meta("material_name", entry["name"])
	tile.pressed.connect(_on_tile_pressed.bind(tile))

	# Buttons don't size themselves around children, so the layout is a container filling the button.
	var box := HBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, tile_padding)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	tile.add_child(box)

	var picture := TextureRect.new()
	picture.custom_minimum_size = Vector2(thumbnail_size, thumbnail_size)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(picture)
	tile.set_meta("picture", picture)

	if show_names:
		var label := Label.new()
		label.text = entry["name"]
		label.add_theme_color_override("font_color", text_colour)
		label.add_theme_constant_override("line_spacing", 0)
		label.custom_minimum_size.x = name_width
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.max_lines_visible = 2
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(label)

	if _previews.has(id):
		picture.texture = _previews[id]
	else:
		_pending_tiles.append(tile)
	_tiles_by_id[id] = tile
	return tile


# ================================================================ choosing a material

func _on_tile_pressed(tile: Button) -> void:
	var target := EditableObject.selected
	if is_instance_valid(target):
		var id: String = tile.get_meta("material_id")
		var new_material := MaterialLibrary.create_material(id)  # A fresh copy, so edits only affect this object.
		if new_material != null:
			if new_material is BaseMaterial3D and target.get_meta("keep_color_on_material_change", true):
				var current_mat := target.material_override as BaseMaterial3D
				if current_mat != null:
					new_material.albedo_color = current_mat.albedo_color
			EditHistory.assign_material(target, new_material, id, tile.get_meta("material_name"))
	_shown_id = FORCE_REFRESH  # Re-draw the highlight, even if this was already the chosen one.


func _clear_material() -> void:
	var target := EditableObject.selected
	if is_instance_valid(target) and target.material_override != null:
		EditHistory.assign_material(target, null, null, null, "Clear Material")


func _reload_library() -> void:
	MaterialLibrary.reload()
	_previews.clear()  # Files may have changed, so draw the previews again.
	# _process notices the new revision and rebuilds the strip.


## Highlights the tile for the selected object's material, and dims the strip when nothing is selected.
func _sync_selection() -> void:
	var target := EditableObject.selected
	var has_target := is_instance_valid(target)
	var id := ""
	if has_target and target.material_override != null:
		id = String(target.get_meta("material_id", ""))
	if has_target == _had_target and id == _shown_id:
		return
	_had_target = has_target
	_shown_id = id
	_scroll.modulate.a = 1.0 if has_target else 0.5
	for tile_id in _tiles_by_id:
		# Setting button_pressed fires `toggled` so AeroUI updates the active highlight.
		(_tiles_by_id[tile_id] as Button).button_pressed = (has_target and tile_id == id)


# ================================================================ drawing previews

## A tiny 3D scene in its own world: a sphere, a light and a sky (so metals have something to reflect).
func _build_preview_scene() -> void:
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(preview_resolution, preview_resolution)
	_viewport.transparent_bg = true
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)

	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.55, 0.6, 0.7)
	sky_material.sky_horizon_color = Color(0.85, 0.87, 0.9)
	sky_material.ground_horizon_color = Color(0.6, 0.6, 0.62)
	sky_material.ground_bottom_color = Color(0.25, 0.25, 0.28)
	var sky := Sky.new()
	sky.sky_material = sky_material

	var environment := Environment.new()
	environment.background_mode = Environment.BG_CLEAR_COLOR  # Transparent behind the sphere.
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var camera := Camera3D.new()
	camera.environment = environment
	camera.fov = 40.0
	camera.position = Vector3(0.0, 0.0, 1.55)
	_viewport.add_child(camera)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-35.0, -40.0, 0.0)
	_viewport.add_child(light)

	var sphere_mesh := SphereMesh.new()
	sphere_mesh.radius = 0.5
	sphere_mesh.height = 1.0
	sphere_mesh.radial_segments = 48
	sphere_mesh.rings = 24
	_sphere = MeshInstance3D.new()
	_sphere.mesh = sphere_mesh
	_viewport.add_child(_sphere)


## Only tiles that are on screen (or about to be) get drawn; the rest wait until they're scrolled to.
func _queue_visible_previews() -> void:
	if _pending_tiles.is_empty() or not is_visible_in_tree():
		return
	var view := _scroll.get_global_rect().grow(thumbnail_size)
	for tile in _pending_tiles.duplicate():
		if not is_instance_valid(tile):
			_pending_tiles.erase(tile)
		elif view.intersects(tile.get_global_rect()):
			_pending_tiles.erase(tile)
			_queue.append(tile)
	if not _queue.is_empty() and not _rendering:
		_render_queue()


## Draws the queued previews one at a time, a frame each, and keeps the pictures.
func _render_queue() -> void:
	_rendering = true
	while not _queue.is_empty():
		var tile: Button = _queue.pop_front()
		if not is_instance_valid(tile):
			continue
		var id: String = tile.get_meta("material_id")
		if not _previews.has(id):
			var preview_material := MaterialLibrary.create_material(id)
			var texture: Texture2D = null
			if preview_material != null:
				_sphere.material_override = preview_material
				_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
				await RenderingServer.frame_post_draw
				var image := _viewport.get_texture().get_image()
				if image != null:
					# Shrink once, carefully, so small previews stay smooth instead of jagged.
					var stored_size := maxi(thumbnail_size * 2, 16)
					image.resize(stored_size, stored_size, Image.INTERPOLATE_LANCZOS)
					texture = ImageTexture.create_from_image(image)
			_previews[id] = texture
		if is_instance_valid(tile):
			(tile.get_meta("picture") as TextureRect).texture = _previews[id]
	_rendering = false


# ================================================================ font size

## Uses a Theme on this node, so every control inside follows the size.
func _apply_font_size() -> void:
	if theme == null:
		theme = Theme.new()
	theme.default_font_size = font_size if font_size > 0 else -1
