extends Node3D
# ============================================================
#  NITRO RUSH - procedural arcade racer inspired by Asphalt Nitro
#  Track, cars, neon city, HUD and audio are all generated in code.
#  Godot 4.3, no external assets. Car forward = local +Z.
# ============================================================

const TOTAL_LAPS := 3
const RIVAL_COUNT := 4
const MAX_SPEED := 52.0        # m/s (~187 km/h)
const NITRO_SPEED := 78.0      # m/s (~280 km/h)
const ACCEL := 24.0
const TURN_RATE := 1.6
const DRIFT_TURN_RATE := 2.9
var ROAD_HALF := 10.0
const NITRO_DRAIN := 0.28
const DRIFT_FILL := 0.32
const SEG := 4.0
# --- feel pass (part p19). Cars now collide, walls cost speed, drifts pay.
const CAR_RADIUS := 2.35
const DRIFT_DECAY := 2.6        # score bleeds away once a drift ends badly
const DRIFT_MULT_GAIN := 4.20   # drift_score += speed * slip * this

enum GState { MENU, COUNTDOWN, RACE, FINISH, GARAGE }

var state: int = GState.MENU
var state_t := 0.0
var race_time := 0.0
var go_timer := 3.2
var paused := false
var finish_rank := 1
var menu_t := 0.0
var _car_slot := 0

var track_pts: Array[Vector3] = []
var track_tan: Array[Vector3] = []
var cum: Array[float] = []
var track_len := 0.0
var n_pts := 0

var cars: Array = []
var player: CarState = null

var btn := {}
var btn_rects := {}
var touch_map := {}

var cam: Camera3D = null
var painter: Control = null
var title_lbl: Label
var sub_lbl: Label
var hint_lbl: Label
var count_lbl: Label
var flash_lbl: Label
var result_lbl: Label
var paused_lbl: Label
var speed_lbl: Label
var lap_lbl: Label
var pos_lbl: Label
var time_lbl: Label
var puffs: Array = []
var audio_engine: AudioStreamPlayer = null
var audio_nitro: AudioStreamPlayer = null
var shake := 0.0
var flash_t := 0.0

class CarState extends RefCounted:
	var node: Node3D = null
	var pos: Vector3 = Vector3.ZERO
	var heading := 0.0
	var speed := 0.0
	var nitro := 0.35
	var drifting := false
	var drift_time := 0.0
	var lap := 0
	var seg := 0
	var prog := 0.0
	var prev_prog := 0.0
	var lap_start := 0.0
	var best_lap := -1.0
	var total_time := 0.0
	var finished := false
	var is_player := false
	var cname := "RIVAL"
	var rival_name := ""
	var lap_armed := false
	var ai_offset := 0.0
	var ai_speed := 46.0
	var color := Color(1.0, 0.2, 0.1)
	var flame_l: MeshInstance3D = null
	var flame_r: MeshInstance3D = null
	var smoke_t := 0.0
	# --- feel pass: contact, drift scoring, wall feedback
	var stun := 0.0
	var wall_t := 0.0
	var drift_score := 0.0
	var drift_dir := 0.0
	var drift_best := 0.0
	var boost_look := false
	# direction of travel, which lags behind heading while drifting
	var vel_heading := 0.0
	var slip := 0.0
	var into_wall := 0.0

class HUDPainter extends Control:
	var paint_cb: Callable = Callable()
	func _draw() -> void:
		if paint_cb.is_valid():
			paint_cb.call(self)

func _ready() -> void:
	randomize()
	process_mode = Node.PROCESS_MODE_ALWAYS
	# career first: chapter_index decides which hero car gets built below
	init_cloud()
	load_career()
	build_world()
	build_track()
	apply_road_texture()
	build_pickups()
	build_city()
	build_start_line()
	load_fleet()
	build_cars()
	build_audio()
	build_hud()
	build_story_audio()
	apply_district()
	layout_hud(get_viewport().get_visible_rect().size)
	# pull the cloud copy once the world exists, so a restore can rebuild cars
	cloud_pull()

func build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.02, 0.06)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.25, 0.28, 0.45)
	env.ambient_light_energy = 1.2
	env.glow_enabled = true
	env.glow_strength = 1.1
	env.glow_bloom = 0.05
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color(0.7, 0.75, 1.0)
	sun.light_energy = 0.5
	sun.rotation_degrees = Vector3(-55.0, 30.0, 0.0)
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(5000.0, 5000.0)
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.03, 0.035, 0.06)
	pm.material = gm
	ground.mesh = pm
	add_child(ground)
	cam = Camera3D.new()
	cam.fov = 68.0
	cam.current = true
	add_child(cam)

# ============================================================
#  Track generation (closed Catmull-Rom loop)
# ============================================================
func catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)

func right_of(i: int) -> Vector3:
	var t := track_tan[wrapi(i, 0, n_pts)]
	return Vector3(-t.z, 0.0, t.x).normalized()

## Each district has its own circuit personality: tight backstreet kinks for
## Katwe and Owino, long sweepers on the expressway, hairpins at Sipi.
const CIRCUITS := {
	"katwe":      [128.0, 168.0, 132.0, 176.0, 124.0, 158.0, 140.0, 182.0, 130.0, 164.0, 136.0, 172.0],
	"owino":      [104.0, 148.0, 112.0, 156.0, 108.0, 138.0, 118.0, 152.0, 110.0, 144.0, 114.0, 150.0],
	"expressway": [240.0, 205.0, 268.0, 198.0, 252.0, 210.0, 275.0, 200.0, 244.0, 265.0, 208.0, 255.0],
	"namboole":   [196.0, 200.0, 150.0, 205.0, 198.0, 148.0, 202.0, 196.0, 154.0, 204.0, 192.0, 199.0],
	"jinja":      [215.0, 175.0, 230.0, 168.0, 222.0, 172.0, 235.0, 178.0, 226.0, 170.0, 232.0, 176.0],
	"sipi":       [120.0, 196.0, 110.0, 188.0, 118.0, 192.0, 106.0, 200.0, 116.0, 190.0, 122.0, 194.0],
	"nakawa":     [150.0, 172.0, 138.0, 190.0, 152.0, 128.0, 168.0, 146.0, 162.0, 132.0, 182.0, 150.0],
}

func build_track() -> void:
	var _d := current_district()
	var _dw: float = float(_d["width"])
	ROAD_HALF = 10.0 * _dw
	var radii: Array = CIRCUITS.get(str(_d.get("id", "katwe")), CIRCUITS["katwe"])
	var n := radii.size()
	# elevation profile: two whole sine cycles so the loop closes seamlessly
	var elev: float = float(_d.get("elevation", 0.0))
	var lump := func(t: float) -> float:
		if elev <= 0.01:
			return 0.0
		return elev * (0.62 * sin(t * TAU * 2.0) + 0.38 * sin(t * TAU * 3.0 + 1.1))
	var ctrl: Array[Vector2] = []
	for i in n:
		var a := TAU * i / n
		ctrl.append(Vector2(cos(a), sin(a)) * radii[i])
	for i in n:
		var p0: Vector2 = ctrl[wrapi(i - 1, 0, n)]
		var p1: Vector2 = ctrl[i]
		var p2: Vector2 = ctrl[wrapi(i + 1, 0, n)]
		var p3: Vector2 = ctrl[wrapi(i + 2, 0, n)]
		var steps := int((p2 - p1).length() / SEG) + 1
		for s in steps:
			var v := catmull(p0, p1, p2, p3, float(s) / steps)
			track_pts.append(Vector3(v.x, 0.0, v.y))
	# stamp the elevation on after the footprint is built, using arc position
	var count := track_pts.size()
	for i in count:
		track_pts[i] = Vector3(track_pts[i].x, lump.call(float(i) / float(count)), track_pts[i].z)
	n_pts = track_pts.size()
	for i in n_pts:
		var a := track_pts[wrapi(i - 1, 0, n_pts)]
		var b := track_pts[wrapi(i + 1, 0, n_pts)]
		track_tan.append((b - a).normalized())
	cum.append(0.0)
	for i in range(1, n_pts):
		cum.append(cum[i - 1] + track_pts[i].distance_to(track_pts[i - 1]))
	track_len = cum[n_pts - 1] + track_pts[0].distance_to(track_pts[n_pts - 1])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var road_mat := StandardMaterial3D.new()
	road_mat.albedo_color = Color(0.12, 0.12, 0.15)
	road_mat.roughness = 0.7
	road_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(road_mat)
	for i in n_pts:
		var j := (i + 1) % n_pts
		var a2: Vector3 = track_pts[i]
		var b2: Vector3 = track_pts[j]
		var ri := right_of(i)
		var rj := right_of(j)
		st.set_normal(Vector3.UP)
		st.add_vertex(a2 - ri * ROAD_HALF)
		st.add_vertex(a2 + ri * ROAD_HALF)
		st.add_vertex(b2 + rj * ROAD_HALF)
		st.add_vertex(a2 - ri * ROAD_HALF)
		st.add_vertex(b2 + rj * ROAD_HALF)
		st.add_vertex(b2 - rj * ROAD_HALF)
	var road := MeshInstance3D.new()
	road.mesh = st.commit()
	road.name = "Road"
	add_child(road)
	var cyan := StandardMaterial3D.new()
	cyan.albedo_color = Color(0.1, 1.0, 1.0)
	cyan.emission_enabled = true
	cyan.emission = Color(0.1, 0.9, 1.0)
	cyan.emission_energy_multiplier = 2.0
	cyan.cull_mode = BaseMaterial3D.CULL_DISABLED
	build_strip(ROAD_HALF - 0.6, ROAD_HALF, 0.02, cyan, 1)
	var mag := StandardMaterial3D.new()
	mag.albedo_color = Color(1.0, 0.2, 0.8)
	mag.emission_enabled = true
	mag.emission = Color(1.0, 0.1, 0.7)
	mag.emission_energy_multiplier = 2.0
	mag.cull_mode = BaseMaterial3D.CULL_DISABLED
	build_strip(-ROAD_HALF, -(ROAD_HALF - 0.6), 0.02, mag, 1)
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.9, 0.9, 0.9)
	white.emission_enabled = true
	white.emission = Color(0.8, 0.8, 0.8)
	white.emission_energy_multiplier = 0.4
	white.cull_mode = BaseMaterial3D.CULL_DISABLED
	build_strip(-0.18, 0.18, 0.015, white, 3)

func build_strip(off_a: float, off_b: float, y: float, mat: StandardMaterial3D, step: int) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(mat)
	for i in range(0, n_pts, step):
		var j := (i + 1) % n_pts
		var ri := right_of(i)
		var rj := right_of(j)
		var a1: Vector3 = track_pts[i] + ri * off_a + Vector3(0, y, 0)
		var a2: Vector3 = track_pts[i] + ri * off_b + Vector3(0, y, 0)
		var b1: Vector3 = track_pts[j] + rj * off_b + Vector3(0, y, 0)
		var b2: Vector3 = track_pts[j] + rj * off_a + Vector3(0, y, 0)
		st.set_normal(Vector3.UP)
		st.add_vertex(a1)
		st.add_vertex(a2)
		st.add_vertex(b1)
		st.add_vertex(a1)
		st.add_vertex(b1)
		st.add_vertex(b2)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.name = "Strip"
	add_child(mi)

# ============================================================
#  Neon city (MultiMesh buildings)
# ============================================================
func build_city() -> void:
	var configs := [
		{ "count": 90, "dmin": 14.0, "dmax": 40.0, "hmin": 8.0, "hmax": 30.0, "col": Color(0.09, 0.10, 0.18) },
		{ "count": 60, "dmin": 40.0, "dmax": 80.0, "hmin": 10.0, "hmax": 45.0, "col": Color(0.12, 0.09, 0.19) },
		{ "count": 40, "dmin": 150.0, "dmax": 260.0, "hmin": 25.0, "hmax": 80.0, "col": Color(0.08, 0.08, 0.14) },
	]
	for cfg in configs:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = cfg["col"]
		var bx := BoxMesh.new()
		bx.size = Vector3.ONE
		bx.material = mat
		var count: int = cfg["count"]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.instance_count = count
		for i in count:
			var ti := randi() % n_pts
			var side := 1.0 if randf() < 0.5 else -1.0
			var d: float = randf_range(cfg["dmin"], cfg["dmax"])
			var h: float = randf_range(cfg["hmin"], cfg["hmax"])
			var w := randf_range(4.0, 10.0)
			var dep := randf_range(4.0, 10.0)
			var p: Vector3 = track_pts[ti] + right_of(ti) * side * (ROAD_HALF + d)
			mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(w, h, dep)), Vector3(p.x, h * 0.5, p.z)))
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		add_child(mi)

# ============================================================
#  Start gantry
# ============================================================
func build_start_line() -> void:
	var r := right_of(0)
	var p: Vector3 = track_pts[0]
	var yaw := atan2(-r.z, r.x)
	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(1.0, 9.0, 1.0)
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.1, 0.1, 0.12)
	post_mesh.material = pm
	for s in [-1.0, 1.0]:
		var mi := MeshInstance3D.new()
		mi.mesh = post_mesh
		mi.position = p + r * s * (ROAD_HALF + 0.8) + Vector3(0, 4.5, 0)
		add_child(mi)
	var beam := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(ROAD_HALF * 2.0 + 4.0, 1.0, 1.2)
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.9, 0.2, 0.5)
	bmat.emission_enabled = true
	bmat.emission = Color(1.0, 0.15, 0.6)
	bmat.emission_energy_multiplier = 2.0
	bm.material = bmat
	beam.mesh = bm
	beam.position = p + Vector3(0, 9.0, 0)
	beam.rotation.y = yaw
	add_child(beam)
	var strip := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(ROAD_HALF * 2.0, 0.04, 1.6)
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color(1, 1, 1)
	smat.emission_enabled = true
	smat.emission = Color(1, 1, 1)
	smat.emission_energy_multiplier = 0.8
	sm.material = smat
	strip.mesh = sm
	strip.position = p + Vector3(0, 0.03, 0)
	strip.rotation.y = yaw
	add_child(strip)

# ============================================================
#  Car builder (forward = +Z: headlights +Z, tail/flames -Z)
# ============================================================
const CAR_COLORS := [
	Color(0.95, 0.15, 0.2),
	Color(0.2, 0.6, 1.0),
	Color(1.0, 0.75, 0.1),
	Color(0.3, 0.95, 0.4),
	Color(0.8, 0.25, 0.9),
]

func make_box_car(color: Color) -> Node3D:
	var root := Node3D.new()
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = color
	body_mat.metallic = 0.6
	body_mat.roughness = 0.35
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.9, 0.55, 4.2)
	bm.material = body_mat
	body.mesh = bm
	body.position = Vector3(0, 0.55, 0)
	root.add_child(body)
	var cabin := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(1.5, 0.45, 1.8)
	var cm_mat := StandardMaterial3D.new()
	cm_mat.albedo_color = Color(0.05, 0.07, 0.12)
	cm_mat.metallic = 0.8
	cm_mat.roughness = 0.2
	cm.material = cm_mat
	cabin.mesh = cm
	cabin.position = Vector3(0, 0.95, 0.2)
	root.add_child(cabin)
	var sp := MeshInstance3D.new()
	var spm := BoxMesh.new()
	spm.size = Vector3(1.8, 0.1, 0.45)
	spm.material = body_mat
	sp.mesh = spm
	sp.position = Vector3(0, 1.0, 2.0)
	root.add_child(sp)
	var sp_post := MeshInstance3D.new()
	var sp_pm := BoxMesh.new()
	sp_pm.size = Vector3(1.4, 0.3, 0.12)
	var sp_pmat := StandardMaterial3D.new()
	sp_pmat.albedo_color = Color(0.1, 0.1, 0.1)
	sp_pmat.roughness = 0.5
	sp_pm.material = sp_pmat
	sp_post.mesh = sp_pm
	sp_post.position = Vector3(0, 0.85, 2.0)
	root.add_child(sp_post)
	var light_mat := StandardMaterial3D.new()
	light_mat.albedo_color = Color(1.0, 0.95, 0.8)
	light_mat.emission_enabled = true
	light_mat.emission = Color(1.0, 0.95, 0.75)
	light_mat.emission_energy_multiplier = 1.5
	for sx in [-0.6, 0.6]:
		var hl := MeshInstance3D.new()
		var hm := BoxMesh.new()
		hm.size = Vector3(0.35, 0.12, 0.08)
		hm.material = light_mat
		hl.mesh = hm
		hl.position = Vector3(sx, 0.6, 2.12)
		root.add_child(hl)
	var tail_mat := StandardMaterial3D.new()
	tail_mat.albedo_color = Color(1, 0.1, 0.05)
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1.0, 0.05, 0.0)
	tail_mat.emission_energy_multiplier = 1.8
	for sx in [-0.6, 0.2, 0.6]:
		var tl := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(0.3, 0.1, 0.08)
		tm.material = tail_mat
		tl.mesh = tm
		tl.position = Vector3(sx, 0.65, -2.12)
		root.add_child(tl)
	var wheel_mesh := CylinderMesh.new()
	wheel_mesh.top_radius = 0.38
	wheel_mesh.bottom_radius = 0.38
	wheel_mesh.height = 0.3
	var wheel_mat := StandardMaterial3D.new()
	wheel_mat.albedo_color = Color(0.06, 0.06, 0.06)
	wheel_mat.roughness = 0.9
	wheel_mesh.material = wheel_mat
	for i in 4:
		var w := MeshInstance3D.new()
		w.mesh = wheel_mesh
		var fx := -0.95 if i % 2 == 0 else 0.95
		var fz := 1.4 if i < 2 else -1.4
		w.position = Vector3(fx, 0.38, fz)
		w.rotation_degrees.z = 90.0
		root.add_child(w)
		if i < 2:
			w.set_meta("front", true)
	var flame_mat := StandardMaterial3D.new()
	flame_mat.albedo_color = Color(0.4, 0.8, 1.0)
	flame_mat.emission_enabled = true
	flame_mat.emission = Color(0.3, 0.7, 1.0)
	flame_mat.emission_energy_multiplier = 3.0
	for sx in [-0.5, 0.5]:
		var fl := MeshInstance3D.new()
		var fm := CylinderMesh.new()
		fm.top_radius = 0.1
		fm.bottom_radius = 0.22
		fm.height = 1.4
		fm.material = flame_mat
		fl.mesh = fm
		fl.rotation_degrees.x = 90.0
		fl.position = Vector3(sx, 0.4, -2.9)
		fl.visible = false
		root.add_child(fl)
		var key := "flame_l" if sx < 0 else "flame_r"
		root.set_meta(key, fl)
	return root

