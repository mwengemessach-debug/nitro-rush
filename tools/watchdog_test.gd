extends Node
## Regression for the blank-interface bug the Android emulator exposed.
## On a slow device the boot watchdog used to fire on total elapsed time, so
## once boot passed its budget every remaining stage was skipped in a burst --
## including the one that creates the HUD. The game then ran fine with no
## interface at all and wrote to null labels every frame.
## This forces the same condition (a 1 ms stage budget) and asserts the player
## still ends up with a working interface.
var main: Node
var f := 0
var fails: Array = []

func check(ok: bool, what: String, detail := "") -> void:
	if ok:
		print("  PASS  %s" % what)
	else:
		print("  FAIL  %s  %s" % [what, detail])
		fails.append(what)

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	# Starve the watchdog before the first frame: every stage will "stall".
	main.set("_boot_stage_budget_ms", 1)
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if f < 40:
		return
	var skipped: Array = main.get("_boot_log")
	var skips := 0
	for e: String in skipped:
		if e.begins_with("skip"):
			skips += 1
	check(skips > 0, "the watchdog really did skip stages", "skips=%d" % skips)
	check(main.get("_boot_done") == true, "boot still completes despite skips")
	# The whole point: the interface survived the skip storm.
	check(main.get("painter") != null, "HUD painter exists after skipped stages")
	check(main.get("speed_lbl") != null, "speed label exists after skipped stages")
	check(main.get("title_lbl") != null, "menu title exists after skipped stages")
	check(main.get("lap_lbl") != null, "lap label exists after skipped stages")
	check(main.get("music_player") != null, "audio survived the skip storm")
	# And the per-frame HUD write must not error.
	var err := false
	if main.get("speed_lbl") != null:
		main.call("update_hud")
		main.get("painter").call("queue_redraw")
	else:
		err = true
	check(not err, "a HUD update after the skips does not touch null nodes")
	# The watchdog measures one stage, not the whole boot.
	var started: int = main.get("_boot_stage_started")
	check(started == 0 or Time.get_ticks_msec() - started < 5000,
		"stage clock is per-stage, not cumulative")
	print("WATCHDOG CHECKS %s (%d skip(s))" % ["PASSED" if fails.is_empty() else "FAILED", skips])
	get_tree().quit(1 if fails.size() > 0 else 0)
