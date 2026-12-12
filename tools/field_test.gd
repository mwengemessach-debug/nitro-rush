extends Node
## The field gate: on every circuit in the career, all four rivals must finish
## and none may lap more than 1.45x the circuit's ideal lap.
##
## Its own harness because mechanics_test teleports a rival in front of the
## player to test slipstream, which perturbs the field it would then measure --
## that made this gate flaky (2 of 8 runs reported a rival at x2.2) while an
## identical simulation in a clean scene finished every time.
##
## Run one circuit per process; the CI loop does the sweep. (A single process
## cannot reload seven circuits reliably: build_story_track is staged across
## frames by the boot watchdog, so a rebuilt circuit is half-authored when the
## race is simulated in the same frame, which made every circuit after Katwe
## "finish" in 68 s.)
##
## Godot --headless --path . tools/field_test.tscn -- --chapter=N
var main: Node
var f := 0
var chapter := 0
var fails: Array = []
var racin := false

func check(ok: bool, what: String) -> void:
	print(("  PASS  " if ok else "  FAIL  ") + what)
	if not ok:
		fails.append(what)

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--chapter="):
			chapter = int(s.split("=")[1])
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if bool(main.get("dialogue_active")):
		main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 4:
		main.call("close_garage")
		return
	if st == 0 and not racin:
		racin = true
		main.set("chapter_index", chapter)
		main.call("rebuild_world_for_chapter", false)
		main.call("build_cars")
		main.call("begin_story")
		return
	if st != 2:
		return
	_race()

func _race() -> void:
	var names := ["katwe", "owino", "expressway", "namboole", "jinja", "sipi", "nakawa"]
	var nm: String = names[clampi(chapter, 0, 6)]
	var ideal: float = float(main.call("ideal_lap")["time"])
	var laps: int = int(main.get("TOTAL_LAPS"))
	var cars: Array = main.get("cars") as Array
	for c in cars:
		c.finished = false
		c.lap = 0
		c.total_time = 0.0
		c.set_meta("wall", 0)
	main.set("state", 99)   # take the scene's race loop off the field
	var dt := 1.0 / 60.0
	var t := 0.0
	var done := false
	var ft := {}
	while t < 260.0 and not done:
		for c in cars:
			if bool(c.finished):
				if not ft.has(c.get_instance_id()):
					ft[c.get_instance_id()] = t
				continue
			if bool(c.is_player):
				continue
			main.call("step_ai", c, dt)
			if float(c.wall_t) > 0.0:
				c.set_meta("wall", int(c.get_meta("wall", 0)) + 1)
		main.call("resolve_contacts", dt)
		t += dt
		done = true
		for c in cars:
			if not bool(c.is_player) and not bool(c.finished):
				done = false
	var worst := 0.0
	var detail := ""
	for c in cars:
		if bool(c.is_player):
			continue
		var fin: float = float(ft.get(c.get_instance_id(), t))
		var r: float = (fin / float(laps)) / ideal
		if r > worst:
			worst = r
		if r >= 1.45:
			detail += " [p%.2f %.1fs x%.2f wall %d rec %d]" % [
				float(c.ai_speed), fin / float(laps), r, int(c.get_meta("wall")), int(c.stuck_rec)]
	check(done, "%s: every rival finishes (in %.0f s)" % [nm, t])
	check(worst < 1.45, "%s: field within 1.45x the ideal lap (worst x%.2f)%s" % [nm, worst, detail])
	print("FIELD CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
	get_tree().quit(1 if fails.size() > 0 else 0)