func build_cars() -> void:
	for c in cars:
		if is_instance_valid(c.node):
			c.node.queue_free()
	cars.clear()
	for k in RIVAL_COUNT + 1:
		var cs := CarState.new()
		cs.is_player = (k == 0)
		cs.color = CAR_COLORS[k % CAR_COLORS.size()]
		cs.cname = "YOU" if cs.is_player else RIVAL_NAMES[(k - 1) % RIVAL_NAMES.size()]
		cs.node = make_car(cs.color)
		add_child(cs.node)
		cs.flame_l = cs.node.get_meta("flame_l")
		cs.flame_r = cs.node.get_meta("flame_r")
		var row := k / 2
		var col := k % 2
		var back := float(row) * 7.0 + 3.0
		var idx := index_at_distance(track_len - back)
		var lat := (0.5 if col == 0 else -0.5) * 5.0
		cs.pos = track_pts[idx] + right_of(idx) * lat
		cs.heading = atan2(track_tan[idx].x, track_tan[idx].z)
		cs.vel_heading = cs.heading
		cs.seg = idx
		cs.lap = 0
		cs.prog = fposmod(cum[idx] - track_len, track_len)
		cs.prev_prog = cs.prog
		# difficulty curve: later chapters get faster rivals
		var chapter_push: float = 0.88 + float(chapter_index) * 0.017
		cs.ai_speed = randf_range(0.94, 1.04) * MAX_SPEED * chapter_push
		cs.ai_offset = randf_range(-ROAD_HALF * 0.55, ROAD_HALF * 0.55)
		cars.append(cs)
		if cs.is_player:
			player = cs
	update_all_visuals()

func index_at_distance(d: float) -> int:
	var d2 := fposmod(d, track_len)
	var lo := 0
	var hi := n_pts - 1
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if cum[mid] <= d2:
			lo = mid
		else:
			hi = mid - 1
	return lo

func point_at_distance(d: float) -> Vector3:
	return track_pts[index_at_distance(d)]

# ============================================================
#  Audio: procedural engine hum + nitro whoosh
# ============================================================
func build_audio() -> void:
	var sr := 22050
	var n := sr * 2
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		var t := float(i) / sr
		var ph := fmod(t * 65.0, 1.0)
		var v := int(clamp((1.0 - ph) * 0.35 + sin(TAU * ph * 2.0) * 0.12, -1.0, 1.0) * 20000)
		bytes.encode_s16(i * 2, v)
		bytes.encode_s16(i * 2 + 1, v)
	var eng := AudioStreamWAV.new()
	eng.format = AudioStreamWAV.FORMAT_16_BITS
	eng.mix_rate = sr
	eng.stereo = true
	eng.data = bytes
	audio_engine = AudioStreamPlayer.new()
	audio_engine.stream = eng
	audio_engine.volume_db = -30.0
	add_child(audio_engine)
	audio_engine.play()

	var n2 := int(sr * 1.2)
	var b2 := PackedByteArray()
	b2.resize(n2 * 2)
	var lp := 0.0
	for i in n2:
		var t := float(i) / sr
		var xw := randf_range(-1.0, 1.0)
		lp += (xw - lp) * 0.18
		var env: float = clamp(1.0 - t / 1.2, 0.0, 1.0)
		var v := int(lp * env * 16000)
		b2.encode_s16(i * 2, v)
		b2.encode_s16(i * 2 + 1, v)
	var whoosh := AudioStreamWAV.new()
	whoosh.format = AudioStreamWAV.FORMAT_16_BITS
	whoosh.mix_rate = sr
	whoosh.stereo = true
	whoosh.data = b2
	audio_nitro = AudioStreamPlayer.new()
	audio_nitro.stream = whoosh
	audio_nitro.volume_db = -8.0
	add_child(audio_nitro)

# ============================================================
#  HUD labels
# ============================================================
func make_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	l.add_theme_constant_override("outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func build_hud() -> void:
	painter = HUDPainter.new()
	painter.set_anchors_preset(Control.PRESET_FULL_RECT)
	painter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	painter.paint_cb = Callable(self, "hud_paint")
	add_child(painter)

	title_lbl = make_label("NITRO RUSH", 74, Color(1.0, 0.78, 0.16))
	title_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title_lbl.position.y = 140
	add_child(title_lbl)
	sub_lbl = make_label("K A M P A L A", 30, Color(0.25, 0.95, 0.72))
	sub_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	sub_lbl.position.y = 220
	add_child(sub_lbl)
	hint_lbl = make_label("The fastest way out of Katwe is sideways", 22, Color(1, 1, 1, 0.80))
	hint_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	hint_lbl.position.y = 330
	add_child(hint_lbl)
	count_lbl = make_label("", 120, Color(1, 1, 1))
	count_lbl.set_anchors_preset(Control.PRESET_CENTER)
	count_lbl.visible = false
	add_child(count_lbl)
	flash_lbl = make_label("", 34, Color(0.4, 1.0, 1.0))
	flash_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	flash_lbl.position.y = 380
	flash_lbl.visible = false
	add_child(flash_lbl)
	result_lbl = make_label("", 40, Color(1, 1, 1))
	result_lbl.set_anchors_preset(Control.PRESET_CENTER)
	result_lbl.visible = false
	add_child(result_lbl)
	paused_lbl = make_label("PAUSED — ESC to resume", 34, Color(1, 1, 1))
	paused_lbl.set_anchors_preset(Control.PRESET_CENTER)
	paused_lbl.visible = false
	add_child(paused_lbl)
	speed_lbl = make_label("", 30, Color(1, 1, 1))
	speed_lbl.position = Vector2(1120, 640)
	add_child(speed_lbl)
	lap_lbl = make_label("", 22, Color(1, 1, 1, 0.9))
	lap_lbl.position = Vector2(30, 660)
	add_child(lap_lbl)
	pos_lbl = make_label("", 24, Color(1, 0.85, 0.3))
	pos_lbl.position = Vector2(30, 20)
	add_child(pos_lbl)
	time_lbl = make_label("", 22, Color(1, 1, 1, 0.9))
	time_lbl.position = Vector2(1020, 20)
	add_child(time_lbl)

func hud_paint(c: Control) -> void:
	if state == GState.GARAGE:
		draw_garage(c)
		return
	draw_story_banner(c, get_process_delta_time())
	draw_dialogue(c)
	if state == GState.RACE or state == GState.COUNTDOWN or state == GState.FINISH:
		draw_speed_lines(c)
		draw_minimap(c)
		if state == GState.RACE:
			draw_progress(c)
		draw_touch_buttons(c)
		if player != null:
			draw_nitro_meter(c, player)
			draw_tacho(c, player)
			draw_drift_readout(c)
			draw_drift_chain(c)
			draw_boost_vignette(c)
		draw_money_pop(c)

func layout_buttons(vp: Vector2) -> void:
	var s := vp.y / 720.0
	btn_rects["NITRO"] = Rect2(vp.x - 190.0 * s, vp.y - 180.0 * s, 150.0 * s, 150.0 * s)
	btn_rects["DRIFT"] = Rect2(vp.x - 360.0 * s, vp.y - 160.0 * s, 130.0 * s, 130.0 * s)
	btn_rects["BRAKE"] = Rect2(vp.x - 360.0 * s, vp.y - 300.0 * s, 130.0 * s, 100.0 * s)
	btn_rects["<"] = Rect2(30.0 * s, vp.y - 150.0 * s, 130.0 * s, 130.0 * s)
	btn_rects[">"] = Rect2(180.0 * s, vp.y - 150.0 * s, 130.0 * s, 130.0 * s)

func draw_touch_buttons(c: Control) -> void:
	if not DisplayServer.is_touchscreen_available():
		return
	var vp := c.get_viewport_rect().size
	layout_buttons(vp)
	var s := vp.y / 720.0
	for key in btn_rects:
		var r: Rect2 = btn_rects[key]
		var held: bool = btn.get(key, false)
		var col := Color(0.3, 0.9, 1.0, 0.22)
		if held:
			col = Color(1.0, 0.3, 0.5, 0.55)
		c.draw_rect(r, col)
		c.draw_rect(r, Color(1, 1, 1, 0.5), false, 2.0)
		c.draw_string(ThemeDB.fallback_font, r.position + Vector2(12.0 * s, r.size.y * 0.5 + 10.0 * s), str(key), HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 24.0 * s, int(24.0 * s), Color(1, 1, 1, 0.9))

func draw_nitro_meter(c: Control, p: CarState) -> void:
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var w := 400.0 * s
	var r := Rect2(vp.x * 0.5 - w * 0.5, vp.y - 80.0 * s, w, 34.0 * s)
	c.draw_rect(r.grow(3.0 * s), Color(0, 0, 0, 0.5))
	var fill := Rect2(r.position, Vector2(r.size.x * clamp(p.nitro, 0.0, 1.0), r.size.y))
	var col := Color(0.2, 0.8, 1.0)
	if p.nitro >= 0.999:
		col = Color(1.0, 0.5, 0.1)
	c.draw_rect(fill, col)
	c.draw_rect(r, Color(1, 1, 1, 0.8), false, 2.0)
	c.draw_string(ThemeDB.fallback_font, r.position + Vector2(10.0 * s, 24.0 * s), "NITRO", HORIZONTAL_ALIGNMENT_LEFT, -1, int(18.0 * s), Color(1, 1, 1, 0.9))

# ============================================================
#  Input
# ============================================================
func _input(event: InputEvent) -> void:
	# dialogue takes priority over every other input
	if dialogue_active:
		var tapped := false
		if event is InputEventKey and event.pressed and not event.echo:
			tapped = true
		elif event is InputEventMouseButton and event.pressed:
			tapped = true
		elif event is InputEventScreenTouch and event.pressed:
			tapped = true
		if tapped:
			advance_dialogue()
			get_viewport().set_input_as_handled()
			return
	if state == GState.GARAGE:
		if event is InputEventKey and event.pressed and not event.echo:
			garage_key(event.keycode)
		elif (event is InputEventMouseButton or event is InputEventScreenTouch) and event.pressed:
			garage_click(event.position)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				if state == GState.RACE or state == GState.COUNTDOWN:
					paused = not paused
					paused_lbl.visible = paused
					get_tree().paused = paused
			KEY_SPACE:
				if state == GState.MENU:
					begin_story()
				elif state == GState.FINISH:
					restart()
			KEY_ENTER, KEY_R:
				if state == GState.FINISH:
					restart()
	if event is InputEventMouseButton and event.pressed:
		if state == GState.MENU:
			begin_story()
		elif state == GState.FINISH:
			restart()
	if event is InputEventScreenTouch:
		if state == GState.MENU:
			begin_story()
		elif state == GState.FINISH:
			restart()
		else:
			handle_touch(event.index, event.pressed, event.position)
	if event is InputEventScreenDrag:
		handle_touch(event.index, true, event.position)

func handle_touch(index: int, pressed: bool, pos: Vector2) -> void:
	layout_buttons(get_viewport().get_visible_rect().size)
	if pressed:
		var hit := ""
		for key in btn_rects:
			if btn_rects[key].has_point(pos):
				hit = key
				break
		if hit != "":
			touch_map[index] = hit
			btn[hit] = true
	else:
		var key = touch_map.get(index, null)
		if key != null:
			btn[key] = false
			touch_map.erase(index)

func steer_input() -> float:
	var s := 0.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		s -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		s += 1.0
	if btn.get("<", false):
		s -= 1.0
	if btn.get(">", false):
		s += 1.0
	return clamp(s, -1.0, 1.0)

func drift_held() -> bool:
	return Input.is_key_pressed(KEY_SHIFT) or btn.get("DRIFT", false)

func nitro_held() -> bool:
	return Input.is_key_pressed(KEY_SPACE) or btn.get("NITRO", false)

func brake_held() -> bool:
	return Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) or btn.get("BRAKE", false)

# ============================================================
#  Race flow
# ============================================================
func begin_story() -> void:
	on_race_start()

func start_race() -> void:
	state = GState.COUNTDOWN
	state_t = 0.0
	race_time = 0.0
	count_lbl.visible = true
	count_lbl.modulate = Color(1, 1, 1)
	title_lbl.visible = false
	sub_lbl.visible = false
	hint_lbl.visible = false
	result_lbl.visible = false
	for c in cars:
		c.lap_armed = false
		c.lap_start = 0.0
		c.speed = 0.0
		c.nitro = 0.3
		c.drifting = false
		c.drift_time = 0.0
		c.finished = false
		c.lap = 0

func flash(txt: String, t: float) -> void:
	flash_lbl.text = txt
	flash_lbl.visible = true
	flash_lbl.modulate.a = 1.0
	flash_t = t

func restart() -> void:
	get_tree().paused = false
	paused = false
	paused_lbl.visible = false
	result_lbl.visible = false
	build_cars()
	race_time = 0.0
	state = GState.MENU
	title_lbl.visible = true
	sub_lbl.visible = true
	hint_lbl.visible = true
	count_lbl.visible = false

# ============================================================
#  Simulation
# ============================================================
func _process(delta: float) -> void:
	if paused:
		return
	tick_dialogue(delta)
	tick_story_audio(delta)
	tick_money(delta)
	hud_check_resize()
	if dialogue_active:
		menu_t += delta
		if state == GState.MENU:
			orbit_camera_menu(delta)
		update_hud()
		painter.queue_redraw()
		return
	menu_t += delta
	if state == GState.MENU or state == GState.GARAGE:
		orbit_camera_menu(delta)
	elif state == GState.COUNTDOWN:
		state_t += delta
		update_countdown()
		for c in cars:
			update_visuals(c)
		follow_camera(delta, true)
	elif state == GState.RACE:
		race_time += delta
		for c in cars:
			if c.is_player:
				step_player(c, delta)
			else:
				step_ai(c, delta)
		resolve_contacts(delta)
		update_drift_chain(player, delta)
		update_pickups(delta)
		for c in cars:
			update_visuals(c)
		follow_camera(delta, false)
		check_finish_order()
		step_puffs(delta)
	elif state == GState.FINISH:
		state_t += delta
		for c in cars:
			if not c.finished:
				step_ai(c, delta)
		resolve_contacts(delta)
		for c in cars:
			update_visuals(c)
		follow_camera(delta, false)
		step_puffs(delta)
	if flash_t > 0.0:
		flash_t -= delta
		flash_lbl.modulate.a = clamp(flash_t, 0.0, 1.0)
		if flash_t <= 0.0:
			flash_lbl.visible = false
	if audio_engine != null and player != null:
		var vol: float = -30.0 + 16.0 * clampf(player.speed / MAX_SPEED, 0.0, 1.4)
		audio_engine.volume_db = lerpf(audio_engine.volume_db, vol, delta * 4.0)
	if shake > 0.0:
		shake = max(0.0, shake - delta * 2.5)
	update_hud()
	painter.queue_redraw()

func update_countdown() -> void:
	var rem := go_timer - state_t
	var shown := ""
	if rem > 2.4:
		shown = "3"
	elif rem > 1.2:
		shown = "2"
	elif rem > 0.4:
		shown = "1"
	else:
		shown = "GO!"
		count_lbl.modulate = Color(0.3, 1.0, 0.4)
	if count_lbl.text != shown:
		if shown == "GO!":
			play_action("res://assets/sfx/countdown_go.wav", -5.0)
		else:
			play_action("res://assets/sfx/countdown_beep.wav", -9.0)
	count_lbl.text = shown
	if state_t >= go_timer:
		state = GState.RACE
		race_time = 0.0
		count_lbl.visible = false
		count_lbl.text = ""
		for c in cars:
			c.lap_start = 0.0

