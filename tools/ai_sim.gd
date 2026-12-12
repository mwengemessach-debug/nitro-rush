extends Node
## Fast AI-only race simulation: steps the rivals with a fixed timestep and
## skips rendering, HUD, audio and the player entirely. A 3-lap race takes
## about a second instead of two minutes, which is the difference between
## calibrating the field from measurements and guessing at it.
##
## Usage: Godot --headless --path . tools/ai_sim.tscn -- --pace=1.0 [--stuck]
var main: Node
var f := 0
var t := 0.0
var phase := 0
var lap_times := {}
var target := 100000.0
var _forced := -1.0
var _chapter := 0
var _track_stuck := false

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)
	target = 100000.0
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--pace="):
			_forced = float(s.split("=")[1])
		if s.begins_with("--laps="):
			target = float(s.split("=")[1])
		if s.begins_with("--chapter="):
			_chapter = int(s.split("=")[1])

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if phase == 0:
		if bool(main.get("dialogue_active")):
			main.call("advance_dialogue")
			return
		var st: int = int(main.get("state"))
		if st == 4:
			main.call("close_garage")
			return
		if st == 0:
			main.set("chapter_index", _chapter)
			main.call("rebuild_world_for_chapter", false)
			main.call("build_cars")
			main.call("begin_story")
			return
		if st != 2:
			return
		# in the race: force pace, then simulate
		for c in (main.get("cars") as Array):
			if not bool(c.is_player):
				if _forced > 0.0:
					c.ai_speed = _forced
				lap_times[c.get_instance_id()] = []
		phase = 1
		return
	if phase == 1:
		var dt := 1.0 / 60.0
		var cars: Array = main.get("cars") as Array
		for n in 600:
			for c in cars:
				if bool(c.is_player):
					continue
				var before: int = int(c.lap)
				main.call("step_ai", c, dt)
				if int(c.lap) > before:
					(lap_times[c.get_instance_id()] as Array).append(t)
			main.call("resolve_contacts", dt)
			t += dt
			var all_done := true
			for c in cars:
				if not bool(c.is_player) and not bool(c.finished):
					all_done = false
			if all_done or t > target:
				_report(all_done)
				return
		return

func _report(all_done: bool) -> void:
	var ideal: float = float(main.call("ideal_lap")["time"])
	var laps_wanted: int = int(main.get("TOTAL_LAPS"))
	print("SIM ideal %.2f s, %d laps, pace %s, all finished=%s at t=%.1f" % [
		ideal, laps_wanted, str(_forced), str(all_done), t])
	var totals := []
	for c in (main.get("cars") as Array):
		if bool(c.is_player):
			continue
		var lt: Array = lap_times[c.get_instance_id()]
		var total: float = t
		if lt.size() > 0:
			total = float(lt[lt.size() - 1])
		totals.append([total, float(c.ai_speed), int(c.lap), lt])
	totals.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	for row in totals:
		var lt: Array = row[3]
		var s := "SIM  pace %.2f  laps %d  total %6.2f s (%.0f%% ideal)" % [
			float(row[1]), int(row[2]), float(row[0]), 100.0 * ideal * float(laps_wanted) / maxf(1.0, float(row[0]))]
		if lt.size() > 1:
			s += "  lap1 %.1f lap2 %.1f" % [float(lt[0]), float(lt[1]) - float(lt[0])]
		print(s)
	get_tree().quit()
