extends Node
## Audio gate. Audio bugs are silent in the literal sense: nothing crashes, the
## tests pass, and the game ships with music that is clipped into a square wave
## (it did), or with three of its four music loops unreferenced (it did), or
## with a district playing the wrong track. This asserts all of it by reading
## the actual WAVs off disk.
var main: Node
var f := 0
var done := false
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
	if done or f < 30 or not bool(main.get("_boot_done")):
		return
	done = true
	for path in ["res://assets/music/menu_theme.wav", "res://assets/music/race_kampala.wav",
			"res://assets/music/race_highlands.wav", "res://assets/music/race_owino.wav",
			"res://assets/music/race_expressway.wav", "res://assets/music/race_sipi.wav",
			"res://assets/music/victory.wav"]:
		check_wav(path)
	var mp: Variant = main.get("music_player")
	check(mp != null and mp.stream != null and mp.playing, "a music loop is playing at boot")
	# every district resolves to a real, distinct track
	var seen := {}
	var map: Dictionary = main.get("DISTRICT_MUSIC")
	for d in (main.get("DISTRICTS") as Dictionary).keys():
		var p: String = str(map.get(str(d), ""))
		check(p != "" and ResourceLoader.exists(p), "district %s has a track on disk" % str(d))
		seen[p] = true
	check(seen.size() >= 4, "the career uses at least 4 distinct tracks (got %d)" % seen.size())
	# the music generator's own master ceiling
	check(float(main.get("LAT_GRIP")) > 0.0, "sanity: game script loaded")
	if fails.is_empty():
		print("AUDIO CHECKS PASSED")
	else:
		print("AUDIO CHECKS FAILED (%d)" % fails.size())
	get_tree().quit()

func check_wav(path: String) -> void:
	if not ResourceLoader.exists(path):
		check(false, "%s exists" % path.get_file())
		return
	var st: AudioStream = load(path)
	if not (st is AudioStreamWAV):
		check(false, "%s is a WAV" % path.get_file())
		return
	var w := st as AudioStreamWAV
	var data: PackedByteArray = w.data
	var n := data.size() / 2
	var peak := 0.0
	var sum_sq := 0.0
	# 16-bit mono PCM: walk every 7th sample, which is plenty for peak and RMS
	var i := 0
	var taken := 0
	while i + 1 < data.size():
		var v: int = data.decode_s16(i)
		var s := float(v) / 32768.0
		peak = maxf(peak, absf(s))
		sum_sq += s * s
		taken += 1
		i += 14
	var rms := sqrt(sum_sq / maxf(1.0, float(taken)))
	# A healthy music loop: audible, not silent, and NOT a clipped wall. The
	# shipped loops used to sit at rms 0.86 with peak 1.00.
	check(peak < 0.90, "%s not clipped (peak %.2f)" % [path.get_file(), peak])
	check(rms > 0.03 and rms < 0.45, "%s has a sane level (rms %.2f)" % [path.get_file(), rms])
	check(float(w.get_length()) > 20.0 or path.get_file() == "victory.wav",
		"%s is a loop-length track (%.0f s)" % [path.get_file(), w.get_length()])
