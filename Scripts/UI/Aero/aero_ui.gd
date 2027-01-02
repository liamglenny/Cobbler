extends Node

const AERO_BUTTON_MAT: ShaderMaterial = preload("res://UI/UI Shader Materials/aero_button.tres")
const AERO_GLASS_MAT: ShaderMaterial = preload("res://UI/UI Shader Materials/aero_glass_panel.tres")

@export var transition_speed: float = 14.0

var _base_style: StyleBoxFlat
var _tracked_buttons: Dictionary = {}

# Theming resources
var _aero_theme: Theme
var _input_normal: StyleBoxFlat
var _input_focus: StyleBoxFlat
var _input_readonly: StyleBoxFlat
var _btn_hover: StyleBoxFlat
var _btn_pressed: StyleBoxFlat
var _popup_hover: StyleBoxFlat
var _menubar_hover: StyleBoxFlat
var _menubar_pressed: StyleBoxFlat
var _current_accent: Color = Color("#4AA8E8")

# 1x1 white texture so TextureRect always runs fragment() even if you clear its old gradient
var _white_tex: PlaceholderTexture2D


func _ready() -> void:
	_base_style = StyleBoxFlat.new()
	_base_style.bg_color = Color.WHITE

	_white_tex = PlaceholderTexture2D.new()
	_white_tex.size = Vector2(1, 1)


func _process(delta: float) -> void:
	var weight := 1.0 - exp(-transition_speed * delta)
	var dead_buttons: Array = []

	for btn in _tracked_buttons:
		if not is_instance_valid(btn):
			dead_buttons.append(btn)
			continue

		var state: Dictionary = _tracked_buttons[btn]

		# Automatically track btn.disabled changes from any external script
		var target_disabled := 1.0 if btn.disabled else 0.0
		if not is_equal_approx(state["disabled"], target_disabled):
			state["disabled"] = lerpf(state["disabled"], target_disabled, weight)
			btn.set_instance_shader_parameter("disabled_amount", state["disabled"])

		if not is_equal_approx(state["hover"], state["target_hover"]):
			state["hover"] = lerpf(state["hover"], state["target_hover"], weight)
			btn.set_instance_shader_parameter("hover_amount", state["hover"])

		if not is_equal_approx(state["active"], state["target_active"]):
			state["active"] = lerpf(state["active"], state["target_active"], weight)
			btn.set_instance_shader_parameter("active_amount", state["active"])

	for btn in dead_buttons:
		_tracked_buttons.erase(btn)


func register_button(btn: BaseButton) -> void:
	if not is_instance_valid(btn) or _tracked_buttons.has(btn):
		return

	btn.material = AERO_BUTTON_MAT
	for state_name in ["normal", "hover", "pressed", "focus", "disabled"]:
		btn.add_theme_stylebox_override(state_name, _base_style)

	# Include font_disabled_color so Godot doesn't use default light-on-light text
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		btn.add_theme_color_override(color_name, Color("#1E2A38"))
	btn.add_theme_color_override("font_disabled_color", Color("#7C8996"))

	_sync_button_size(btn)
	btn.resized.connect(_sync_button_size.bind(btn))

	var initial_active := 1.0 if btn.button_pressed else 0.0
	var initial_disabled := 1.0 if btn.disabled else 0.0
	_tracked_buttons[btn] = {
		"hover": 0.0,
		"target_hover": 0.0,
		"active": initial_active,
		"target_active": initial_active,
		"disabled": initial_disabled
	}

	btn.set_instance_shader_parameter("hover_amount", 0.0)
	btn.set_instance_shader_parameter("active_amount", initial_active)
	btn.set_instance_shader_parameter("disabled_amount", initial_disabled)

	btn.mouse_entered.connect(func():
		if not btn.disabled:
			_set_target(btn, "target_hover", 1.0)
	)
	btn.mouse_exited.connect(func(): _set_target(btn, "target_hover", 0.0))

	if btn.toggle_mode:
		btn.toggled.connect(func(is_on: bool):
			_set_target(btn, "target_active", 1.0 if is_on else 0.0)
		)
	else:
		btn.button_down.connect(func():
			if not btn.disabled:
				_set_target(btn, "target_active", 1.0)
		)
		btn.button_up.connect(func(): _set_target(btn, "target_active", 0.0))


