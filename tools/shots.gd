extends Node
## Drives the car with the autopilot and grabs frames, so the HUD and the
## drift readout can be checked visually.
var main: Node
var f := 0
var shots := [90, 150, 260, 340, 430, 520]
var out_dir := "/tmp/shots"
var _raced := false
var chapter := 0
var noshadow := false
var hide: Array = []
var force_quality := -1
var phone := false

func _ready() -> void:
	if phone:
		DisplayServer.window_set_size(Vector2i(720, 1560))
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			out_dir = s.split("=")[1]
		if s.begins_with("--chapter="):
			chapter = int(s.split("=")[1])
		if s.begins_with("--frames="):
			var want: Array = []
			for part in s.split("=")[1].split(","):
				want.append(int(part))
			shots = want
		if s == "--phone":
			phone = true
		if s == "--noshadow":
			noshadow = true
		if s.begins_with("--quality="):
			force_quality = int(s.split("=")[1])
		if s.begins_with("--hide="):
			hide = s.split("=")[1].split(",")
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("chapter_index", chapter)
	if force_quality >= 0:
		# captures are for judging the art, so pin the tier instead of letting
		# the solver react to this machine's software renderer
		main.set("quality_lock", force_quality)
	for h in hide:
		for c in main.get_children():
			if c.name == h:
				(c as Node3D).visible = false
	if noshadow:
		for c in main.get_children():
			if c is DirectionalLight3D:
				c.shadow_enabled = false

func _process(_d: float) -> void:
	f += 1
	if f in shots:
		get_viewport().get_texture().get_image().save_png("%s/s_%04d.png" % [out_dir, f])
		print("SHOT ", f, " state=", int(main.get("state")))
	if bool(main.get("dialogue_active")):
		if f % 4 == 0:
			main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if st == 0 and f > 20 and not _raced:
		_raced = true
		main.call("begin_story")
		return
	var p: Variant = main.get("player")
	if p != null and st == 2:
		_drive(p)
	if f > shots.max() + 10:
		get_tree().quit()

func _drive(p: Variant) -> void:
	var prog := float(p.prog)
	var speed := float(p.speed)
	var pt: Vector3 = main.call("point_at_distance", prog + maxf(14.0, speed * 0.62))
	var want := atan2(pt.x - (p.pos as Vector3).x, pt.z - (p.pos as Vector3).z)
	var diff: float = main.call("angle_diff", want, float(p.heading))
	var bend: float = absf(float(main.call("angle_bend", prog, 55.0)))
	main.btn["<"] = diff < -0.02
	main.btn[">"] = diff > 0.02
	main.btn["DRIFT"] = bend > 0.24 and speed > 22.0
	main.btn["NITRO"] = bend < 0.06 and float(p.nitro) > 0.15
	main.btn["BRAKE"] = bend > 0.62 and speed > 46.0
