extends Node
## Garage gate: the paint shop works, the choice persists, the swatches are on
## screen and touchable at phone sizes, and the upgrade stat bars move when you
## buy something.
var main: Node
var f := 0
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
	if f < 12:
		main.call("hud_check_resize")
		return
	if f == 12:
		main.set("state", 1)  # GARAGE
		var vp := Vector2(2340, 1080)
		main.call("layout_hud", vp)
		main.call("layout_garage", vp)
		var rects: Dictionary = main.get("garage_rects")
		# every swatch must be on screen and touch-selectable
		for i in main.get("PAINTS").size():
			var r: Rect2 = rects["paint%d" % i]
			check(r.position.x >= 0 and r.position.y >= 0
				and r.position.x + r.size.x <= vp.x and r.position.y + r.size.y <= vp.y,
				"paint swatch %d is on screen" % i)
		var go: Rect2 = rects["go"]
		check(go.position.y + go.size.y <= vp.y, "RACE button is on screen")
		# money enough to buy
		main.career["money"] = 500000
		var before := int(main.career.get("paint", 0))
		main.call("select_paint", 2)
		check(int(main.career.get("paint", -1)) == 2, "paint 2 selected")
		check(int(main.career.get("money")) == 500000 - 12000,
			"paint charged 12,000 (paid %d)" % (500000 - int(main.career.get("money"))))
		check(before != 2, "the selection actually changed")
		# persisted
		main.call("save_career")
		var saved := FileAccess.get_file_as_string(main.SAVE_PATH)
		check(saved.contains("\"paint\":2"), "paint is saved as an int")
		# and reloads
		main.career = {}
		main.call("load_career")
		check(int(main.career.get("paint", -1)) == 2, "paint survives a reload")
		# stat bars move with upgrades
		main.career["upgrades"] = {"engine": 0, "tyres": 0, "nitro": 0, "weight": 0}
		var speed_before: float = float(main.call("top_speed"))
		main.career["upgrades"] = {"engine": 2, "tyres": 0, "nitro": 0, "weight": 0}
		var speed_after: float = float(main.call("top_speed"))
		check(speed_before < 190.0 and speed_after > speed_before,
			"engine upgrades raise top speed (%.0f -> %.0f km/h)" % [speed_before * 3.6, speed_after * 3.6])
		# a tap on the swatch must select it
		main.set("touch_map", {})
		main.call("garage_click", (main.get("garage_rects")["paint4"] as Rect2).get_center())
		check(int(main.career.get("paint", -1)) == 4, "tapping a swatch selects that paint")
		# ---- the second car: it has to be buyable, persist, and DRIVE
		# differently. A chassis that only changes the model is a skin.
		main.career["money"] = 500000
		main.career["owned_chassis"] = [0]
		main.career["chassis"] = 0
		var base_speed: float = float(main.call("top_speed"))
		var base_grip: float = float(main.call("lat_grip"))
		var base_turn: float = float(main.call("turn_mul"))
		# tapping the card selects it
		main.call("layout_garage", vp)
		main.call("garage_click", (main.get("garage_rects")["chassis1"] as Rect2).get_center())
		check(int(main.career.get("chassis", 0)) == 1, "tapping the vaan card selects it")
		check(int(main.career.get("money")) == 500000 - 220000,
			"the vaan charged 220,000 (paid %d)" % (500000 - int(main.career.get("money"))))
		check(float(main.call("top_speed")) > base_speed * 1.03,
			"the vaan is faster in a straight line (%.0f vs %.0f km/h)" % [
				float(main.call("top_speed")) * 3.6, base_speed * 3.6])
		check(float(main.call("lat_grip")) < base_grip * 0.95,
			"the vaan has less grip (%.1f vs %.1f)" % [float(main.call("lat_grip")), base_grip])
		check(float(main.call("turn_mul")) < base_turn,
			"the vaan steers slower (%.2f vs %.2f)" % [float(main.call("turn_mul")), base_turn])
		# switching back to a car you own must be free
		var money_now := int(main.career.get("money"))
		main.call("garage_click", (main.get("garage_rects")["chassis0"] as Rect2).get_center())
		check(int(main.career.get("chassis", 0)) == 0 and int(main.career.get("money")) == money_now,
			"switching back to the hatchback is free")
		# you cannot buy what you cannot afford
		main.career["money"] = 1000
		main.career["owned_chassis"] = [0]
		main.call("select_chassis", 1)
		check(int(main.career.get("chassis", 0)) == 0, "the vaan is refused without the money")
		# bought once, kept forever
		main.career["money"] = 500000
		main.call("select_chassis", 1)
		main.career["money"] = 0
		main.call("save_career")
		main.career = {}
		main.call("load_career")
		check(int(main.career.get("chassis", 0)) == 1, "the bought car survives a reload")
		check((main.career.get("owned_chassis", []) as Array).has(1), "ownership is recorded")
		main.call("save_career")
		print("GARAGE CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
		get_tree().quit(1 if fails.size() > 0 else 0)
