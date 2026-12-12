extends Node
## Does the field actually race? Measures each rival's lap time, wall contact
## and whether it finishes, with the player parked at the start line so the
## numbers are the AI's own pace and not a duel.
##
## This exists because "rivals finished 0.00s, lap 0" was invisible in the
## normal analysis harness: that one stops when the PLAYER finishes, so a field
## 30 s behind simply reports as never having finished.
var main: Node
var f := 0
var launched := false
var t0 := -1.0
var wall_hits := {}
var stun_frames := {}
var max_lat := {}
var frames := 0
var done := false
var _forced_pace := -1.0

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)
	# fixed pace for calibration: random rival speeds make every run a different
	# experiment, so the numbers could not be compared across changes
	var pace := -1.0
	for a in OS.get_cmdline_user_args():
		var t := str(a)
		if t.begins_with("--pace="):
			pace = float(t.split("=")[1])
	_forced_pace = pace

func _process(_d: float) -> void:
	f += 1
	if done or not bool(main.get("_boot_done")):
		return
	if bool(main.get("dialogue_active")):
		main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 4:
		main.call("close_garage")
		return
	if st == 0:
		main.call("begin_story")
		return
	if st != 2:
		return
	if not launched:
		launched = true
		if _forced_pace > 0.0:
			for c in (main.get("cars") as Array):
				if not bool(c.is_player):
					c.ai_speed = _forced_pace
		t0 = float(main.get("race_time"))
		print("RIVAL track %.0f m, ideal lap %.2f s, %d laps" % [
			float(main.get("track_len")), float(main.call("ideal_lap")["time"]),
			int(main.get("TOTAL_LAPS"))])
		for c in (main.get("cars") as Array):
			wall_hits[c.get_instance_id()] = 0
		return
	frames += 1
	# wall contact: frames in contact, and the total stun suffered
	for c in (main.get("cars") as Array):
		var id: int = c.get_instance_id()
		if bool(c.is_player):
			continue
		if float(c.wall_t) > 0.0:
			wall_hits[id] = int(wall_hits.get(id, 0)) + 1
		if float(c.stun) > 0.0:
			stun_frames[id] = int(stun_frames.get(id, 0)) + 1
		var idx: int = int(c.seg)
		var tan: Array = main.get("track_tan")
		var rr := Vector3(-tan[idx].z, 0.0, tan[idx].x)
		var cl: Vector3 = main.call("point_at_distance", float(c.prog))
		var l: float = absf((c.pos - cl).dot(rr))
		var rh: float = float(main.get("ROAD_HALF"))
		if l > float(max_lat.get(id, 0.0)):
			max_lat[id] = l
	# report once all rivals have finished, or on a 180 s budget
	var finished := 0
	var total := 0
	for c in (main.get("cars") as Array):
		if bool(c.is_player):
			continue
		total += 1
		if bool(c.finished):
			finished += 1
	if finished >= total or float(main.get("race_time")) > 180.0:
		done = true
		_report()

func _report() -> void:
	var ideal: float = float(main.call("ideal_lap")["time"])
	print("RIVAL --- after %.1f s ---" % float(main.get("race_time")))
	var laps := []
	for c in (main.get("cars") as Array):
		if bool(c.is_player):
			continue
		var lt: float = float(c.total_time) / float(max(1, int(c.lap)))
		laps.append(lt)
		var id: int = c.get_instance_id()
		print("RIVAL pace %.2f  lap %d  prog %6.0f m  total %6.2f s  finished=%s  (ideal %.2f, x%.2f)  wall %4.1f%%  stun %4.1f%%  max lat %.1f/%.1f m" % [
			float(c.ai_speed), int(c.lap), float(c.prog), float(c.total_time),
			str(bool(c.finished)), ideal, lt / ideal,
			100.0 * float(wall_hits.get(id, 0)) / float(max(1, frames)),
			100.0 * float(stun_frames.get(id, 0)) / float(max(1, frames)),
			float(max_lat.get(id, 0.0)), float(main.get("ROAD_HALF"))])
	laps.sort()
	if laps.size() > 0:
		print("RIVAL median lap %.2f s = %.0f%% of the ideal lap" % [
			float(laps[laps.size() / 2]), 100.0 * ideal / float(laps[laps.size() / 2])])
	get_tree().quit()