func step_player(p: CarState, delta: float) -> void:
	if p.finished:
		step_coast(p, delta)
		return
	if p.stun > 0.0:
		# recovering from a takedown: no steering authority
		p.speed = move_toward(p.speed, MAX_SPEED * 0.35, 26.0 * delta)
		advance(p, delta, false)
		p.flame_l.visible = false
		p.flame_r.visible = false
		return
	var steer := steer_input()
	var boosting := false
	if nitro_held() and p.nitro > 0.0:
		boosting = true
		if p.nitro > 0.0:
			p.nitro = max(0.0, p.nitro - NITRO_DRAIN * nitro_drain_mul() * delta)
		if not audio_nitro.playing:
			audio_nitro.play()
	var want_drift := drift_held() and absf(steer) > 0.1 and p.speed > 14.0
	if want_drift and not p.drifting:
		p.drifting = true
		p.drift_time = 0.0
		p.drift_dir = signf(steer)
		p.drift_score = 0.0
		play_action("res://assets/sfx/tire_skid_loop.wav", -16.0, 1.0)
	if p.drifting:
		if drift_held() and p.speed > 10.0:
			p.drift_time += delta
			p.nitro = min(1.0, p.nitro + DRIFT_FILL * nitro_fill_mul() * delta)
			# score grows with speed and with how sideways the car actually is
			p.drift_score += p.speed * clampf(p.slip * 1.6, 0.05, 1.4) * DRIFT_MULT_GAIN * delta
		else:
			p.drifting = false
			if p.drift_time > 0.55:
				var tier := drift_tier(p.drift_score)
				# a committed drift is the fast line out of a corner, not a penalty
				p.speed = min(p.speed + 7.0 + 4.0 * float(tier), nitro_speed_of())
				bank_drift(p)
			else:
				p.drift_score = 0.0
			p.drift_time = 0.0
	if not p.drifting and p.drift_score > 0.0:
		p.drift_score = maxf(0.0, p.drift_score - DRIFT_DECAY * delta)
	var target := top_speed()
	if boosting:
		target = nitro_speed_of()
		shake = max(shake, 0.25)
	if brake_held():
		p.speed = max(0.0, p.speed - 30.0 * delta)
	else:
		p.speed = move_toward(p.speed, target, ACCEL * accel_mul() * delta * (1.6 if boosting else 1.0))
	if p.drifting:
		p.speed = min(p.speed, top_speed() * 0.96)
	var rate := DRIFT_TURN_RATE if p.drifting else TURN_RATE
	rate *= turn_mul()
	rate *= clamp(p.speed / 12.0, 0.35, 1.0)
	p.heading += steer * rate * delta
	advance(p, delta, boosting)
	p.flame_l.visible = boosting
	p.flame_r.visible = boosting


func step_coast(p: CarState, delta: float) -> void:
	p.speed = move_toward(p.speed, MAX_SPEED * 0.5, ACCEL * delta)
	advance(p, delta, false)
	p.flame_l.visible = false
	p.flame_r.visible = false

## Shortest signed angle from b to a, wrapped into [-PI, PI].
func angle_diff(a: float, b: float) -> float:
	return wrapf(a - b, -PI, PI)


func step_ai(c: CarState, delta: float) -> void:
	if c.stun > 0.0:
		c.speed = move_toward(c.speed, MAX_SPEED * 0.3, 30.0 * delta)
		advance(c, delta, false)
		return
	# ---- pace: rubber band, but gentler than before so wins feel earned
	var gap: float = player.prog - c.prog
	var bias: float = clampf(gap / 90.0, -0.10, 0.16)
	var target: float = c.ai_speed * (1.0 + bias)
	# ---- nitro: rivals burn it out of corners like a real racer
	if c.nitro > 0.45 and absf(angle_bend(c.prog, 70.0)) < 0.30 and c.speed > target * 0.9:
		c.nitro = maxf(0.0, c.nitro - NITRO_DRAIN * 0.8 * delta)
		target *= 1.22
		c.boost_look = true
	else:
		c.boost_look = false
		c.nitro = minf(1.0, c.nitro + 0.05 * delta)
	c.speed = move_toward(c.speed, target, (16.0 if c.boost_look else 20.0) * delta)
	# ---- steering: aim down the road, on a personal line
	var look_d: float = clamp(c.speed * 0.55, 8.0, 70.0)
	var aim := c.prog + look_d
	var pt := point_at_distance(aim)
	var idx := index_at_distance(aim)
	var want_offset := c.ai_offset
	# ---- avoidance: swerve around whoever is in front
	for other: CarState in cars:
		if other == c:
			continue
		var ahead: float = wrapf(other.prog - c.prog, -track_len * 0.5, track_len * 0.5)
		if ahead > 1.0 and ahead < 14.0 + c.speed * 0.25:
			var lat_gap: float = other.pos.distance_to(point_at_distance(other.prog))
			if absf(other.ai_offset - c.ai_offset) < 3.4 or lat_gap < 3.0:
				var side := 1.0 if c.ai_offset >= other.ai_offset else -1.0
				want_offset = clampf(other.ai_offset + side * 4.2, -ROAD_HALF * 0.62, ROAD_HALF * 0.62)
				break
	c.ai_offset = lerpf(c.ai_offset, want_offset, delta * 1.8)
	pt += right_of(idx) * c.ai_offset
	var want := atan2(pt.x - c.pos.x, pt.z - c.pos.z)
	var diff: float = angle_diff(want, c.heading)
	c.heading += clampf(diff, -2.4 * delta, 2.4 * delta)
	advance(c, delta, c.boost_look)
	if c.is_player == false:
		c.flame_l.visible = c.boost_look
		c.flame_r.visible = c.boost_look


## Signed curvature of the track between now and `ahead` metres: a cheap way
## for the AI to know a corner is coming without a full racing-line solver.
func angle_bend(from: float, ahead: float) -> float:
	var t0: Vector3 = track_tan[index_at_distance(from)]
	var t1: Vector3 = track_tan[index_at_distance(from + ahead)]
	return angle_diff(atan2(t1.x, t1.z), atan2(t0.x, t0.z))


func advance(c: CarState, delta: float, boosting: bool) -> void:
	# ---- grip model: the car travels where its momentum points, and its
	#      momentum only slowly follows where the nose points. While drifting
	#      the nose runs ahead of the velocity, which is what a drift *is*.
	if c.drifting:
		c.vel_heading += angle_diff(c.heading, c.vel_heading) * clampf(2.6 * delta, 0.0, 1.0)
	else:
		c.vel_heading = lerp_angle(c.vel_heading, c.heading, clampf(10.0 * delta, 0.0, 1.0))
	c.slip = absf(angle_diff(c.heading, c.vel_heading))
	var dir := Vector3(sin(c.vel_heading), 0.0, cos(c.vel_heading))
	c.pos += dir * c.speed * delta
	c.into_wall = 0.0
	var idx := index_at_distance(c.prog + c.speed * delta)
	var cl := point_at_distance(c.prog + c.speed * delta)
	var r := Vector3(-track_tan[idx].z, 0.0, track_tan[idx].x)
	var lat := (c.pos - cl).dot(r)
	c.pos.y = lerpf(c.pos.y, cl.y, clampf(12.0 * delta, 0.0, 1.0))
	if absf(lat) > ROAD_HALF - 1.2:
		c.pos = cl + r * signf(lat) * (ROAD_HALF - 1.2)
		# grazing the barrier barely costs you; a square-on hit hurts
		c.into_wall = absf(dir.dot(r))
		wall_hit(c, delta * (0.15 + c.into_wall * 1.6))
		if c.drifting:
			c.drifting = false
			c.drift_score = 0.0
			c.drift_time = 0.0
	c.seg = idx
	c.prev_prog = c.prog
	c.prog = fposmod(c.prog + c.speed * delta, track_len)
	if c.prev_prog > track_len * 0.75 and c.prog < track_len * 0.25:
		# The grid sits behind the start line, so the first crossing only
		# *starts* the race. Without this every car was handed a free lap.
		if not c.lap_armed:
			c.lap_armed = true
		else:
			on_lap(c)
	if boosting and c.is_player:
		c.smoke_t -= delta
		if c.smoke_t <= 0.0:
			c.smoke_t = 0.05
			spawn_puff(c.pos)

func on_lap(c: CarState) -> void:
	c.lap += 1
	if c.lap >= TOTAL_LAPS and not c.finished:
		c.finished = true
		c.total_time = race_time
		if c.is_player:
			finish_player()
	elif c.is_player and not c.finished:
		var lt := race_time - c.lap_start
		if c.best_lap < 0.0 or lt < c.best_lap:
			c.best_lap = lt
		c.lap_start = race_time
		flash("LAP %d / %d" % [c.lap + 1, TOTAL_LAPS], 1.0)

func check_finish_order() -> void:
	var order := cars.duplicate()
	order.sort_custom(func(a, b):
		if a.lap != b.lap:
			return a.lap > b.lap
		return a.prog > b.prog)
	for i in order.size():
		if order[i].is_player:
			finish_rank = i + 1
			break

func finish_player() -> void:
	state = GState.FINISH
	play_action("res://assets/sfx/reward.wav", -5.0)
	after_finish(finish_rank == 1)
	state_t = 0.0
	var names := ["1st", "2nd", "3rd", "4th", "5th"]
	var txt := "%s PLACE!" % names[clamp(finish_rank - 1, 0, 4)]
	if player.best_lap >= 0.0:
		txt += "\nBest lap: %.2fs" % player.best_lap
	txt += "\nTotal: %.2fs" % player.total_time
	txt += "\n\nPress SPACE or tap to race again"
	result_lbl.text = txt
	result_lbl.visible = true
	count_lbl.visible = false

# ============================================================
#  Camera
# ============================================================
func orbit_camera_menu(delta: float) -> void:
	if cam_override:
		return
	var a := menu_t * 0.15
	var c0 := track_pts[0]
	cam.position = Vector3(c0.x + cos(a) * 70.0, 34.0, c0.z + sin(a) * 70.0)
	cam.look_at(c0, Vector3.UP)

func follow_camera(delta: float, fixed: bool) -> void:
	if cam_override:
		return
	if player == null:
		return
	var target_fov: float = 68.0 + clampf(player.speed / MAX_SPEED, 0.0, 1.5) * 12.0
	if nitro_held() and player.nitro > 0.0:
		target_fov += 15.0
	cam.fov = lerpf(cam.fov, target_fov, delta * 5.0)
	# closer and lower than the base game: the car fills more of the frame and
	# the road rushes at you, which is most of what "fast" feels like
	var back := 10.0 if fixed else camera_distance()
	var lift := 3.9 if fixed else 3.05
	var dir := Vector3(sin(player.vel_heading), 0.0, cos(player.vel_heading))
	var want := player.pos + dir * -back + Vector3(0, lift, 0)
	cam.position = cam.position.lerp(want, clamp(delta * 8.5, 0.0, 1.0))
	# look down the road the car is actually travelling, not where its nose points
	var look := player.pos + dir * 11.0 + Vector3(0, 1.35, 0)
	if shake > 0.01:
		look += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * shake * 0.8
		cam.position += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * shake * 0.4
	cam.look_at(look, Vector3.UP)

# ============================================================
#  Per-car visuals + smoke puffs
# ============================================================
func update_visuals(c: CarState) -> void:
	if c.node == null or not is_instance_valid(c.node):
		return
	c.node.position = c.pos
	# the body points where the nose points, which during a drift is
	# deliberately not where the car is travelling
	c.node.rotation.y = c.heading
	var steer_vis := 0.0
	if c.is_player and state == GState.RACE:
		steer_vis = steer_input()
	if c.drifting and c.speed > 8.0:
		# smoke off the rear tyres while sliding
		c.smoke_t -= get_process_delta_time()
		if c.smoke_t <= 0.0:
			c.smoke_t = 0.05
			var back := Vector3(sin(c.heading), 0.0, cos(c.heading)) * -1.3
			var side := Vector3(cos(c.heading), 0.0, -sin(c.heading)) * 0.85
			spawn_smoke(c.pos + back + side)
			spawn_smoke(c.pos + back - side)
	for ch in c.node.get_children():
		if ch is MeshInstance3D and ch.has_meta("front"):
			ch.rotation.y = lerpf(ch.rotation.y, steer_vis * 0.45, 0.3)

func update_all_visuals() -> void:
	for c in cars:
		update_visuals(c)

func spawn_puff(pos: Vector3) -> void:
	var m := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.35
	sm.height = 0.7
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.4, 0.7, 1.0, 0.5)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = Color(0.2, 0.5, 1.0)
	sm.material = mat
	m.mesh = sm
	m.position = pos + Vector3(0, 0.5, 0)
	add_child(m)
	puffs.append({ "node": m, "life": 0.5 })

func step_puffs(delta: float) -> void:
	var dead := []
	for p in puffs:
		p["life"] -= delta
		var n: MeshInstance3D = p["node"]
		if p["life"] <= 0.0 or not is_instance_valid(n):
			n.queue_free()
			dead.append(p)
		else:
			var k: float = 1.0 - float(p["life"]) / 0.5
			n.scale = Vector3.ONE * (1.0 + k * 2.0)
			var mat: StandardMaterial3D = n.get_active_material(0)
			if mat != null:
					mat.albedo_color.a = clamp(p["life"] / 0.5, 0.0, 1.0) * 0.5
	for p in dead:
		puffs.erase(p)

# ============================================================
#  HUD text
# ============================================================
func update_hud() -> void:
	if player == null:
		return
	speed_lbl.text = "%d km/h" % int(round(player.speed * 3.6))
	if state == GState.RACE or state == GState.COUNTDOWN:
		lap_lbl.text = "LAP %d / %d" % [clamp(player.lap + 1, 1, TOTAL_LAPS), TOTAL_LAPS]
		pos_lbl.text = "%s of %d" % [ordinal(finish_rank), cars.size()]
		var t: float = race_time - player.lap_start
		if state == GState.COUNTDOWN:
			t = 0.0
		time_lbl.text = "%.1f s" % maxf(t, 0.0)
	else:
		lap_lbl.text = ""
		pos_lbl.text = ""
		time_lbl.text = ""

func ordinal(n: int) -> String:
	match n % 10:
		1:
			return "%dst" % n
		2:
			return "%dnd" % n
		3:
			return "%drd" % n
		_:
			return "%dth" % n
# ============================================================
#  NITRO RUSH: KAMPALA - fleet manager (part p15)
#  Loads the 89 CC0 low-poly rally cars in assets/models/cars and turns them
#  into the game's vehicles, replacing the old box cars.
#
#  Source: kayquer/scitizia-frota-64 (CC0 1.0). Wheels are the Roda_* nodes,
#  the body is Carroceria*, and the baked shadow node is Sombra.
# ============================================================

const CAR_DIR := "res://assets/models/cars/"
const CAR_META_PATH := "res://assets/data/cars_meta.json"
const WHEEL_NODES := {"Roda_DE": "fl", "Roda_DD": "fr", "Roda_TE": "rl", "Roda_TD": "rr"}

# The Ugandan starting grid. Each entry is a real model from the CC0 fleet.
const GRID := [
	{"model": "cocada",     "name": "KABALAGALA 1.0",  "color": Color("#3aa8d8")},
	{"model": "bombom",     "name": "KALERWE 1.3",     "color": Color("#f5c542")},
	{"model": "dengo",      "name": "OWINO 1.6",       "color": Color("#e8590c")},
	{"model": "pamonha",    "name": "MUTATU RUNNER",   "color": Color("#1c7ed6")},
	{"model": "jujuba",     "name": "SSESE 200",       "color": Color("#ae3ec9")},
	{"model": "agata",      "name": "KIREKA TURBO",    "color": Color("#d6336c")},
	{"model": "minuano",    "name": "NTINDA GT",       "color": Color("#0ca678")},
	{"model": "ventania",   "name": "MUNYONYO RS",     "color": Color("#1864ab")},
	{"model": "redemoinho", "name": "NAMBOOLE R",      "color": Color("#c92a2a")},
	{"model": "procela",    "name": "EKIBINA TYPE-X",  "color": Color("#862e9c")},
]

# The car Mose actually drives. One signature machine per chapter, each a
# low, wide model from the CC0 fleet so the player's car changes as the
# story escalates from a brother's hatchback to a proper supercar.
const HERO_GRID := [
	{"model": "pavio",      "name": "BRAVO'S HATCHBACK", "color": Color("#c92a2a")},
	{"model": "chispa",     "name": "KATWE SPRINT",      "color": Color("#e8590c")},
	{"model": "brasa",      "name": "EXPRESSWAY SPECIAL", "color": Color("#1864ab")},
	{"model": "redemoinho", "name": "NAMBOOLE GT",       "color": Color("#f5c542")},
	{"model": "basalto",    "name": "NILE RUNNER",       "color": Color("#0ca678")},
	{"model": "temporal",   "name": "ELGON CLIMBER",     "color": Color("#ae3ec9")},
	{"model": "forja",      "name": "E K I B I N A",     "color": Color("#862e9c")},
]

var car_meta := {}
var loaded_models := {}
var fleet_ready := false


func load_fleet() -> void:
	_load_meta()
	# count what actually exists so a missing file never breaks a race
	var dir := DirAccess.open(CAR_DIR)
	var available := 0
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".glb") or f.ends_with(".gltf"):
				available += 1
	fleet_ready = available > 0
	print("[Fleet] %d car models available, %d grid slots" % [available, GRID.size()])


