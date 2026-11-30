extends Node
## Dev tool: loads a scene, runs it for N frames, then writes screenshots.
## Usage:
##   xvfb-run godot --path . tools/capture_runner.tscn -- --scene=res://scenes/race/race.tscn
##       --frames=90,200,400 --out=/tmp/shots --size=1280x720

var args := {}
var shots: Array[int] = []
var out_dir := "/tmp/shots"
var frame := 0
var single_frame := -1


func _ready() -> void:
	_parse_args()
	DirAccess.make_dir_recursive_absolute(out_dir)
	var size_arg: String = args.get("size", "1280x720")
	var parts := size_arg.split("x")
	if parts.size() == 2:
		get_window().size = Vector2i(int(parts[0]), int(parts[1]))
	if args.has("event"):
		SceneRouter.pending_event_id = str(args["event"])
	if args.has("car"):
		SceneRouter.pending_car_id = str(args["car"])
	var scene: String = args.get("scene", "res://scenes/race/race.tscn")
	var packed: PackedScene = load(scene)
	if packed == null:
		push_error("cannot load " + scene)
		get_tree().quit(1)
		return
	var inst := packed.instantiate()
	add_child(inst)
	if args.has("auto"):
		_install_autopilot(inst)


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a).trim_prefix("--")
		var eq := s.find("=")
		if eq > 0:
			args[s.substr(0, eq)] = s.substr(eq + 1)
		else:
			args[s] = "1"
	if args.has("frames"):
		for part in str(args["frames"]).split(","):
			if part.is_valid_int():
				shots.append(int(part))
	else:
		shots = [60, 120, 180]
	if args.has("out"):
		out_dir = str(args["out"])


func _install_autopilot(inst: Node) -> void:
	# keeps the player car moving so screenshots show real racing
	var player: Node = inst.get_node_or_null("Player")
	if player != null and player is ArcadeCar:
		var ai := AIDriver.new()
		ai.name = "Autopilot"
		add_child(ai)
		var track_node: RaceTrack = inst.get_node_or_null("RaceTrack")
		var cars: Array[ArcadeCar] = []
		for c in inst.get_children():
			if c is ArcadeCar:
				cars.append(c)
		ai.setup(player, track_node, cars, 0.95)
		ai.skill = 0.95
		# the player controller only reads input when input_enabled; let the AI drive
		player.external_control = true


func _process(_d: float) -> void:
	frame += 1
	if frame in shots:
		var img := get_viewport().get_texture().get_image()
		var path := "%s/frame_%04d.png" % [out_dir, frame]
		img.save_png(path)
		print("CAPTURED ", path, " ", img.get_size())
	if frame > shots.max() + 2:
		get_tree().quit()
