extends Node
## Headless playtest bot. Drives the player car around the circuit using the
## same inputs a human would (steer / drift / nitro) and reports lap times,
## drift payout, takedowns and wall contact so handling changes can be
## measured instead of guessed at.
##
## godot --headless --path . tools/feel_test.tscn -- --chapter=0

var main: Node
var frame := 0
var started := false
var args := {}
var laps: Array[float] = []
var _last_lap := -1
var max_speed := 0.0
var sum_speed := 0.0
var samples := 0
var drift_frames := 0
var wall_frames := 0
var takedowns := 0
var money_before := 0
var best_drift := 0.0
var chapter := 0
var _done := false

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--chapter="):
			chapter = int(s.split("=")[1])
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)
	main.set("chapter_index", chapter)

func _process(_d: float) -> void:
	frame += 1
	var p: Variant = main.get("player")
	if frame < 5:
		return
	# --- clear any dialogue by tapping through it
	if bool(main.get("dialogue_active")):
		if frame % 3 == 0:
			main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 4:  # GARAGE: exercise the upgrade economy then race on
		_buy_stuff()
		main.call("close_garage")
		return
	if st == 0 and not started:
		started = true
		money_before = int(main.call("money"))
		main.call("begin_story")
		return
	if st == 3:  # FINISH
		if not _done:
			_done = true
			_report()
		get_tree().quit()
		return
	if p == null or st != 2:
		return
	_drive(p)
	if frame > 9000:
		_report()
		get_tree().quit()

func _buy_stuff() -> void:
	for id: String in ["engine", "tyres", "nitro", "weight"]:
		for k in 3:
			main.call("buy_upgrade", id)

func _drive(p: Variant) -> void:
	var speed := float(p.speed)
	var prog := float(p.prog)
	max_speed = maxf(max_speed, speed)
	sum_speed += speed
	samples += 1
	best_drift = maxf(best_drift, float(p.drift_score))
	if float(p.drift_score) > 0.0:
		drift_frames += 1
	if float(p.wall_t) > 0.0:
		wall_frames += 1
	var lap := int(p.lap)
	if lap != _last_lap:
		_last_lap = lap
		laps.append(float(main.get("race_time")))
	# ---- autopilot: aim at a point down the road
	var track_len := float(main.get("track_len"))
	var look_ahead: float = maxf(14.0, speed * 0.62)
	var pt: Vector3 = main.call("point_at_distance", prog + look_ahead)
	var want := atan2(pt.x - (p.pos as Vector3).x, pt.z - (p.pos as Vector3).z)
	var heading := float(p.heading)
	var diff: float = main.call("angle_diff", want, heading)
	var bend: float = absf(float(main.call("angle_bend", prog, 55.0)))
	# steer
	main.btn["<"] = diff < -0.02
	main.btn[">"] = diff > 0.02
	# drift into anything that bends, release on straights to bank the score
	main.btn["DRIFT"] = bend > 0.24 and speed > 22.0
	# save nitro for the straights
	main.btn["NITRO"] = bend < 0.06 and float(p.nitro) > 0.15
	main.btn["BRAKE"] = bend > 0.62 and speed > 46.0

func _report() -> void:
	var p: Variant = main.get("player")
	var avg := sum_speed / maxf(1.0, float(samples))
	print("=== FEEL REPORT (chapter %d) ===" % chapter)
	print("  max speed    : %6.1f km/h" % (max_speed * 3.6))
	print("  avg speed    : %6.1f km/h" % (avg * 3.6))
	print("  lap times    : %s" % str(laps))
	print("  best lap     : %6.2f s" % (float(p.best_lap) if p != null else -1.0))
	print("  drift frames : %6d  (best score %.0f)" % [drift_frames, best_drift])
	print("  wall frames  : %6d" % wall_frames)
	print("  takedowns    : %6d" % int(main.career.get("takedowns", 0)))
	print("  money        : %s -> %s" % [main.call("format_money", money_before),
		main.call("format_money", int(main.call("money")))])
	print("  finish rank  : %d" % int(main.get("finish_rank")))
	print("  upgrades     : %s" % str(main.career.get("upgrades", {})))
	print("  nodes        : %d" % _count(get_tree().root))
	print("===============================")

func _count(n: Node) -> int:
	var c := 1
	for ch in n.get_children():
		c += _count(ch)
	return c
