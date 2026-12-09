extends Node
## Design analysis, not a gate. Drives the full race with the same bot the feel
## test uses and reports the numbers a designer needs to compare this against
## Asphalt / NFS: speed band distribution, time to top speed, per-car finish
## times and the gap the player actually wins by, drift fraction, nitro waste,
## and the prize economy across a whole career.
var main: Node
var frame := 0
var started := false
var chapter := 0

var speed_hist := [0, 0, 0, 0, 0, 0, 0]   # 0-60,60-120,120-180,180-240,240-280,280+
var frames := 0
var drift_frames := 0
var nitro_full_frames := 0
var nitro_held_frames := 0
var _t0 := 0
var t_top := -1.0
var car_times := {}
var pos_hist := []
var collisions := 0
var bank_calls := 0
var always_nitro := false
var boost_frames := 0
var nitro_sum := 0.0
var _last_speed := 0.0

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--chapter="):
			chapter = int(s.split("=")[1])
		if s == "--alwaysnitro":
			always_nitro = true
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)
	main.set("chapter_index", chapter)

func _process(delta: float) -> void:
	frame += 1
	if frame < 5:
		return
	var p: Variant = main.get("player")
	if bool(main.get("dialogue_active")):
		if frame % 3 == 0:
			main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 4:
		main.call("close_garage")
		return
	if st == 0 and not started:
		started = true
		main.call("begin_story")
		return
	if st == 3:
		_report()
		get_tree().quit()
		return
	if p == null or st != 2:
		return
	_measure(p, delta)
	_drive(p)
	if frame > 12000:
		_report()
		get_tree().quit()

func _measure(p: Variant, _delta: float) -> void:
	var kmh := float(p.speed) * 3.6
	frames += 1
	if kmh < 60.0:
		speed_hist[0] += 1
	elif kmh < 120.0:
		speed_hist[1] += 1
	elif kmh < 180.0:
		speed_hist[2] += 1
	elif kmh < 240.0:
		speed_hist[3] += 1
	elif kmh < 280.0:
		speed_hist[4] += 1
	else:
		speed_hist[5] += 1
	if kmh > 250.0 and t_top < 0.0:
		t_top = float(main.get("race_time"))
	if float(p.drift_score) > 0.0:
		drift_frames += 1
	nitro_sum += float(p.nitro)
	if float(p.nitro) > 0.98:
		nitro_full_frames += 1
	if bool(main.btn.get("NITRO", false)):
		nitro_held_frames += 1
	if bool(p.nitro_active):
		boost_frames += 1
	if float(p.wall_t) > 0.0:
		collisions += 1
	# position each second
	if frame % 60 == 0:
		pos_hist.append(int(main.get("finish_rank")))

func _drive(p: Variant) -> void:
	var speed := float(p.speed)
	var prog := float(p.prog)
	var pt: Vector3 = main.call("point_at_distance", prog + maxf(14.0, speed * 0.62))
	var want := atan2(pt.x - (p.pos as Vector3).x, pt.z - (p.pos as Vector3).z)
	var diff: float = main.call("angle_diff", want, float(p.heading))
	var bend: float = absf(float(main.call("angle_bend", prog, 55.0)))
	main.btn["<"] = diff < -0.02
	main.btn[">"] = diff > 0.02
	main.btn["DRIFT"] = bend > 0.24 and speed > 22.0
	main.btn["NITRO"] = (float(p.nitro) > 0.05) if always_nitro else (bend < 0.06 and float(p.nitro) > 0.15)
	main.btn["BRAKE"] = bend > 0.62 and speed > 46.0

func _report() -> void:
	print("=== DESIGN ANALYSIS (chapter %d) ===" % chapter)
	var total := maxf(1.0, float(frames))
	var labels := ["0-60", "60-120", "120-180", "180-240", "240-280", "280+"]
	print("  speed band distribution (% of race time):")
	for i in 6:
		print("    %-8s %5.1f %%" % [labels[i], float(speed_hist[i]) / total * 100.0])
	print("  time to 250 km/h : %s" % ("never" if t_top < 0.0 else "%.1f s" % t_top))
	print("  drift fraction   : %.1f %% of the race" % (float(drift_frames) / total * 100.0))
	print("  nitro full+wasted: %.1f %% of the race (meter pegged)" % (float(nitro_full_frames) / total * 100.0))
	print("  nitro held       : %.1f %% of the race" % (float(nitro_held_frames) / total * 100.0))
	print("  actually boosting: %.1f %% of the race" % (float(boost_frames) / total * 100.0))
	print("  mean nitro level : %.2f" % (nitro_sum / total))
	print("  track length     : %.0f m, %d laps" % [float(main.get("track_len")), int(main.get("TOTAL_LAPS"))])
	print("  field size       : %d" % (main.get("cars") as Array).size())
	print("  --- per-car finish times ---")
	var order: Array = (main.get("cars") as Array).duplicate()
	order.sort_custom(func(a, b): return a.total_time < b.total_time)
	var best: float = float(order[0].total_time)
	for c in order:
		var nm: String = str(c.get("driver_name")) if c.get("driver_name") != null else "rival"
		print("    %-12s lap %d  total %7.2fs  (+%.2f)  %s" % [
			nm, int(c.lap), float(c.total_time),
			float(c.total_time) - best, "PLAYER" if c.is_player else ""])
	print("  --- economy ---")
	print("    money now      : %s" % str(main.call("format_money", int(main.call("money")))))
	print("    prize table    : %s" % str(main.get("PRIZE")))
	for u in (main.get("UPGRADES") as Array):
		print("    upgrade %-8s costs %s" % [str(u.get("id")), str(u.get("costs"))])
	print("  position samples (1/s): %s" % str(pos_hist))
	print("  --- rivals at the flag (prog = metres travelled) ---")
	for c in (main.get("cars") as Array):
		print("    %-8s prog %7.1f m  lap %d  total %.2fs  finished=%s" % [
			"PLAYER" if c.is_player else "rival", float(c.prog), int(c.lap),
			float(c.total_time), str(c.finished)])
	print("  --- career ledger ---")
	var cr: Dictionary = main.career
	for k in cr.keys():
		if k in ["best_lap", "upgrades"]:
			continue
		print("    %-14s %s" % [k, str(cr[k])])
	print("==================================")
