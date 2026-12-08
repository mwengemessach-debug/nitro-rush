extends Node
## Drive a race to the flag and grab the result card, so the end-of-race beat
## can be judged instead of guessed at.
var main: Node
var f := 0
var out := "/tmp/results.png"
var phase := 0
var size := Vector2i(0, 0)
var place := 2

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--place="):
			place = int(str(a).split("=")[1])
		if str(a).begins_with("--size="):
			var q := str(a).split("=")[1].split("x")
			size = Vector2i(int(q[0]), int(q[1]))
			DisplayServer.window_set_size(size)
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
	match phase:
		0:
			main.set("cam_override", false)
			main.call("on_race_start")
			main.set("state_t", 99.0)
			main.set("quality_lock", 2)
			phase = 1
		1:
			if int(main.get("state")) == 2:
				var p: Variant = main.get("player")
				p.speed = 60.0
				# finish it now, on the spot, with a plausible time on the clock
				p.total_time = 63.42
				p.best_lap = 20.31
				main.set("finish_rank", place)
				main.call("finish_player")
				phase = 2
		2:
			if f % 30 == 0:
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png(out)
				print("SHOT ", out, " state=", main.get("state"),
					" place=", main.get("_result_place"), " gap=", main.get("_result_gap"),
					" prize=", main.get("_result_prize"), " btn=", main.get("result_rect"))
				get_tree().quit()
