extends Node
## One frame per district, from the chase camera, so the atmosphere pass can be
## compared side by side instead of guessed at.
var main: Node
var f := 0
var out_dir := "/tmp/districts"
var chapter := 0
var frames: Array = []

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			out_dir = s.split("=")[1]
		if s.begins_with("--chapter="):
			chapter = int(s.split("=")[1])
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 20:
		main.set("chapter_index", chapter)
		main.set("cam_override", false)
		main.call("on_race_start")
		main.set("state_t", 99.0)
		main.set("quality_lock", 2)
		main.call("build_horizon_ring")
	if f > 20 and f < 80:
		main.set("cam_override", false)
		var p: Variant = main.get("player")
		if p != null:
			p.speed = 60.0
	if f == 80:
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("%s/ch%d.png" % [out_dir, chapter])
		print("SHOT ch", chapter, " ", main.call("current_district").get("name"))
		get_tree().quit()
