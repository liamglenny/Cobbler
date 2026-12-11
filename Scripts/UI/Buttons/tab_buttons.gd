extends Control

@export var tab_button_group: ButtonGroup
@export var tab_container: TabContainer

func _ready() -> void:
	# Register all buttons in the group with the Aero UI script
	AeroUI.register_button_group(tab_button_group)
	
	# Listen to any button press in the group
	tab_button_group.pressed.connect(_on_tab_selected)
	
	# Sync the starting page with whichever button is pressed by default
	var initial_tab: BaseButton = tab_button_group.get_pressed_button()
	if initial_tab:
		_on_tab_selected(initial_tab)

func _on_tab_selected(button: BaseButton) -> void:
	# Match the button's sibling index in HBoxContainer to the TabContainer's page index
	tab_container.current_tab = button.get_index()
