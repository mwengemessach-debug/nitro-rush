extends SceneTree
func _initialize() -> void:
	print("HOME=", OS.get_environment("HOME"))
	for p in ["/home/user/.config/godot/editor_settings-4.3.tres", "/home/user/.config/godot/editor_settings-4.tres"]:
		print(p, " exists=", FileAccess.file_exists(p))
	var cf := ConfigFile.new()
	var err := cf.load("/home/user/.config/godot/editor_settings-4.3.tres")
	print("load err=", err)
	print("sdk=", cf.get_value("resource", "export/android/android_sdk_path", "<none>"))
	print("java=", cf.get_value("resource", "export/android/java_sdk_path", "<none>"))
	quit()
