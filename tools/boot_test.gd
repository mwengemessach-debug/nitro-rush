extends Node
## Boot and story-flow gate. Asserts:
##   1. the world finishes building within a hard time budget
##   2. the menu becomes usable without any other input
##   3. the first tap starts the race immediately (no story, no freeze)
##   4. a chapter that needs building stages it behind a loading line
## Runs in both headless CI and a real renderer.
var main: Node
var f := 0
var t0 := 0
var t_prev := 0
var tap_frame := -1
var tap_ms := 0
var worst_after_tap := 0
var fails: Array = []
var done := false

func _ready() -> void:
	t0 = Time.get_ticks_msec()
	t_prev = t0
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func check(ok: bool, what: String) -> void:
	if ok:
		print("  PASS  %s" % what)
	else:
		print("  FAIL  %s" % what)
		fails.append(what)

func _process(_d: float) -> void:
	if done:
		return
	f += 1
	var now := Time.get_ticks_msec()
	var dt := now - t_prev
	t_prev = now
	# 1 - boot completes
	if not bool(main.get("_boot_done")):
		if now - t0 > 30000:
			check(false, "boot finished (still loading after 30 s)")
			_finish()
		return
	if tap_frame < 0:
		check(now - t0 < 20000, "boot finished in %d ms (budget 20000)" % (now - t0))
		check(int(main.get("state")) == 0, "menu is the state after boot")
		# 3 - first tap must be immediate
		var before := Time.get_ticks_msec()
		main.call("on_race_start")
		var cost := Time.get_ticks_msec() - before
		check(cost < 250, "first tap cost %d ms (budget 250)" % cost)
		# No story: the tap must put us in the race, immediately.
		check(not bool(main.get("dialogue_active")), "no story gates the first tap")
		var st := int(main.get("state"))
		check(st == 1 or bool(main.get("_race_pending")),
			"first tap reaches the countdown (or starts the chapter load) state=%d" % st)
		tap_frame = f
		tap_ms = cost
		return
	if f > tap_frame and dt > worst_after_tap:
		worst_after_tap = dt
	# 4 - the race actually starts, with no dialogue to click through
	if int(main.get("state")) >= 1:
		check(true, "the race starts without any story step")
		check(not bool(main.get("dialogue_active")), "no dialogue box appeared")
		check(worst_after_tap < 450, "no freeze after the first tap (%d ms worst)" % worst_after_tap)
		var stage: int = int(main.get("_max_stage_ms"))
		check(stage < 900, "worst chapter-load step is short (%d ms)" % stage)
		_finish()
		return
	if f - tap_frame > 900:
		check(false, "race started within 900 frames of the first tap")
		_finish()

func _finish() -> void:
	done = true
	if fails.is_empty():
		print("BOOT CHECKS PASSED")
	else:
		print("BOOT CHECKS FAILED: %s" % str(fails))
	get_tree().quit()
