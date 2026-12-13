extends Node
## Does the field follow YOUR best lap? Drives nothing itself -- it sets a
## stored best lap, rebuilds the grid, simulates the AI race, and reports the
## lap the rivals actually achieve. Run once per target lap.
##
## Godot --headless --path . tools/pace_bind.tscn -- --best=27.5 [--chapter=0]
var main: Node
var f := 0
var best := -1.0
var chapter := 0
var ran := false

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--best="):
			best = float(s.split("=")[1])
		if s.begins_with("--chapter="):
			chapter = int(s.split("=")[1])
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")) or ran:
		return
	if bool(main.get("dialogue_active")):
		main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 4:
		main.call("close_garage")
		return
	if st == 0:
		ran = true
		_go()
		return
	if st != 2:
		return
	ran = true
	_go()

func _go() -> void:
	main.set("chapter_index", chapter)
	main.call("rebuild_world_for_chapter", false)
	# plant the stored best lap BEFORE the grid is built
	var cr: Dictionary = main.get("career")
	var ch: Dictionary = main.call("current_chapter")
	var key: String = str(ch["id"])
	var dist: String = str(ch["district"])
	if best > 0.0:
		var bl: Dictionary = cr.get("best_lap", {})
		bl[key] = best
		cr["best_lap"] = bl
	else:
		cr["best_lap"] = {}
	main.call("build_cars")
	var ref: float = float(main.call("reference_lap"))
	var ideal: float = float(main.call("ideal_lap")["time"])
	var cars: Array = main.get("cars") as Array
	print("BIND key=%s (%s) ideal %.2f  stored best %s -> reference %.2f  pace_at_ref %.3f" % [
		key, dist, ideal, ("none" if best <= 0.0 else "%.2f" % best), ref, float(main.call("pace_for_lap", ref))])
	for c in cars:
		if bool(c.is_player):
			continue
		print("BIND   rival pace %.3f  target lap %.2f" % [float(c.ai_speed), float(c.pace_target_lap)])
	# simulate
	for c in cars:
		c.finished = false
		c.lap = 0
		c.total_time = 0.0
	main.set("state", 99)
	var dt := 1.0 / 60.0
	var t := 0.0
	var ft := {}
	var done := false
	while t < 260.0 and not done:
		for c in cars:
			if bool(c.finished):
				if not ft.has(c.get_instance_id()):
					ft[c.get_instance_id()] = t
				continue
			if bool(c.is_player):
				continue
			main.call("step_ai", c, dt)
		main.call("resolve_contacts", dt)
		t += dt
		done = true
		for c in cars:
			if not bool(c.is_player) and not bool(c.finished):
				done = false
	var laps: int = int(main.get("TOTAL_LAPS"))
	var out := []
	for c in cars:
		if bool(c.is_player):
			continue
		var fin: float = float(ft.get(c.get_instance_id(), t))
		out.append(fin / float(laps))
	out.sort()
	var mid: float = float(out[out.size() / 2])
	print("BIND RESULT leader %.2f  median %.2f  back %.2f  (player ref %.2f, drift %+.1f%%) all_finished=%s" % [
		float(out[0]), mid, float(out[out.size() - 1]), ref, 100.0 * (mid - ref) / ref, str(done)])
	get_tree().quit()