func _load_meta() -> void:
	if not FileAccess.file_exists(CAR_META_PATH):
		return
	var f := FileAccess.open(CAR_META_PATH, FileAccess.READ)
	if f == null:
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY:
		return
	for row: Variant in data.get("cars", []):
		if typeof(row) == TYPE_DICTIONARY:
			car_meta[str(row.get("file", ""))] = row


# ---------------------------------------------------------------- model
## Entry point used by the base game: real model if we have one, box if not.
func make_car(color: Color) -> Node3D:
	# slot 0 is always the player, and the player gets the chapter hero car
	if _car_slot == 0:
		var hero_slot: int = clampi(chapter_index, 0, HERO_GRID.size() - 1)
		_car_slot += 1
		if fleet_ready:
			var hero := make_hero_car(hero_slot)
			if hero != null:
				return hero
		return make_box_car(color)
	if fleet_ready:
		var built := make_fleet_car(_car_slot, color)
		_car_slot += 1
		if built != null:
			return built
	_car_slot += 1
	return make_box_car(color)


## Builds the player's car from HERO_GRID rather than the rival rotation.
func make_hero_car(slot: int) -> Node3D:
	var entry: Dictionary = HERO_GRID[clampi(slot, 0, HERO_GRID.size() - 1)]
	var model_name: String = str(entry["model"])
	var packed := _load_model(model_name)
	if packed == null:
		return null
	var root := Node3D.new()
	var model: Node3D = packed.instantiate()
	model.name = "Model"
	root.add_child(model)
	_apply_livery(model, entry["color"])
	_hide_baked_shadow(model)
	var meta: Dictionary = car_meta.get(model_name + ".glb", {})
	var size: Dictionary = meta.get("size", {})
	root.set_meta("car_name", entry["name"])
	root.set_meta("car_length", float(size.get("l", 4.8)))
	root.set_meta("car_width", float(size.get("w", 2.4)))
	root.set_meta("wheels", _wheel_map(model))
	root.set_meta("wheel_radius", _wheel_radius(model))
	_add_flames(root)
	return root


## Returns a fully built car node using a real GLB when available.
func make_fleet_car(grid_index: int, fallback_color: Color) -> Node3D:
	var entry: Dictionary = GRID[grid_index % GRID.size()]
	var model_name: String = str(entry["model"])
	var root := Node3D.new()

	var packed := _load_model(model_name)
	if packed == null:
		# fall back to the original procedural car so the game never breaks
		return make_box_car(fallback_color)

	var model: Node3D = packed.instantiate()
	model.name = "Model"
	root.add_child(model)

	# The GLB is Y-up and already faces +Z, which matches CarState.heading.
	var tint: Color = entry.get("color", fallback_color)
	_apply_livery(model, tint)
	_hide_baked_shadow(model)

	# Metadata for HUD / handling: real dimensions from the GLB
	var meta: Dictionary = car_meta.get(model_name + ".glb", {})
	var size: Dictionary = meta.get("size", {})
	root.set_meta("car_name", entry["name"])
	root.set_meta("car_length", float(size.get("l", 4.3)))
	root.set_meta("car_width", float(size.get("w", 1.9)))
	root.set_meta("wheels", _wheel_map(model))
	root.set_meta("wheel_radius", _wheel_radius(model))

	# Nitro flames, repositioned for a real car body
	_add_flames(root)
	return root


func _load_model(model_name: String) -> PackedScene:
	if loaded_models.has(model_name):
		return loaded_models[model_name]
	for ext: String in [".glb", ".gltf"]:
		var path: String = CAR_DIR + model_name + ext
		if ResourceLoader.exists(path):
			var ps: PackedScene = load(path)
			loaded_models[model_name] = ps
			return ps
	loaded_models[model_name] = null
	return null


## Recolours the body panels only, leaving glass, lights and wheels alone.
func _apply_livery(model: Node3D, tint: Color) -> void:
	var seen := {}
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mi as MeshInstance3D
		if mesh_inst.mesh == null:
			continue
		for i in mesh_inst.mesh.get_surface_count():
			var mat: Variant = mesh_inst.get_surface_override_material(i)
			if mat == null:
				mat = mesh_inst.mesh.surface_get_material(i)
			if not (mat is StandardMaterial3D):
				continue
			var std := mat as StandardMaterial3D
			var rname := std.resource_name.to_lower()
			# The fleet ships body panels under several names: Carroceria is the
			# textured shell, Pintura the flat panels, Secundaria the accent.
			# They must all take the SAME tint or the car turns into a patchwork.
			var is_accent := rname.contains("secundaria")
			var is_body := (rname.contains("carroceria") or rname.contains("body")
				or rname.contains("paint") or rname.contains("pintura")
				or is_accent)
			if is_body:
				var copy: StandardMaterial3D = std.duplicate()
				var base: Color = copy.albedo_color
				# albedo multiplies the panel texture, so a flat tint keeps the
				# baked shading while giving the whole car one colour
				copy.albedo_color = tint.darkened(0.42) if is_accent else tint.lightened(0.04)
				copy.metallic = 0.55
				copy.roughness = 0.30
				# a little gold flake so Ugandan sunlight reads on the panels
				copy.emission_enabled = true
				copy.emission = tint * 0.05
				mesh_inst.set_surface_override_material(i, copy)
				seen[std] = true
			else:
				# crisp low-poly look: no texture filtering mush
				std.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
				std.metallic = maxf(std.metallic, 0.12)
				std.roughness = clampf(std.roughness, 0.25, 0.85)


func _hide_baked_shadow(model: Node3D) -> void:
	for n in model.find_children("*Sombra*", "MeshInstance3D", true, false):
		if n is MeshInstance3D:
			(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			(n as MeshInstance3D).transparency = 1.0
			(n as MeshInstance3D).visible = false


func _wheel_map(model: Node3D) -> Dictionary:
	var out := {}
	for node_name: String in WHEEL_NODES:
		var n := model.get_node_or_null(node_name)
		if n is Node3D:
			out[WHEEL_NODES[node_name]] = n
	return out


func _wheel_radius(model: Node3D) -> float:
	var any: Variant = null
	for node_name: String in WHEEL_NODES:
		var n := model.get_node_or_null(node_name)
		if n is Node3D:
			any = n
			break
	if any == null:
		return 0.32
	var aabb: AABB = (any as Node3D).get_aabb() if (any as Node3D).has_method("get_aabb") else AABB()
	# fall back to a sensible radius; the fleet wheels are ~0.28-0.33 m
	return 0.32


func _add_flames(root: Node3D) -> void:
	# sized off the real car so a short hatchback doesn't sprout cruise-ship
	# afterburners, and dim enough that the glow doesn't wash out the frame
	var car_len: float = float(root.get_meta("car_length", 4.3))
	var car_wid: float = float(root.get_meta("car_width", 1.9))
	var flame_mat := StandardMaterial3D.new()
	flame_mat.albedo_color = Color(0.45, 0.85, 1.0, 0.85)
	flame_mat.emission_enabled = true
	flame_mat.emission = Color(0.30, 0.68, 1.0)
	flame_mat.emission_energy_multiplier = 1.6
	flame_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flame_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	var sx := car_wid * 0.24
	for side: float in [-sx, sx]:
		var fl := MeshInstance3D.new()
		var fm := CylinderMesh.new()
		fm.top_radius = 0.04
		fm.bottom_radius = 0.11
		fm.height = 0.62
		fm.material = flame_mat
		fl.mesh = fm
		fl.rotation_degrees.x = 90.0
		fl.position = Vector3(side, 0.5, -(car_len * 0.5 - 0.05))
		fl.visible = false
		fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(fl)
		root.set_meta("flame_l" if side < 0.0 else "flame_r", fl)


## Spin + steer the GLB wheels. Called from update_visuals.
func animate_wheels(car_node: Node3D, speed: float, steer: float, delta: float) -> void:
	if car_node == null or not is_instance_valid(car_node):
		return
	var wheels: Variant = car_node.get_meta("wheels", {})
	if typeof(wheels) != TYPE_DICTIONARY:
		return
	var w: Dictionary = wheels
	var radius: float = float(car_node.get_meta("wheel_radius", 0.32))
	for key: String in w:
		var node: Variant = w[key]
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var n3 := node as Node3D
		n3.rotate_x(speed * delta / maxf(0.12, radius))
		if key == "fl" or key == "fr":
			n3.rotation.z = -steer * 0.42
# ============================================================
#  NITRO RUSH: KAMPALA - story and career data (part p16)
#  Every chapter, rivalry, district and line of dialogue lives here so the
#  narrative and the racing are driven by the same table.
# ============================================================

const STORY := {
	"title": "NITRO RUSH: KAMPALA",
	"tagline": "The fastest way out of Katwe is sideways.",
	"chapters": [
		{
			"id": "ch1", "district": "katwe",
			"title": "KATWE DAWN",
			"subtitle": "Rent is due. Bravo's car is still here.",
			"rival": "NABBIE ATIM",
			"rival_car": 1,
			"objective": "Win the backstreet race behind the welding sheds",
			"intro": [
				["SSALONGO", "Mose. Mose, wake up. The landlord has taken the welder."],
				["MOSE", "He has taken what?"],
				["SSALONGO", "The welder. And on Saturday he says he takes the ramp too."],
				["MOSE", "Then we pay him. We find the money and we pay him."],
				["SSALONGO", "With what? Three cars in this yard and none of them ours."],
				["MOSE", "There is Bravo's hatchback."],
				["SSALONGO", "No. Not that one. Your brother went out on that engine and he did not come back on it."],
				["MOSE", "He also used to say the fastest way out of Katwe was sideways."],
				["SSALONGO", "...He did say that. Every single day he said that."],
				["MOSE", "There is a race tonight behind the sheds. Twelve thousand to the winner."],
			],
			"outro": [
				["NABBIE", "Not bad for a dead man's car."],
				["MOSE", "Say that again and I will not be polite about it."],
				["NABBIE", "Relax. I meant the engine. Bravo built that engine for me once."],
				["MOSE", "You knew my brother."],
				["NABBIE", "Everybody knew Bravo. That was the whole problem. Come to Owino tomorrow, carry something for me, bring money for fuel."],
			],
		},
		{
			"id": "ch2", "district": "owino",
			"title": "OWINO RUSH",
			"subtitle": "Six thousand stalls and no straight line.",
			"rival": "NABBIE ATIM",
			"rival_car": 2,
			"objective": "Deliver the rolex through Owino before it goes cold",
			"intro": [
				["NABBIE", "You are late."],
				["MOSE", "I am exactly on time."],
				["NABBIE", "On time in Owino is late everywhere else. Aa, here. Two rolex and one fridge."],
				["MOSE", "A fridge."],
				["NABBIE", "Do not ask questions you cannot lift. Get through the market before the chapatis go cold."],
			],
			"outro": [
				["NABBIE", "The rolex is still warm. You are hired."],
				["MOSE", "I did not want to be hired. I wanted a name."],
				["NABBIE", "In this city a name is just who can vouch for you. Now two people can. Me, and the man in the black Vogue who watched you take that corner."],
				["MOSE", "Ekibina."],
				["NABBIE", "Ekibina. Whatever they offer you, do not sign anything."],
			],
		},
		{
			"id": "ch3", "district": "expressway",
			"title": "EXPRESSWAY NIGHTS",
			"subtitle": "Four lanes, one lake, zero forgiveness.",
			"rival": "TOM SSEKANDI",
			"rival_car": 3,
			"objective": "Overtake Tom on the Entebbe toll road",
			"intro": [
				["TOM", "So you are Bravo's kid brother. You drive like him. Same greed on the inside line."],
				["MOSE", "You drove with him."],
				["TOM", "Seventeen years I drove this road. Tonight I drive it slower, because I have been meaning to tell you something for two years."],
				["MOSE", "Then pass me and tell me."],
			],
			"outro": [
				["TOM", "He was not racing. He was running. Two cars came up behind him at the Nkumba bend and one was a purple coupe."],
				["MOSE", "Ekibina."],
				["TOM", "Ekibina. And the man who drives that coupe has been telling Kampala it was an accident ever since."],
				["MOSE", "Then I will go and ask him in person."],
				["TOM", "You will not get near him. Not unless you win at Namboole and he invites you to the table."],
			],
		},
		{
			"id": "ch4", "district": "namboole",
			"title": "NAMBOOLE",
			"subtitle": "The stadium district decides who is worth watching.",
			"rival": "GREY SSALI",
			"rival_car": 8,
			"objective": "Beat Grey Ssali in the Ekibina initiation",
			"intro": [
				["GREY", "Ekibina does not race boys from Katwe. But the Chairman asked to see you, so here we are."],
				["MOSE", "Where is he?"],
				["GREY", "Watching. He watches everything. Beat me and you become furniture he owns."],
			],
			"outro": [
				["CHAIRMAN", "Moses Kigozi. Bravo's little brother. I wondered how long the family would take to come and see me."],
				["MOSE", "You know why I am here."],
				["CHAIRMAN", "I know why you think you are here. Two years ago your brother took something of mine. A small box with a compound in it worth more than this whole district."],
				["MOSE", "Bravo was not a thief."],
				["CHAIRMAN", "Bravo was the fastest driver I ever employed. Fast men are always tempted to become merchants. A woman in Jinja closes doors. Go and see her."],
			],
		},
		{
			"id": "ch5", "district": "jinja",
			"title": "SOURCE OF THE NILE",
			"subtitle": "The river runs downhill fast. So do you.",
			"rival": "AISHA NABATANZI",
			"rival_car": 7,
			"objective": "Beat Aisha across the Nile bridge",
			"intro": [
				["AISHA", "Bravo's brother. You have his hands but not yet his patience."],
				["MOSE", "You have something of his."],
				["AISHA", "I have a toolbox with a lid I have not opened in two years. Race me for it. Down the bridge, two crossings."],
			],
			"outro": [
				["AISHA", "A logbook page and a photograph. That is a purple coupe beside his car, and that is a face you know."],
				["MOSE", "Grey."],
				["AISHA", "Grey drove the second car. He did not hit your brother. He was there to make sure he did not get away. The compound? Bravo hid it where nobody looks. A road that climbs."],
				["MOSE", "Elgon."],
			],
		},
		{
			"id": "ch6", "district": "sipi",
			"title": "SIPI HIGHLANDS",
			"subtitle": "Altitude, gravel, and a long way down.",
			"rival": "WAFULA WANYAMA",
			"rival_car": 9,
			"objective": "Survive Wafula's downhill and take the evidence",
			"intro": [
				["WAFULA", "Down there. Under the third terrace. Your brother paid me to keep a crate and never came back for it."],
				["MOSE", "You knew he was dead and you kept it anyway."],
				["WAFULA", "A dead man may still have a brother who is not. But I do not hand crates to strangers. Downhill, first to the falls."],
			],
			"outro": [
				["WAFULA", "The compound, a receipt in the Chairman's hand, and a list of every race he fixed. That is not a crate. That is a court case."],
				["MOSE", "Then I will deliver it the way Bravo would have. At full throttle, in front of everybody."],
				["WAFULA", "Nakawa then. Take the crests slowly. The dead do not need a second passenger."],
			],
		},
		{
			"id": "ch7", "district": "nakawa",
			"title": "CHAIRMAN'S ENDGAME",
			"subtitle": "One race, one night, one road out of Nakawa.",
			"rival": "ARTHUR MUKASA",
			"rival_car": 9,
			"objective": "Beat the Chairman on his own circuit",
			"intro": [
				["CHAIRMAN", "You brought it to the circuit. You could have taken it to a newspaper."],
				["MOSE", "A newspaper would have printed it and you would have bought the newspaper."],
				["CHAIRMAN", "Then let us settle it the way this city understands. Three laps. My circuit. My table."],
			],
			"outro": [
				["MOSE", "I did not come to beat you. I came so that everyone in this city hears me say my brother's name in the same breath as yours."],
				["CHAIRMAN", "And now?"],
				["MOSE", "Now the police outside can decide who leaves. I am going home to Katwe. Uncle Ssalongo is cooking."],
				["CHAIRMAN", "...He always did make enough for two."],
				["MOSE", "Yes. He does."],
			],
		},
	],
}

# Each district reshapes the same track generator: width, elevation, sky, road.
const DISTRICTS := {
	"katwe": {
		"id": "katwe", "name": "KATWE", "region": "KAMPALA CENTRAL",
		"sky": Color(0.42, 0.30, 0.36), "horizon": Color(1.0, 0.62, 0.36),
		"ambient": Color(0.50, 0.42, 0.46), "sun": Color(1.0, 0.78, 0.55), "sun_energy": 1.5,
		"road": Color(0.20, 0.18, 0.17), "line_a": Color(0.10, 0.95, 0.88), "line_b": Color(1.0, 0.30, 0.72),
		"width": 0.86, "elevation": 0.0, "blurb": "Ironworking quarter. Sparks, fumes, hot metal at six in the morning.",
	},
	"owino": {
		"id": "owino", "name": "OWINO", "region": "ST. BALIKUDDEMBE",
		"sky": Color(0.36, 0.40, 0.52), "horizon": Color(0.86, 0.84, 0.80),
		"ambient": Color(0.55, 0.54, 0.55), "sun": Color(1.0, 0.97, 0.90), "sun_energy": 1.9,
		"road": Color(0.24, 0.22, 0.21), "line_a": Color(1.0, 0.78, 0.15), "line_b": Color(0.95, 0.25, 0.20),
		"width": 0.74, "elevation": 0.0, "blurb": "Six thousand stalls. The tightest street circuit in the city.",
	},
	"expressway": {
		"id": "expressway", "name": "ENTEBBE EXPRESSWAY", "region": "KAMPALA - ENTEBBE",
		"sky": Color(0.03, 0.05, 0.14), "horizon": Color(0.12, 0.16, 0.30),
		"ambient": Color(0.20, 0.24, 0.42), "sun": Color(0.62, 0.72, 1.0), "sun_energy": 0.55,
		"road": Color(0.09, 0.10, 0.13), "line_a": Color(0.20, 0.55, 1.0), "line_b": Color(1.0, 0.20, 0.55),
		"width": 1.15, "elevation": 0.0, "blurb": "The toll road to the airport. The lake is a rumour on your right.",
	},
	"namboole": {
		"id": "namboole", "name": "NAMBOOLE", "region": "KIRA - NAMBOOLE",
		"sky": Color(0.24, 0.12, 0.34), "horizon": Color(0.86, 0.34, 0.44),
		"ambient": Color(0.44, 0.30, 0.46), "sun": Color(1.0, 0.62, 0.62), "sun_energy": 1.0,
		"road": Color(0.16, 0.14, 0.17), "line_a": Color(0.55, 0.25, 0.95), "line_b": Color(1.0, 0.18, 0.55),
		"width": 1.0, "elevation": 0.0, "blurb": "Mandela National Stadium's outer ring. Ekibina decides who is worth watching.",
	},
	"jinja": {
		"id": "jinja", "name": "JINJA", "region": "EASTERN UGANDA",
		"sky": Color(0.28, 0.18, 0.34), "horizon": Color(1.0, 0.52, 0.22),
		"ambient": Color(0.46, 0.34, 0.40), "sun": Color(1.0, 0.66, 0.32), "sun_energy": 1.15,
		"road": Color(0.18, 0.16, 0.16), "line_a": Color(0.10, 0.85, 0.62), "line_b": Color(1.0, 0.48, 0.10),
		"width": 0.92, "elevation": 3.0, "blurb": "The source of the Nile runs downhill fast. Sugar cane trucks own the daylight.",
	},
	"sipi": {
		"id": "sipi", "name": "SIPI FALLS", "region": "MT. ELGON, MBALE",
		"sky": Color(0.22, 0.30, 0.28), "horizon": Color(0.72, 0.82, 0.76),
		"ambient": Color(0.42, 0.50, 0.46), "sun": Color(0.92, 0.96, 0.86), "sun_energy": 1.3,
		"road": Color(0.16, 0.17, 0.15), "line_a": Color(0.20, 0.80, 0.45), "line_b": Color(0.85, 0.95, 0.55),
		"width": 0.84, "elevation": 26.0, "blurb": "Coffee terraces and cliff roads. Grip is a negotiation, not a guarantee.",
	},
	"nakawa": {
		"id": "nakawa", "name": "NAKAWA CIRCUIT", "region": "NAKAWA, KAMPALA",
		"sky": Color(0.02, 0.02, 0.06), "horizon": Color(0.10, 0.10, 0.18),
		"ambient": Color(0.18, 0.20, 0.32), "sun": Color(0.60, 0.66, 1.0), "sun_energy": 0.5,
		"road": Color(0.08, 0.08, 0.10), "line_a": Color(1.0, 0.82, 0.10), "line_b": Color(0.90, 0.10, 0.15),
		"width": 1.05, "elevation": 0.0, "blurb": "A private circuit behind the industrial area. No marshals. No ambulance. No excuses.",
	},
}

# A Ugandan voice cast for the rival name plates.
const RIVAL_NAMES := [
	"NABBIE ATIM", "TOM SSEKANDI", "GREY SSALI", "AISHA NABATANZI",
	"WAFULA WANYAMA", "ARTHUR MUKASA", "BRAVO'S GHOST", "KATWE STREET KID",
]

var story_mode := true
var chapter_index := 0
var dialogue_active := false
var dialogue_lines: Array = []
var dialogue_at := 0
var dialogue_speaker := ""
var dialogue_text := ""
var dialogue_chars := 0.0
var dialogue_on_done := Callable()
var story_banner_t := 0.0
var story_banner_title := ""
var story_banner_sub := ""
# ============================================================
#  NITRO RUSH: KAMPALA - story engine and district hooks (part p17)
#  Wires the Uganda content into the existing race loop:
#   - restyles the world (sky, road, kerbs) per district
#   - plays the chapter dialogue before and after each race
#   - advances the career and names the rivals
# ============================================================

# ---------------------------------------------------------------- career
func current_chapter() -> Dictionary:
	var chapters: Array = STORY["chapters"]
	return chapters[clampi(chapter_index, 0, chapters.size() - 1)]


func current_district() -> Dictionary:
	var ch := current_chapter()
	return DISTRICTS.get(str(ch["district"]), DISTRICTS["katwe"])


## Applies a district's look to the world the base game already built.
func apply_district() -> void:
	var d := current_district()

	# --- sky, fog and light
	for child in get_children():
		if child is WorldEnvironment:
			var we := child as WorldEnvironment
			if we.environment != null:
				var env := we.environment
				env.background_mode = Environment.BG_COLOR
				env.background_color = d["sky"]
				env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
				env.ambient_light_color = d["ambient"]
				env.ambient_light_energy = 1.05
				env.glow_enabled = true
				env.glow_strength = 1.0
				env.glow_bloom = 0.08
				env.fog_enabled = true
				env.fog_light_color = d["horizon"]
				env.fog_density = 0.0018
		elif child is DirectionalLight3D:
			var sun := child as DirectionalLight3D
			sun.light_color = d["sun"]
			sun.light_energy = float(d["sun_energy"])
			sun.rotation_degrees = Vector3(-42.0, 34.0, 0.0)
			sun.shadow_enabled = true

	# --- road surface colour (the neon strips stay; they read as Ugandan
	#     market lanterns at night and as painted kerbs by day)
	_restyle_road(d)
	build_barriers()

	# --- world dressing: real Ugandan street clutter
	upgrade_sky()
	repaint_ground()
	if track_pts.size() > 10:
		dress_city()

	# --- banner
	story_banner_title = str(current_chapter()["title"])
	story_banner_sub = str(d["name"]) + "  -  " + str(d["region"])
	story_banner_t = 5.5


func _restyle_road(d: Dictionary) -> void:
	for mi in find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not (m.mesh is ArrayMesh):
			continue
		var mat := m.get_active_material(0)
		if not (mat is StandardMaterial3D):
			continue
		var std := mat as StandardMaterial3D
		# the wide flat dark surface under the neon strips is the road itself
		if m.mesh.get_surface_count() > 0 and std.emission_enabled == false \
				and std.albedo_color.v < 0.35 and std.albedo_color.s < 0.4:
			std.albedo_color = d["road"]
			std.roughness = 0.92
			std.metallic = 0.02


# ---------------------------------------------------------------- rivals
func name_the_rivals() -> void:
	var used := {}
	for c in cars:
		if c.is_player:
			c.cname = "MOSE"
		elif c.rival_name == "":
			# the chapter rival takes the lead car, the rest get street names
			var pick := ""
			for n: String in RIVAL_NAMES:
				if not used.has(n) and (pick == "" or n == str(current_chapter()["rival"])):
					pick = n
			if pick == "":
				pick = "RIVAL"
			used[pick] = true
			c.rival_name = pick
			c.cname = pick


# ---------------------------------------------------------------- dialogue
func begin_dialogue(lines: Array, on_done: Callable = Callable()) -> void:
	dialogue_lines = lines.duplicate()
	dialogue_at = 0
	dialogue_active = true
	dialogue_on_done = on_done
	_show_line(0)
	player_frozen_for_dialogue(true)
	# the menu furniture must not sit under the dialogue box
	if title_lbl != null: title_lbl.visible = false
	if sub_lbl != null: sub_lbl.visible = false
	if hint_lbl != null: hint_lbl.visible = false
	if speed_lbl != null: speed_lbl.visible = false


func player_frozen_for_dialogue(frozen: bool) -> void:
	if frozen:
		for c in cars:
			c.speed = 0.0


func _show_line(i: int) -> void:
	if i >= dialogue_lines.size():
		_end_dialogue()
		return
	var line: Array = dialogue_lines[i]
	dialogue_speaker = str(line[0])
	dialogue_text = str(line[1])
	dialogue_chars = 0.0


func advance_dialogue() -> void:
	if not dialogue_active:
		return
	# first press completes the typewriter, second moves on
	var shown := int(dialogue_chars)
	if shown < dialogue_text.length():
		dialogue_chars = float(dialogue_text.length())
		return
	dialogue_at += 1
	if speed_lbl != null: speed_lbl.visible = true
	if dialogue_at >= dialogue_lines.size():
		_end_dialogue()
	else:
		_show_line(dialogue_at)


func _end_dialogue() -> void:
	dialogue_active = false
	dialogue_lines = []
	var cb := dialogue_on_done
	dialogue_on_done = Callable()
	if cb.is_valid():
		cb.call()


func tick_dialogue(delta: float) -> void:
	if not dialogue_active:
		return
	dialogue_chars += delta * 46.0


func visible_dialogue() -> String:
	return dialogue_text.substr(0, clampi(int(dialogue_chars), 0, dialogue_text.length()))


# ---------------------------------------------------------------- drawing
func draw_dialogue(c: Control) -> void:
	if not dialogue_active:
		return
	var vp := c.get_viewport_rect().size
	var box_h := 132.0
	var box := Rect2(Vector2(28.0, vp.y - box_h - 26.0), Vector2(vp.x - 56.0, box_h))
	c.draw_rect(box, Color(0.02, 0.03, 0.06, 0.90))
	c.draw_rect(box, Color(0.95, 0.77, 0.26, 0.75), false, 2.0)
	var font := ThemeDB.fallback_font
	# speaker plate
	var plate := Rect2(box.position + Vector2(16.0, -17.0), Vector2(200.0, 34.0))
	c.draw_rect(plate, Color(0.95, 0.77, 0.26))
	c.draw_string(font, plate.position + Vector2(12.0, 23.0), dialogue_speaker,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(0.05, 0.05, 0.08))
	# body text, wrapped by hand so it works on any resolution
	var text := visible_dialogue()
	var max_w := box.size.x - 44.0
	var words := text.split(" ")
	var line := ""
	var y := box.position.y + 44.0
	for w in words:
		var probe := (line + " " + w) if line != "" else str(w)
		if font.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, 19).x > max_w:
			c.draw_string(font, Vector2(box.position.x + 22.0, y), line,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Color(0.94, 0.96, 1.0))
			line = str(w)
			y += 25.0
		else:
			line = probe
	if line != "":
		c.draw_string(font, Vector2(box.position.x + 22.0, y), line,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Color(0.94, 0.96, 1.0))
	# continue hint
	c.draw_string(font, Vector2(box.position.x + box.size.x - 168.0, box.position.y + 26.0),
		"> TAP / SPACE", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.95, 0.77, 0.26, 0.9))


