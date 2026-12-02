extends Node
## Boots the game exactly as the player does: cloud on, adaptive quality,
## menu -> tap -> story -> race. Logs every stage transition with wall time so
## a stall or a stuck stage is visible.
var main: Node
var f := 0
var t0 := 0
var last_stage := -99
var last_state := -99
var idle_frames := 0
var last_pos := Vector3.ZERO
var progressed := 0

func _ready() -> void:
	t0 = Time.get_ticks_msec()
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func now() -> int:
	return Time.get_ticks_msec() - t0

func _process(_d: float) -> void:
	f += 1
	var st: int = int(main.get("_boot_stage"))
	if st != last_stage:
		print("[BOOT] stage %d at %d ms" % [st, now()])
		last_stage = st
	var gs: int = int(main.get("state"))
	if gs != last_state:
		print("[BOOT] state %d at %d ms (boot_done=%s)" % [gs, now(), str(main.get("_boot_done"))])
		last_state = gs
	# drive it like a player
	if bool(main.get("dialogue_active")):
		if f % 3 == 0:
			main.call("advance_dialogue")
	elif gs == 0 and bool(main.get("_boot_done")) and f % 30 == 0:
		main.call("begin_story")
	var p: Variant = main.get("player")
	if p != null and gs == 2:
		progressed += 1
	if f > 200:
		var pp: Variant = main.get("player")
		if pp != null:
			var pos: Vector3 = pp.pos
			if pos.distance_to(last_pos) < 0.5:
				idle_frames += 1
			else:
				idle_frames = 0
			last_pos = pos
	if f % 120 == 0:
		print("[BOOT] t=%d ms f=%d state=%d boot=%s speed=%.1f idle=%d" % [
			now(), f, int(main.get("state")), str(main.get("_boot_done")),
			float(main.get("player").speed) if main.get("player") != null else -1.0, idle_frames])
	if f > 1500:
		print("[BOOT] END progressed_frames=%d" % progressed)
		get_tree().quit()
