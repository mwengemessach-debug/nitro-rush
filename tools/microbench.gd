extends Node
## Times the hot per-frame functions individually. GDScript's own profiler is
## not available in a release-style headless run, so sample the functions the
## frame actually calls and rank them.
var main: Node
var f := 0
var t := {}

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("chapter_index", 0)
	main.set("quality_lock", 2)

func add(k: String, us: int) -> void:
	if not t.has(k):
		t[k] = { "n": 0, "sum": 0, "max": 0 }
	var d: Dictionary = t[k]
	d["n"] += 1
	d["sum"] += us
	if us > int(d["max"]):
		d["max"] = us

func _process(delta: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	var p: Variant = main.get("player")
	if p == null:
		return
	if true:
		var pt: Vector3 = main.call("point_at_distance", float(p.prog) + maxf(14.0, float(p.speed) * 0.62))
		var want := atan2(pt.x - (p.pos as Vector3).x, pt.z - (p.pos as Vector3).z)
		var diff: float = main.call("angle_diff", want, float(p.heading))
		main.btn["<"] = diff < -0.02
		main.btn[">"] = diff > 0.02
		# --- per car: presence_visuals vs the rest
		for c in main.get("cars"):
			var a := Time.get_ticks_usec()
			main.call("presence_visuals", c, delta)
			add("presence_visuals", Time.get_ticks_usec() - a)
		var b := Time.get_ticks_usec()
		for c in main.get("cars"):
			main.call("update_skid_marks", c)
		add("skid_all", Time.get_ticks_usec() - b)
		var g := Time.get_ticks_usec()
		main.call("update_hud")
		add("update_hud", Time.get_ticks_usec() - g)
		var h := Time.get_ticks_usec()
		main.call("tick_perf", delta)
		add("tick_perf", Time.get_ticks_usec() - h)
		var i2 := Time.get_ticks_usec()
		main.call("update_crowd", delta)
		add("update_crowd", Time.get_ticks_usec() - i2)
		var j := Time.get_ticks_usec()
		main.call("step_puffs", delta)
		add("step_puffs", Time.get_ticks_usec() - j)
		var k := Time.get_ticks_usec()
		main.call("update_travel_city", delta)
		add("update_travel_city", Time.get_ticks_usec() - k)
	if f > 700:
		print("=== microbench (us) ===")
		var keys := t.keys()
		keys.sort()
		for k in keys:
			var d: Dictionary = t[k]
			print("  %-20s avg %7.1f  max %6d  n=%d" % [k, float(d["sum"]) / float(d["n"]), int(d["max"]), int(d["n"])])
		get_tree().quit()
