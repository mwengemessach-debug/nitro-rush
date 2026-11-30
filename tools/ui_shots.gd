extends Node
## Screenshots the garage screen and any viewport size passed on the CLI.
var main: Node
var f := 0
var out_dir := "/tmp/ui"
var mode := "race"

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="): out_dir = s.split("=")[1]
		if s.begins_with("--mode="): mode = s.split("=")[1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if bool(main.get("dialogue_active")):
		if f % 4 == 0: main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	if f == 30:
		if mode == "garage":
			main.call("open_garage")
			return
		main.call("begin_story")
		return
	if mode == "garage" and st == 4 and f == 60:
		print("GARAGE SHOT, rects=", main.garage_rects.size())
		get_viewport().get_texture().get_image().save_png("%s/garage.png" % out_dir)
		get_tree().quit()
		return
	var p: Variant = main.get("player")
	if p != null and st == 2:
		_drive(p)
		if f in [200, 300]:
			main.btn["NITRO"] = true
			get_viewport().get_texture().get_image().save_png("%s/race_%d.png" % [out_dir, f])
			print("RACE SHOT ", f, " vp=", get_viewport().get_visible_rect().size)
	if f > 320:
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
	main.btn["BRAKE"] = bend > 0.62 and speed > 46.0
