extends Node
var main: Node
var frame := 0
func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
func _process(_d: float) -> void:
	frame += 1
	if frame == 90:
		main.call("begin_story")
	if frame > 95 and main.get("dialogue_active") and frame % 6 == 0:
		main.call("advance_dialogue")
		main.call("advance_dialogue")
	if frame % 25 == 0:
		var p = main.get("player")
		print("f=%4d state=%s race_t=%5.2f cars=%d player[lap=%s prog=%.1f armed=%s fin=%s spd=%.1f]" % [
			frame, str(main.get("state")), float(main.get("race_time")), (main.get("cars") as Array).size(),
			str(p.lap) if p else "-", float(p.prog) if p else -1.0,
			str(p.lap_armed) if p else "-", str(p.finished) if p else "-", float(p.speed) if p else -1.0])
	if frame > 700:
		get_tree().quit()
