extends Node
var main: Node
var f := 0
func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
func _process(_d: float) -> void:
	f += 1
	if f < 12:
		return
	print("DBG career=", main.career)
	print("DBG upg_engine=", main.call("upg", "engine"))
	print("DBG top_speed=", main.call("top_speed"), " MAX=", main.MAX_SPEED)
	var c: Dictionary = main.career
	if not c.has("upgrades"):
		print("DBG NO upgrades key in career")
	get_tree().quit()
