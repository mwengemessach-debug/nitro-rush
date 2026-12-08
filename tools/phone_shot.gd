extends Node
var main: Node
var f := 0
var out := "/tmp/phone.png"
var size := Vector2i(2340, 1080)

func _ready() -> void:
	DisplayServer.window_set_size(size)
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--out="):
			out = str(a).split("=")[1]
		if str(a).begins_with("--size="):
			var p := str(a).split("=")[1].split("x")
			size = Vector2i(int(p[0]), int(p[1]))
			DisplayServer.window_set_size(size)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 20:
		main.set("force_touch_ui", true)
		main.set("quality_lock", 1)
		main.set("cam_override", false)
		main.call("on_race_start")
		main.set("state_t", 99.0)
		main.call("layout_hud", Vector2(size))
	if f > 20 and f < 90:
		main.set("cam_override", false)
		var p: Variant = main.get("player")
		if p != null:
			p.speed = 58.0
	if f == 90:
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(out)
		var pv2: Variant = main.get("player")
		var camn: Camera3D = main.get("cam")
		if pv2 != null and camn != null:
			var sp: Vector2 = camn.unproject_position((pv2.pos as Vector3) + Vector3(0, 1, 0))
			print("car screen pos=", sp, " behind=", camn.is_position_behind((pv2.pos as Vector3) + Vector3(0, 1, 0)), " dist=", camn.global_position.distance_to(pv2.pos), " fov=", camn.fov)
		var pv3: Variant = main.get("player")
		var cam3: Camera3D = main.get("cam")
		print("state=", main.get("state"), " cam_override=", main.get("cam_override"), " player=", pv3.pos, " cam=", cam3.global_position, " back=", main.call("camera_distance"))
		print("SHOT ", out, " vp=", get_viewport().get_visible_rect().size)
		get_tree().quit()