func draw_story_banner(c: Control, delta: float) -> void:
	if story_banner_t <= 0.0:
		return
	story_banner_t -= delta
	var alpha := clampf(story_banner_t / 1.2, 0.0, 1.0)
	var vp := c.get_viewport_rect().size
	var font := ThemeDB.fallback_font
	var title_size := 42
	var tw := font.get_string_size(story_banner_title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	c.draw_string(font, Vector2(vp.x * 0.5 - tw * 0.5, 122.0), story_banner_title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, title_size, Color(0.95, 0.77, 0.26, alpha))
	var sub_size := 17
	var sw := font.get_string_size(story_banner_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size).x
	c.draw_string(font, Vector2(vp.x * 0.5 - sw * 0.5, 150.0), story_banner_sub,
		HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size, Color(0.92, 0.94, 1.0, alpha * 0.9))


## Shown on the results screen after each chapter.
func draw_chapter_result(c: Control, won: bool) -> void:
	var vp := c.get_viewport_rect().size
	var font := ThemeDB.fallback_font
	var ch := current_chapter()
	var title := "CHAPTER CLEARED" if won else "TRY AGAIN"
	var col := Color(0.10, 0.85, 0.60) if won else Color(0.95, 0.35, 0.20)
	var t := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 52).x
	c.draw_string(font, Vector2(vp.x * 0.5 - t * 0.5, vp.y * 0.40), title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 52, col)
	var sub := str(ch["title"]) + "  -  " + str(ch["subtitle"])
	var sw := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
	c.draw_string(font, Vector2(vp.x * 0.5 - sw * 0.5, vp.y * 0.40 + 34.0), sub,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(0.92, 0.94, 1.0))
	# chapter progress
	var total: int = (STORY["chapters"] as Array).size()
	var prog := "CHAPTER %d OF %d" % [chapter_index + 1, total]
	var pw := font.get_string_size(prog, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	c.draw_string(font, Vector2(vp.x * 0.5 - pw * 0.5, vp.y * 0.40 + 64.0), prog,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.95, 0.77, 0.26))


# ---------------------------------------------------------------- flow
func on_race_start() -> void:
	# different chapters get genuinely different circuits
	if _built_chapter != chapter_index:
		_built_chapter = chapter_index
		apply_district()
		rebuild_world_for_chapter()
		build_cars()
	apply_district()
	name_the_rivals()
	var ch := current_chapter()
	begin_dialogue(ch["intro"], func() -> void:
		start_race()
		story_banner_t = 4.0
	)


func after_finish(won: bool) -> void:
	var ch := current_chapter()
	# ---- prize money by finishing position (p19 economy)
	var place: int = clampi(finish_rank - 1, 0, PRIZE.size() - 1)
	var prize: int = int(PRIZE[place])
	add_money(prize)
	commit_lap_best()
	begin_dialogue(ch["outro"], func() -> void:
		if won:
			var chapters: Array = STORY["chapters"]
			chapter_index = mini(chapter_index + 1, chapters.size() - 1)
			save_career()
			open_garage()
		else:
			save_career()
			open_garage()
	)


## Best-lap bookkeeping has to happen before the dialogue so the garage
## and the result card agree.
func commit_lap_best() -> void:
	var ch := current_chapter()
	if player == null or player.best_lap < 0.0:
		return
	var best: Dictionary = career.get("best_lap", {})
	var key: String = str(ch["id"])
	var old: float = float(best.get(key, 1e9))
	if player.best_lap < old:
		best[key] = player.best_lap
		career["best_lap"] = best
		add_money(25000)   # lap record bonus
		flash("NEW LAP RECORD  +%s" % format_money(25000), 1.4)
	save_career()
var cam_override := false
var _built_chapter := -1

# ---------------------------------------------------------------- audio
## Replaces the base game's oscillator with the generated engine, skid and
## music loops. Everything is played from res://assets so it ships in the APK.

const MUSIC_TRACK := "res://assets/music/race_kampala.wav"

var music_player: AudioStreamPlayer = null
var action_player: AudioStreamPlayer = null
var _music_started := false


func build_story_audio() -> void:
	music_player = AudioStreamPlayer.new()
	music_player.name = "MusicEngine"
	music_player.bus = "Master"
	music_player.volume_db = -13.0
	add_child(music_player)
	var track := _load_loop(MUSIC_TRACK)
	if track != null:
		music_player.stream = track
		music_player.play()

	action_player = AudioStreamPlayer.new()
	action_player.name = "Action"
	action_player.volume_db = -6.0
	add_child(action_player)


func _load_loop(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	var s: AudioStream = load(path)
	if s is AudioStreamWAV:
		var w := s as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * w.mix_rate)
	return s


func play_action(sfx_path: String, vol: float = -6.0, pitch: float = 1.0) -> void:
	if action_player == null:
		return
	if not ResourceLoader.exists(sfx_path):
		return
	action_player.stream = load(sfx_path)
	action_player.volume_db = vol
	action_player.pitch_scale = pitch
	action_player.play()


## Duck the music while the lads are talking.
func tick_story_audio(delta: float) -> void:
	if music_player == null:
		return
	var want := -20.0 if dialogue_active else -13.0
	music_player.volume_db = lerpf(music_player.volume_db, want, clampf(delta * 3.0, 0.0, 1.0))
# ============================================================
#  NITRO RUSH: KAMPALA - world dressing (part p18)
#  Uses the CC0 low-poly city kit to turn the bare ground into a Ugandan
#  street: homes, shops, trees, street lamps, power poles and market clutter
#  scattered along both sides of the circuit.
#
#  Source: kayquer/kit-cidade-lowpoly (CC0 1.0), 129 GLB models.
# ============================================================

const CITY_KIT := "res://assets/models/city/"
const DRESS_BUDGET := 150

# how many of each category, and how far back from the road they sit
const DRESS_PLAN := [
	{"dir": "residencial", "count": 40, "near": 12.5, "far": 26.0},
	{"dir": "comercial",   "count": 28, "near": 12.0, "far": 24.0},
	{"dir": "vegetacao",   "count": 46, "near": 10.5, "far": 26.0},
	{"dir": "mobiliario",  "count": 26, "near": 10.0, "far": 16.0},
	{"dir": "publicos",    "count": 12, "near": 14.0, "far": 28.0},
	{"dir": "energia",     "count": 12, "near": 13.0, "far": 24.0},
	{"dir": "industrial",  "count": 10, "near": 16.0, "far": 32.0},
]