func register_button_group(group: ButtonGroup) -> void:
	if not is_instance_valid(group):
		return

	for btn in group.get_buttons():
		register_button(btn)

	group.pressed.connect(func(pressed_btn: BaseButton):
		for btn in group.get_buttons():
			_set_target(btn, "target_active", 1.0 if btn == pressed_btn else 0.0)
	)


func _init_control_theme() -> void:
	if _aero_theme != null:
		return

	_aero_theme = Theme.new()
	var text_col := Color("#1E2A38")
	var disabled_col := Color("#7C8996")
	var placeholder_col := Color("#6E7F91")
	var selection_col := Color(_current_accent.r, _current_accent.g, _current_accent.b, 0.35)

	# Recessed white glass field (LineEdit, SpinBox, and ColorPicker hex input)
	_input_normal = StyleBoxFlat.new()
	_input_normal.bg_color = Color(0.98, 0.99, 1.0, 0.92)
	_input_normal.border_color = Color(0.55, 0.65, 0.75, 0.85)
	_input_normal.set_border_width_all(1)
	_input_normal.border_width_top = 2
	_input_normal.set_corner_radius_all(4)
	_input_normal.set_content_margin_all(4)
	_input_normal.content_margin_left = 7
	_input_normal.content_margin_right = 7

	_input_focus = _input_normal.duplicate()
	_input_focus.bg_color = Color(1.0, 1.0, 1.0, 0.98)
	_input_focus.border_color = _current_accent
	_input_focus.set_border_width_all(2)
	_input_focus.shadow_color = Color(_current_accent.r, _current_accent.g, _current_accent.b, 0.35)
	_input_focus.shadow_size = 3

	_input_readonly = _input_normal.duplicate()
	_input_readonly.bg_color = Color(0.88, 0.91, 0.94, 0.75)
	_input_readonly.border_color = Color(0.68, 0.73, 0.78, 0.7)

	_aero_theme.set_stylebox("normal", "LineEdit", _input_normal)
	_aero_theme.set_stylebox("focus", "LineEdit", _input_focus)
	_aero_theme.set_stylebox("read_only", "LineEdit", _input_readonly)
	_aero_theme.set_color("font_color", "LineEdit", text_col)
	_aero_theme.set_color("font_uneditable_color", "LineEdit", disabled_col)
	_aero_theme.set_color("font_placeholder_color", "LineEdit", placeholder_col)
	_aero_theme.set_color("caret_color", "LineEdit", text_col)
	_aero_theme.set_color("selection_color", "LineEdit", selection_col)

	# CheckBox
	var empty_box := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		_aero_theme.set_stylebox(state, "CheckBox", empty_box)

	for col_key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		_aero_theme.set_color(col_key, "CheckBox", text_col)
	_aero_theme.set_color("font_disabled_color", "CheckBox", disabled_col)

	# Dropdowns (OptionButton) & ColorPickerButton
	var btn_normal := StyleBoxFlat.new()
	btn_normal.bg_color = Color(0.94, 0.97, 1.0, 0.95)
	btn_normal.border_color = Color(0.55, 0.65, 0.75, 0.9)
	btn_normal.set_border_width_all(1)
	btn_normal.border_width_bottom = 2
	btn_normal.set_corner_radius_all(5)
	btn_normal.set_content_margin_all(4)
	btn_normal.content_margin_left = 8
	btn_normal.content_margin_right = 8

	_btn_hover = btn_normal.duplicate()
	_btn_hover.bg_color = _current_accent.lightened(0.65)
	_btn_hover.border_color = _current_accent.darkened(0.1)

	_btn_pressed = btn_normal.duplicate()
	_btn_pressed.bg_color = _current_accent.lightened(0.35)
	_btn_pressed.border_color = _current_accent.darkened(0.25)
	_btn_pressed.border_width_top = 2
	_btn_pressed.border_width_bottom = 1

	var btn_disabled := btn_normal.duplicate()
	btn_disabled.bg_color = Color(0.88, 0.91, 0.94, 0.75)
	btn_disabled.border_color = Color(0.68, 0.73, 0.78, 0.65)

	for type_name in ["OptionButton", "ColorPickerButton"]:
		_aero_theme.set_stylebox("normal", type_name, btn_normal)
		_aero_theme.set_stylebox("hover", type_name, _btn_hover)
		_aero_theme.set_stylebox("pressed", type_name, _btn_pressed)
		_aero_theme.set_stylebox("focus", type_name, _btn_hover)
		_aero_theme.set_stylebox("disabled", type_name, btn_disabled)
		for col_key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			_aero_theme.set_color(col_key, type_name, text_col)
		_aero_theme.set_color("font_disabled_color", type_name, disabled_col)

	# PopupMenu (Dropdown list) & PopupPanel (ColorPicker popup window)
	var popup_bg := StyleBoxFlat.new()
	popup_bg.bg_color = Color(0.96, 0.98, 1.0, 0.97)
	popup_bg.border_color = Color(0.50, 0.62, 0.74, 0.95)
	popup_bg.set_border_width_all(1)
	popup_bg.set_corner_radius_all(5)
	popup_bg.set_content_margin_all(5)
	popup_bg.shadow_color = Color(0, 0, 0, 0.16)
	popup_bg.shadow_size = 5

	_popup_hover = StyleBoxFlat.new()
	_popup_hover.bg_color = _current_accent.lightened(0.55)
	_popup_hover.border_color = _current_accent
	_popup_hover.set_border_width_all(1)
	_popup_hover.set_corner_radius_all(3)

	_aero_theme.set_stylebox("panel", "PopupMenu", popup_bg)
	_aero_theme.set_stylebox("hover", "PopupMenu", _popup_hover)
	_aero_theme.set_color("font_color", "PopupMenu", text_col)
	_aero_theme.set_color("font_hover_color", "PopupMenu", text_col)
	_aero_theme.set_color("font_disabled_color", "PopupMenu", disabled_col)

	_aero_theme.set_stylebox("panel", "PopupPanel", popup_bg)
	_aero_theme.set_color("font_color", "Label", text_col)
	
	# MenuBar (in-window menu bar on Windows/Linux; ignored on macOS native bar)
	var menubar_bg := StyleBoxFlat.new()
	menubar_bg.bg_color = Color(0.94, 0.97, 1.0, 0.85)
	menubar_bg.border_color = Color(0.55, 0.65, 0.75, 0.85)
	menubar_bg.border_width_bottom = 1
	menubar_bg.content_margin_left = 6
	menubar_bg.content_margin_right = 6
	menubar_bg.content_margin_top = 2
	menubar_bg.content_margin_bottom = 2

	var menubar_normal := StyleBoxEmpty.new()
	menubar_normal.content_margin_left = 8
	menubar_normal.content_margin_right = 8
	menubar_normal.content_margin_top = 3
	menubar_normal.content_margin_bottom = 3

	_menubar_hover = StyleBoxFlat.new()
	_menubar_hover.bg_color = _current_accent.lightened(0.65)
	_menubar_hover.border_color = _current_accent.darkened(0.1)
	_menubar_hover.set_border_width_all(1)
	_menubar_hover.set_corner_radius_all(4)
	_menubar_hover.content_margin_left = 8
	_menubar_hover.content_margin_right = 8
	_menubar_hover.content_margin_top = 3
	_menubar_hover.content_margin_bottom = 3

	_menubar_pressed = _menubar_hover.duplicate()
	_menubar_pressed.bg_color = _current_accent.lightened(0.35)
	_menubar_pressed.border_color = _current_accent.darkened(0.25)

	_aero_theme.set_stylebox("normal", "MenuBar", menubar_normal)
	_aero_theme.set_stylebox("hover", "MenuBar", _menubar_hover)
	_aero_theme.set_stylebox("pressed", "MenuBar", _menubar_pressed)
	_aero_theme.set_stylebox("disabled", "MenuBar", menubar_normal)
	for col_key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		_aero_theme.set_color(col_key, "MenuBar", text_col)
	_aero_theme.set_color("font_disabled_color", "MenuBar", disabled_col)
	
	# AcceptDialog / ConfirmationDialog / Window (popup windows)
	var dialog_panel := popup_bg.duplicate()
	dialog_panel.bg_color = Color(0.95, 0.98, 1.0, 0.97)
	dialog_panel.set_content_margin_all(12)

	var title_h := 28

	var window_border := StyleBoxFlat.new()
	window_border.bg_color = Color(0.90, 0.95, 1.0, 0.96)
	window_border.border_color = _current_accent.darkened(0.15)
	window_border.set_border_width_all(1)
	window_border.set_corner_radius_all(6)
	window_border.shadow_color = Color(0, 0, 0, 0.24)
	window_border.shadow_size = 6
	# Extend the stylebox up into the draggable title bar area
	window_border.expand_margin_top = title_h
	window_border.expand_margin_left = 4
	window_border.expand_margin_right = 4
	window_border.expand_margin_bottom = 4

	var window_border_unfocused := window_border.duplicate()
	window_border_unfocused.bg_color = Color(0.92, 0.94, 0.97, 0.92)
	window_border_unfocused.border_color = Color(0.55, 0.65, 0.75, 0.9)

	for dialog_type in ["AcceptDialog", "ConfirmationDialog"]:
		_aero_theme.set_stylebox("panel", dialog_type, dialog_panel)
		_aero_theme.set_color("title_color", dialog_type, text_col)

	_aero_theme.set_constant("title_height", "Window", title_h)
	_aero_theme.set_stylebox("embedded_border", "Window", window_border)
	_aero_theme.set_stylebox("embedded_unfocused_border", "Window", window_border_unfocused)
	_aero_theme.set_color("title_color", "Window", text_col)

	# Standard buttons inside dialogs (OK, Cancel, etc.)
	_aero_theme.set_stylebox("normal", "Button", btn_normal)
	_aero_theme.set_stylebox("hover", "Button", _btn_hover)
	_aero_theme.set_stylebox("pressed", "Button", _btn_pressed)
	_aero_theme.set_stylebox("focus", "Button", _btn_hover)
	_aero_theme.set_stylebox("disabled", "Button", btn_disabled)
	for col_key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		_aero_theme.set_color(col_key, "Button", text_col)
	_aero_theme.set_color("font_disabled_color", "Button", disabled_col)

	# Generate glossy Aero CheckBox, SpinBox, OptionButton & PopupMenu icons
	_rebuild_aero_icons(_current_accent)


