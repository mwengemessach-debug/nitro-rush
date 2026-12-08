extends Node
## Regression: the boot/loading caption must never be visible once a race is
## running, and the menu tagline must come back after a race. This was a real
## bug: _show_loading() fired from the in-race world build and printed
## "bringing out the cars... 40%" through the countdown over a phone HUD.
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
			# the menu tagline is allowed to be visible here; what must not be
			# visible is the boot percentage
			check(str((main.get("hint_lbl") as Label).text).find("%") < 0,
				"no boot percentage left on the menu after boot")
			# force the in-race world build: a chapter that is not built yet
			main.set("chapter_index", 2)
			var hint: Label = main.get("hint_lbl")
			hint.text = "bringing out the cars...  40%"
			hint.visible = true
			main.call("on_race_start")
			phase = 1
		1:
			wait += 1
			if int(main.get("state")) != 0:
				var hint: Label = main.get("hint_lbl")
				check(not hint.visible, "no loading caption over a running race")
				check(str(hint.text).find("%") < 0, "no boot percentage left in the caption")
				phase = 2
			elif wait > 900:
				check(false, "the staged rebuild never reached the countdown")
				phase = 3
		2:
			main.call("restart")
			phase = 3
		3:
			var hint: Label = main.get("hint_lbl")
			check(hint.text != "" and str(hint.text).find("%") < 0,
				"the menu tagline is back after a race")
			print("LOADCAPTION CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
			get_tree().quit(1 if fails.size() > 0 else 0)