var world_dressing: Node3D = null
var _kit_cache := {}


func _kit_models(dir_name: String) -> Array:
	if _kit_cache.has(dir_name):
		return _kit_cache[dir_name]
	var out: Array = []
	var path := CITY_KIT + dir_name
	var da := DirAccess.open(path)
	if da != null:
		for f in da.get_files():
			if f.ends_with(".glb"):
				var full := path + "/" + f
				if ResourceLoader.exists(full):
					out.append(full)
	_kit_cache[dir_name] = out
	return out


## Scatters the city kit along the racing line. Safe to call more than once.
func dress_city() -> void:
	if world_dressing != null and is_instance_valid(world_dressing):
		world_dressing.queue_free()
	world_dressing = Node3D.new()
	world_dressing.name = "KampalaCity"
	add_child(world_dressing)

	var placed := 0
	for plan: Dictionary in DRESS_PLAN:
		var models := _kit_models(str(plan["dir"]))
		if models.is_empty():
			continue
		var budget := int(plan["count"])
		for i in budget:
			# random position along the whole lap
			var d := randf() * track_len
			var idx := index_at_distance(d)
			var base: Vector3 = track_pts[idx]
			var tangent: Vector3 = track_tan[idx]
			var side := 1.0 if randf() < 0.5 else -1.0
			var right := Vector3(-tangent.z, 0.0, tangent.x)
			# kit pieces are scaled up to ~5x, and their ground pads reach
			# inward several metres, so keep them clear of the racing surface
			var near: float = maxf(float(plan["near"]), ROAD_HALF + 7.0)
			var offset := randf_range(near, maxf(near + 1.0, float(plan["far"])))
			var pos := base + right * offset * side

			var packed: PackedScene = load(models[randi() % models.size()])
			if packed == null:
				continue
			var inst: Node3D = packed.instantiate()
			# face the road, with a little natural misalignment
			var yaw := atan2(tangent.x, tangent.z)
			inst.rotation.y = yaw + (PI if side > 0.0 else 0.0) + randf_range(-0.3, 0.3)
			# the kit is authored on a ~2 m module grid, so scale it up to
			# real-world size (a house should read as ~8 m wide)
			var s := randf_range(3.8, 5.4)
			inst.scale = Vector3(s, s, s)
			inst.position = pos
			# keep buildings out of the racing surface
			world_dressing.add_child(inst)
			placed += 1
	print("[Kampala] dressed the district with %d city pieces" % placed)


## A gradient sky instead of the flat background colour.
func upgrade_sky() -> void:
	var d := current_district()
	for child in get_children():
		if child is WorldEnvironment:
			var we := child as WorldEnvironment
			if we.environment == null:
				continue
			var env := we.environment
			env.background_mode = Environment.BG_SKY
			var sky := Sky.new()
			var mat := ProceduralSkyMaterial.new()
			mat.sky_top_color = d["sky"]
			mat.sky_horizon_color = d["horizon"]
			mat.ground_bottom_color = d["road"]
			mat.ground_horizon_color = d["horizon"]
			mat.sky_energy_multiplier = 1.0
			mat.sun_angle_max = 24.0
			mat.sun_curve = 0.12
			sky.sky_material = mat
			env.sky = sky
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.ambient_light_sky_contribution = 0.55
			env.ambient_light_color = d["ambient"]
			env.ambient_light_energy = 1.0
			env.fog_enabled = true
			env.fog_light_color = d["horizon"]
			env.fog_density = 0.0016
			env.fog_sky_affect = 0.25


## Ground colour per district so the world under the road is not generic brown.
func repaint_ground() -> void:
	var d := current_district()
	var ground_col: Color = d["road"] * 1.35
	ground_col.a = 1.0
	for child in get_children():
		if child is MeshInstance3D and child.name == "":
			var mi := child as MeshInstance3D
			if mi.mesh is PlaneMesh and (mi.mesh as PlaneMesh).size.x >= 1000.0:
				var mat := StandardMaterial3D.new()
				mat.albedo_color = ground_col.darkened(0.35)
				mat.roughness = 1.0
				mi.material_override = mat
# ============================================================
#  NITRO RUSH - part p19: FEEL PASS
#  Everything the base game was missing next to Asphalt Nitro:
#    * car-to-car contact, trading paint and TAKEDOWNS
#    * walls that actually cost you speed
#    * drift scoring with NICE / GOOD / PERFECT tiers
#    * a career wallet, prizes and a four-line upgrade economy
#    * a live minimap and a boost vignette
#    * a HUD that reflows for any aspect ratio (phones included)
# ============================================================

const SAVE_PATH := "user://nitro_rush_career.json"
const MONEY_START := 35000
const PRIZE := [140000, 85000, 55000, 32000, 18000]

const UPGRADES := [
	{"id": "engine", "name": "ENGINE", "desc": "Top speed", "costs": [60000, 110000, 175000]},
	{"id": "tyres", "name": "TYRES", "desc": "Steering", "costs": [45000, 85000, 140000]},
	{"id": "nitro", "name": "NITRO", "desc": "Burn and refill", "costs": [50000, 95000, 155000]},
	{"id": "weight", "name": "WEIGHT", "desc": "Acceleration", "costs": [40000, 78000, 130000]},
]

var career: Dictionary = {}
var _hud_vp := Vector2.ZERO
var _minimap_bounds := Rect2()
var garage_rects := {}
var _garage_msg := ""
var _garage_msg_t := 0.0
var _money_pop := 0.0
var _money_pop_t := 0.0

# ------------------------------------------------------------ career save
func default_career() -> Dictionary:
	return {
		"money": MONEY_START,
		"chapter": 0,
		"upgrades": {"engine": 0, "tyres": 0, "nitro": 0, "weight": 0},
		"best_lap": {},
		"takedowns": 0,
		"drift_total": 0,
	}


func load_career() -> void:
	career = default_career()
	if FileAccess.file_exists(SAVE_PATH):
		var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
		if f != null:
			var txt := f.get_as_text()
			f.close()
			var parsed: Variant = JSON.parse_string(txt)
			if parsed is Dictionary:
				var d: Dictionary = parsed
				for k: String in d.keys():
					career[k] = d[k]
				var up: Variant = career.get("upgrades", {})
				if not (up is Dictionary):
					career["upgrades"] = {"engine": 0, "tyres": 0, "nitro": 0, "weight": 0}
	chapter_index = clampi(int(career.get("chapter", 0)), 0, STORY["chapters"].size() - 1)


func save_career() -> void:
	career["chapter"] = chapter_index
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(career))
		f.close()
	# best-effort, never blocks the game
	cloud_push()


func money() -> int:
	return int(career.get("money", 0))


func add_money(amount: int) -> void:
	career["money"] = money() + amount
	_money_pop = float(amount)
	_money_pop_t = 1.3


func upg(id: String) -> int:
	var up: Dictionary = career.get("upgrades", {})
	return int(up.get(id, 0))


func upg_max(id: String) -> int:
	for row: Dictionary in UPGRADES:
		if str(row["id"]) == id:
			var c: Array = row["costs"]
			return c.size()
	return 0


func upg_cost(id: String) -> int:
	var lvl := upg(id)
	for row: Dictionary in UPGRADES:
		if str(row["id"]) == id:
			var c: Array = row["costs"]
			if lvl >= c.size():
				return -1
			return int(c[lvl])
	return -1


## Returns "" on success, otherwise the reason it failed.
func buy_upgrade(id: String) -> String:
	var cost := upg_cost(id)
	if cost < 0:
		return "MAXED"
	if money() < cost:
		return "NOT ENOUGH"
	var up: Dictionary = career.get("upgrades", {})
	up[id] = upg(id) + 1
	career["upgrades"] = up
	career["money"] = money() - cost
	save_career()
	play_action("res://assets/sfx/reward.wav", -8.0, 1.15)
	flash("%s UPGRADED" % id.to_upper(), 1.0)
	return ""


# ------------------------------------------------------------ derived stats
func top_speed() -> float:
	return MAX_SPEED * (1.0 + 0.05 * float(upg("engine")))


func nitro_speed_of() -> float:
	return NITRO_SPEED * (1.0 + 0.05 * float(upg("engine")))


func accel_mul() -> float:
	return 1.0 + 0.07 * float(upg("weight"))


func turn_mul() -> float:
	return 1.0 + 0.08 * float(upg("tyres"))


func nitro_drain_mul() -> float:
	return 1.0 - 0.12 * float(upg("nitro"))


func nitro_fill_mul() -> float:
	return 1.0 + 0.18 * float(upg("nitro"))


