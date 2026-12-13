extends Node
## Screenshots the garage at a given viewport so the chassis row can be eyeballed
## on a real phone aspect, not in a desktop window.
var main: Node
var f := 0
var done := false
func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			out = s.split("=")[1]
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)
var out := "/tmp/garage.png"
func _process(_d: float) -> void:
	f += 1
	if done or not bool(main.get("_boot_done")):
		return
	if bool(main.get("dialogue_active")):
		main.call("advance_dialogue")
		return
	if f == 40:
		main.set("state", 4)
		main.call("open_garage")
		return
	if f == 80:
		done = true
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png(out)
		print("SHOT %s %dx%d" % [out, img.get_width(), img.get_height()])
		get_tree().quit()
