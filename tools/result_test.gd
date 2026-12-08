extends Node
## Gate for the end-of-race beat. What went wrong before: finishing dumped raw
## text on the screen and then dropped the player into the garage in the same
## frame, so the garage painter drew with a stray caption on top of it, and any
## tap (including a thumb still on the throttle) restarted the race before the
## result could be read.
var main: Node
var f := 0
var phase := 0
var wait := 0
var fails: Array = []

func check(ok: bool, what: String) -> void:
	print(("  PASS  " if ok else "  FAIL  ") + what)
	if not ok:
		fails.append(what)

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	match phase:
		0:
			main.set("cam_override", false)
			main.call("on_race_start")
			main.set("state_t", 99.0)
			phase = 1
		1:
			if int(main.get("state")) == 2:
				var p: Variant = main.get("player")
				p.total_time = 63.42
				p.best_lap = 20.31
				main.set("finish_rank", 2)
				main.call("finish_player")
				phase = 2
			elif wait > 600:
				check(false, "the race never started")
				phase = 9
			wait += 1
		2:
			# the card must hold the screen: no garage, no stray labels
			check(int(main.get("state")) == 3, "finishing shows the result card, not the garage")
			check(not (main.get("result_lbl") as Label).visible, "the old text-dump label stays hidden")
			check(not (main.get("speed_lbl") as Label).visible, "no race readout over the result card")
			check(int(main.get("_result_place")) == 2, "the card records the finishing position")
			check(int(main.get("_result_prize")) > 0, "the card records the prize")
			# a tap inside the card, before or after the slide-in, must not restart
			var before: int = int(main.get("state"))
			main.call("leave_results")
			check(int(main.get("state")) == before and int(main.get("state")) == 3,
				"a tap before the card settles is ignored")
			wait = 0
			phase = 3
		3:
			# once the card has settled, CONTINUE opens the garage
			wait += 1
			if float(main.get("_result_shown_t")) > 0.5:
				main.call("leave_results")
				phase = 4
			elif wait > 900:
				check(false, "the card never finished animating in")
				phase = 9
			wait += 1
		4:
			check(int(main.get("state")) == 4, "CONTINUE opens the garage")
			phase = 9
		9:
			print("RESULT CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
			get_tree().quit(1 if fails.size() > 0 else 0)