func _rebuild_aero_icons(accent: Color) -> void:
	if _aero_theme == null:
		return

	# CheckBox icons
	_aero_theme.set_icon("unchecked", "CheckBox", _make_checkbox_tex(false, accent))
	_aero_theme.set_icon("checked", "CheckBox", _make_checkbox_tex(true, accent))
	_aero_theme.set_icon("unchecked_disabled", "CheckBox", _make_checkbox_tex(false, Color("#9AA5B1")))
	_aero_theme.set_icon("checked_disabled", "CheckBox", _make_checkbox_tex(true, Color("#9AA5B1")))

	# SpinBox arrows
	_aero_theme.set_icon("up", "SpinBox", _make_arrow_tex(true, Color("#2B3A4A")))
	_aero_theme.set_icon("down", "SpinBox", _make_arrow_tex(false, Color("#2B3A4A")))
	_aero_theme.set_icon("up_hover", "SpinBox", _make_arrow_tex(true, accent.darkened(0.2)))
	_aero_theme.set_icon("down_hover", "SpinBox", _make_arrow_tex(false, accent.darkened(0.2)))
	_aero_theme.set_icon("up_pressed", "SpinBox", _make_arrow_tex(true, accent))
	_aero_theme.set_icon("down_pressed", "SpinBox", _make_arrow_tex(false, accent))
	_aero_theme.set_icon("up_disabled", "SpinBox", _make_arrow_tex(true, Color("#9AA5B1")))
	_aero_theme.set_icon("down_disabled", "SpinBox", _make_arrow_tex(false, Color("#9AA5B1")))

	# OptionButton dropdown arrow & PopupMenu check/radio icons
	_aero_theme.set_icon("arrow", "OptionButton", _make_arrow_tex(false, Color("#2B3A4A")))
	_aero_theme.set_icon("checked", "PopupMenu", _make_checkbox_tex(true, accent))
	_aero_theme.set_icon("unchecked", "PopupMenu", _make_checkbox_tex(false, accent))
	_aero_theme.set_icon("radio_checked", "PopupMenu", _make_checkbox_tex(true, accent))
	_aero_theme.set_icon("radio_unchecked", "PopupMenu", _make_checkbox_tex(false, accent))


