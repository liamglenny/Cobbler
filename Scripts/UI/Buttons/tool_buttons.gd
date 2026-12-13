extends Control

@export var button_group: ButtonGroup

var _shown_tool := -1
var _syncing := false


func _ready() -> void:
	# Register all buttons in the group with the Aero UI script
	AeroUI.register_button_group(button_group)
	
	# Listen to any user click in the group
	button_group.pressed.connect(_on_button_selected)
	
	# Sync the starting tool with whichever button is pressed by default
	var initial_button: BaseButton = button_group.get_pressed_button()
	if initial_button:
		_on_button_selected(initial_button)
	else:
		_sync_button_state(EditableObject.current_tool)


func _process(_delta: float) -> void:
	# Keep the buttons in sync if the tool was changed via 1/2/3 shortcuts or external code
	if EditableObject.current_tool != _shown_tool:
		_sync_button_state(EditableObject.current_tool)


func _on_button_selected(button: BaseButton) -> void:
	if _syncing:
		return
	var index := button.get_index()
	_shown_tool = index
	EditableObject.set_tool(index)


func _sync_button_state(index: int) -> void:
	_shown_tool = index
	_syncing = true
	for button in button_group.get_buttons():
		if button.get_index() == index:
			# Fires `toggled` so AeroUI animates `active_amount`
			button.button_pressed = true
			break
	_syncing = false
