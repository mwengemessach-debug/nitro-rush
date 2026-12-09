extends Node
## Track speed profile: the fastest a car *can* go at every point of the
## circuit, computed the way a track designer does it -- a cornering limit at
## every point, then an acceleration pass forwards and a braking pass backwards.
## This is the honest measure of "does this circuit demand speed changes?" and
## it does not depend on a bot driver having good reflexes.
var main: Node
var f := 0
var _next := 0
var _pending := -1
var _count := 7
var _names := ["katwe", "owino", "expressway", "namboole", "jinja", "sipi", "nakawa"]

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if int(main.get("state")) == 4:
		main.call("close_garage")
		return
	if int(main.get("state")) == 0:
		main.call("begin_story")
		return
	if bool(main.get("dialogue_active")):
		main.call("advance_dialogue")
		return
	if int(main.get("state")) != 2:
		return
	if _next < _count:
		# set the chapter AND rebuild the circuit in the same call: assigning
		# chapter_index alone does not rebuild, so the first version of this
		# harness measured Katwe seven times and printed seven identical rows.
		main.set("chapter_index", _next)
		main.call("rebuild_world_for_chapter", false)
		main.call("build_cars")
		_report_one(_next)
		_next += 1
		return
	# one district per frame: setting chapter_index rebuilds the circuit, and
	# reading it in the same frame measured half-built track arrays (hence the
	# 529 m "circuit" this harness first reported).
	print("  (bands are % of LAP TIME spent in that speed band, at the fastest possible pace)")
	get_tree().quit()

func _report_one(di: int) -> void:
	var districts: Array = _names
	var L: float = float(main.get("track_len"))
	var n: int = int(main.get("n_pts"))
	var tan: Array = main.get("track_tan")
	var ds: float = L / float(n)
	var lat: float = float(main.call("lat_grip"))
	var vtop: float = float(main.call("top_speed"))
	var acc: float = float(main.get("ACCEL")) * float(main.call("accel_mul"))
	var brk: float = 26.0
	# cornering ceiling at each point, from the bend over the next 24 m
	var vmax := []
	vmax.resize(n)
	for i in n:
		var a: Vector3 = tan[i]
		var b: Vector3 = tan[(i + maxi(2, int(25.0 / ds))) % n]
		var bend: float = absf(float(main.call("angle_diff", atan2(b.x, b.z), atan2(a.x, a.z))))
		var r: float = 25.0 / maxf(bend, 0.0001)
		vmax[i] = minf(vtop, sqrt(lat * 1.45 * r))
	# forward pass: cannot accelerate faster than traction allows
	for k in 2:
		for i in n:
			var j: int = (i + 1) % n
			vmax[j] = minf(vmax[j], sqrt(float(vmax[i]) * float(vmax[i]) + 2.0 * acc * ds))
	# backward pass: must have braked in time
	for k in 2:
		for i in n:
			var j: int = (i + 1) % n
			vmax[i] = minf(vmax[i], sqrt(float(vmax[j]) * float(vmax[j]) + 2.0 * brk * ds))
	# time-weighted histogram
	var bands := [0, 0, 0, 0, 0, 0]
	var tsum := 0.0
	var vsum := 0.0
	for i in n:
		var v: float = float(vmax[i])
		var t: float = ds / maxf(v, 0.1)
		tsum += t
		vsum += v * t
		var kmh: float = v * 3.6
		var bi: int = 0 if kmh < 60.0 else (1 if kmh < 120.0 else (2 if kmh < 180.0 else (3 if kmh < 240.0 else (4 if kmh < 280.0 else 5))))
		bands[bi] += t
	var lbl := ["0-60", "60-120", "120-180", "180-240", "240-280", "280+"]
	# the two headline numbers: how much of the lap is a braking zone, and how
	# much is spent flat out. No slow corners means no braking points; no fast
	# ones means nothing to reward.
	var slow: float = (float(bands[0]) + float(bands[1]) + float(bands[2])) / tsum * 100.0
	var fast: float = (float(bands[4]) + float(bands[5])) / tsum * 100.0
	var line := "  %-11s %4.0f m  lap %5.1f s  avg %5.0f km/h  slow<180 %4.1f%%  fast>240 %4.1f%%  |" % [districts[di], L, tsum, (vsum / tsum) * 3.6, slow, fast]
	for b in 6:
		line += " %s %4.1f%%" % [lbl[b], float(bands[b]) / tsum * 100.0]
	print(line)
	var vmin := 999.0
	var rmin := 9999.0
	for i in n:
		vmin = minf(vmin, float(vmax[i]))
		var a2: Vector3 = tan[i]
		var b2: Vector3 = tan[(i + maxi(2, int(25.0 / ds))) % n]
		var bend2: float = absf(float(main.call("angle_diff", atan2(b2.x, b2.z), atan2(a2.x, a2.z))))
		if bend2 > 0.001:
			rmin = minf(rmin, 25.0 / bend2)
	print("     min v %.1f m/s (%.0f km/h)  tightest radius %.1f m  ds %.2f lat %.1f vtop %.1f" % [vmin, vmin * 3.6, rmin, ds, lat, vtop])