func _make_checkbox_tex(checked: bool, accent: Color) -> ImageTexture:
	var size := 16
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)

	for y in size:
		var ny := float(y) / float(size - 1)
		for x in size:
			var edge_x := mini(x, size - 1 - x)
			var edge_y := mini(y, size - 1 - y)
			if edge_x == 0 and edge_y == 0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue

			var is_border := (edge_x == 0 or edge_y == 0) or (edge_x == 1 and edge_y == 1)
			if is_border:
				var border_col := accent.darkened(0.25) if checked else Color("#7B8FA3")
				img.set_pixel(x, y, border_col)
			else:
				var top_col := accent.lightened(0.45) if checked else Color("#FFFFFF")
				var bot_col := accent if checked else Color("#DCE5EE")
				var col := top_col.lerp(bot_col, ny)
				if ny < 0.5:
					col = col.lerp(Color.WHITE, 0.42 * (1.0 - ny * 2.0))
				img.set_pixel(x, y, col)

	if checked:
		var check_pixels := [
			Vector2i(4, 8), Vector2i(5, 9), Vector2i(6, 10), Vector2i(7, 11),
			Vector2i(8, 10), Vector2i(9, 9), Vector2i(10, 8), Vector2i(11, 7), Vector2i(12, 6),
			Vector2i(4, 7), Vector2i(5, 8), Vector2i(6, 9), Vector2i(7, 10),
			Vector2i(8, 9), Vector2i(9, 8), Vector2i(10, 7), Vector2i(11, 6), Vector2i(12, 5)
		]
		for p in check_pixels:
			img.set_pixel(p.x, p.y, Color.WHITE)

	return ImageTexture.create_from_image(img)


