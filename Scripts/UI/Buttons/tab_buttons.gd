extends Control

@export var tab_button_group: ButtonGroup
@export var tab_containers: Array[TabContainer] = []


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
	var tab_index := button.get_index()
	for container in tab_containers:
		if is_instance_valid(container) and tab_index < container.get_tab_count():
			container.current_tab = tab_index
