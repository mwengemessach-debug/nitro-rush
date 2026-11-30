extends Node
## Minimal screenshot harness for the Nitro Rush project.

var shots: Array[int] = [200, 420]
var out_dir := "/tmp/base"
var frame := 0

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a).trim_prefix("--")
		var eq := s.find("=")
		if eq > 0:
			var k := s.substr(0, eq)
			var v := s.substr(eq + 1)
			if k == "frames":
				shots.clear()
				for p in v.split(","):
					if p.is_valid_int():
						shots.append(int(p))
			elif k == "out":
				out_dir = v
	DirAccess.make_dir_recursive_absolute(out_dir)
	var scene: String = "res://scenes/main.tscn"
	var packed: PackedScene = load(scene)
	add_child(packed.instantiate())

func _process(_d: float) -> void:
	frame += 1
	if frame in shots:
		var img := get_viewport().get_texture().get_image()
		img.save_png("%s/f_%04d.png" % [out_dir, frame])
		print("CAPTURED ", frame)
	if frame > shots.max() + 5:
		get_tree().quit()