func _make_arrow_tex(pointing_up: bool, col: Color) -> ImageTexture:
	var w := 12
	var h := 8
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))

	for row in 4:
		var y := (2 + row) if pointing_up else (5 - row)
		var half_span := row
		for dx in range(-half_span, half_span + 1):
			img.set_pixel(6 + dx, y, col)

	return ImageTexture.create_from_image(img)


# Call this on any CheckBox, OptionButton, ColorPickerButton, SpinBox, LineEdit, or parent Container!
func register_control(ctrl: Control) -> void:
	if not is_instance_valid(ctrl):
		return
	_init_control_theme()
	ctrl.theme = _aero_theme

	# Ensure dropdown popups & color picker popups inherit _aero_theme when opened
	if ctrl is OptionButton:
		ctrl.get_popup().theme = _aero_theme
	elif ctrl is ColorPickerButton:
		ctrl.get_popup().theme = _aero_theme
		ctrl.get_picker().theme = _aero_theme
	elif ctrl is MenuBar:
		for child in ctrl.get_children():
			if child is PopupMenu:
				child.theme = _aero_theme


# Call this on any AcceptDialog, ConfirmationDialog, or Window to apply real Aero glass + animated buttons
func register_window(win: Window) -> void:
	if not is_instance_valid(win):
		return
	_init_control_theme()
	win.theme = _aero_theme

	if win is AcceptDialog:
		var dialog := win as AcceptDialog
		var empty_panel := StyleBoxEmpty.new()
		empty_panel.set_content_margin_all(12)
		dialog.add_theme_stylebox_override("panel", empty_panel)

		if not dialog.has_meta("aero_glass_added"):
			dialog.set_meta("aero_glass_added", true)
			var bg_layer := CanvasLayer.new()
			bg_layer.name = "AeroGlassLayer"
			bg_layer.layer = -1
			dialog.add_child(bg_layer)

			var glass := TextureRect.new()
			glass.name = "AeroGlassBg"
			glass.mouse_filter = Control.MOUSE_FILTER_IGNORE
			glass.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			bg_layer.add_child(glass)
			register_panel(glass, false, 6.0)

		var ok_btn := dialog.get_ok_button()
		register_button(ok_btn)
		pad_dialog_button(ok_btn)

		if dialog is ConfirmationDialog:
			var cancel_btn := (dialog as ConfirmationDialog).get_cancel_button()
			register_button(cancel_btn)
			pad_dialog_button(cancel_btn)


