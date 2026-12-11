extends Control

@export var button_group: ButtonGroup

func _ready() -> void:
	# Register all buttons in the group with the Aero UI script
	AeroUI.register_button_group(button_group)
	
	# Listen to any button press in the group
	button_group.pressed.connect(_on_button_selected)
	
	# Sync the starting page with whichever button is pressed by default
	var initial_button: BaseButton = button_group.get_pressed_button()
	if initial_button:
		_on_button_selected(initial_button)

func _on_button_selected(button: BaseButton) -> void:
	EditableObject.set_tool(button.get_index())
