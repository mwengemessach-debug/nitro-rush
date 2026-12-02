extends Node
var main: Node
var f := 0
var done := false
func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("chapter_index", 0)
	main.set("quality_lock", 2)

func dc() -> int:
	return RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)

func prim() -> int:
	return RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)

func _process(_d: float) -> void:
	f += 1
	if done or f < 120 or not bool(main.get("_boot_done")):
		return
	done = true
	await RenderingServer.frame_post_draw
	var base := dc()
	var basep := prim()
	print("BASE draws=%d prims=%d" % [base, basep])

	# hide every car
	var cars: Array = main.get("cars")
	for c in cars:
		(c.node as Node3D).visible = false
	await RenderingServer.frame_post_draw
	print("  -all cars           draws=%d prims=%d" % [dc(), prim()])
	for c in cars:
		(c.node as Node3D).visible = true

	for grp in ["KampalaCity", "TravelCity", "StreetArt", "Crowd", "Barriers", "SkidMarks", "Pickups", "Horizon", "Verge"]:
		var n: Node = main.get_node_or_null(grp)
		if n != null and n is Node3D:
			(n as Node3D).visible = false
			await RenderingServer.frame_post_draw
			print("  -%-18s draws=%d prims=%d" % [grp, dc(), prim()])
			(n as Node3D).visible = true
	get_tree().quit()
