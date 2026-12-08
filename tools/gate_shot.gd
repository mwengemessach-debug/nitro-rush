extends Node
## Park the car on the road a given distance short of a boost gate and grab the
## frame, so the gate can be judged the way a player meets it at speed.
var main: Node
var f := 0
var out := "/tmp/gate.png"
var gap := 62.0
var gate_i := 0

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--gap="):
			gap = float(str(a).split("=")[1])
		if str(a).begins_with("--gate="):
			gate_i = int(str(a).split("=")[1])
		if str(a).begins_with("--out="):
			out = str(a).split("=")[1]

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 30:
		main.call("on_race_start")
		main.set("state_t", 99.0)
		main.set("quality_lock", 1)
	if f >= 40 and f <= 64:
		var gates: Array = main.get("boost_gates")
		if gates.is_empty():
			print("NO GATES")
			get_tree().quit(1)
			return
		var p: Variant = main.get("player")
		# hold the car at a fixed distance short of the gate, on the road centre,
		# pointing down the track. Without this the autopilot drives through the
		# gate and the frame is taken from the wrong side of it.
		var want: float = float(gates[gate_i]["prog"]) - gap
		p.prog = want
		var pt: Vector3 = main.call("point_at_distance", want)
		var nxt: Vector3 = main.call("point_at_distance", want + 6.0)
		p.pos = pt
		p.heading = atan2(nxt.x - pt.x, nxt.z - pt.z)
		p.vel_heading = p.heading
		p.speed = 45.0
		main.set("autopilot", false)
		for c in main.get("cars"):
			if c.is_player:
				continue
			c.finished = true
			c.pos = pt + Vector3(0, 0, -300)
	if f == 58:
		main.set("cam_override", false)
		main.call("follow_camera", 0.5, false)
		main.call("follow_camera", 0.5, false)
	if f == 66:
		var g0: Dictionary = (main.get("boost_gates") as Array)[gate_i]
		var pv: Variant = main.get("player")
		var gn: Node3D = g0["node"]
		var camn: Camera3D = main.get("cam")
		var to_g: Vector3 = (gn.global_position - camn.global_position)
		var fwd: Vector3 = -camn.global_transform.basis.z
		print("at shot: player prog=%.1f gate=%.1f dist=%.1f | gate-cam=%.1f m fwd_dot=%.2f visible=%s" % [float(pv.prog), float(g0["prog"]), float(g0["prog"]) - float(pv.prog), to_g.length(), to_g.normalized().dot(fwd), gn.is_visible_in_tree()])
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(out)
		print("SHOT saved ", out)
		get_tree().quit()
