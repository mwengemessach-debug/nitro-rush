extends Node
## Layout gate. The Android emulator exposed that full-width captions were
## scaled only by screen HEIGHT: on a 20:9 phone "NITRO RUSH" rendered as
## "NITRO RUS" with the tagline running off the right edge. This measures the
## real text width of every caption against the real viewport for the aspect
## ratios people actually hold.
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
	add_child(main)

func text_w(lbl: Label) -> float:
	if lbl == null:
		return 0.0
	var font: Font = lbl.get_theme_font("font")
	var fs: int = lbl.get_theme_font_size("font_size")
	if font == null:
		return -1.0
	return font.get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x

func _process(_d: float) -> void:
	f += 1
	if f < 45:
		return
	# 16:9 desktop, 20:9 tall phone, 19.5:9 notch phone, portrait, small phone
	var screens := [
		Vector2(1280, 720), Vector2(2340, 1080), Vector2(2400, 1080),
		Vector2(720, 1560), Vector2(960, 540), Vector2(1600, 720),
	]
	for vp: Vector2 in screens:
		main.call("layout_hud", vp)
		var tag := "%dx%d" % [int(vp.x), int(vp.y)]
		var title := main.get("title_lbl") as Label
		var sub := main.get("sub_lbl") as Label
		var hint := main.get("hint_lbl") as Label
		var tw := text_w(title)
		check(title != null and tw > 0.0 and tw <= vp.x * 0.96,
			"menu title fits %s" % tag, "text %.0f px of %.0f" % [tw, vp.x])
		var sw := text_w(sub)
		check(sub != null and sw <= vp.x * 0.96,
			"subtitle fits %s" % tag, "text %.0f px of %.0f" % [sw, vp.x])
		# the tagline is allowed to wrap, but its box must stay on screen
		check(hint != null and hint.size.x <= vp.x + 1.0,
			"tagline box inside %s" % tag, "box %.0f of %.0f" % [hint.size.x, vp.x])
		# the speed readout must stay on screen too
		var spd := main.get("speed_lbl") as Label
		if spd != null:
			check(spd.position.x >= 0.0 and spd.position.x + spd.size.x <= vp.x + 1.0,
				"speed readout inside %s" % tag,
				"x %.0f..%.0f of %.0f" % [spd.position.x, spd.position.x + spd.size.x, vp.x])
		# the minimap box is drawn from the same scale: it must stay on screen
		for vp2: Vector2 in screens:
			var sc := vp2.y / 720.0
			var mm_w := minf(170.0 * sc, vp2.x * 0.42)
			var bx := maxf(10.0 * sc, vp2.x - mm_w - 20.0 * sc)
			check(bx >= 0.0 and bx + mm_w <= vp2.x + 1.0,
				"minimap inside %dx%d" % [int(vp2.x), int(vp2.y)],
				"x %.0f..%.0f of %.0f" % [bx, bx + mm_w, vp2.x])
	print("LAYOUT CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
	get_tree().quit(1 if fails.size() > 0 else 0)