func pad_dialog_button(btn: BaseButton) -> void:
	var padded := _base_style.duplicate()
	padded.content_margin_left = 14
	padded.content_margin_right = 14
	padded.content_margin_top = 6
	padded.content_margin_bottom = 6
	for state_name in ["normal", "hover", "pressed", "focus", "disabled"]:
		btn.add_theme_stylebox_override(state_name, padded)


# Call this on any TextureRect panel:
#   AeroUI.register_panel(self)                -> Outer frosted glass frame/toolbar
#   AeroUI.register_panel(self, true, 8.0)     -> Brighter inner panel (Scene Tree / Inspector)
func register_panel(panel: TextureRect, is_inner_well: bool = false, radius_px: float = 8.0) -> void:
	if not is_instance_valid(panel) or panel.has_meta("aero_panel_registered"):
		return
	panel.set_meta("aero_panel_registered", true)

	if panel.texture == null:
		panel.texture = _white_tex

	panel.material = AERO_GLASS_MAT
	panel.set_instance_shader_parameter("inner_well_amount", 1.0 if is_inner_well else 0.0)
	panel.set_instance_shader_parameter("corner_radius_px", radius_px)

	_sync_panel_size(panel)
	panel.resized.connect(_sync_panel_size.bind(panel))


func _sync_panel_size(panel: TextureRect) -> void:
	if is_instance_valid(panel):
		panel.set_instance_shader_parameter("panel_size", panel.size)


func set_accent_color(new_color: Color) -> void:
	_current_accent = new_color
	AERO_BUTTON_MAT.set_shader_parameter("accent_color", new_color)
	AERO_GLASS_MAT.set_shader_parameter("accent_color", new_color)

	if _aero_theme != null:
		_input_focus.border_color = new_color
		_input_focus.shadow_color = Color(new_color.r, new_color.g, new_color.b, 0.35)
		_aero_theme.set_color("selection_color", "LineEdit", Color(new_color.r, new_color.g, new_color.b, 0.35))

		_btn_hover.bg_color = new_color.lightened(0.65)
		_btn_hover.border_color = new_color.darkened(0.1)
		_btn_pressed.bg_color = new_color.lightened(0.35)
		_btn_pressed.border_color = new_color.darkened(0.25)

		_popup_hover.bg_color = new_color.lightened(0.55)
		_popup_hover.border_color = new_color
		
		_menubar_hover.bg_color = new_color.lightened(0.65)
		_menubar_hover.border_color = new_color.darkened(0.1)
		_menubar_pressed.bg_color = new_color.lightened(0.35)
		_menubar_pressed.border_color = new_color.darkened(0.25)

		_rebuild_aero_icons(new_color)


func _set_target(btn: BaseButton, key: String, val: float) -> void:
	if _tracked_buttons.has(btn):
		_tracked_buttons[btn][key] = val


func _sync_button_size(btn: BaseButton) -> void:
	if is_instance_valid(btn):
		btn.set_instance_shader_parameter("btn_size", btn.size)
