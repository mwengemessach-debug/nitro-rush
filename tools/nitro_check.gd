extends Node
var main: Node
var f := 0
var fired := false
var active_seen := false
var ring_seen := 0
var trail_seen := false
var fails: Array = []

func check(ok: bool, what: String) -> void:
	print(("  PASS  " if ok else "  FAIL  ") + what)
	if not ok:
		fails.append(what)

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)

func _process(_d: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 40:
		main.call("on_race_start")
		# skip the 3.2 s countdown: this is a test of the nitro, not of the clock
		main.set("state_t", 99.0)
	if int(main.get("state")) == 2 and not fired:
		fired = true
		var p: Variant = main.get("player")
		p.nitro = 1.0
		main.btn["NITRO"] = true
		print("  firing nitro at speed ", int(p.speed * 3.6), " km/h")
	if fired:
		var pn: Variant = main.get("player")
		if pn != null and float(pn.nitro) > 0.02 and bool(pn.nitro_active):
			active_seen = true
		var rings: Array = main.get("_nitro_rings")
		ring_seen = maxi(ring_seen, rings.size())
		var tr: Variant = main.get("_nitro_trail")
		if tr != null and is_instance_valid(tr) and (tr as Node3D).visible:
			trail_seen = true
	if f % 400 == 0:
		print("  [dbg] f=%d state=%s state_t=%.2f go=%.2f proc=%s paused=%s" % [f, str(main.get("state")), float(main.get("state_t")), float(main.get("go_timer")), str(main.is_processing()), str(main.get("paused"))])
	if f > 1200:
		check(ring_seen > 0, "nitro spawned a shockwave ring (%d at once)" % ring_seen)
		check(trail_seen, "nitro trail is visible while burning")
		check(active_seen, "nitro_active is set while the bottle is burning")
		print("NITRO CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
		get_tree().quit(1 if fails.size() > 0 else 0)
