extends Node
## Measures the CPU side of a frame: how much simulation work each system does
## per frame, in microseconds. Independent of the software rasteriser, so it
## transfers to a phone, where CPU (not this VM's GPU) is the usual bottleneck.
var main: Node
var f := 0
var samples := {}
var phase := 0
var max_prog := 0.0

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("chapter_index", 0)
	# tier 1 = LOW, what a weak phone detects; overridable for the comparison
	var tier := 2
	for a in OS.get_cmdline_user_args():
		var arg := str(a)
		if arg.begins_with("--tier="):
			tier = int(arg.split("=")[1])
	main.set("quality_lock", tier)

func t() -> int:
	return Time.get_ticks_usec()

func timed(name: String, fn: Callable) -> void:
	var a := t()
	fn.call()
	var d := t() - a
	if not samples.has(name):
		samples[name] = { "n": 0, "sum": 0, "max": 0 }
	var s: Dictionary = samples[name]
	s["n"] += 1
	s["sum"] += d
	if d > int(s["max"]):
		s["max"] = d

func _process(delta: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	var p: Variant = main.get("player")
	if p == null:
		return
	# drive the car around the lap at racing speed with the autopilot
	var prog := float(p.prog)
	var speed := maxf(float(p.speed), 40.0)
	var pt: Vector3 = main.call("point_at_distance", prog + maxf(14.0, speed * 0.62))
	var want := atan2(pt.x - (p.pos as Vector3).x, pt.z - (p.pos as Vector3).z)
	var diff: float = main.call("angle_diff", want, float(p.heading))
	var bend: float = absf(float(main.call("angle_bend", prog, 55.0)))
	main.btn["<"] = diff < -0.02
	main.btn[">"] = diff > 0.02
	main.btn["DRIFT"] = bend > 0.24 and speed > 22.0
	main.btn["NITRO"] = bend < 0.06 and float(p.nitro) > 0.15
	main.btn["BRAKE"] = bend > 0.62 and speed > 46.0

	# time each per-frame system without changing behaviour
	timed("cull_update", func() -> void: main.call("cull_update", delta))
	timed("update_all_visuals", func() -> void: main.call("update_all_visuals"))
	timed("update_crowd", func() -> void: main.call("update_crowd", delta))
	timed("update_pickups", func() -> void: main.call("update_pickups", delta))
	timed("step_skid", func() -> void: main.call("step_skid", delta))
	timed("update_hud", func() -> void: main.call("update_hud"))
	# the systems the bench did not measure: these are pure simulation cost
	timed("step_player", func() -> void: main.call("step_player", p, delta))
	timed("step_ai_x5", func() -> void:
		for c in main.get("cars"):
			if not c.is_player:
				main.call("step_ai", c, delta))
	timed("resolve_contacts", func() -> void: main.call("resolve_contacts", delta))
	timed("update_visuals", func() -> void:
		for c in main.get("cars"):
			main.call("update_visuals", c))
	timed("follow_camera", func() -> void: main.call("follow_camera", delta, false))
	timed("update_travel_city", func() -> void: main.call("update_travel_city", delta))
	timed("update_horizon", func() -> void: main.call("update_horizon"))
	timed("update_drift_chain", func() -> void: main.call("update_drift_chain", p, delta))
	timed("tick_ghost", func() -> void: main.call("tick_ghost", p, delta))
	timed("tick_slipstream", func() -> void: main.call("tick_slipstream", delta))
	timed("tick_boost_gates", func() -> void: main.call("tick_boost_gates", delta))
	max_prog = maxf(max_prog, float(p.prog))

	if f > 900:
		_report()
		get_tree().quit()

func _report() -> void:
	print("=== CPU per-frame cost (microseconds) ===")
	var keys := samples.keys()
	keys.sort()
	var total := 0.0
	for k in keys:
		var s: Dictionary = samples[k]
		var avg := float(s["sum"]) / float(s["n"])
		total += avg
		print("  %-20s avg %7.1f us   max %7d us   n=%d" % [k, avg, int(s["max"]), int(s["n"])])
	print("  %-20s avg %7.1f us  <-- these are the calls the bench drives explicitly" % ["TOTAL", total])
	print("  progress reached %.0f m of the lap" % max_prog)
