extends MenuBar
signal scene_loaded

# Reads version from Project Settings (Project -> Project Settings -> Application -> Config -> Version)
# Falls back to "0.1.0" if empty.
const COBBLER_HEADER_PREFIX := "; Made in Cobbler (https://github.com/liamglenny/Cobbler)"

@export var scene_root: Node3D
@export var glass_bg: TextureRect # Drag MenuBarBg here (optional)

@export var file_menu: PopupMenu
@export var file_dialog: FileDialog
@export var error_dialog: AcceptDialog

var current_file_path: String = ""

var _saved_version: int = 0

var _quit_confirm_dialog: ConfirmationDialog
var _quit_after_save: bool = false

var _help_menu: PopupMenu
var _shortcuts_dialog: AcceptDialog

enum FileMenuID {
	SAVE,
	SAVE_AS,
	LOAD
}

enum HelpMenuID {
	SHORTCUTS
}


func _ready() -> void:
	# macOS uses the OS native menu bar automatically when this is true
	prefer_global_menu = true
	
	# Build Help menu (node name becomes the menu bar title)
	_help_menu = PopupMenu.new()
	_help_menu.name = "Help"
	_help_menu.add_item("Keyboard Shortcuts", HelpMenuID.SHORTCUTS)
	_help_menu.id_pressed.connect(_on_help_menu_id_pressed)
	add_child(_help_menu)

	# Build and Aero-theme the Keyboard Shortcuts popup
	_shortcuts_dialog = AcceptDialog.new()
	_shortcuts_dialog.title = "Keyboard Shortcuts"
	_shortcuts_dialog.dialog_text = _build_shortcuts_text()
	_shortcuts_dialog.ok_button_text = "Close"
	add_child(_shortcuts_dialog)
	AeroUI.register_window(_shortcuts_dialog)

	# Register with AeroUI so MenuBar + File popup match the live accent color
	AeroUI.register_control(self)

	# Give the background bar the Aero frosted glass shader (Windows/Linux)
	if is_instance_valid(glass_bg):
		if OS.get_name() == "macOS":
			glass_bg.visible = false
		else:
			AeroUI.register_panel(glass_bg, false, 0.0)

	# Build File menu
	file_menu.clear()
	file_menu.add_item("Save", FileMenuID.SAVE)
	file_menu.set_item_shortcut(file_menu.get_item_index(FileMenuID.SAVE), _make_shortcut(KEY_S, false))

	file_menu.add_item("Save As...", FileMenuID.SAVE_AS)
	file_menu.set_item_shortcut(file_menu.get_item_index(FileMenuID.SAVE_AS), _make_shortcut(KEY_S, true))

	file_menu.add_separator()

	file_menu.add_item("Load...", FileMenuID.LOAD)
	file_menu.set_item_shortcut(file_menu.get_item_index(FileMenuID.LOAD), _make_shortcut(KEY_O, false))

	file_menu.id_pressed.connect(_on_file_menu_id_pressed)
	file_dialog.file_selected.connect(_on_file_dialog_file_selected)
	
	# Window title stuff
	var undo_redo := EditHistory.history()
	_saved_version = undo_redo.get_version()
	undo_redo.version_changed.connect(_on_history_version_changed)

	_update_window_title()
	
	# Intercept window close so we can warn about unsaved changes
	get_tree().auto_accept_quit = false

	# Aero-theme the error dialog
	AeroUI.register_window(error_dialog)

	# Build and Aero-theme the unsaved changes quit dialog
	_quit_confirm_dialog = ConfirmationDialog.new()
	_quit_confirm_dialog.title = "Unsaved Changes"
	_quit_confirm_dialog.dialog_text = "You have unsaved changes. Would you like to save before closing?"
	_quit_confirm_dialog.ok_button_text = "Save & Quit"
	var discard_btn := _quit_confirm_dialog.add_button("Quit Without Saving", true, "discard")
	AeroUI.register_button(discard_btn)
	AeroUI.pad_dialog_button(discard_btn)
	_quit_confirm_dialog.confirmed.connect(_on_quit_save_confirmed)
	_quit_confirm_dialog.custom_action.connect(_on_quit_custom_action)
	add_child(_quit_confirm_dialog)
	AeroUI.register_window(_quit_confirm_dialog)

	# Handle user cancelling the Save As dialog during "Save & Quit"
	file_dialog.canceled.connect(func(): _quit_after_save = false)
	
	if OS.get_name() == "macOS":
		prefer_global_menu = true
		if is_instance_valid(glass_bg):
			glass_bg.visible = false
	else:
		prefer_global_menu = false
		if is_instance_valid(glass_bg):
			AeroUI.register_panel(glass_bg, false, 0.0)
			_build_aero_menu_buttons.call_deferred(glass_bg)
			visible = false


