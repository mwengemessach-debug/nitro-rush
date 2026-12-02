extends Node
var main: Node
var f := 0
func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
	main.set("quality_lock", 2)
func _process(_d: float) -> void:
	f += 1
	if f < 100 or not bool(main.get("_boot_done")):
		return
	var cars: Array = main.get("cars")
	for i in mini(2, cars.size()):
		var model: Node3D = cars[i].node.get_node("Model")
		var baked := model.get_node_or_null("BodyBaked")
		if baked == null:
			print("BAKED car%d MISSING" % i)
			continue
		var am := (baked as MeshInstance3D).mesh as ArrayMesh
		print("BAKED car%d surfaces=%d aabb=%s hidden_children=%d" % [i, am.get_surface_count(),
			str(am.get_aabb().size.snapped(Vector3(0.1,0.1,0.1))),
			model.find_children("*", "MeshInstance3D", true, false).size()])
	var n: Node = main.get_node_or_null("KampalaCity")
	var chunks := 0
	var verts := 0
	for c in n.get_children():
		if c is MeshInstance3D and c.name.begins_with("Chunk"):
			chunks += 1
			var m := (c as MeshInstance3D).mesh as ArrayMesh
			verts += m.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size()
	print("BAKED city chunks=%d verts=%d" % [chunks, verts])
	get_tree().quit()