func format_money(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	var c := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		c += 1
		if c % 3 == 0 and i > 0:
			out = "," + out
	return ("-" if n < 0 else "") + "UGX " + out


# ------------------------------------------------------------ car contact
## Pushes overlapping cars apart, trades speed and decides takedowns.
func resolve_contacts(delta: float) -> void:
	var min_sep := 2.35
	for i in cars.size():
		var a: CarState = cars[i]
		if a.stun > 0.0:
			a.stun = maxf(0.0, a.stun - delta)
		for j in range(i + 1, cars.size()):
			var b: CarState = cars[j]
			var d: Vector3 = b.pos - a.pos
			d.y = 0.0
			var dist := d.length()
			if dist > min_sep or dist < 0.0001:
				continue
			var n := d / dist
			var push := (min_sep - dist) * 0.5
			a.pos -= n * push
			b.pos += n * push
			# closing speed along the contact normal
			var va: Vector3 = Vector3(sin(a.heading), 0.0, cos(a.heading)) * a.speed
			var vb: Vector3 = Vector3(sin(b.heading), 0.0, cos(b.heading)) * b.speed
			var rel: float = (va - vb).dot(n)
			# both lose a little momentum - trading paint costs you
			a.speed *= 0.985
			b.speed *= 0.985
			if rel > 4.0 and a.speed > b.speed + 6.0 and b.stun <= 0.0:
				takedown(b, a)
			elif rel < -4.0 and b.speed > a.speed + 6.0 and a.stun <= 0.0:
				takedown(a, b)


func takedown(victim: CarState, by: CarState) -> void:
	victim.stun = 1.2
	victim.speed *= 0.55
	victim.heading += randf_range(-0.55, 0.55)
	victim.drifting = false
	victim.drift_score = 0.0
	shake = maxf(shake, 0.55)
	spawn_puff(victim.pos)
	if by.is_player:
		var bonus := 15000
		career["takedowns"] = int(career.get("takedowns", 0)) + 1
		add_money(bonus)
		flash("TAKEDOWN!  +%s" % format_money(bonus), 1.3)
		play_action("res://assets/sfx/crash.wav", -4.0)
		save_career()
	elif victim.is_player:
		flash("TAKEN OUT", 1.3)
		play_action("res://assets/sfx/crash.wav", -3.0)


## Called from advance() when the road edge clamps a car.
func wall_hit(c: CarState, delta: float) -> void:
	c.speed *= 1.0 - clampf(2.6 * delta, 0.0, 0.45)
	if c.into_wall > 0.45:
		c.wall_t += delta
		if c.is_player:
			shake = maxf(shake, 0.35)
			if c.wall_t > 0.7:
				c.wall_t = 0.0
				play_action("res://assets/sfx/crash.wav", -10.0)
	elif c.is_player:
		shake = maxf(shake, 0.12)


# ------------------------------------------------------------ drift scoring
func drift_tier(score: float) -> int:
	if score >= 300.0:
		return 3
	if score >= 170.0:
		return 2
	if score >= 80.0:
		return 1
	return 0


func drift_tier_name(t: int) -> String:
	match t:
		3:
			return "PERFECT DRIFT"
		2:
			return "GOOD DRIFT"
		1:
			return "NICE DRIFT"
	return "DRIFT"


## Converts a finished drift into money and a nitro payout.
func bank_drift(p: CarState) -> void:
	if p.drift_score <= 1.0:
		p.drift_score = 0.0
		return
	var tier := drift_tier(p.drift_score)
	var payout := int(p.drift_score * 9.0) * maxi(1, tier)
	p.nitro = min(1.0, p.nitro + 0.06 * float(tier))
	career["drift_total"] = int(career.get("drift_total", 0)) + int(p.drift_score)
	add_money(payout)
	flash("%s  +%s" % [drift_tier_name(tier), format_money(payout)], 1.1)
	on_drift_banked(tier, int(p.drift_score * 1.8))
	if tier >= 2:
		shake = maxf(shake, 0.3)
	play_action("res://assets/sfx/tire_skid_loop.wav", -8.0, 1.0 + 0.1 * float(tier))
	p.drift_score = 0.0


# ------------------------------------------------------------ minimap
func _compute_track_bounds() -> void:
	if _minimap_bounds.size != Vector2.ZERO:
		return
	var mn := Vector2(1e9, 1e9)
	var mx := Vector2(-1e9, -1e9)
	for pt in track_pts:
		mn.x = minf(mn.x, pt.x)
		mn.y = minf(mn.y, pt.z)
		mx.x = maxf(mx.x, pt.x)
		mx.y = maxf(mx.y, pt.z)
	_minimap_bounds = Rect2(mn, mx - mn)


func _minimap_point(world: Vector3, box: Rect2) -> Vector2:
	var b := _minimap_bounds
	var s := minf(box.size.x / maxf(b.size.x, 1.0), box.size.y / maxf(b.size.y, 1.0))
	return Vector2(
		box.position.x + (world.x - b.position.x) * s + (box.size.x - b.size.x * s) * 0.5,
		box.position.y + (world.z - b.position.y) * s + (box.size.y - b.size.y * s) * 0.5)


func draw_minimap(c: Control) -> void:
	if track_pts.size() < 4 or player == null:
		return
	_compute_track_bounds()
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var box := Rect2(vp.x - 190.0 * s, 20.0 * s, 170.0 * s, 130.0 * s)
	c.draw_rect(box.grow(6.0 * s), Color(0, 0, 0, 0.45))
	c.draw_rect(box.grow(6.0 * s), Color(1, 1, 1, 0.18), false, 1.5 * s)
	var step := maxi(1, n_pts / 90)
	var prev := _minimap_point(track_pts[0], box)
	for i in range(step, n_pts + step, step):
		var cur := _minimap_point(track_pts[i % n_pts], box)
		c.draw_line(prev, cur, Color(0.75, 0.85, 1.0, 0.55), maxf(1.5, 2.0 * s))
		prev = cur
	for car: CarState in cars:
		var q := _minimap_point(car.pos, box)
		if car.is_player:
			c.draw_circle(q, 5.0 * s, Color(1.0, 0.85, 0.15))
			c.draw_circle(q, 2.4 * s, Color(0.1, 0.1, 0.1))
		else:
			c.draw_circle(q, 3.4 * s, Color(1.0, 0.28, 0.42, 0.95))


# ------------------------------------------------------------ extra HUD paint
func draw_boost_vignette(c: Control) -> void:
	if player == null:
		return
	var active := nitro_held() and player.nitro > 0.0 and state == GState.RACE
	if not active:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var w := 90.0 * s
	var blue := Color(0.25, 0.6, 1.0, 0.20)
	var edge := Color(0.25, 0.6, 1.0, 0.0)
	for i in 4:
		var a := blue
		a.a = blue.a * (1.0 - float(i) * 0.22)
		var t := float(i) * w * 0.34
		c.draw_rect(Rect2(0, 0, vp.x, t), Color(0, 0, 0, 0))
		c.draw_rect(Rect2(0, 0, t + 4.0, vp.y), a)
		c.draw_rect(Rect2(vp.x - t - 4.0, 0, t + 4.0, vp.y), a)
	edge.a = 0.01


func draw_drift_readout(c: Control) -> void:
	if player == null or not player.drifting or player.drift_score < 1.0:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var tier := drift_tier(player.drift_score)
	var col := Color(0.55, 0.85, 1.0)
	if tier == 2:
		col = Color(1.0, 0.82, 0.2)
	elif tier == 3:
		col = Color(1.0, 0.42, 0.75)
	var txt := "%s  %d" % [drift_tier_name(tier), int(player.drift_score)]
	var f: Font = ThemeDB.fallback_font
	var at := Vector2(vp.x * 0.5 - 150.0 * s, vp.y * 0.28)
	# draw a dark copy behind so the readout survives a bright or dark sky
	for off in [Vector2(2, 2), Vector2(-2, 2), Vector2(2, -2), Vector2(-2, -2)]:
		c.draw_string(f, at + off, txt, HORIZONTAL_ALIGNMENT_CENTER, 300.0 * s,
			int(30.0 * s), Color(0, 0, 0, 0.65))
	c.draw_string(f, at, txt, HORIZONTAL_ALIGNMENT_CENTER, 300.0 * s, int(30.0 * s), col)


func draw_money_pop(c: Control) -> void:
	if _money_pop_t <= 0.0:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var a := clampf(_money_pop_t / 1.3, 0.0, 1.0)
	var rise := (1.0 - a) * 26.0 * s
	var col := Color(0.35, 1.0, 0.55, a)
	var txt := "+" + format_money(int(_money_pop))
	c.draw_string(ThemeDB.fallback_font,
		Vector2(vp.x * 0.5 - 160.0 * s, vp.y * 0.80 - rise), txt,
		HORIZONTAL_ALIGNMENT_CENTER, 320.0 * s, int(26.0 * s), col)


func tick_money(delta: float) -> void:
	if _money_pop_t > 0.0:
		_money_pop_t = maxf(0.0, _money_pop_t - delta)
	if _garage_msg_t > 0.0:
		_garage_msg_t = maxf(0.0, _garage_msg_t - delta)


# ------------------------------------------------------------ garage screen
func open_garage() -> void:
	state = GState.GARAGE
	state_t = 0.0
	# the HUD labels are siblings drawn after the painter, so they have to be
	# hidden explicitly or the menu title sits on top of the garage
	for l: Label in [title_lbl, sub_lbl, hint_lbl, speed_lbl, lap_lbl, pos_lbl,
			time_lbl, result_lbl, count_lbl, paused_lbl]:
		if l != null:
			l.visible = false
	save_career()


func close_garage() -> void:
	var chapters: Array = STORY["chapters"]
	var won_all := chapter_index >= chapters.size() - 1
	save_career()
	garage_rects.clear()
	if won_all:
		chapter_index = 0
		career["money"] = money()
		save_career()
	state = GState.MENU
	build_cars()
	title_lbl.text = STORY["title"]
	title_lbl.visible = true
	sub_lbl.visible = true
	hint_lbl.visible = true
	speed_lbl.visible = true
	lap_lbl.visible = true
	pos_lbl.visible = true
	time_lbl.visible = true
	result_lbl.visible = false
	count_lbl.visible = false
	sub_lbl.text = "K A M P A L A"


func layout_garage(vp: Vector2) -> void:
	garage_rects.clear()
	var s := vp.y / 720.0
	var row_h := 84.0 * s
	var top := vp.y * 0.30
	for i in UPGRADES.size():
		garage_rects["up%d" % i] = Rect2(vp.x * 0.5 - 300.0 * s, top + float(i) * (row_h + 14.0 * s), 600.0 * s, row_h)
	garage_rects["go"] = Rect2(vp.x * 0.5 - 220.0 * s, top + 4.0 * (row_h + 14.0 * s) + 24.0 * s, 440.0 * s, 72.0 * s)


func draw_garage(c: Control) -> void:
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	layout_garage(vp)
	c.draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.03, 0.06, 0.82))
	var f: Font = ThemeDB.fallback_font
	var ch := current_chapter()
	var header := "GARAGE  -  after \"%s\"" % str(ch["title"])
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, vp.y * 0.15), header,
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(30.0 * s), Color(0.85, 0.92, 1.0))
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, vp.y * 0.21), format_money(money()),
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(40.0 * s), Color(0.35, 1.0, 0.55))
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, vp.y * 0.255),
		"Tap a part to buy  \u2022  1-4 on keyboard  \u2022  SPACE to race",
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(18.0 * s), Color(1, 1, 1, 0.55))
	# cloud save indicator: the player should be able to see progress is safe
	var cc := Color(0.45, 1.0, 0.6)
	var ct := "CLOUD SAVE: " + cloud_status.to_upper()
	match cloud_status:
		"syncing":
			cc = Color(1.0, 0.85, 0.35)
		"error":
			cc = Color(1.0, 0.5, 0.45)
			ct = "CLOUD SAVE: RETRYING (LOCAL SAVE SAFE)"
		"offline":
			cc = Color(1, 1, 1, 0.45)
	if cloud_detail != "" and cloud_status != "offline":
		ct += "  \u2013  " + cloud_detail
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, vp.y * 0.955), ct,
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(16.0 * s), cc)
	for i in UPGRADES.size():
		var row: Dictionary = UPGRADES[i]
		var id := str(row["id"])
		var r: Rect2 = garage_rects["up%d" % i]
		var lvl := upg(id)
		var mx := upg_max(id)
		c.draw_rect(r, Color(0.10, 0.14, 0.22, 0.92))
		c.draw_rect(r, Color(0.35, 0.55, 0.85, 0.55), false, 1.5 * s)
		c.draw_string(f, r.position + Vector2(20.0 * s, 34.0 * s), str(row["name"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, int(24.0 * s), Color(1, 1, 1))
		c.draw_string(f, r.position + Vector2(20.0 * s, 62.0 * s), str(row["desc"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, int(16.0 * s), Color(1, 1, 1, 0.55))
		# level pips
		for k in mx:
			var pr := Rect2(r.position + Vector2(210.0 * s + float(k) * 28.0 * s, 34.0 * s), Vector2(20.0 * s, 20.0 * s))
			var on := k < lvl
			c.draw_rect(pr, Color(0.35, 1.0, 0.6) if on else Color(1, 1, 1, 0.18))
		var cost := upg_cost(id)
		var label := "MAX" if cost < 0 else format_money(cost)
		var col := Color(1, 1, 1, 0.35)
		if cost >= 0:
			col = Color(0.35, 1.0, 0.55) if money() >= cost else Color(1.0, 0.45, 0.45)
		c.draw_string(f, r.position + Vector2(r.size.x - 220.0 * s, 52.0 * s), label,
			HORIZONTAL_ALIGNMENT_RIGHT, 195.0 * s, int(22.0 * s), col)
	var go: Rect2 = garage_rects["go"]
	c.draw_rect(go, Color(1.0, 0.72, 0.15, 0.92))
	c.draw_string(f, go.position + Vector2(0, go.size.y * 0.68), "RACE THE NEXT CHAPTER",
		HORIZONTAL_ALIGNMENT_CENTER, go.size.x, int(26.0 * s), Color(0.05, 0.05, 0.1))
	if _garage_msg_t > 0.0:
		c.draw_string(f, Vector2(vp.x * 0.5 - 300.0 * s, vp.y * 0.93), _garage_msg,
			HORIZONTAL_ALIGNMENT_CENTER, 600.0 * s, int(24.0 * s), Color(1.0, 0.5, 0.5))


func garage_msg(txt: String) -> void:
	_garage_msg = txt
	_garage_msg_t = 1.6


func garage_click(pos: Vector2) -> void:
	layout_garage(get_viewport().get_visible_rect().size)
	if garage_rects.get("go", Rect2()).has_point(pos):
		close_garage()
		return
	for i in UPGRADES.size():
		if (garage_rects["up%d" % i] as Rect2).has_point(pos):
			try_buy(str((UPGRADES[i] as Dictionary)["id"]))
			return


func try_buy(id: String) -> void:
	var err := buy_upgrade(id)
	if err != "":
		garage_msg(err)
		play_action("res://assets/sfx/countdown_beep.wav", -14.0, 0.7)


func garage_key(keycode: int) -> bool:
	if state != GState.GARAGE:
		return false
	match keycode:
		KEY_1, KEY_2, KEY_3, KEY_4:
			try_buy(str((UPGRADES[keycode - KEY_1] as Dictionary)["id"]))
			return true
		KEY_SPACE, KEY_ENTER, KEY_ESCAPE:
			close_garage()
			return true
	return true


# ------------------------------------------------------------ responsive HUD
## Re-anchors every HUD label for the current viewport. The base game
## hard-coded 1280x720, which put the speedo off-screen on a phone.
func layout_hud(vp: Vector2) -> void:
	_hud_vp = vp
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	var pad := 24.0 * s
	if speed_lbl != null:
		speed_lbl.add_theme_font_size_override("font_size", int(34.0 * s))
		speed_lbl.size = Vector2(220.0 * s, 46.0 * s)
		speed_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		speed_lbl.position = Vector2(vp.x - 220.0 * s - pad - 200.0 * s, vp.y - 62.0 * s - 12.0 * s)
	if lap_lbl != null:
		lap_lbl.add_theme_font_size_override("font_size", int(24.0 * s))
		lap_lbl.position = Vector2(pad, vp.y - 56.0 * s)
	if pos_lbl != null:
		pos_lbl.add_theme_font_size_override("font_size", int(28.0 * s))
		pos_lbl.position = Vector2(pad, pad)
	if time_lbl != null:
		# top centre, clear of both the position readout and the minimap
		time_lbl.add_theme_font_size_override("font_size", int(32.0 * s))
		time_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		time_lbl.size = Vector2(300.0 * s, 44.0 * s)
		time_lbl.position = Vector2(vp.x * 0.5 - 150.0 * s, pad)
	if title_lbl != null:
		title_lbl.add_theme_font_size_override("font_size", int(74.0 * s))
		title_lbl.position.y = 140.0 * s
	if sub_lbl != null:
		sub_lbl.add_theme_font_size_override("font_size", int(30.0 * s))
		sub_lbl.position.y = 220.0 * s
	if hint_lbl != null:
		hint_lbl.add_theme_font_size_override("font_size", int(22.0 * s))
		hint_lbl.position.y = 300.0 * s
	if flash_lbl != null:
		flash_lbl.add_theme_font_size_override("font_size", int(34.0 * s))
		flash_lbl.position.y = vp.y * 0.185
	if count_lbl != null:
		count_lbl.add_theme_font_size_override("font_size", int(110.0 * s))
		count_lbl.position.y = vp.y * 0.42


func hud_check_resize() -> void:
	var vp := get_viewport().get_visible_rect().size
	if vp != _hud_vp:
		layout_hud(vp)


# ------------------------------------------------------------ barriers
## Low concrete barriers with a glowing top rail, hard against the line the
## physics already clamps cars to. Without these the invisible wall feel
## arbitrary; with them a scrape reads as a scrape.
var _barrier_node: Node3D = null


func build_barriers() -> void:
	if _barrier_node != null and is_instance_valid(_barrier_node):
		_barrier_node.queue_free()
	_barrier_node = Node3D.new()
	_barrier_node.name = "Barriers"
	add_child(_barrier_node)
	# Concrete, deliberately independent of the district palette: the wall has
	# to read against both the dark tarmac and the brown ground, and the rail
	# has to contrast with the neon strip it sits on rather than match it.
	var wall_col := Color(0.58, 0.58, 0.62)
	var rail_col := Color(1.0, 0.86, 0.42)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = wall_col
	mat.roughness = 0.92
	mat.emission_enabled = true
	mat.emission = wall_col.darkened(0.6)
	mat.emission_energy_multiplier = 0.25
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	var h := 1.05
	for side in [-1.0, 1.0]:
		var inset: float = ROAD_HALF - 0.15
		for i in n_pts:
			var j := (i + 1) % n_pts
			var oi: Vector3 = right_of(i) * side * inset
			var oj: Vector3 = right_of(j) * side * inset
			var a0: Vector3 = track_pts[i] + oi
			var a1: Vector3 = track_pts[i] + oi + Vector3(0, h, 0)
			var b0: Vector3 = track_pts[j] + oj
			var b1: Vector3 = track_pts[j] + oj + Vector3(0, h, 0)
			st.set_normal(Vector3(-side, 0.0, 0.0))
			st.add_vertex(a0)
			st.add_vertex(b0)
			st.add_vertex(b1)
			st.add_vertex(a0)
			st.add_vertex(b1)
			st.add_vertex(a1)
	var walls := MeshInstance3D.new()
	walls.mesh = st.commit()
	_barrier_node.add_child(walls)
	# glowing rail on top of each barrier
	var rail := StandardMaterial3D.new()
	rail.albedo_color = rail_col
	rail.emission_enabled = true
	rail.emission = rail_col
	rail.emission_energy_multiplier = 2.6
	rail.cull_mode = BaseMaterial3D.CULL_DISABLED
	for side in [-1.0, 1.0]:
		var st2 := SurfaceTool.new()
		st2.begin(Mesh.PRIMITIVE_TRIANGLES)
		st2.set_material(rail)
		var inset: float = ROAD_HALF - 0.15
		for i in n_pts:
			var j := (i + 1) % n_pts
			var oi: Vector3 = right_of(i) * side * inset
			var oj: Vector3 = right_of(j) * side * inset
			var ai0: Vector3 = track_pts[i] + oi + Vector3(0, h, 0)
			var ai1: Vector3 = track_pts[i] + oi + Vector3(0, h + 0.16, 0)
			var bj0: Vector3 = track_pts[j] + oj + Vector3(0, h, 0)
			var bj1: Vector3 = track_pts[j] + oj + Vector3(0, h + 0.16, 0)
			st2.set_normal(Vector3(-side, 0.0, 0.0))
			st2.add_vertex(ai0)
			st2.add_vertex(bj0)
			st2.add_vertex(bj1)
			st2.add_vertex(ai0)
			st2.add_vertex(bj1)
			st2.add_vertex(ai1)
		var rm := MeshInstance3D.new()
		rm.mesh = st2.commit()
		_barrier_node.add_child(rm)


# ------------------------------------------------------------ per-chapter world
## The base game generated the circuit exactly once, at boot, so every chapter
## reused Katwe's width and layout. This tears the circuit down and rebuilds it
## for the district about to be raced.
func rebuild_world_for_chapter() -> void:
	for child in get_children():
		if child.name == "Road" or child.name == "Strip" or child.name == "StartLine":
			child.queue_free()
	track_pts.clear()
	track_tan.clear()
	cum.clear()
	build_track()
	apply_road_texture()
	build_start_line()
	build_pickups()
	# the guide/neon strips are added inside build_track, so refresh the line
	var d := current_district()
	_restyle_road(d)
	build_city()
	upgrade_sky()
	repaint_ground()
	dress_city()
	build_barriers()
	var p: Variant = player
	if p != null:
		var idx := index_at_distance(track_len - 3.0)
		p.pos = track_pts[idx]
		p.heading = atan2(track_tan[idx].x, track_tan[idx].z)
		p.vel_heading = p.heading
		p.prog = fposmod(cum[idx] - track_len, track_len)
		p.seg = idx


## Pale tyre smoke for drifts, distinct from the blue nitro puffs.
func spawn_smoke(pos: Vector3) -> void:
	var m := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.17
	sm.height = 0.34
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.72, 0.70, 0.68, 0.26)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.material = mat
	m.mesh = sm
	m.position = pos + Vector3(0, 0.28, 0)
	add_child(m)
	puffs.append({ "node": m, "life": 0.42 })
# ============================================================
#  NITRO RUSH - part p20: CLOUD CAREER SYNC (Supabase)
#
#  The career save was device-local, so a reinstall wiped the whole
#  campaign. It now also syncs to Supabase against a player_id that
#  persists across reinstalls.
#
#  This is deliberately OFFLINE-FIRST:
#    * every write goes to user:// first and always succeeds
#    * the push to Supabase is best-effort and never blocks the game
#    * a phone with no signal plays exactly as before
#
#  Security: only the publishable (anon) key ships in the APK. The table
#  has row level security keyed on the x-player-id request header, so a
#  device can only ever read or write its own row.
# ============================================================

const SB_URL := "https://myjglddakhbszhflqznf.supabase.co"
const SB_KEY := "sb_publishable_2wKbg360nER1dKGCbF0CWQ_7CNISsAu"
const SB_TABLE := "career_profiles"
const PLAYER_ID_PATH := "user://player_id.txt"

var cloud_enabled := true      # tools/screenshots turn this off for determinism
var player_id := ""
var cloud_status := "offline"     # offline | syncing | synced | error | disabled
var cloud_detail := ""
var _sync_lock := false
var _pending_push := false
var _last_push_t := 0.0
var _cloud_pull_done := false

# Deliberately not stored on the career dict: it is transport, not progress.
func init_cloud() -> void:
	player_id = _load_player_id()
	cloud_status = "offline"


## Stable per-install identity. Survives app restarts, and because it is a
## plain file it can be backed up or copied between devices by hand.
func _load_player_id() -> String:
	if FileAccess.file_exists(PLAYER_ID_PATH):
		var f := FileAccess.open(PLAYER_ID_PATH, FileAccess.READ)
		if f != null:
			var s := f.get_as_text().strip_edges()
			f.close()
			if s.length() == 36 and s.count("-") == 4:
				return s
	var made := _make_uuid()
	var w := FileAccess.open(PLAYER_ID_PATH, FileAccess.WRITE)
	if w != null:
		w.store_string(made)
		w.close()
	return made


func _make_uuid() -> String:
	# Godot has no uuid4 helper, so build one from crypto bytes
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40          # version 4
	b[8] = (b[8] & 0x3f) | 0x80          # RFC 4122 variant
	var h := ""
	for i in b.size():
		h += "%02x" % b[i]
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4),
		h.substr(16, 4), h.substr(20, 12)]


func _sb_headers() -> PackedStringArray:
	return PackedStringArray([
		"apikey: " + SB_KEY,
		"Authorization: Bearer " + SB_KEY,
		"Content-Type: application/json",
		"x-player-id: " + player_id,
		"Prefer: resolution=merge-duplicates,return=representation",
	])


func _career_body() -> Dictionary:
	return {
		"player_id": player_id,
		"chapter": chapter_index,
		"money": money(),
		"upgrades": career.get("upgrades", {}),
		"best_lap": career.get("best_lap", {}),
		"takedowns": int(career.get("takedowns", 0)),
		"drift_total": int(career.get("drift_total", 0)),
	}


# ------------------------------------------------------------ push
## Fire-and-forget upload. Safe to call as often as you like; overlapping
## requests collapse into one follow-up push.
func cloud_push() -> void:
	if player_id == "" or not cloud_enabled:
		return
	if _sync_lock:
		_pending_push = true
		return
	_sync_lock = true
	cloud_status = "syncing"
	var http := HTTPRequest.new()
	http.timeout = 8.0
	add_child(http)
	var url := "%s/rest/v1/%s?on_conflict=player_id" % [SB_URL, SB_TABLE]
	var err := http.request(url, _sb_headers(), HTTPClient.METHOD_POST,
		JSON.stringify(_career_body()))
	if err != OK:
		_sync_lock = false
		cloud_status = "error"
		cloud_detail = "no network"
		if is_instance_valid(http):
			http.queue_free()
		return
	http.request_completed.connect(_finish_push.bind(http))


## NOTE: bind() appends bound arguments to the END of the signal's own
## arguments, so `http` arrives last, not first.
func _finish_push(result: int, code: int, _h: PackedStringArray, body: PackedByteArray, http: HTTPRequest) -> void:
	_sync_lock = false
	if is_instance_valid(http):
		http.queue_free()
	if result == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300:
		cloud_status = "synced"
		cloud_detail = "saved"
	else:
		cloud_status = "error"
		cloud_detail = "push %d/%d" % [result, code]
		print("[Cloud] push failed: result=%d code=%d %s" % [result, code, body.get_string_from_utf8().left(120)])
	if _pending_push:
		_pending_push = false
		cloud_push()


# ------------------------------------------------------------ pull
## Called once at boot. If the cloud has further progress than this device,
## adopt it: that is what makes a reinstall recover the campaign.
func cloud_pull(on_done: Callable = Callable()) -> void:
	if player_id == "" or not cloud_enabled or _cloud_pull_done:
		if on_done.is_valid():
			on_done.call()
		return
	_cloud_pull_done = true
	cloud_status = "syncing"
	var http := HTTPRequest.new()
	http.timeout = 8.0
	add_child(http)
	var url := "%s/rest/v1/%s?select=*&player_id=eq.%s" % [SB_URL, SB_TABLE, player_id]
	var err := http.request(url, _sb_headers(), HTTPClient.METHOD_GET)
	if err != OK:
		if is_instance_valid(http):
			http.queue_free()
		cloud_status = "error"
		cloud_detail = "no network"
		if on_done.is_valid():
			on_done.call()
		return
	http.request_completed.connect(_finish_pull.bind(http, on_done))


func _finish_pull(result: int, code: int, _h: PackedStringArray, body: PackedByteArray, http: HTTPRequest, on_done: Callable) -> void:
	if is_instance_valid(http):
		http.queue_free()
	var ok := result == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300
	if not ok:
		cloud_status = "error"
		cloud_detail = "pull %d/%d" % [result, code]
		print("[Cloud] pull failed: result=%d code=%d" % [result, code])
		if on_done.is_valid():
			on_done.call()
		return
	var rows: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (rows is Array) or (rows as Array).is_empty():
		# nothing in the cloud yet - this device is the source of truth
		cloud_status = "synced"
		cloud_detail = "new profile"
		cloud_push()
		if on_done.is_valid():
			on_done.call()
		return
	var row: Dictionary = rows[0]
	var cloud_chapter := int(row.get("chapter", 0))
	var cloud_money := int(row.get("money", 0))
	# adopt the cloud copy only when it is genuinely further along
	if cloud_chapter > chapter_index or (cloud_chapter == chapter_index and cloud_money > money()):
		career["money"] = cloud_money
		career["upgrades"] = row.get("upgrades", career.get("upgrades", {}))
		career["best_lap"] = row.get("best_lap", career.get("best_lap", {}))
		career["takedowns"] = int(row.get("takedowns", 0))
		career["drift_total"] = int(row.get("drift_total", 0))
		chapter_index = clampi(cloud_chapter, 0, STORY["chapters"].size() - 1)
		career["chapter"] = chapter_index
		save_career()
		build_cars()
		cloud_detail = "restored chapter %d" % (chapter_index + 1)
		print("[Cloud] restored career at chapter %d with %s" % [chapter_index + 1, format_money(cloud_money)])
		flash("CLOUD SAVE RESTORED", 2.0)
	else:
		cloud_detail = "up to date"
	cloud_status = "synced"
	if on_done.is_valid():
		on_done.call()
# ============================================================
#  NITRO RUSH - part p21: REFERENCE PASS
#  Closes the specific gaps found by comparing the game against real
#  Asphalt Nitro and Need for Speed screenshots:
#
#    reference              what they do                  what this adds
#    ---------------------  ----------------------------  -------------------
#    Asphalt Nitro          solid barriers, cast shadows  proper road paint,
#                           tachometer in the corner      lit tacho cluster
#    NFS No Limits          speed-blur streaks at speed   radial speed lines
#                           DRIFT 24M chained scoring     drift chains x2..x5
#                           PROGRESS 23% bar              chapter progress bar
#                           traffic in the world          nitro pickups
#    both                   car fills ~30% of the screen  adaptive chase cam
# ============================================================

# ------------------------------------------------------------ road markings
## The road mesh was built with no UVs at all, so no texture could ever land on
## it. This rebuilds it with proper UVs, dumps a generated asphalt+markings
## texture, and gives it anisotropic filtering so it does not shimmer at speed.
var road_noise := FastNoiseLite.new()


func _make_road_strip_texture() -> ImageTexture:
	# One tile = 12 m along the road, the full carriageway across.
	var w := 256
	var h := 512
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	road_noise.seed = 1337
	road_noise.frequency = 0.06
	road_noise.fractal_octaves = 4
	for y in h:
		for x in w:
			var n := road_noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var v := 0.30 + n * 0.16
			var c := Color(v, v, v * 1.02)
			# centre dashes: 3 m of paint, 3 m of gap along the 12 m tile
			var across := absf(float(x) / float(w) - 0.5)
			if across < 0.010:
				var seg := int(float(y) / float(h) * 4.0) % 2
				if seg == 0:
					c = Color(0.92, 0.92, 0.88)
			# solid edge lines just inside the barriers
			if across > 0.472 and across < 0.492:
				c = Color(0.88, 0.88, 0.84)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)


