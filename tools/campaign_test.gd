extends Node
## Plays the campaign loop hands-off: dialogue -> race -> finish -> garage ->
## next chapter. Verifies progression, prizemoney and the save file.
var main: Node
var f := 0
var chapters_seen: Array[int] = []
var garages := 0
var last_chapter := -1

func _ready() -> void:
	var fresh := FileAccess.open("user://nitro_rush_career.json", FileAccess.WRITE)
	fresh.store_string("{}")
	fresh.close()
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("cam_override", true)

func _process(_d: float) -> void:
	f += 1
	if bool(main.get("dialogue_active")):
		if f % 3 == 0:
			main.call("advance_dialogue")
		return
	var st: int = int(main.get("state"))
	var ci: int = int(main.get("chapter_index"))
	if ci != last_chapter:
		last_chapter = ci
		chapters_seen.append(ci)
	if st == 4:
		garages += 1
		print("  >> GARAGE after chapter %d, money %s" % [ci,
			main.call("format_money", int(main.call("money")))])
		main.call("buy_upgrade", "engine")
		main.call("close_garage")
		if garages >= 3:
			_verify_save()
			return
		return
	if st == 0 and f > 10:
		main.call("begin_story")
		return
	var p: Variant = main.get("player")
	if p != null and st == 2:
		_drive(p)
	if f > 400000:
		print("TIMEOUT")
		get_tree().quit()

func _verify_save() -> void:
	var file := FileAccess.open("user://nitro_rush_career.json", FileAccess.READ)
	var saved: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	print("=== CAMPAIGN REPORT ===")
	print("  chapters played : ", chapters_seen)
	print("  garages visited : ", garages)
	print("  saved chapter   : ", saved.get("chapter"))
	print("  saved money     : ", saved.get("money"))
	print("  saved upgrades  : ", saved.get("upgrades"))
	print("  saved takedowns : ", saved.get("takedowns"))
	print("=======================")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://nitro_rush_career.json"))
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