func _make_shortcut(key: Key, with_shift: bool) -> Shortcut:
	var ev := InputEventKey.new()
	ev.keycode = key
	ev.command_or_control_autoremap = true
	ev.shift_pressed = with_shift
	var sc := Shortcut.new()
	sc.events = [ev]
	return sc


func _on_file_menu_id_pressed(id: int) -> void:
	match id:
		FileMenuID.SAVE:
			if current_file_path.is_empty():
				_open_save_as_dialog()
			else:
				_save_scene_to_path(current_file_path)
		FileMenuID.SAVE_AS:
			_open_save_as_dialog()
		FileMenuID.LOAD:
			_open_load_dialog()


func _open_save_as_dialog() -> void:
	file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	file_dialog.title = "Save Cobbler Scene"
	file_dialog.current_file = "untitled.tscn"
	file_dialog.popup_centered()


func _open_load_dialog() -> void:
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.title = "Load Cobbler Scene"
	file_dialog.popup_centered()


func _on_file_dialog_file_selected(path: String) -> void:
	if file_dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		if not path.ends_with(".tscn"):
			path += ".tscn"
		_save_scene_to_path(path)
	elif file_dialog.file_mode == FileDialog.FILE_MODE_OPEN_FILE:
		_load_scene_from_path(path)


func _get_cobbler_version() -> String:
	var ver := str(ProjectSettings.get_setting("application/config/version", ""))
	return ver if not ver.is_empty() else "0.0.0"


func _save_scene_to_path(path: String) -> void:
	if not is_instance_valid(scene_root):
		_show_error("Scene root is not assigned on AppMenuBar.")
		return

	_set_owner_recursive(scene_root, scene_root)

	var packed_scene := PackedScene.new()
	var err := packed_scene.pack(scene_root)
	if err != OK:
		_show_error("Failed to pack 3D scene (Error %d)." % err)
		return

	err = ResourceSaver.save(packed_scene, path)
	if err != OK:
		_show_error("Failed to save scene file (Error %d)." % err)
		return

	# Prepend the Cobbler comment + version to line 1 of the .tscn file
	var file_read := FileAccess.open(path, FileAccess.READ)
	if file_read == null:
		_show_error("Saved scene, but failed to write Cobbler header.")
		return
	var content := file_read.get_as_text()
	file_read.close()

	var header := "%s v%s\n" % [COBBLER_HEADER_PREFIX, _get_cobbler_version()]
	var file_write := FileAccess.open(path, FileAccess.WRITE)
	if file_write:
		file_write.store_string(header + content)
		file_write.close()

	current_file_path = path
	
	_saved_version = EditHistory.history().get_version()
	_update_window_title()
	
	if _quit_after_save:
		_quit_after_save = false
		get_tree().quit()


func _load_scene_from_path(path: String) -> void:
	# Reject any .tscn that was not exported by Cobbler
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_show_error("Could not open file: " + path)
		return

	var first_line := file.get_line().strip_edges()
	file.close()

	if not first_line.begins_with(COBBLER_HEADER_PREFIX):
		_show_error("This .tscn file was not made in Cobbler and cannot be loaded.")
		return

	var packed_scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed_scene == null:
		_show_error("Failed to load Cobbler scene file.")
		return

	var loaded_root := packed_scene.instantiate() as Node3D
	if loaded_root == null:
		_show_error("Loaded scene root is not a Node3D.")
		return

	# Clear existing children without freeing scene_root itself
	for child in scene_root.get_children():
		scene_root.remove_child(child)
		child.queue_free()

	# Move all loaded children into the existing scene_root
	for child in loaded_root.get_children():
		loaded_root.remove_child(child)
		scene_root.add_child(child)
		child.owner = scene_root
		_set_owner_recursive(child, scene_root)

	loaded_root.queue_free()
	
	EditHistory.clear()
	_saved_version = EditHistory.history().get_version()
	
	current_file_path = path
	
	_update_window_title()
	scene_loaded.emit()


func _set_owner_recursive(node: Node, new_owner: Node) -> void:
	for child in node.get_children():
		child.owner = new_owner
		_set_owner_recursive(child, new_owner)


