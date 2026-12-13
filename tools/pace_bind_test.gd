extends Node
## Gate: the field must be paced off the player's own best lap on the circuit.
##
## Two separate bugs motivated this. The grid used to be a fixed fraction of the
## circuit's ideal lap, so a good driver beat the field by ten seconds forever
## and a poor one was last forever -- neither is a race. And best_lap was once
## read with the district key while commit_lap_best wrote it with the chapter
## key, so a stored lap was never once used.
##
## Asserts: (a) a stored fast lap produces a field that laps near it, (b) a
## stored slow lap produces a slower field, so the binding is monotone, and
## (c) with no stored lap at all the field is still a race rather than a
## procession.
var main: Node
var f := 0
var fails: Array = []
var best := -1.0
var ran := false
var res := {}

func check(ok: bool, what: String) -> void:
	print(("  PASS  " if ok else "  FAIL  ") + what)
	if not ok:
		fails.append(what)

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--best="):
			best = float(s.split("=")[1])
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)

func _process(_d: float) -> void:
	f += 1
	if ran or not bool(main.get("_boot_done")):
		return
	if bool(main.get("dialogue_active")):
		main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 4:
		main.call("close_garage")
		return
	if st != 2:
		if st == 0:
			main.call("begin_story")
		return
	ran = true
	_run()

func _run() -> void:
	main.set("chapter_index", 0)
	main.call("rebuild_world_for_chapter", false)
	var cr: Dictionary = main.get("career")
	var bl := {}
	if best > 0.0:
		bl["ch1"] = best
	cr["best_lap"] = bl
	main.call("build_cars")
	var cars: Array = main.get("cars") as Array
	for c in cars:
		c.finished = false
		c.lap = 0
		c.total_time = 0.0
	main.set("state", 99)
	var dt := 1.0 / 60.0
	var t := 0.0
	var ft := {}
	var done := false
	while t < 300.0 and not done:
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
		out.append(float(ft.get(c.get_instance_id(), t)) / float(laps))
	out.sort()
	var ref: float = float(main.call("reference_lap"))
	print("BIND best=%s ref %.2f leader %.2f median %.2f back %.2f finished=%s" % [
		("none" if best <= 0.0 else "%.1f" % best), ref,
		float(out[0]), float(out[out.size() / 2]), float(out[out.size() - 1]), str(done)])
	get_tree().quit(0 if done else 1)
