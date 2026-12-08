extends Node
var main: Node
var f := 0
var out := "/tmp/garage.png"
func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--out="):
			out = str(a).split("=")[1]
func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 40:
		main.career["money"] = 320000
		main.career["paint"] = 2
		main.career["upgrades"] = {"engine": 2, "tyres": 1, "nitro": 1, "weight": 1}
		main.call("open_garage")
		main.call("follow_camera", 0.016, true)
	if f == 62:
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(out)
		print("SHOT saved ", out)
		get_tree().quit()
