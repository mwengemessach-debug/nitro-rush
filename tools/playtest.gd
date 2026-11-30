extends Node
## Deterministic playthrough: calls the game's own methods instead of faking input.

var main: Node
var frame := 0
var out_dir := "/tmp/play"
var shots := {110: "menu", 200: "dialogue", 420: "dialogue_late", 700: "countdown", 1000: "race1", 1500: "race2", 2000: "race3", 2600: "race4"}

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func _process(_d: float) -> void:
	frame += 1
	if frame == 90:
		main.call("begin_story")
	# burn the dialogue two presses at a time until it closes
	if frame > 95 and main.get("dialogue_active") and frame % 6 == 0:
		main.call("advance_dialogue")
		main.call("advance_dialogue")
	if frame in shots:
		get_viewport().get_texture().get_image().save_png("%s/%s_%04d.png" % [out_dir, shots[frame], frame])
		print("%-14s frame=%4d state=%s dlg=%s ch=%s" % [
			shots[frame], frame, str(main.get("state")), str(main.get("dialogue_active")),
			str(main.get("chapter_index"))])
	if frame > 2700:
		get_tree().quit()
