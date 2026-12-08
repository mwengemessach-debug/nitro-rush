extends Node
func _process(_d: float) -> void:
	var r := get_viewport()
	print("VP2 window=", DisplayServer.window_get_size(),
		" visible=", r.get_visible_rect().size,
		" screen_tf=", r.get_screen_transform(),
		" final=", r.get_final_transform(),
		" stretch=", ProjectSettings.get_setting("display/window/stretch/mode"),
		" scale=", get_window().content_scale_factor)
	get_tree().quit()