func apply_road_texture() -> void:
	var road: MeshInstance3D = null
	for child in get_children():
		if child is MeshInstance3D and child.name == "Road":
			road = child as MeshInstance3D
			break
	if road == null or road.mesh == null:
		return
	# rebuild with UVs: u across the carriageway, v along it in metres/12
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var src: ArrayMesh = road.mesh as ArrayMesh
	if src == null:
		return
	var n := n_pts
	var dist := 0.0
	for i in n:
		var j := (i + 1) % n
		var a2: Vector3 = track_pts[i]
		var b2: Vector3 = track_pts[j]
		var ri := right_of(i)
		var rj := right_of(j)
		var v0 := dist / 12.0
		var v1 := (dist + a2.distance_to(b2)) / 12.0
		st.set_normal(Vector3.UP)
		# left/right edges carry u = 0 / 1
		st.set_uv(Vector2(0.0, v0))
		st.add_vertex(a2 - ri * ROAD_HALF)
		st.set_uv(Vector2(1.0, v0))
		st.add_vertex(a2 + ri * ROAD_HALF)
		st.set_uv(Vector2(1.0, v1))
		st.add_vertex(b2 + rj * ROAD_HALF)
		st.set_uv(Vector2(0.0, v0))
		st.add_vertex(a2 - ri * ROAD_HALF)
		st.set_uv(Vector2(1.0, v1))
		st.add_vertex(b2 + rj * ROAD_HALF)
		st.set_uv(Vector2(0.0, v1))
		st.add_vertex(b2 - rj * ROAD_HALF)
		dist += a2.distance_to(b2)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _make_road_strip_texture()
	mat.uv1_scale = Vector3(1.0, 1.0, 1.0)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	# Night districts read as wet tarmac (that is most of the NFS look);
	# daylight districts stay dry and dusty.
	var d := current_district()
	var sun_e: float = float(d.get("sun_energy", 1.5))
	var wet: float = clampf(1.0 - sun_e, 0.0, 1.0)
	mat.roughness = lerpf(0.86, 0.34, wet)
	mat.metallic = lerpf(0.0, 0.45, wet)
	mat.metallic_specular = lerpf(0.35, 0.85, wet)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	road.mesh = st.commit()
	road.set_meta("painted", true)


# ------------------------------------------------------------ speed lines
## NFS and Asphalt both sell speed with radial streaks at the frame edge.
## Drawn behind the HUD so it never fights the readouts.
var _speed_lines: Array = []


func draw_speed_lines(c: Control) -> void:
	if player == null or state != GState.RACE:
		return
	var fast: float = clampf((player.speed / MAX_SPEED - 0.45) / 0.55, 0.0, 1.0)
	var boosting := nitro_held() and player.nitro > 0.0
	if boosting:
		fast = 1.0
	if fast <= 0.02:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var centre := vp * 0.5
	var count := int(26.0 * fast) + 6
	var rng := RandomNumberGenerator.new()
	rng.seed = 991
	for i in count:
		var ang := rng.randf_range(0.0, TAU)
		var inner := rng.randf_range(0.46, 0.66) * vp.y
		var length := rng.randf_range(0.04, 0.13) * vp.y * (0.6 + fast)
		var dir := Vector2(cos(ang), sin(ang))
		var a := inner / vp.y
		var alpha := clampf((a - 0.46) * 1.6, 0.0, 1.0) * 0.34 * fast
		var col := Color(0.80, 0.92, 1.0, alpha)
		if boosting:
			col = Color(0.60, 0.84, 1.0, alpha * 1.5)
		c.draw_line(centre + dir * inner, centre + dir * (inner + length), col,
			clampf(1.0 + fast * 1.5, 1.0, 2.5))


# ------------------------------------------------------------ tachometer
## Asphalt puts a tacho in the bottom corner; NFS puts speed there. This is a
## needle cluster with a redline that reads at a glance on a phone screen.
func draw_tacho(c: Control, p: CarState) -> void:
	var vp: Vector2 = c.get_viewport_rect().size
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	var r := 62.0 * s
	var centre := Vector2(vp.x - r - 26.0 * s, vp.y - r - 26.0 * s)
	var top_speed: float = maxf(nitro_speed_of(), 1.0)
	var frac: float = clampf(p.speed / top_speed, 0.0, 1.0)
	var a0 := deg_to_rad(150.0)
	var a1 := deg_to_rad(390.0)
	c.draw_circle(centre, r + 7.0 * s, Color(0.02, 0.03, 0.05, 0.55))
	# arc track
	var segs := 44
	var prev := centre + Vector2(cos(a0), sin(a0)) * r
	for i in range(1, segs + 1):
		var t := float(i) / float(segs)
		var aa := lerpf(a0, a1, t)
		var cur := centre + Vector2(cos(aa), sin(aa)) * r
		var col := Color(0.20, 0.65, 1.0, 0.95)
		if t > 0.82:
			col = Color(1.0, 0.35, 0.30, 0.95)
		c.draw_line(prev, cur, col, 5.0 * s)
		prev = cur
	# needle
	var na := lerpf(a0, a1, frac)
	var tip := centre + Vector2(cos(na), sin(na)) * (r - 8.0 * s)
	c.draw_line(centre, tip, Color(1.0, 0.95, 0.9), 2.5 * s)
	c.draw_circle(centre, 4.0 * s, Color(1.0, 0.9, 0.4))
	# digits
	var f: Font = ThemeDB.fallback_font
	var num := "%d" % int(round(p.speed * 3.6))
	c.draw_string(f, centre + Vector2(-r, 16.0 * s), num, HORIZONTAL_ALIGNMENT_CENTER,
		r * 2.0, int(30.0 * s), Color(1, 1, 1))
	c.draw_string(f, centre + Vector2(-r, 34.0 * s), "KM/H", HORIZONTAL_ALIGNMENT_CENTER,
		r * 2.0, int(13.0 * s), Color(1, 1, 1, 0.55))


# ------------------------------------------------------------ drift chains
## NFS: "GOOD DRIFT 24M". A chained drift keeps multiplying, so stringing two
## corners together is worth chasing instead of just one long slide.
var drift_chain := 0
var drift_chain_t := 0.0
var _chain_pop := 0.0
var _chain_metres := 0


func update_drift_chain(p: CarState, delta: float) -> void:
	if p.drifting:
		drift_chain_t = 1.1
	elif drift_chain_t > 0.0:
		drift_chain_t -= delta
		if drift_chain_t <= 0.0:
			drift_chain = 0
			_chain_metres = 0
	if _chain_pop > 0.0:
		_chain_pop = maxf(0.0, _chain_pop - delta)


func on_drift_banked(tier: int, metres: int = 0) -> void:
	_chain_metres = maxi(_chain_metres, metres) if drift_chain_t > 0.0 else metres
	if drift_chain_t > 0.0:
		drift_chain = mini(drift_chain + 1, 5)
	else:
		drift_chain = 1
	_chain_pop = 0.45
	if drift_chain >= 2:
		# the money popup already shows the figure, so this only escalates
		add_money(12000 * (drift_chain - 1))
		shake = maxf(shake, 0.35)


func draw_drift_chain(c: Control) -> void:
	if drift_chain < 2 or player == null:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	var txt := "x%d   %dM" % [drift_chain, _chain_metres]
	var col := Color(1.0, 0.45, 0.78)
	if drift_chain >= 4:
		col = Color(1.0, 0.82, 0.25)
	var pop := 1.0 + _chain_pop * 0.5
	c.draw_string(ThemeDB.fallback_font,
		Vector2(vp.x * 0.5 - 150.0 * s, vp.y * 0.345), txt,
		HORIZONTAL_ALIGNMENT_CENTER, 300.0 * s, int(26.0 * s * pop), col)


# ------------------------------------------------------------ nitro pickups
## Asphalt scatters nitro canisters on the racing line. These sit on the road,
## respawn after a while, and refill boost when driven through.
const PICKUP_COUNT := 14
const PICKUP_RADIUS := 2.6
const PICKUP_REFILL := 0.34
var pickups: Array = []
var _pickup_root: Node3D = null


func build_pickups() -> void:
	if _pickup_root != null and is_instance_valid(_pickup_root):
		_pickup_root.queue_free()
	pickups.clear()
	_pickup_root = Node3D.new()
	_pickup_root.name = "Pickups"
	add_child(_pickup_root)
	if track_pts.size() < 8:
		return
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.26
	mesh.bottom_radius = 0.26
	mesh.height = 0.78
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.85, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.2, 0.8, 1.0)
	mat.emission_energy_multiplier = 1.1
	mesh.material = mat
	for i in PICKUP_COUNT:
		var d := (float(i) + 0.5) / float(PICKUP_COUNT) * track_len
		var idx := index_at_distance(d)
		var lat := sin(float(i) * 2.3) * (ROAD_HALF * 0.55)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.position = track_pts[idx] + right_of(idx) * lat + Vector3(0, 0.55, 0)
		node.rotation.z = PI * 0.5
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_pickup_root.add_child(node)
		pickups.append({ "node": node, "prog": cum[idx], "alive": true, "t": 0.0 })


func update_pickups(delta: float) -> void:
	if player == null:
		return
	for pk in pickups:
		var node: MeshInstance3D = pk["node"]
		if not is_instance_valid(node):
			continue
		if bool(pk["alive"]):
			node.rotate_y(delta * 2.2)
			var gap: float = absf(wrapf(float(pk["prog"]) - player.prog, -track_len * 0.5, track_len * 0.5))
			if gap < PICKUP_RADIUS and player.nitro < 0.98:
				pk["alive"] = false
				pk["t"] = 6.0
				node.visible = false
				player.nitro = minf(1.0, player.nitro + PICKUP_REFILL)
				play_action("res://assets/sfx/nitro_burst.wav", -14.0, 1.3)
		else:
			pk["t"] = float(pk["t"]) - delta
			if float(pk["t"]) <= 0.0:
				pk["alive"] = true
				node.visible = true


# ------------------------------------------------------------ progress bar
## NFS shows PROGRESS 23%. This shows how much of the race is left, which the
## base HUD only implied through the lap counter.
func draw_progress(c: Control) -> void:
	if player == null or state != GState.RACE:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	var frac: float = clampf(float(player.lap) / float(TOTAL_LAPS)
		+ (player.prog / maxf(track_len, 1.0)) / float(TOTAL_LAPS), 0.0, 1.0)
	var w := vp.x * 0.34
	var bar := Rect2(vp.x * 0.5 - w * 0.5, 14.0 * s, w, 9.0 * s)
	c.draw_rect(bar.grow(2.0), Color(0, 0, 0, 0.45))
	c.draw_rect(Rect2(bar.position, Vector2(bar.size.x * frac, bar.size.y)),
		Color(1.0, 0.78, 0.18, 0.95))
	var f: Font = ThemeDB.fallback_font
	c.draw_string(f, Vector2(bar.position.x + bar.size.x + 8.0 * s, bar.position.y + 9.0 * s),
		"%d%%" % int(frac * 100.0), HORIZONTAL_ALIGNMENT_LEFT, -1, int(14.0 * s),
		Color(1, 1, 1, 0.8))


# ------------------------------------------------------------ adaptive camera
## Both references keep the car big in frame. Pull the camera in at low speed
## and let it hang back at top speed, which reads faster than a fixed rig.
func camera_distance() -> float:
	if player == null:
		return 7.9
	var t: float = clampf(player.speed / maxf(top_speed(), 1.0), 0.0, 1.35)
	return lerpf(7.2, 9.6, t)