func _show_error(message: String) -> void:
	error_dialog.dialog_text = message
	error_dialog.popup_centered()


func _on_history_version_changed() -> void:
	_update_window_title()


func _has_unsaved_changes() -> bool:
	return EditHistory.history().get_version() != _saved_version


func _exit_tree() -> void:
	if EditHistory._history != null and EditHistory._history.version_changed.is_connected(_on_history_version_changed):
		EditHistory._history.version_changed.disconnect(_on_history_version_changed)


func _update_window_title() -> void:
	if not is_inside_tree():
		return
	var win := get_window()
	if win == null:
		return
	var file_name := current_file_path.get_file() if not current_file_path.is_empty() else "Untitled"
	var dirty_marker := "*" if _has_unsaved_changes() else ""
	win.title = "%s%s — Cobbler" % [dirty_marker, file_name]


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _has_unsaved_changes():
			_quit_confirm_dialog.popup_centered()
		else:
			get_tree().quit()


func _on_quit_save_confirmed() -> void:
	if current_file_path.is_empty():
		_quit_after_save = true
		_open_save_as_dialog()
	else:
		_save_scene_to_path(current_file_path)
		if not _has_unsaved_changes():
			get_tree().quit()


func _on_quit_custom_action(action: StringName) -> void:
	if action == &"discard":
		_quit_confirm_dialog.hide()
		get_tree().quit()


func _on_help_menu_id_pressed(id: int) -> void:
	if id == HelpMenuID.SHORTCUTS:
		_shortcuts_dialog.popup_centered()


func _build_shortcuts_text() -> String:
	var mod := "Cmd" if OS.get_name() == "macOS" else "Ctrl"
	var up_key := _get_action_key("move_up")
	var down_key := _get_action_key("move_down")
	return "\n".join([
		"File",
		"  %s+S                 Save" % mod,
		"  %s+Shift+S       Save As..." % mod,
		"  %s+O                Load..." % mod,
		"",
		"Edit",
		"  %s+Z                 Undo" % mod,
		"  %s+Y                 Redo" % mod,
		"  %s+Shift+Z       Redo" % mod,
		"  %s+C                Copy" % mod,
		"  %s+V                Paste" % mod,
		"  %s+D                Duplicate" % mod,
		"  Delete / Backspace   Delete",
		"",
		"Tools",
		"  1 (or Numpad 1)   Move Tool",
		"  2 (or Numpad 2)   Rotate Tool",
		"  3 (or Numpad 3)   Scale Tool",
		"",
		"Camera (Hold Right Mouse Button)",
		"  Mouse Move         Look Around",
		"  WASD               Move",
		"  %s / %s             Up / Down" % [up_key, down_key],
		"  Shift              Move Slower",
		"  Ctrl               Move Faster",
		"  Scroll Wheel       Adjust Base Speed",
	])


func _get_action_key(action: StringName) -> String:
	var events := InputMap.action_get_events(action)
	for ev in events:
		if ev is InputEventKey:
			var key_event := ev as InputEventKey
			var code := key_event.keycode if key_event.keycode != KEY_NONE else key_event.physical_keycode
			return OS.get_keycode_string(code)
	return String(action)


func _build_aero_menu_buttons(container: TextureRect) -> void:
	var hbox := HBoxContainer.new()
	hbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hbox.offset_left = 30 # Adjust pixel spacing from the left edge
	hbox.add_theme_constant_override("separation", 4)
	container.add_child(hbox)

	# Wrap each PopupMenu in an Aero-registered MenuButton
	for title in [["File", file_menu], ["Help", _help_menu]]:
		var btn := MenuButton.new()
		btn.text = title[0]
		btn.flat = false
		btn.custom_minimum_size = Vector2(56, 26)
		var popup := btn.get_popup()
		var src_popup: PopupMenu = title[1]

		# Mirror items and reuse the existing id_pressed signal
		for i in src_popup.item_count:
			if src_popup.is_item_separator(i):
				popup.add_separator()
			else:
				var id := src_popup.get_item_id(i)
				popup.add_item(src_popup.get_item_text(i), id)
				var sc := src_popup.get_item_shortcut(i)
				if sc != null:
					popup.set_item_shortcut(popup.get_item_index(id), sc)

		popup.id_pressed.connect(func(id: int):
			src_popup.id_pressed.emit(id)
		)
		AeroUI.register_window(popup)
		AeroUI.register_button(btn)
		hbox.add_child(btn)
