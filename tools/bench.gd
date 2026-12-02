extends Node
## Measures what the GPU is actually asked to draw, at fixed points around the
## circuit. Draw calls and primitives are the numbers that decide whether a
## phone holds framerate; frame time on this machine is meaningless because it
## is a software rasteriser.
var main: Node
var phase := 0
var frame := 0
var samples: Array = []
var _wait := 0


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("chapter_index", 0)
	main.set("quality_lock", 2)


func _process(_d: float) -> void:
	frame += 1
	if not bool(main.get("_boot_done")):
		return
	_wait += 1
	if _wait < 30:
		return
	var p: Variant = main.get("player")
	if p == null:
		return
	if phase > 8:
		_report()
		return
	var frac := float(phase) / 8.0
	# move the car, then hold still for 20 frames so the camera and the
	# per-frame culling settle before the sample is taken
	var ci: int = main.call("index_at_distance", float(main.get("track_len")) * frac)
	var pts: Array = main.get("track_pts")
	p.pos = pts[ci]
	p.prog = float(main.get("track_len")) * frac
	var idx: int = ci
	p.heading = atan2((main.get("track_tan") as Array)[idx].x, (main.get("track_tan") as Array)[idx].z)
	main.call("update_all_visuals")
	main.call("follow_camera", 0.05, true)
	if _wait % 20 == 0:
		_sample(frac)
		phase += 1


func _sample(frac: float) -> void:
	var dc: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	if OS.get_cmdline_user_args().has("--breakdown"):
		# cars are children nodes, hidden one at a time
		var cars: Array = main.get("cars")
		for ci in cars.size():
			var cn: Node3D = cars[ci].node
			if cn != null and is_instance_valid(cn):
				cn.visible = false
				await RenderingServer.frame_post_draw
				print("  without car%d      draws=%d" % [ci, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
				cn.visible = true
		for grp in ["KampalaCity", "StreetArt", "TravelCity", "Crowd", "Barriers", "Road", "Verge", "Horizon", "SkidMarks", "Pickups", "StartLine"]:
			var n: Node = main.get_node_or_null(grp)
			if n != null and n is Node3D:
				(n as Node3D).visible = false
				await RenderingServer.frame_post_draw
				var d2: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
				(n as Node3D).visible = true
				print("  without %-14s draws=%d" % [grp, d2])
	var prim: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	var objs: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
	samples.append({"frac": frac, "draws": dc, "prims": prim, "objs": objs})
	print("BENCH frac=%.2f draws=%d prims=%d objs=%d" % [frac, dc, prim, objs])


func _report() -> void:
	if samples.is_empty():
		get_tree().quit()
		return
	var ds := 0
	var ps := 0
	for s in samples:
		ds += int(s["draws"])
		ps += int(s["prims"])
	print("BENCH_AVG draws=%d prims=%d over %d views" % [ds / samples.size(), ps / samples.size(), samples.size()])
	get_tree().quit()
