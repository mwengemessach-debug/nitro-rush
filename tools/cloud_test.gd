extends Node
## Proves the cloud career survives a reinstall.
##   phase 1: write a career, push to Supabase, wait for the request
##   phase 2: delete the local save, boot again - progress returns from cloud
var main: Node
var phase := 1
var f := 0
var _armed := false
var _wait_until := 0
var _elapsed := 0.0

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--phase="):
			phase = int(s.split("=")[1])
	if phase == 2:
		print("=== PHASE 2: simulating a reinstall ===")
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://nitro_rush_career.json"))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	main.set("cam_override", true)

func _process(delta: float) -> void:
	f += 1
	_elapsed += delta
	if phase == 2:
		# network takes wall-clock time, so wait on seconds, not frames
		if _elapsed == 0.0:
			print("PHASE2 boot: chapter=%d money=%s" % [int(main.get("chapter_index")),
				main.call("format_money", int(main.call("money")))])
		var done: bool = main.cloud_status != "syncing" and _elapsed > 1.0
		if done or _elapsed > 25.0:
			print("PHASE2 after cloud pull: chapter=%d money=%s takedowns=%d upgrades=%s" % [
				int(main.get("chapter_index")),
				main.call("format_money", int(main.call("money"))),
				int(main.career.get("takedowns", 0)),
				str(main.career.get("upgrades", {}))])
			print("PHASE2 cloud_status=%s detail=%s" % [main.cloud_status, main.cloud_detail])
			print("PHASE2 hero car=", main.player.node.get_meta("car_name"))
			get_tree().quit()
		return
	# ---- phase 1
	if _wait_until > 0:
		if f > _wait_until or main.cloud_status == "synced" or main.cloud_status == "error":
			print("PHASE1 cloud_status=%s detail=%s" % [main.cloud_status, main.cloud_detail])
			get_tree().quit()
		return
	if not _armed and f > 30:
		_armed = true
		main.set("chapter_index", 4)
		main.career["money"] = 640000
		main.career["takedowns"] = 17
		main.career["drift_total"] = 9800
		main.career["upgrades"] = {"engine": 3, "tyres": 2, "nitro": 1, "weight": 2}
		main.call("save_career")
		print("PHASE1 player_id=", main.player_id)
		print("PHASE1 pushing chapter=4 money=%s" % main.call("format_money", 640000))
		_wait_until = f + 200
		return
	if f > 600:
		get_tree().quit()
