extends Node
var main: Node
var f := 0
func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
func _process(_d: float) -> void:
	f += 1
	if f < 6:
		main.call("hud_check_resize")
		return
	main.call("layout_buttons", Vector2(1280, 720))
	var r: Dictionary = main.get("btn_rects")
	print("DBG rects: ", r)
	print("DBG NITRO centre: ", (r["NITRO"] as Rect2).get_center())
	main.set("touch_map", {})
	for k in main.get("btn"):
		main.btn[k] = false
	main.call("handle_touch", 0, true, (r["NITRO"] as Rect2).get_center())
	var b: Dictionary = main.get("btn")
	print("DBG btn after tap: ", b)
	print("DBG touch_map: ", main.get("touch_map"))
	get_tree().quit()
