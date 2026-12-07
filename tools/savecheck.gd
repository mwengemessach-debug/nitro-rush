extends Node
## Career persistence gate: writes chapter 3, then reloads it the way the game
## does and asserts the chapter survives as a real int (Godot 4.7 stopped
## silently coercing JSON floats where an int is expected).
var main: Node
var f := 0
var phase := 0
var fails: Array = []

func check(ok: bool, what: String, detail := "") -> void:
	if ok:
		print("  PASS  %s" % what)
	else:
		print("  FAIL  %s  %s" % [what, detail])
		fails.append(what)

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if phase == 0 and f > 90:
		phase = 1
		var p: String = main.SAVE_PATH
		main.chapter_index = 3
		main.career["money"] = 91250
		main.career["takedowns"] = 7
		main.career["upgrades"]["engine"] = 2
		main.save_career()
		var raw := ""
		if FileAccess.file_exists(p):
			raw = FileAccess.get_file_as_string(p)
		check(raw.contains("\"chapter\":3"), "chapter 3 is written as an integer, not 3.0", raw.substr(0, 120))
		# wipe in-memory state, reload from disk like a fresh launch
		main.career = {}
		main.chapter_index = -1
		main.load_career()
		var ch: Variant = main.chapter_index
		check(typeof(ch) == TYPE_INT, "loaded chapter_index is an int", "type=%d" % typeof(ch))
		check(main.chapter_index == 3, "loaded chapter is 3", "got %s" % str(main.chapter_index))
		check(main.money() == 91250, "money survives the round trip", "got %d" % main.money())
		check(int(main.career.get("takedowns", -1)) == 7, "takedowns survive as int",
			"got %s type=%d" % [str(main.career.get("takedowns")), typeof(main.career.get("takedowns"))])
		check(main.upg("engine") == 2, "upgrade level survives", "got %d" % main.upg("engine"))
		# and a chapter index must compare cleanly against ints
		check(main.chapter_index == 3 and main.chapter_index > 2, "chapter compares correctly to ints")
		# legacy save from 4.3: JSON floats everywhere ("chapter":3.0)
		var lf := FileAccess.open(main.SAVE_PATH, FileAccess.WRITE)
		lf.store_string('{"money":5000.0,"chapter":3.0,"takedowns":4.0,"drift_total":120.0,"upgrades":{"engine":1.0,"tyres":0.0,"nitro":0.0,"weight":0.0},"best_lap":{}}')
		lf.close()
		main.career = {}
		main.chapter_index = -1
		main.load_career()
		check(typeof(main.chapter_index) == TYPE_INT and main.chapter_index == 3,
			"a 4.3-era save with chapter 3.0 migrates to int 3", "got %s" % str(main.chapter_index))
		check(typeof(main.career.get("takedowns")) == TYPE_INT,
			"legacy float counters are coerced to int")
		check(typeof(main.career["upgrades"].get("engine")) == TYPE_INT,
			"legacy float upgrade levels are coerced to int")
		print("SAVECHECK done, %d fail(s)" % fails.size())
		get_tree().quit(1 if fails.size() > 0 else 0)
