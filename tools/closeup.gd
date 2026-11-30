extends Node
## Renders the player car up close so the GLB models can be verified.

var main: Node
var frame := 0
var out_dir := "/tmp/closeup"
var shots: Array[int] = [90, 200]

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a).trim_prefix("--")
		var eq := s.find("=")
		if eq > 0 and s.substr(0, eq) == "out":
			out_dir = s.substr(eq + 1)
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func _process(_d: float) -> void:
	frame += 1
	if frame == 40:
		main.set("cam_override", true)
		var p = main.get("player")
		if p != null and p.node != null:
			var cam: Camera3D = main.get("cam")
			var origin: Vector3 = p.node.global_transform.origin
			var cam_pos := origin + Vector3(3.6, 1.9, 5.2)
			cam.position = cam_pos
			cam.look_at(origin + Vector3(0, 0.7, 0), Vector3.UP)
			cam.fov = 42.0
			cam.current = true
			print("CLOSEUP at ", cam_pos, " car=", p.node.get_meta("car_name", "?"))
			# freeze the orbit camera so the shot holds
			main.set("state", 0)
	if frame in shots:
		get_viewport().get_texture().get_image().save_png("%s/c_%04d.png" % [out_dir, frame])
		print("CAPTURED ", frame)
	if frame > shots.max() + 5:
		get_tree().quit()
