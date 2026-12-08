extends Node
## Touch-control geometry gate. The buttons on a phone are drawn from
## btn_rects and hit-tested against the SAME rects, so a mismatch can only come
## from the coordinate space each one is in. This checks that:
##   1. every drawn button is fully on screen at real phone aspect ratios
##   2. a tap in the middle of a drawn button selects that button
##   3. the steering buttons are on the LEFT and the pedals on the RIGHT
##      (a phone held sideways), which is what "the buttons work sideways"
##      depends on
var main: Node
var f := 0
var fails: Array = []

func check(ok: bool, what: String) -> void:
	print(("  PASS  " if ok else "  FAIL  ") + what)
	if not ok:
		fails.append(what)

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if f < 8:
		# the HUD and its button layout must exist before this means anything
		main.call("hud_check_resize")
		return
	if f == 8:
		var screens := [
			Vector2(1280, 720), Vector2(2340, 1080), Vector2(2400, 1080),
			Vector2(1600, 720), Vector2(2960, 1440), Vector2(960, 540),
			# upright: what a phone presents when it will not rotate
			Vector2(1080, 1920), Vector2(720, 1280),
		]
		for vp: Vector2 in screens:
			# mirror the real flow: layout_hud() records the HUD size, and the
			# painter and the touch handler both read it back from there
			main.call("layout_hud", vp)
			main.call("layout_buttons", main.call("touch_space"))
			var rects: Dictionary = main.get("btn_rects")
			var tag := "%dx%d" % [int(vp.x), int(vp.y)]
			for key: String in rects:
				var r: Rect2 = rects[key]
				check(r.position.x >= -0.5 and r.position.y >= -0.5
					and r.position.x + r.size.x <= vp.x + 0.5
					and r.position.y + r.size.y <= vp.y + 0.5,
					"%s button is fully on screen at %s" % [key, tag])
			# steering left, pedals right
			var left: Rect2 = rects["<"]
			var right: Rect2 = rects[">"]
			var nitro: Rect2 = rects["NITRO"]
			var brake: Rect2 = rects["BRAKE"]
			var upright: bool = bool(main.call("is_upright", vp))
			# The tacho dial must not sit over a control. It did on a real phone
			# in the emulator, which is exactly the kind of thing a rect check
			# for the buttons alone will never catch.
			var tr: float = float(main.call("tacho_radius", vp))
			var tc: Vector2 = main.call("tacho_centre", vp, tr)
			var dial := Rect2(tc - Vector2(tr, tr), Vector2(tr, tr) * 2.0)
			var clash := ""
			for key: String in rects:
				if dial.intersects(rects[key]):
					clash = key
			check(clash == "", "speed dial clears the touch controls at %s%s" % [tag, "" if clash == "" else " (over " + clash + ")"])
			check(dial.position.x >= -0.5 and dial.position.y >= -0.5
				and dial.end.x <= vp.x + 0.5 and dial.end.y <= vp.y + 0.5,
				"speed dial is fully on screen at %s" % tag)
			if upright:
				# upright: steering is one row under the pedals, both thumbs down
				check(left.get_center().y > nitro.get_center().y
					and right.get_center().y > nitro.get_center().y,
					"steering row sits below the pedals at %s" % tag)
				check(left.get_center().x < vp.x * 0.5 and right.get_center().x > vp.x * 0.5,
					"steering spans both thumbs at %s" % tag)
			else:
				check(left.get_center().x < vp.x * 0.42 and right.get_center().x < vp.x * 0.42,
					"steering is on the left at %s" % tag)
				check(nitro.get_center().x > vp.x * 0.5 and brake.get_center().x > vp.x * 0.5,
					"pedals are on the right at %s" % tag)
			# no two buttons may overlap, or a tap could select the wrong one
			var keys: Array = rects.keys()
			for i in keys.size():
				for j in range(i + 1, keys.size()):
					var a: Rect2 = rects[keys[i]]
					var b: Rect2 = rects[keys[j]]
					check(not a.intersects(b),
						"%s and %s do not overlap at %s" % [keys[i], keys[j], tag])
			# every button must be reachable: inside the bottom half of the screen
			for key2: String in rects:
				var r3: Rect2 = rects[key2]
				check(r3.get_center().y > vp.y * 0.5,
					"%s is in the thumb zone at %s" % [key2, tag])
			# a tap in the middle of each drawn button must hit that button
			for key: String in rects:
				var r2: Rect2 = rects[key]
				main.set("touch_map", {})
				for k in main.get("btn"):
					main.btn[k] = false
				main.call("handle_touch", 0, true, r2.get_center())
				check(bool(main.get("btn").get(key, false)),
					"a tap on %s selects %s at %s" % [key, key, tag])
				main.call("handle_touch", 0, false, r2.get_center())
		print("TOUCH CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
		get_tree().quit(1 if fails.size() > 0 else 0)
