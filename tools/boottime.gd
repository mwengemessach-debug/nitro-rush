extends Node
## Boot timing: how long from scene tree ready to the menu being usable, and
## which stage pays. Cheap enough to run in a loop; the numbers matter because
## the target device is a cheap phone, not this machine.
var main: Node
var f := 0
var t0 := 0
func _ready() -> void:
	t0 = Time.get_ticks_msec()
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)
func _process(_d: float) -> void:
	f += 1
	if bool(main.get("_boot_done")):
		print("BOOT: ready in %d ms across %d frames" % [Time.get_ticks_msec() - t0, f])
		var log: Array = main.get("_boot_log")
		for line in log:
			print("BOOT:   ", line)
		get_tree().quit()
		return
	if f > 2000:
		print("BOOT: DID NOT FINISH in 2000 frames")
		get_tree().quit()
