extends Node
## Waits through the countdown then drives the car with real input events.
var main: Node
var frame := 0
var out_dir := "/tmp/play"
var shots := {}

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	shots = {110: "menu", 240: "dialogue", 520: "countdown", 760: "launch", 1100: "race_a", 1500: "race_b", 2000: "race_c"}
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func _key(code: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)

func _process(_d: float) -> void:
	frame += 1
	if frame == 80: main.call("begin_story")
	if frame > 85 and main.get("dialogue_active") and frame % 5 == 0:
		main.call("advance_dialogue"); main.call("advance_dialogue")
	# hold throttle once the race starts
	if main.get("state") == 2 and frame > 600:
		_key(KEY_UP, true)
		if frame % 90 == 0: _key(KEY_SHIFT, true)
		if frame % 96 == 0: _key(KEY_SHIFT, false)
	if frame in shots:
		get_viewport().get_texture().get_image().save_png("%s/%s_%04d.png" % [out_dir, shots[frame], frame])
		var p = main.get("player")
		print("%-10s f=%4d state=%s speed=%5.1f lap=%s prog=%6.1f time=%.1f" % [
			shots[frame], frame, str(main.get("state")), float(p.speed) if p else -1.0,
			str(p.lap) if p else "-", float(p.prog) if p else -1.0, float(main.get("race_time"))])
	if frame > 2100: get_tree().quit()
