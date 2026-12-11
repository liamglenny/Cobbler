extends TextureRect

@export var is_inner_panel = false

func _ready() -> void:
	AeroUI.register_panel(self, is_inner_panel, 8.0 if is_inner_panel else 0.0)
