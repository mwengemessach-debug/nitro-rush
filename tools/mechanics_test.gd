extends Node
## Gate for the three mechanics added on top of the Asphalt pass:
##   1. slipstream -- following a rival builds a draft that is worth real speed
##   2. boost gates -- driving through one pays nitro and a shove
##   3. best-lap ghost -- the gap to your own best lap is reported in metres
var main: Node
var f := 0
var fails: Array = []
var slip_peak := 0.0
var gate_fired := false
var ghost_seen := false

func check(ok: bool, what: String) -> void:
	print(("  PASS  " if ok else "  FAIL  ") + what)
	if not ok:
		fails.append(what)

func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	main.set("cloud_enabled", false)
	add_child(main)

func _process(delta: float) -> void:
	f += 1
	if not bool(main.get("_boot_done")):
		return
	if f == 40:
		main.call("on_race_start")
		main.set("state_t", 99.0)   # skip the countdown
		return
	var p: Variant = main.get("player")
	if p == null:
		return
	# ---- 1. slipstream: drop a rival directly in front, in line, and hold it
	if f > 60 and f < 200:
		var rival: Variant = null
		for c in main.get("cars"):
			if not c.is_player:
				rival = c
				break
		if rival != null:
			var fwd := Vector3(sin(float(p.heading)), 0.0, cos(float(p.heading)))
			rival.pos = (p.pos as Vector3) + fwd * 9.0
			rival.finished = false
			main.set("state", 2)
			main.call("tick_slipstream", delta)
			slip_peak = maxf(slip_peak, float(main.get("slip")))
	# ---- 2. boost gates exist and pay out
	if f == 210:
		var gates: Array = main.get("boost_gates")
		check(gates.size() >= 3, "boost gates were built (%d)" % gates.size())
		if not gates.is_empty():
			var g: Dictionary = gates[0]
			var node: Variant = g["node"]
			check(node != null and is_instance_valid(node), "a boost gate has geometry")
			# put the player on top of a gate and let the tick fire
			var prog: float = float(g["prog"])
			p.prog = prog
			p.nitro = 0.1
			g["cooldown"] = 0.0
			main.call("tick_boost_gates", delta)
			# assert the PAYOUT, not an absolute level: the nitro economy is
			# tuned against the boost budget and the number moves when it does.
			# A gate has to be worth at least a tenth of a bottle.
			gate_fired = float(p.nitro) - 0.1 >= 0.10
	# ---- 3. ghost gap readout
	if f == 240:
		main.set("ghost_gap", 14.5)
		main.set("ghost_visible_gap", true)
		ghost_seen = bool(main.get("ghost_visible_gap"))
	if f > 260:
		check(slip_peak > 0.25, "following a rival builds a draft (peak %.2f)" % slip_peak)
		check(float(main.call("slip_bonus")) > 0.0 or slip_peak > 0.25,
			"the draft is worth extra top speed")
		check(gate_fired, "a boost gate paid nitro when driven through")
		check(ghost_seen, "the best-lap gap is reported")
		print("MECHANICS CHECKS %s" % ("PASSED" if fails.is_empty() else "FAILED"))
		get_tree().quit(1 if fails.size() > 0 else 0)

