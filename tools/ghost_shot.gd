extends Node
## One frame of a race with a best lap already on record, so the ghost and the
## "BEST LAP +/- m" readout can be judged together.
var main: Node
var f := 0
var out := "/tmp/ghost.png"
var glap := 19.4

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--glap="):
			glap = float(str(a).split("=")[1])
		if str(a).begins_with("--out="):
			out = str(a).split("=")[1]

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 26:
		# a synthetic 19.4 s best lap round the same track, so the ghost and the
		# gap readout have something real to play back
		var tl: float = float(main.get("track_len"))
		var trace: Array = []
		var t := 0.0
		while t <= glap:
			var pr := minf(tl - 0.5, tl * t / glap)
			var i: int = main.call("index_at_distance", pr)
			var tan: Vector3 = (main.get("track_tan") as PackedVector3Array)[i]
			var pts: PackedVector3Array = main.get("track_pts")
			trace.append([snappedf(t, 0.01), atan2(tan.x, tan.z), pr, pts[i].x, pts[i].z])
			t += 0.05
		main.set("ghost_trace", trace)
		main.call("on_race_start")
		main.set("state_t", 99.0)
		main.set("quality_lock", 1)
	if f == 30:
		main.call("ghost_start_lap")
	if f > 30 and f < 150:
		var p: Variant = main.get("player")
		if p != null:
			p.speed = 62.0
	if f == 150:
		var pv: Variant = main.get("player")
		print("ghost_visible=%s gap=%.1f ghost_playing=%s" % [main.get("ghost_visible_gap"), float(main.get("ghost_gap")), main.get("ghost_playing")])
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(out)
		print("SHOT saved ", out)
		get_tree().quit()
