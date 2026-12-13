extends Node3D
# ============================================================
#  NITRO RUSH - procedural arcade racer inspired by Asphalt Nitro
#  Track, cars, neon city, HUD and audio are all generated in code.
#  Godot 4.3, no external assets. Car forward = local +Z.
# ============================================================

const TOTAL_LAPS := 3
const RIVAL_COUNT := 4
const MAX_SPEED := 70.0        # m/s (~187 km/h)
const NITRO_SPEED := 92.0      # m/s (~280 km/h)
const ACCEL := 24.0
# Yaw rate the car can hold, rad/s. The old 1.6 rad/s was a 57 m minimum radius
# at any speed, so a 21 m hairpin was physically impossible without dropping
# into the barrier -- which is why the bot driver used to wedge itself into a
# corner at walking pace. 2.5 rad/s is a 21 m radius at 50 km/h and 70 m at
# 175 km/h, so a hairpin is a real braking zone and a sweeper is flat.
const TURN_RATE := 2.5
const DRIFT_TURN_RATE := 3.8
var ROAD_HALF := 10.0
# Nitro budget. A bottle is 3.6 s of boost at 0.28/s drain, and a race should
# hand out roughly five bottles' worth across drifting, rings, near misses and
# gates -- enough that a good driver boosts about a third of the lap, not all
# of it. Measured: at DRIFT_FILL 0.32 and pickups at 0.34 the meter sat at 0.97
# average and 87% of the race was spent with a full bottle nobody was using.
const NITRO_DRAIN := 0.28
const DRIFT_FILL := 0.035
const SEG := 4.0
# --- feel pass (part p19). Cars now collide, walls cost speed, drifts pay.
const CAR_RADIUS := 2.35
const DRIFT_DECAY := 2.6        # score bleeds away once a drift ends badly
const DRIFT_MULT_GAIN := 4.20
## Lateral acceleration the tyres can hold, m/s^2. 11 is a road car; this is an
## arcade racer, so it sits between a grippy road car and a race car. Tune it
## with tools/analysis.tscn: raise it and the race speeds up, lower it and the
## hairpins start to bite.
const LAT_GRIP := 19.0
## Test hook: removes the lateral grip limit so the harness can isolate other
## systems. Never set in a real build.
var turbo_free := false   # drift_score += speed * slip * this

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
var _hud_seq := 0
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
	var stuck_t := 0.0
	var stuck_prog := 0.0
	var stuck_rec := 0
	var pace_target_lap := 0.0
	var drift_score := 0.0
	var drift_dir := 0.0
	var drift_best := 0.0
	var boost_look := false
	# direction of travel, which lags behind heading while drifting
	var vel_heading := 0.0
	var slip := 0.0
	## True on the frames the nitro bottle is actually burning. The flame is a
	## visual; this is what the effects and the trail read.
	var nitro_active := false
	var into_wall := 0.0

class HUDPainter extends Control:
	var paint_cb: Callable = Callable()
	func _draw() -> void:
		if paint_cb.is_valid():
			paint_cb.call(self)

func _ready() -> void:
	randomize()
	process_mode = Node.PROCESS_MODE_ALWAYS
	# --- STAGED BOOT -------------------------------------------------------
	# This used to build the track, 89 car models, the whole city and the
	# presence pass in a single _ready(). On a low-end phone that is several
	# seconds of a black window, and on a slow enough device Android kills the
	# app for not responding before the first frame ever arrives. Everything
	# below still runs in the same order, but in slices with a frame between
	# each, so the screen is alive and drawing from the first 100 ms.
	init_cloud()
	load_career()
	set_process(true)
	_boot_stage = 0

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
	ground.name = "Ground"
	var pm := PlaneMesh.new()
	pm.size = Vector2(5000.0, 5000.0)
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.03, 0.035, 0.06)
	pm.material = gm
	ground.mesh = pm
	# The road strip is built at y = 0. A ground plane at the same height
	# z-fights it and punches black wedges through the tarmac, so the ground
	# lives just under the road surface.
	ground.position.y = -0.12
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

## Circuits are authored as a chain of legs rather than a ring of radii.
## The old version was twelve control radii around a circle, which produced a
## track that was *always turning*: measured 6% of the lap was nearly straight
## and every corner had the same radius, so a machine that never lifted could
## clear the whole circuit. Speed never changed, and a racer whose speed never
## changes has nothing to sell.
##
## A leg is one of:
##   [0, length_m, 0]      straight
##   [1, radius_m, degrees] circular arc, negative = right, positive = left
## The net turn of every circuit is exactly -360 degrees, so it closes. The
## authoring tool solves two straight lengths so the end point lands on the
## start point to within a few centimetres; rerun it when you change a corner.
## Radii span 21 m (a first-gear hairpin) to 460 m (a flat-out sweeper) and
## straights span 1 m to 850 m, which is what gives each circuit a rhythm.
const TRACK_LEGS := {
	"katwe": [
		[0, 210.4, 0], [1, 34.0, -173.3], [0, 210.4, 0], [1, 80.0, 47.4], [0, 346.7, 0], [1, 27.0, -163.1], [0, 210.4, 0], [1, 70.0, 41.1], [0, 66.5, 0], [1, 52.0, -112.1], [0, 210.4, 0],
	],
	"owino": [
		[0, 166.1, 0], [1, 24.0, -140.5], [0, 166.1, 0], [1, 58.0, 38.1], [0, 376.0, 0], [1, 21.0, -131.7], [0, 133.4, 0], [1, 48.0, -52.7], [0, 166.1, 0], [1, 76.0, 40.8], [0, 166.1, 0], [1, 30.0, -114.1], [0, 166.1, 0],
	],
	"expressway": [
		[0, 655.2, 0], [1, 200.0, -178.8], [0, 93.1, 0], [1, 330.0, 69.3], [0, 235.7, 0], [1, 62.0, -167.6], [0, 93.1, 0], [1, 420.0, 62.3], [0, 93.1, 0], [1, 150.0, -145.3], [0, 93.1, 0],
	],
	"namboole": [
		[0, 234.2, 0], [1, 38.0, -174.5], [0, 234.2, 0], [1, 170.0, 43.3], [0, 671.1, 0], [1, 35.0, -162.9], [0, 234.2, 0], [1, 140.0, 50.5], [0, 234.2, 0], [1, 55.0, -116.4], [0, 568.8, 0],
	],
	"jinja": [
		[0, 460.7, 0], [1, 190.0, -161.5], [0, 30.0, 0], [1, 250.0, 77.0], [0, 30.0, 0], [1, 70.0, -186.3], [0, 112.3, 0], [1, 230.0, 84.7], [0, 30.0, 0], [1, 165.0, -173.9], [0, 30.0, 0],
	],
	"sipi": [
		[0, 199.8, 0], [1, 28.0, -130.2], [0, 275.8, 0], [1, 95.0, 32.8], [0, 199.8, 0], [1, 23.0, -122.0], [0, 199.8, 0], [1, 72.0, -56.9], [0, 199.8, 0], [1, 115.0, 30.3], [0, 37.1, 0], [1, 26.0, -113.9], [0, 199.8, 0],
	],
	"nakawa": [
		[0, 208.7, 0], [1, 36.0, -140.2], [0, 352.4, 0], [1, 108.0, 40.6], [0, 208.7, 0], [1, 31.0, -130.9], [0, 208.7, 0], [1, 60.0, -60.8], [0, 208.7, 0], [1, 88.0, 43.5], [0, 38.7, 0], [1, 42.0, -112.2], [0, 208.7, 0],
	],
}

func build_track() -> void:
	var _d := current_district()
	var _dw: float = float(_d["width"])
	ROAD_HALF = 10.0 * _dw
	var legs: Array = TRACK_LEGS.get(str(_d.get("id", "katwe")), TRACK_LEGS["katwe"])
	# elevation profile: two whole sine cycles so the loop closes seamlessly
	var elev: float = float(_d.get("elevation", 0.0))
	var lump := func(t: float) -> float:
		if elev <= 0.01:
			return 0.0
		return elev * (0.62 * sin(t * TAU * 2.0) + 0.38 * sin(t * TAU * 3.0 + 1.1))
	# Walk the legs. `pos` is the pen, `head` the direction it is travelling in;
	# a straight advances the pen, an arc swings the direction about a centre
	# that sits perpendicular to the heading, which is what makes a hairpin a
	# hairpin instead of a bend.
	var pos := Vector2.ZERO
	var head := 0.0
	for leg: Array in legs:
		if int(leg[0]) == 0:
			var run: float = float(leg[1])
			var steps := maxi(1, int(run / SEG))
			var step_len := run / float(steps)
			for _i in steps:
				pos += Vector2(cos(head), sin(head)) * step_len
				track_pts.append(Vector3(pos.x, 0.0, pos.y))
		else:
			var rad: float = float(leg[1])
			var deg: float = float(leg[2])
			var arc_len: float = absf(deg_to_rad(deg)) * rad
			var steps := maxi(2, int(arc_len / SEG))
			var dh: float = deg_to_rad(deg) / float(steps)
			var side: float = 1.0 if deg > 0.0 else -1.0
			var centre := pos + Vector2(-sin(head), cos(head)) * rad * side
			var ang := atan2(pos.y - centre.y, pos.x - centre.x)
			for _i in steps:
				ang += dh
				pos = centre + Vector2(cos(ang), sin(ang)) * rad
				track_pts.append(Vector3(pos.x, 0.0, pos.y))
			head += deg_to_rad(deg)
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
	# The Kampala kit city (baked into chunks in p22) covers the whole lap with
	# real buildings. This stand-in only exists for the case where the kit is
	# missing, and leaving it enabled put ~190 loose boxes next to the road,
	# which read as grey slabs on the tarmac.
	var kit := get_node_or_null("KampalaCity")
	if kit != null and kit.get_child_count() > 0:
		return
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
		mi.name = "NeonBoxes_%d" % mi.get_index()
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
		# Rivals are paced off YOUR OWN LAP on this circuit.
		#
		# Two earlier versions of this line were wrong in the same direction.
		# First it was a bare speed number (0.94-1.04 x MAX_SPEED), which put
		# the field 35 s behind on a 1,643 m circuit: the AI drove at 46 m/s
		# into hairpins with no idea how fast they were. Then it was a fixed
		# fraction of the circuit's ideal lap, which is a race you win by
		# driving well once and then win by ten seconds forever.
		#
		# Now the reference is the player's best lap here. Car 1 (the chapter
		# rival, on pole) is 1.5% quicker than that, so the lead is always
		# something to chase, and the back marker is 8% slower, so there is
		# always someone to pass. Improve by a second and the field improves
		# with you, which is what makes the next lap worth driving.
		var ref_lap: float = reference_lap()
		var pace_at_ref: float = pace_for_lap(ref_lap)
		var edge := [1.015, 0.995, 0.975, 0.95]
		var slot: int = clampi(k - 1, 0, 3)
		# chapter pressure: +1.5% pace each chapter on top of your own pace,
		# so a new district is hard even at the pace you arrived with
		var climb: float = 1.0 + 0.015 * float(chapter_index)
		var jitter := randf_range(-0.008, 0.008)
		cs.ai_speed = pace_at_ref * float(edge[slot]) * climb + jitter
		cs.pace_target_lap = ref_lap * float(edge[slot])
		cs.ai_offset = randf_range(-ROAD_HALF * 0.45, ROAD_HALF * 0.45)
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
	var n := sr * 2          # samples per channel
	var bytes := PackedByteArray()
	bytes.resize(n * 4)      # 16-bit * stereo: four bytes per sample pair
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
	b2.resize(n2 * 4)        # 16-bit stereo: four bytes per sample pair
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
	# A zero-width Label clips its own text to nothing. Give every label the
	# full width by default; callers that want a box set their own size after.
	l.size = Vector2(1280, 0)
	l.custom_minimum_size = Vector2(0, 0)
	return l

func build_hud() -> void:
	# Every call has to start from an empty canvas. A second build (the watchdog
	# can rebuild the interface, and so can the boot) used to leave the first
	# set of labels in the tree: two full HUDs stacked, which on the device was
	# the menu title and a stale loading caption sitting over a live race.
	for c in get_children():
		if c is Control:
			c.queue_free()
	_hud_seq += 1
	painter = HUDPainter.new()
	painter.set_anchors_preset(Control.PRESET_FULL_RECT)
	painter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	painter.paint_cb = Callable(self, "hud_paint")
	add_child(painter)
	# The canvas painter must stay at the back of the tree: every Label is a
	# sibling added after it, so a label drawn on top wins. _show_loading()
	# re-shows hint_lbl during the in-race world build, which put the boot text
	# ("bringing out the cars...") straight through the race HUD on a phone.
	set_meta("painter_z", true)

	var booting: bool = state == GState.MENU or state == GState.GARAGE
	# A Label with no size clips its own text. These two used a CENTER_TOP
	# anchor but never set width or alignment, which left them a zero-width
	# rectangle: the boot screen was genuinely blank on a phone.
	title_lbl = make_label("NITRO RUSH", 74, Color(1.0, 0.78, 0.16))
	title_lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.position.y = 140
	title_lbl.visible = booting
	add_child(title_lbl)
	sub_lbl = make_label("K A M P A L A", 30, Color(0.25, 0.95, 0.72))
	sub_lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
	sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub_lbl.position.y = 220
	sub_lbl.visible = booting
	add_child(sub_lbl)
	# a rebuilt HUD must never inherit a stale boot/loading caption
	var hint_text := default_hint() if booting else ""
	hint_lbl = make_label(hint_text, 22, Color(1, 1, 1, 0.80))
	hint_lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
	hint_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_lbl.position.y = 330
	add_child(hint_lbl)
	count_lbl = make_label("", 120, Color(1, 1, 1))
	count_lbl.set_anchors_preset(Control.PRESET_CENTER)
	count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_lbl.visible = false
	add_child(count_lbl)
	flash_lbl = make_label("", 34, Color(0.4, 1.0, 1.0))
	flash_lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
	flash_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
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
	if state == GState.FINISH:
		# the race is over: the world keeps running behind the card, but no
		# race HUD furniture belongs on top of a result
		draw_results(c)
		draw_speed_vignette(c)
		return
	draw_story_banner(c, get_process_delta_time())
	draw_dialogue(c)
	if state == GState.RACE or state == GState.COUNTDOWN or state == GState.FINISH:
		draw_speed_vignette(c)
		draw_ghost_gap(c)
		draw_gate_marker(c)
		draw_lens_wisps(c)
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


## The menu tagline. One place, because the boot caption reuses hint_lbl and
## used to leave its last percentage on the menu.
func default_hint() -> String:
	var d: Dictionary = DISTRICTS.get(str(current_chapter().get("district", "katwe")), DISTRICTS["katwe"])
	return str(d.get("blurb", "The fastest way out of Katwe is sideways"))

## ONE authoritative HUD size. Drawing uses the painter's rect; hit-testing
## used to ask the Viewport for get_visible_rect().size independently, and with
## canvas_items stretching those are not always the same number. That is exactly
## how a touch box ends up somewhere other than the button it drew: layout_hud()
## records the size here and both the painter and handle_touch() read it back.
var _touch_vp := Vector2(1280.0, 720.0)


func touch_space() -> Vector2:
	if _hud_vp != Vector2.ZERO:
		return _hud_vp
	return _touch_vp


## True when the screen is taller than it is wide, i.e. the phone is upright.
## The game is landscape-only, but split screen, a car head unit or a mis-set
## orientation can present a portrait surface, and the landscape layout puts
## every button off the bottom edge there -- which is what "the buttons only
## work sideways" looks like.
func is_upright(vp: Vector2) -> bool:
	return vp.y > vp.x * 1.05


func layout_buttons(vp: Vector2) -> void:
	# scale off the SHORT side so one scale works in both orientations
	var s := minf(vp.x, vp.y) / 720.0
	if is_upright(vp):
		layout_buttons_upright(vp, s)
		return
	btn_rects["NITRO"] = Rect2(vp.x - 190.0 * s, vp.y - 180.0 * s, 150.0 * s, 150.0 * s)
	btn_rects["DRIFT"] = Rect2(vp.x - 360.0 * s, vp.y - 160.0 * s, 130.0 * s, 130.0 * s)
	btn_rects["BRAKE"] = Rect2(vp.x - 360.0 * s, vp.y - 300.0 * s, 130.0 * s, 100.0 * s)
	btn_rects["<"] = Rect2(30.0 * s, vp.y - 150.0 * s, 130.0 * s, 130.0 * s)
	btn_rects[">"] = Rect2(180.0 * s, vp.y - 150.0 * s, 130.0 * s, 130.0 * s)

## Thumb-friendly upright layout: steering under the left thumb, pedals under
## the right, inside the bottom quarter where a thumb actually reaches.
func layout_buttons_upright(vp: Vector2, s: float) -> void:
	var gap := 16.0 * s
	var steer_w := (vp.x - gap * 3.0) * 0.5
	var steer_h := 120.0 * s
	var row_y := vp.y - steer_h - 24.0 * s
	btn_rects["<"] = Rect2(gap, row_y, steer_w, steer_h)
	btn_rects[">"] = Rect2(gap * 2.0 + steer_w, row_y, steer_w, steer_h)
	# pedals above the steering row, so reaching for the brake never brushes
	# "steer left" on the way
	var ped_h := 96.0 * s
	var ped_w := (vp.x - gap * 4.0) / 3.0
	var ped_y := row_y - ped_h - gap
	btn_rects["BRAKE"] = Rect2(gap, ped_y, ped_w, ped_h)
	btn_rects["DRIFT"] = Rect2(gap * 2.0 + ped_w, ped_y, ped_w, ped_h)
	btn_rects["NITRO"] = Rect2(gap * 3.0 + ped_w * 2.0, ped_y, ped_w, ped_h)


## Set by the screenshot tool so the touch overlay can be judged on a desktop
## render at phone proportions.
var force_touch_ui := false


## True when the on-screen control overlay is being drawn. HUD readouts that
## would land on a pedal consult this instead of guessing.
func touch_ui_active() -> bool:
	return force_touch_ui or DisplayServer.is_touchscreen_available()


func draw_touch_buttons(c: Control) -> void:
	if not touch_ui_active():
		return
	var vp := touch_space()
	layout_buttons(vp)
	var s := minf(vp.x, vp.y) / 720.0
	for key in btn_rects:
		var r: Rect2 = btn_rects[key]
		var held: bool = btn.get(key, false)
		var col := Color(0.3, 0.9, 1.0, 0.22)
		if held:
			col = Color(1.0, 0.3, 0.5, 0.55)
		c.draw_rect(r, col)
		c.draw_rect(r, Color(1, 1, 1, 0.5), false, 2.0)
		c.draw_string(ThemeDB.fallback_font, r.position + Vector2(12.0 * s, r.size.y * 0.5 + 10.0 * s), str(key), HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 24.0 * s, int(24.0 * s), Color(1, 1, 1, 0.9))

## Next boost gate marker. A gate sitting on the road centre is only visible
## from about 80 m, which at 200 km/h is a second and a half of warning -- not
## a decision, a reflex. This puts a small orange pointer on the HUD edge when
## the next gate is off-screen or round a bend, and a distance pill when it is
## close. Nothing is drawn for a gate you can already see plainly.
func draw_gate_marker(c: Control) -> void:
	if player == null or state != GState.RACE or cam == null:
		return
	if boost_gates.is_empty():
		return
	var best: Variant = null
	var best_gap := 1e20
	for g in boost_gates:
		var gap: float = float(g["prog"]) - player.prog
		gap = wrapf(gap, -track_len * 0.5, track_len * 0.5)
		if gap < 6.0 or gap > 190.0:
			continue
		if gap < best_gap:
			best_gap = gap
			best = g
	if best == null:
		return
	var gn: MeshInstance3D = best["node"]
	if gn == null or not is_instance_valid(gn):
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var sc := vp.y / 720.0
	var world: Vector3 = gn.global_position + Vector3(0.0, 2.2, 0.0)
	var behind := cam.is_position_behind(world)
	var sp := cam.unproject_position(world)
	var margin := 90.0 * sc
	# the pointer has to stay in the part of the frame the touch controls do not
	# own, otherwise it points at the gate from on top of the steering pad
	var safe_bot := vp.y - margin
	if touch_ui_active():
		var ctl_top := vp.y
		for key in btn_rects:
			ctl_top = minf(ctl_top, (btn_rects[key] as Rect2).position.y)
		safe_bot = minf(safe_bot, ctl_top - 34.0 * sc)
	if safe_bot < margin + 60.0 * sc:
		safe_bot = vp.y * 0.55
	# the dial owns its corner; a distance pill printed through it is unreadable
	# and reads as a HUD bug, so keep the pointer out of that circle too
	var dial_r: float = tacho_radius(vp)
	var dial_c: Vector2 = tacho_centre(vp, dial_r)
	var dial := Rect2(dial_c - Vector2(dial_r, dial_r), Vector2(dial_r, dial_r) * 2.0).grow(26.0 * sc)
	var on_screen := not behind and sp.x > margin and sp.x < vp.x - margin and sp.y > margin and sp.y < safe_bot and not dial.has_point(sp)
	var col := Color(1.0, 0.80, 0.38)
	if on_screen:
		# already readable in the world: a small dark-backed distance tag under
		# it. Bare orange text on an orange sky at this size disappears.
		_pill_text(c, sp + Vector2(0.0, 26.0 * sc), "%d m" % int(best_gap), int(15.0 * sc), col)
		return
	# clamp the pointer into the safe box and point it the way you have to look
	var dir := (sp - vp * 0.5)
	if behind:
		dir = Vector2(0.0, 1.0)
	if dir.length_squared() < 1.0:
		dir = Vector2(0.0, 1.0)
	dir = dir.normalized()
	var at := Vector2(clampf(sp.x, margin, vp.x - margin), clampf(sp.y, margin, safe_bot))
	if dial.has_point(at):
		# slide it left of the dial rather than on top of it
		at.x = minf(at.x, dial.position.x - 40.0 * sc)
	var ang := dir.angle()
	var r := 13.0 * sc
	for i in 3:
		var a: float = ang + TAU / 3.0 * float(i)
		c.draw_circle(at + Vector2(cos(a), sin(a)) * r * 0.42, r * 0.42, col)
	var py := 34.0 * sc
	if at.y > safe_bot - 26.0 * sc:
		py = -26.0 * sc
	# the pill is wider than the point it marks, so keeping the anchor out of
	# the dial is not enough: the device frame caught "BOOST 8 m" half printed
	# under it. Compare the pill's own width and slide it clear.
	var half_w := 74.0 * sc
	var pill_y: float = at.y + py
	if at.x + half_w > dial.position.x and pill_y > dial.position.y - 24.0 * sc \
			and pill_y < dial.end.y + 24.0 * sc:
		at.x = maxf(margin + half_w, dial.position.x - half_w - 10.0 * sc)
	_pill_text(c, at + Vector2(0.0, py), "BOOST %d m" % int(best_gap), int(15.0 * sc), col)


## Small centred label on a dark backing. The HUD sits over a sky that is
## almost the same hue as the boost orange, so shared-glyph contrast is the
## difference between a marker and a smudge.
func _pill_text(c: Control, at: Vector2, txt: String, size: int, col: Color) -> void:
	var font := ThemeDB.fallback_font
	var w: float = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var h := float(size) * 1.25
	var box := Rect2(at + Vector2(-w * 0.5 - 7.0, -h * 0.78), Vector2(w + 14.0, h + 4.0))
	c.draw_rect(box, Color(0.05, 0.03, 0.02, 0.55))
	c.draw_string(font, at + Vector2(-w * 0.5, 0.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


## "BEST LAP  +12 m": the gap to your own best lap, in metres -- the unit a
## driver can actually act on. Positive means the ghost is ahead of you.
func draw_ghost_gap(c: Control) -> void:
	if not ghost_visible_gap or player == null or state != GState.RACE:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var txt := "BEST LAP  %+.0f m" % ghost_gap
	var col := Color(1.0, 0.45, 0.40) if ghost_gap > 0.0 else Color(0.45, 1.0, 0.55)
	# left edge, under the position readout: the top centre line is the lap
	# timer and putting this above it made the two collide the moment a lap ran
	var font := ThemeDB.fallback_font
	var w: float = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, int(16.0 * s)).x
	c.draw_rect(Rect2(20.0 * s, 72.0 * s, w + 14.0 * s, 22.0 * s), Color(0.05, 0.03, 0.02, 0.5))
	c.draw_string(font, Vector2(27.0 * s, 88.0 * s), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, int(16.0 * s), col)


func draw_nitro_meter(c: Control, p: CarState) -> void:
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	var w := 400.0 * s
	var bar_y := vp.y - 80.0 * s
	if is_upright(vp):
		# the steering pad owns the bottom strip in portrait, so the nitro bar
		# goes directly above the pedal row instead of through the wheel
		var top := vp.y
		for key in btn_rects:
			top = minf(top, (btn_rects[key] as Rect2).position.y)
		bar_y = top - 56.0 * s
		w = vp.x * 0.86
	var r := Rect2(vp.x * 0.5 - w * 0.5, bar_y, w, 34.0 * s)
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
					leave_results()
			KEY_ENTER, KEY_R:
				if state == GState.FINISH:
					leave_results()
	if event is InputEventMouseButton and event.pressed:
		if state == GState.MENU:
			begin_story()
		elif state == GState.FINISH:
			# only the CONTINUE button counts. Any tap used to restart the race
			# outright, so a thumb still on the throttle at the finish line
			# wiped the result card before it could be read.
			if result_rect.has_point(event.position):
				leave_results()
	if event is InputEventScreenTouch:
		if state == GState.MENU:
			begin_story()
		elif state == GState.FINISH:
			if event.pressed and result_rect.has_point(event.position):
				leave_results()
		else:
			handle_touch(event.index, event.pressed, event.position)
	if event is InputEventScreenDrag:
		# A finger that slides a few pixels off a button should keep it: holding
		# "steer left" and drifting a thumb is normal on a phone.
		if not touch_map.has(event.index):
			handle_touch(event.index, true, event.position)

func handle_touch(index: int, pressed: bool, pos: Vector2) -> void:
	# the same space the buttons were drawn in, never a re-derived one
	layout_buttons(touch_space())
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
## There is no story gate any more. The career fiction (intro and outro
## dialogue) used to sit between the player and the track, and it only
## advanced on an explicit tap -- two per line, one to finish the typewriter
## and one to move on -- with no timeout. While it waited, the chapter rebuild
## ran behind it. On a phone that is indistinguishable from "stuck on the
## story": the only way forward was to know to keep tapping a box that had
## already finished typing. Dropped entirely: one tap on the menu and the
## countdown starts. STORY is still the chapter table (districts, rivals,
## names) so careers and saves are unchanged.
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
	# the loading caption is hint_lbl now; restore the tagline so the next visit
	# to the menu does not show the last boot percentage
	if hint_lbl != null:
		hint_lbl.text = default_hint()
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
	if not _boot_done:
		tick_boot(delta)
		# keep the canvas repainting so the loading message is never a still
		if painter != null:
			painter.queue_redraw()
		return
	tick_perf(delta)
	tick_dialogue(delta)
	tick_story_work()
	tick_city_bake()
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
	cull_update(delta)
	if state == GState.MENU or state == GState.GARAGE:
		orbit_camera_menu(delta)
	elif state == GState.COUNTDOWN:
		state_t += delta
		update_countdown()
		for c in cars:
			update_visuals(c)
		follow_camera(delta, true)
		update_start_lights(delta)
		update_crowd(delta)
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
		update_drivetrain(player, delta)
		tick_ghost(player, delta)
		tick_nitro_fx(delta)
		tick_near_miss(delta)
		tick_slipstream(delta)
		tick_boost_gates(delta)
		tick_bursts(delta)
		for c in cars:
			update_visuals(c)
		follow_camera(delta, false)
		check_finish_order()
		step_puffs(delta)
		step_skid(delta)
		update_start_lights(delta)
		update_travel_city(delta)
		update_crowd(delta)
		update_horizon()
	elif state == GState.FINISH:
		state_t += delta
		tick_results(delta)
		for c in cars:
			if not c.finished:
				step_ai(c, delta)
		resolve_contacts(delta)
		for c in cars:
			update_visuals(c)
		follow_camera(delta, false)
		step_puffs(delta)
		step_skid(delta)
		update_travel_city(delta)
		update_crowd(delta)
		update_horizon()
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

## The lateral grip limit, applied to any car. Rivals get exactly the same
## physics as the player -- a slower rival should be slower because it drives
## worse, not because the player's tyres are quietly better.
func apply_grip(c: CarState, delta: float) -> void:
	var turn_r := yaw_radius(c)
	if turn_r <= 0.0:
		return
	var lat_cap: float = lat_grip() * (1.45 if c.drifting else 1.0)
	var vmax := sqrt(lat_cap * turn_r)
	if c.is_player and turbo_free:
		vmax = 999.0
	if c.speed > vmax:
		c.speed = maxf(vmax, c.speed - 34.0 * delta)


## Radius of the corner immediately ahead of a car, in metres, from the track
## basis. A hairpin reads as a hairpin; a straight reads as a very large radius.
func yaw_radius(c: CarState) -> float:
	if n_pts < 16:
		return 0.0
	var a: Vector3 = track_tan[clampi(c.seg, 0, n_pts - 1)]
	var b: Vector3 = track_tan[wrapi(c.seg + 14, 0, n_pts)]
	var bend := absf(angle_diff(atan2(b.x, b.z), atan2(a.x, a.z)))
	if bend < 0.02:
		return 4000.0
	var arc: float = (track_len / float(n_pts)) * 14.0
	return arc / bend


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
		# Firing the bottle is a moment, not a state: an instant kick of speed
		# plus a hard shake on the frame it starts. Holding the button then
		# sustains it. That kick is the difference between a nitro that feels
		# like a stat and one that feels like being hit in the back.
		if not p.nitro_active:
			p.nitro_active = true
			p.speed = minf(p.speed + 9.0, nitro_speed_of())
			shake = maxf(shake, 0.42)
			nitro_fire()
		p.nitro = max(0.0, p.nitro - NITRO_DRAIN * nitro_drain_mul() * delta)
		if not audio_nitro.playing:
			audio_nitro.play()
		nitro_trail(p, delta)
	else:
		p.nitro_active = false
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
	var target := top_speed() + slip_bonus()
	if boosting:
		# a full draft plus a bottle is the slingshot: this is the moment the
		# player remembers, so the tow stacks with the nitro rather than capping
		target = nitro_speed_of() + slip_bonus() * 1.5
		shake = max(shake, 0.25)
	if brake_held():
		p.speed = max(0.0, p.speed - 30.0 * delta)
	else:
		p.speed = move_toward(p.speed, target, ACCEL * accel_mul() * delta * (1.6 if boosting else 1.0))
	if p.drifting:
		p.speed = min(p.speed, top_speed() * 0.96)
	# ---- lateral grip. Until this existed the car could hold ANY radius at ANY
	# speed: measured 78% of a lap in the 180-240 km/h band with no drift and no
	# brake input, because flat-out was always the fastest way round every
	# corner. A racer with no cornering limit has no braking point, no drift
	# decision, and no speed contrast -- the car simply sat at top speed and the
	# player steered. Grip now sets the cornering speed from the real radius
	# ahead: 11 m/s^2 is a road car, 22 m/s^2 is an arcade car on slicks, and a
	# drift multiplies that by 1.45 because that is what a drift is for.
	# Anything above the limit bleeds off exactly as it would in life: over the
	# limit the car scrubs, so entering hot costs you time rather than nothing.
	apply_grip(p, delta)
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


## A rival that has been pinned for a couple of seconds -- against a barrier, in
## a pile-up behind a stopped car, or facing the wrong way after a big hit -- is
## put back on its line. Without this the field silently shrinks: measured, two
## of the four rivals finished a 3-lap race and the other two were still on lap
## 2 when the flag fell. Arcade racers all do this; players never notice it.
func recover_rival(c: CarState, delta: float) -> bool:
	# Progress, not speed: a rival grinding along a barrier at 40 km/h, or
	# circling after being spun by a collision, is still "moving" and would
	# never trip a speed test. Measured twice, some rivals were taking 60 s to
	# lap a circuit the leaders did in 26 s, and nothing recovered them.
	c.stuck_t += delta
	if c.stuck_t < 2.5:
		return false
	var moved: float = fposmod(c.prog - c.stuck_prog, track_len)
	c.stuck_prog = c.prog
	c.stuck_t = 0.0
	if moved > 20.0:
		return false
	c.stuck_rec += 1
	var idx: int = index_at_distance(c.prog)
	c.pos = point_at_distance(c.prog)
	c.heading = atan2(track_tan[idx].x, track_tan[idx].z)
	c.vel_heading = c.heading
	c.speed = 12.0
	c.slip = 0.0
	c.drifting = false
	c.stun = 0.0
	c.into_wall = 0.0
	return true


func step_ai(c: CarState, delta: float) -> void:
	if recover_rival(c, delta):
		return
	if c.stun > 0.0:
		c.speed = move_toward(c.speed, MAX_SPEED * 0.3, 30.0 * delta)
		advance(c, delta, false)
		return
	# ---- pace: a fraction of the circuit's ideal speed AT THIS POINT
	#
	# ai_speed used to be an absolute m/s figure and the AI drove at it through
	# a hairpin as happily as down a straight, so rivals spent the race in the
	# barrier and the field was 35 s behind. Now ai_speed is a multiplier on the
	# cornering ceiling, which means every rival brakes for the corner, and one
	# that is 0.95 laps like a clean fast driver rather than like a runaway.
	var pv: float = corner_cap(c.prog)
	var gap: float = player.prog - c.prog
	# rubber band: catches a rival up when it is behind, eases when it is ahead.
	# Deliberately shallow -- a field that teleports to your bumper is not a race.
	var bias: float = clampf(gap / 120.0, -0.09, 0.13)
	var target: float = pv * c.ai_speed * (1.0 + bias)
	# ---- nitro: rivals burn it out of corners like a real racer
	# Rivals used to refill at 0.05/s -- a 20 s wait per bar -- while the player
	# earns nitro from every drift and gate, so the AI could never use its own
	# boost and lost ~15% of its lap on the straights. They now charge at a rate
	# comparable to a driver who is drifting the corners, and spend it sparingly.
	if c.nitro > 0.30 and absf(angle_bend(c.prog, 70.0)) < 0.30 and c.speed > target * 0.9:
		c.nitro = maxf(0.0, c.nitro - NITRO_DRAIN * 0.8 * delta)
		target *= 1.22
		c.boost_look = true
	else:
		c.boost_look = false
		c.nitro = minf(1.0, c.nitro + 0.13 * delta)
	# braking harder than accelerating is what makes a rival look like it is
	# racing the circuit instead of the throttle
	var rate: float = (16.0 if c.boost_look else 20.0) if target >= c.speed else 26.0
	c.speed = move_toward(c.speed, target, rate * delta)
	# ---- steering: aim down the road, on a personal line
	#
	# Lookahead shrinks through a corner. A pure-pursuit driver looking 15 m
	# ahead in a hairpin turns late and runs wide, and running wide here means
	# the barrier clamp, which costs speed every frame it touches. Measured:
	# rivals were riding 6.9 m of a 7.4 m road and losing ~15% of the lap to
	# grazes nobody could see. Looking less far ahead when the corner ceiling
	# is far below the car's speed keeps the line honest.
	var tight: float = clampf((c.speed - pv) / maxf(pv, 1.0), 0.0, 1.0)
	var look_d: float = clamp(c.speed * (0.55 - 0.28 * tight), 6.0, 70.0)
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
				want_offset = clampf(other.ai_offset + side * 4.2, -ROAD_HALF * 0.50, ROAD_HALF * 0.50)
				break
	want_offset = clampf(want_offset, -ROAD_HALF * 0.50, ROAD_HALF * 0.50)
	c.ai_offset = lerpf(c.ai_offset, want_offset, delta * 1.8)
	pt += right_of(idx) * c.ai_offset
	var want := atan2(pt.x - c.pos.x, pt.z - c.pos.z)
	var diff: float = angle_diff(want, c.heading)
	c.heading += clampf(diff, -2.4 * delta, 2.4 * delta)
	# Rivals drift the corners too. Without this they cornered on grip alone
	# while the player had the 45% drift bonus, and the field finished 50%
	# behind: a rival that cannot use the game's central mechanic is not a
	# rival, it is scenery. drift_score stays at zero so they never bank money
	# or trigger the drift HUD.
	var rr := yaw_radius(c)
	c.drifting = rr < 150.0 and c.speed > 14.0
	apply_grip(c, delta)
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
	# NOTE: lap_start is deliberately NOT touched here. The branch below is
	# what measures and records the lap; an earlier version of the ghost hook
	# reset lap_start first, which made every lap time come out as 0.00 s.
	if c.is_player and race_time - c.lap_start > 1.0:
		ghost_on_lap(race_time - c.lap_start)
	c.lap += 1
	if c.lap >= TOTAL_LAPS and not c.finished:
		c.finished = true
		c.total_time = race_time
		if c.is_player:
			c.lap_start = race_time
			ghost_start_lap()
			finish_player()
	elif c.is_player and not c.finished:
		var lt := race_time - c.lap_start
		if c.best_lap < 0.0 or lt < c.best_lap:
			c.best_lap = lt
		c.lap_start = race_time
		ghost_start_lap()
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
	# the result card and the CONTINUE button are drawn by the painter now; the
	# old result_lbl dump is gone, it collided with everything on a phone
	count_lbl.visible = false
	result_lbl.visible = false

# ============================================================
#  Camera
# ============================================================
func orbit_camera_menu(delta: float) -> void:
	if cam_override or cam == null:
		return
	# nothing may read track_pts[0] before the circuit exists
	if track_pts.is_empty():
		return
	var a := menu_t * 0.15
	var c0 := track_pts[0]
	cam.position = Vector3(c0.x + cos(a) * 70.0, 34.0, c0.z + sin(a) * 70.0)
	cam.look_at(c0, Vector3.UP)

var _boost_vis := 0.0


var _cam_seg := 0


func follow_camera(delta: float, fixed: bool) -> void:
	if cam_override:
		return
	if player == null:
		return
	# ---- camera drama, the way an arcade racer sells speed
	# Three things stacked: FOV widens with speed, the camera pulls BACK as you
	# go faster, and it snaps in when the throttle is released. That combination
	# is most of why Asphalt feels violent at 300 km/h and a fixed camera at the
	# same speed feels like a Sunday drive. The pull is smoothed separately from
	# the car so it reads as the camera chasing rather than the car accelerating.
	var spd_frac: float = clampf(player.speed / MAX_SPEED, 0.0, 1.6)
	var target_fov: float = 56.0 + spd_frac * 13.0
	if player.speed > MAX_SPEED * 1.02:
		target_fov += (spd_frac - 1.02) * 26.0
	var boosting := nitro_held() and player.nitro > 0.0
	if boosting:
		target_fov += 13.0
	cam.fov = lerpf(cam.fov, clampf(target_fov, 55.0, 104.0), delta * 6.0)
	# closer and lower than the base game: the car fills more of the frame and
	# the road rushes at you, which is most of what "fast" feels like
	# Nitro pulls the camera back and drops it closer to the tarmac; lifting the
	# nose of the shot makes the horizon rush up at the player.
	_boost_vis = lerpf(_boost_vis, 1.0 if boosting else 0.0, delta * 4.0)
	# Close and low. A wide FOV pushes the car away from the lens, so the fix is
	# to bring the camera in as well: the car should fill roughly a fifth of the
	# frame height, which is the framing both references use.
	var back := 10.0 if fixed else camera_distance() + _boost_vis * 1.4
	var lift := 3.9 if fixed else 2.45 - _boost_vis * 0.3
	# speed shake: tiny, high frequency, scaled by speed and scaled again by
	# nitro. Enough that the frame is never perfectly still at 250 km/h.
	var sh := 0.012 * spd_frac + _boost_vis * 0.05
	back += sin(menu_t * 41.0) * sh
	lift += sin(menu_t * 53.0 + 1.7) * sh * 0.7
	var dir := Vector3(sin(player.vel_heading), 0.0, cos(player.vel_heading))
	var want := player.pos + dir * -back + Vector3(0, lift, 0)
	cam.position = cam.position.lerp(want, clamp(delta * 8.5, 0.0, 1.0))
	# ---- keep the lens out of the scenery. The chase camera is allowed to swing
	# wide, but when the car runs off the road it used to slide straight inside a
	# building and the frame filled with a flat wall. Clamping the lateral offset
	# from the road centre at the camera's own station is one distance compare.
	if not fixed and n_pts > 16:
		# walk back from the player's cached segment index instead of a binary
		# search: the camera is only a few segments behind the car, so this is
		# two or three compares rather than nine on every frame
		var ci := clampi(_cam_seg, 0, n_pts - 1)
		var want_d := fposmod(maxf(0.0, player.prog - back), track_len)
		# walk the cached segment forward first (the car moves forward every
		# frame), then back if the guess overshot. Walking only backwards pinned
		# the camera at the start line for the whole race, which is exactly the
		# kind of bug that looks like a graphics glitch.
		var guard := 0
		while guard < 40 and ci < n_pts - 1 and cum[mini(ci + 1, n_pts - 1)] <= want_d:
			ci += 1
			guard += 1
		guard = 0
		while guard < 40 and ci > 0 and cum[ci] > want_d:
			ci -= 1
			guard += 1
		# a lap wrap or a teleport leaves the guess nowhere near the answer: pay
		# for the binary search rather than clamp against the wrong stretch
		if absf(cum[ci] - want_d) > track_len * 0.2:
			ci = index_at_distance(want_d)
		_cam_seg = ci
		var cen: Vector3 = track_pts[ci]
		var off := cam.position - cen
		var lat := Vector3(off.x, 0.0, off.z)
		var max_lat := ROAD_HALF + 5.0
		if lat.length_squared() > max_lat * max_lat:
			lat = lat.normalized() * max_lat
			cam.position = cen + lat + Vector3(0.0, off.y, 0.0)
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
	# Low-end fast path. Body roll, squash, wheel spin, skid ribbons and dust are
	# per-car cosmetic work done every frame for every car. On POTATO and LOW
	# the rivals are already drawn as distance proxies for most of the lap, so
	# all of that animation is spent on something the player cannot resolve:
	# measured at ~135 us of the ~510 us per-frame CPU budget on this machine,
	# and the phone this targets is several times slower. The player's own car
	# keeps its full treatment -- that is the one the eye is locked on.
	if not c.is_player and quality <= Q.LOW:
		c.node.rotation.y = c.heading
		return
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
	# The front wheels were found by walking the node's children (and calling
	# has_meta on each) every frame, even though they never change. The car
	# builder now records them once.
	var fw: Variant = c.node.get_meta("front_wheels", [])
	for w in fw:
		if w is Node3D and is_instance_valid(w):
			(w as Node3D).rotation.y = lerpf((w as Node3D).rotation.y, steer_vis * 0.45, 0.3)
	# body roll, dive, squat and the skid ribbons (part p22)
	presence_visuals(c, maxf(get_process_delta_time(), 0.0001))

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
	# Counting .glb files via DirAccess worked on desktop but reported zero on
	# the web export, where the pack holds imported scenes and the source .glb
	# files are not listed -- the whole fleet fell back to grey boxes. The GLBs
	# are gated on ResourceLoader.exists() at load time anyway, so probe the
	# first model instead of the directory.
	fleet_ready = false
	for probe: Dictionary in HERO_GRID + GRID:
		if _load_model(str(probe["model"])) != null:
			fleet_ready = true
			break
	if not fleet_ready and FileAccess.file_exists(CAR_META_PATH):
		# assets are packed but under a nested name; let the loader decide
		fleet_ready = true
	print("[Fleet] models loadable=%s, %d grid slots" % [fleet_ready, GRID.size()])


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
	# The player's paint choice wins over the hero car's default colour, so what
	# they buy in the garage is what they drive.
	var hero_tint: Color = entry["color"]
	if has_method("paint_color"):
		hero_tint = paint_color()
	_apply_livery(model, hero_tint)
	_hide_baked_shadow(model)
	_hide_car_interior(model)
	_bake_car_body(model)
	var meta: Dictionary = car_meta.get(model_name + ".glb", {})
	var size: Dictionary = meta.get("size", {})
	root.set_meta("car_name", entry["name"])
	root.set_meta("car_length", float(size.get("l", 4.8)))
	root.set_meta("car_width", float(size.get("w", 2.4)))
	var wmap := _wheel_map(model)
	root.set_meta("wheels", wmap)
	root.set_meta("front_wheels", [wmap.get("fl"), wmap.get("fr")])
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
	_hide_car_interior(model)
	_bake_car_body(model)

	# Metadata for HUD / handling: real dimensions from the GLB
	var meta: Dictionary = car_meta.get(model_name + ".glb", {})
	var size: Dictionary = meta.get("size", {})
	root.set_meta("car_name", entry["name"])
	root.set_meta("car_length", float(size.get("l", 4.3)))
	root.set_meta("car_width", float(size.get("w", 1.9)))
	var wmap := _wheel_map(model)
	root.set_meta("wheels", wmap)
	root.set_meta("front_wheels", [wmap.get("fl"), wmap.get("fr")])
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
		if mesh_inst == null:
			continue
		# a MeshInstance3D can outlive its mesh when the world is torn down and
		# rebuilt mid-frame; dereferencing it is a hard crash, not a warning
		var src_mesh: Variant = mesh_inst.mesh
		if src_mesh == null or not (src_mesh is Mesh):
			continue
		for i in (src_mesh as Mesh).get_surface_count():
			var mat: Variant = mesh_inst.get_surface_override_material(i)
			if mat == null:
				mat = (src_mesh as Mesh).surface_get_material(i)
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


# Interior parts that a chase camera can never see. Each one is a draw call
## per car per pass, and cars are the largest single draw-call cost in the
## scene once the city is instanced.
const INTERIOR_MATS := ["banco", "forro", "caixa", "sombra"]


# --- Body bake -------------------------------------------------------------
# A GLB car arrives as 15 meshes with ~36 surfaces: one draw call per surface,
# for colour and again for the shadow map. The wheels are animated, so they
# stay as nodes; everything else on the body never moves relative to the car,
# so it can be merged into one mesh with one material and still look identical.
const BAKE_SKIP := ["roda_de", "roda_dd", "roda_te", "roda_td"]


func _bake_car_body(model: Node3D) -> void:
	if model.has_meta("body_baked"):
		return
	if DisplayServer.get_name() == "headless":
		# the dummy renderer gives back zero-surface meshes from SurfaceTool,
		# so there is nothing to bake in a headless run (CI soak tests)
		return
	# Group by material, not into one blob: paint, glass, chrome, lights and
	# rubber all have different metallic/roughness/emission, and collapsing
	# them into a single vertex-coloured surface turns the hero car into a
	# flat toy. Merging per material keeps the look and still removes the
	# duplicate draw calls, because a 15-mesh model usually only uses 6-8
	# materials across 36 surfaces.
	var groups := {}   # material key -> {mat, verts, norms, uvs, cols, idx}
	var sources: Array = []
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m == null or m.mesh == null:
			continue
		# parts hidden earlier (interior, baked shadow) must stay hidden: this
		# merge would otherwise put them straight back on the car
		if not m.visible:
			continue
		var skip := false
		var probe: Node = m
		while probe != null and probe != model:
			var nm := probe.name.to_lower()
			for k: String in BAKE_SKIP:
				if nm.contains(k):
					skip = true
					break
			if skip:
				break
			probe = probe.get_parent()
		if skip:
			continue
		# compose local transforms up to the model: works even when the car has
		# not been added to the scene yet, which is when it is built
		var xf := m.transform
		var par2: Node = m.get_parent()
		while par2 != null and par2 != model:
			if par2 is Node3D:
				xf = (par2 as Node3D).transform * xf
			par2 = par2.get_parent()
		var any := false
		for si in (m.mesh as Mesh).get_surface_count():
			var arr: Array = (m.mesh as Mesh).surface_get_arrays(si)
			if arr.size() < Mesh.ARRAY_MAX or arr[Mesh.ARRAY_VERTEX] == null:
				continue
			var mat: Variant = m.get_surface_override_material(si)
			if mat == null:
				mat = (m.mesh as Mesh).surface_get_material(si)
			var key := "none"
			if mat is Material:
				key = str((mat as Material).resource_name) + "|" + str((mat as Material).get_instance_id())
				if (mat as Material).resource_name.strip_edges() == "":
					# unnamed materials are compared by their albedo instead
					var c := Color(0.5, 0.5, 0.5)
					if mat is BaseMaterial3D:
						c = (mat as BaseMaterial3D).albedo_color
					key = "col%.3f_%.3f_%.3f" % [c.r, c.g, c.b]
			if not groups.has(key):
				groups[key] = { "mat": mat, "st": SurfaceTool.new() }
				(groups[key]["st"] as SurfaceTool).begin(Mesh.PRIMITIVE_TRIANGLES)
				(groups[key]["st"] as SurfaceTool).set_smooth_group(-1)
				groups[key]["verts"] = 0
			var g: Dictionary = groups[key]
			var st: SurfaceTool = g["st"]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var base: int = int(g["verts"])
			for i in verts.size():
				if norms.size() > i:
					st.set_normal((xf.basis * norms[i]).normalized())
				if uvs.size() > i:
					st.set_uv(uvs[i])
				st.add_vertex(xf * verts[i])
			if idx.size() >= 3:
				for k2 in range(0, idx.size(), 3):
					st.add_index(base + idx[k2])
					st.add_index(base + idx[k2 + 1])
					st.add_index(base + idx[k2 + 2])
			g["verts"] = base + verts.size()
			any = true
		if any:
			sources.append(m)
	if groups.is_empty():
		return
	var merged := 0
	var last: MeshInstance3D = null
	for key: String in groups:
		var g: Dictionary = groups[key]
		var mesh: ArrayMesh = (g["st"] as SurfaceTool).commit()
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		var mat: Variant = g["mat"]
		if mat is Material:
			mesh.surface_set_material(0, mat as Material)
		# every group becomes one surface of a single MeshInstance3D, so the
		# car is one node with 6-8 surfaces instead of 15 meshes with 36
		if last == null:
			var bmi := MeshInstance3D.new()
			bmi.name = "BodyBaked"
			bmi.mesh = ArrayMesh.new()
			model.add_child(bmi)
			last = bmi
		(last.mesh as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(0))
		(last.mesh as ArrayMesh).surface_set_material(merged, mesh.surface_get_material(0))
		merged += 1
	for m in sources:
		(m as Node3D).visible = false
	model.set_meta("body_baked", true)


func _hide_car_interior(model: Node3D) -> void:
	var hidden := 0
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m == null:
			continue
		var src: Variant = m.mesh
		if src == null or not (src is Mesh):
			continue
		var all_interior := true
		var has_any := false
		for si in (src as Mesh).get_surface_count():
			var mat: Variant = m.get_surface_override_material(si)
			if mat == null:
				mat = (src as Mesh).surface_get_material(si)
			if mat is StandardMaterial3D:
				has_any = true
				var rn := (mat as StandardMaterial3D).resource_name.to_lower()
				var is_int := false
				for k: String in INTERIOR_MATS:
					if rn.contains(k):
						is_int = true
						break
				if not is_int:
					all_interior = false
		if has_any and all_interior:
			m.visible = false
			hidden += 1
	if hidden > 0:
		print("[Cull] hid %d interior meshes" % hidden)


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
		# smelter haze: thick, low, and hot with dust
		"fog": 0.0034, "haze": 0.0, "sun_pitch": -34.0, "sun_yaw": 28.0,
	},
	"owino": {
		"id": "owino", "name": "OWINO", "region": "ST. BALIKUDDEMBE",
		"sky": Color(0.36, 0.40, 0.52), "horizon": Color(0.86, 0.84, 0.80),
		"ambient": Color(0.55, 0.54, 0.55), "sun": Color(1.0, 0.97, 0.90), "sun_energy": 1.9,
		"road": Color(0.24, 0.22, 0.21), "line_a": Color(1.0, 0.78, 0.15), "line_b": Color(0.95, 0.25, 0.20),
		"width": 0.74, "elevation": 0.0, "blurb": "Six thousand stalls. The tightest street circuit in the city.",
		"fog": 0.0030, "haze": 0.0, "sun_pitch": -58.0, "sun_yaw": 12.0,
	},
	"expressway": {
		"id": "expressway", "name": "ENTEBBE EXPRESSWAY", "region": "KAMPALA - ENTEBBE",
		"sky": Color(0.03, 0.05, 0.14), "horizon": Color(0.12, 0.16, 0.30),
		"ambient": Color(0.20, 0.24, 0.42), "sun": Color(0.62, 0.72, 1.0), "sun_energy": 0.55,
		"road": Color(0.09, 0.10, 0.13), "line_a": Color(0.20, 0.55, 1.0), "line_b": Color(1.0, 0.20, 0.55),
		"width": 1.15, "elevation": 0.0, "blurb": "The toll road to the airport. The lake is a rumour on your right.",
		# open water at night: thin air, long sightlines, a low moon
		"fog": 0.0011, "haze": 0.0, "sun_pitch": -12.0, "sun_yaw": 46.0,
	},
	"namboole": {
		"id": "namboole", "name": "NAMBOOLE", "region": "KIRA - NAMBOOLE",
		"sky": Color(0.24, 0.12, 0.34), "horizon": Color(0.86, 0.34, 0.44),
		"ambient": Color(0.44, 0.30, 0.46), "sun": Color(1.0, 0.62, 0.62), "sun_energy": 1.0,
		"road": Color(0.16, 0.14, 0.17), "line_a": Color(0.55, 0.25, 0.95), "line_b": Color(1.0, 0.18, 0.55),
		"width": 1.0, "elevation": 0.0, "blurb": "Mandela National Stadium's outer ring. Ekibina decides who is worth watching.",
		"fog": 0.0022, "haze": 0.0, "sun_pitch": -30.0, "sun_yaw": 74.0,
	},
	"jinja": {
		"id": "jinja", "name": "JINJA", "region": "EASTERN UGANDA",
		"sky": Color(0.28, 0.18, 0.34), "horizon": Color(1.0, 0.52, 0.22),
		"ambient": Color(0.46, 0.34, 0.40), "sun": Color(1.0, 0.66, 0.32), "sun_energy": 1.15,
		"road": Color(0.18, 0.16, 0.16), "line_a": Color(0.10, 0.85, 0.62), "line_b": Color(1.0, 0.48, 0.10),
		"width": 0.92, "elevation": 3.0, "blurb": "The source of the Nile runs downhill fast. Sugar cane trucks own the daylight.",
		# river valley: heavy warm air sitting in the bottom of the frame
		"fog": 0.0042, "haze": 0.32, "sun_pitch": -18.0, "sun_yaw": 20.0,
	},
	"sipi": {
		"id": "sipi", "name": "SIPI FALLS", "region": "MT. ELGON, MBALE",
		"sky": Color(0.22, 0.30, 0.28), "horizon": Color(0.72, 0.82, 0.76),
		"ambient": Color(0.42, 0.50, 0.46), "sun": Color(0.92, 0.96, 0.86), "sun_energy": 1.3,
		"road": Color(0.16, 0.17, 0.15), "line_a": Color(0.20, 0.80, 0.45), "line_b": Color(0.85, 0.95, 0.55),
		"width": 0.84, "elevation": 26.0, "blurb": "Coffee terraces and cliff roads. Grip is a negotiation, not a guarantee.",
		# mountain mist: the thickest air of the lot, cloud below the road
		"fog": 0.0052, "haze": 0.55, "sun_pitch": -48.0, "sun_yaw": 8.0,
	},
	"nakawa": {
		"id": "nakawa", "name": "NAKAWA CIRCUIT", "region": "NAKAWA, KAMPALA",
		"sky": Color(0.02, 0.02, 0.06), "horizon": Color(0.10, 0.10, 0.18),
		"ambient": Color(0.18, 0.20, 0.32), "sun": Color(0.60, 0.66, 1.0), "sun_energy": 0.5,
		"road": Color(0.08, 0.08, 0.10), "line_a": Color(1.0, 0.82, 0.10), "line_b": Color(0.90, 0.10, 0.15),
		"width": 1.05, "elevation": 0.0, "blurb": "A private circuit behind the industrial area. No marshals. No ambulance. No excuses.",
		"fog": 0.0018, "haze": 0.0, "sun_pitch": -26.0, "sun_yaw": 58.0,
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
	grade_district()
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
		# apply_road_texture() already painted this surface and set its
		# wet/dry roughness. Tinting it here multiplied the albedo down to
		# almost nothing and erased the lane markings with it.
		if m.has_meta("painted"):
			continue
		var mat := m.get_active_material(0)
		if not (mat is StandardMaterial3D):
			continue
		var std := mat as StandardMaterial3D
		# the wide flat dark surface under the neon strips is the road itself
		if m.mesh != null and (m.mesh as Mesh).get_surface_count() > 0 and std.emission_enabled == false \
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
	# Straight into the countdown. No dialogue, no waiting for a tap: the taps
	# that used to page through the intro are now what the player expects to
	# spend on the throttle.
	begin_race(true)


## One entry point for "start this chapter", with no story in the way.
func begin_race(fresh: bool) -> void:
	var need_build := _built_chapter != chapter_index
	_built_chapter = chapter_index
	if fresh:
		story_banner_t = 0.0
	if not need_build:
		# the boot (or the last race) already built this chapter's world
		start_race()
		return
	# The world for this chapter does not exist yet. Showing the countdown over
	# the previous chapter's track and swapping it afterwards is worse than a
	# loader: the car would start on scenery that is about to be deleted.
	_race_pending = true
	_show_loading("building %s" % str(current_chapter().get("name", "the circuit")))
	_stage_queue = ["track", "rebuild", "cars", "names"]
	_stage_work_running = true


## True while a chapter's world is being staged behind the loading line.
var _race_pending := false
var _stage_queue: Array = []
var _stage_work_running := false
var _max_stage_ms := 0


## Queued work that runs during the intro instead of in front of it.
var _story_queue: Array = []


func _defer_story(step: String) -> void:
	if not _stage_queue.has(step):
		_stage_queue.append(step)


## Runs one staged build step per frame. The loading line is on screen, so a
## step is allowed to be visible work -- but nothing here is allowed to block
## for long enough to look like a freeze. The worst step is recorded so the
## gates and the perf report can prove it.
func tick_story_work() -> void:
	if _stage_queue.is_empty():
		if _stage_work_running:
			_stage_work_running = false
			if _race_pending:
				_race_pending = false
				hide_loading()
				start_race()
		return
	var step: String = str(_stage_queue.pop_front())
	var t0 := Time.get_ticks_msec()
	_tick_story_step(step)
	var spent := Time.get_ticks_msec() - t0
	if spent > _max_stage_ms:
		_max_stage_ms = spent
	if spent > 80:
		print("[Load] step '%s' took %d ms" % [step, spent])


func _tick_story_step(step: String) -> void:
	if step == "track":
		apply_district()
		rebuild_world_for_chapter(false)
	elif step == "rebuild":
		rebuild_world_for_chapter(true)
	elif step == "cars":
		build_cars()
	elif step == "district":
		apply_district()
		_set_music(music_for_district())
	elif step == "names":
		name_the_rivals()


func after_finish(won: bool) -> void:
	var ch := current_chapter()
	# ---- prize money by finishing position (p19 economy)
	var place: int = clampi(finish_rank - 1, 0, PRIZE.size() - 1)
	var prize: int = int(PRIZE[place])
	add_money(prize)
	# No outro dialogue, but not straight to the garage either: the result card
	# is the beat that tells you what you just did. It captures its own numbers
	# here and opens the garage when the player taps CONTINUE.
	capture_result()
	if won:
		var chapters: Array = STORY["chapters"]
		chapter_index = mini(chapter_index + 1, chapters.size() - 1)
	save_career()


## Best-lap bookkeeping has to happen before the dialogue so the garage
## and the result card agree.
func commit_lap_best() -> bool:
	var ch := current_chapter()
	if player == null or player.best_lap < 0.0:
		return false
	var best: Dictionary = career.get("best_lap", {})
	var key: String = str(ch["id"])
	var old: float = float(best.get(key, 1e9))
	if player.best_lap < old:
		best[key] = player.best_lap
		career["best_lap"] = best
		add_money(25000)   # lap record bonus
		flash("NEW LAP RECORD  +%s" % format_money(25000), 1.4)
		save_career()
		return true
	save_career()
	return false
var cam_override := false
var _built_chapter := -1

# ---------------------------------------------------------------- audio
## Replaces the base game's oscillator with the generated engine, skid and
## music loops. Everything is played from res://assets so it ships in the APK.

## One track per district archetype. The career used to play race_kampala.wav
## on all seven circuits while menu_theme, race_highlands and victory sat in the
## assets unreferenced -- three of the four loops in the game were dead weight,
## and a seven-chapter career sounded like one song on loop. Each district now
## picks its own, and the two new loops (owino, expressway, sipi) are generated
## by tools/gen_audio.py.
const MUSIC_TRACK := "res://assets/music/race_kampala.wav"
const DISTRICT_MUSIC := {
	"katwe": "res://assets/music/race_kampala.wav",
	"owino": "res://assets/music/race_owino.wav",
	"expressway": "res://assets/music/race_expressway.wav",
	"namboole": "res://assets/music/race_highlands.wav",
	"jinja": "res://assets/music/race_highlands.wav",
	"sipi": "res://assets/music/race_sipi.wav",
	"nakawa": "res://assets/music/race_kampala.wav",
}

var music_player: AudioStreamPlayer = null
var action_player: AudioStreamPlayer = null
var _music_started := false


func music_for_district() -> String:
	return str(DISTRICT_MUSIC.get(str(current_district().get("id", "katwe")), MUSIC_TRACK))


func build_story_audio() -> void:
	music_player = AudioStreamPlayer.new()
	music_player.name = "MusicEngine"
	music_player.bus = "Master"
	music_player.volume_db = -13.0
	add_child(music_player)
	_set_music(music_for_district())


## Swaps the loop. Called on chapter change, where the district -- and so the
## music -- changes. Restarting from zero is deliberate: a track that picks up
## mid-phrase sounds like a radio, and this is a race start.
func _set_music(path: String) -> void:
	if music_player == null:
		return
	if music_player.playing and music_player.stream != null and music_player.stream.resource_path == path:
		return
	var track := _load_loop(path)
	if track == null:
		return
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
	{"dir": "residencial", "count": 62, "near": 12.5, "far": 30.0},
	{"dir": "comercial",   "count": 44, "near": 12.0, "far": 28.0},
	{"dir": "vegetacao",   "count": 74, "near": 10.5, "far": 30.0},
	{"dir": "mobiliario",  "count": 54, "near": 10.0, "far": 18.0},
	{"dir": "publicos",    "count": 20, "near": 14.0, "far": 32.0},
	{"dir": "energia",     "count": 22, "near": 13.0, "far": 28.0},
	{"dir": "industrial",  "count": 18, "near": 16.0, "far": 36.0},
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
##
## When instancing is available this hands off to build_kit_instances(), which
## merges each kit model to one material and draws all its copies with a
## single MultiMesh. The per-node path below is kept as a fallback: it costs
## ~12 draw calls per building and is what made the frame time swing with
## building count.
func dress_city() -> void:
	if world_dressing != null and is_instance_valid(world_dressing):
		world_dressing.queue_free()
	world_dressing = Node3D.new()
	world_dressing.name = "KampalaCity"
	add_child(world_dressing)
	# The baked path needs the scene graph to be live: called from _ready, the
	# new city node is not inside the tree yet and the merge would silently
	# fall back to ~300 individual meshes.
	if is_inside_tree():
		if build_kit_instances():
			return
	_dress_city_unbatched()


func _dress_city_unbatched() -> void:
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
			# same clearance as the batched path: half a building footprint
			pos += right * side * 6.5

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
	print("[Kampala] dressed the district with %d city pieces (unbatched fallback)" % placed)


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
			# the default 0.15 sky curve snaps from top colour to horizon colour
			# in a hard band, which read as a storm ceiling over every circuit.
			# Lift the top slightly and blend it out over a wide curve.
			# The top of the sky was the district sky colour pulled 34% of the
			# way to the horizon colour, i.e. nearly the horizon colour, on a
			# 0.48 curve: a third of every frame was a single flat value. Use the
			# district's own deep sky tone at the top, hold the warm horizon
			# band low and tight, and let a wider curve do the blend. One frame
			# now has three values in it instead of one.
			var sky_top: Color = (d["sky"] as Color).darkened(0.28)
			mat.sky_top_color = sky_top
			mat.sky_horizon_color = (d["horizon"] as Color).lerp(d["sky"] as Color, 0.12)
			mat.sky_curve = 0.19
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
	# The ground was the road colour brightened 35%, so tarmac and the dirt
	# either side of it were nearly the same value and the circuit stopped
	# reading as a ribbon at all -- on a phone capture the car looked like it
	# was driving across a flat plain. Tarmac now stays dark and the verges take
	# the district's warm earth tone, so the road is the darkest thing in the
	# lower half of the frame and the eye follows it.
	var ground_col: Color = (d["road"] as Color).lerp(d["horizon"] as Color, 0.45) * 1.15
	ground_col.a = 1.0
	for child in get_children():
		if not (child is MeshInstance3D):
			continue
		var mi := child as MeshInstance3D
		if mi.mesh is PlaneMesh and (mi.mesh as PlaneMesh).size.x >= 1000.0:
			var mat := StandardMaterial3D.new()
			mat.albedo_color = ground_col.darkened(0.42)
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
		"paint": 0,
		"chassis": 0,
		"owned_chassis": [0],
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
				# JSON has one number type, so every saved count comes back as a
				# float. Godot 4.7 stopped silently coercing those where an int
				# is expected, and a "3.0" chapter compares wrong against ints.
				for key: String in ["chapter", "takedowns", "drift_total", "paint", "chassis"]:
					if career.has(key):
						career[key] = int(career[key])
				# Array elements round-trip as floats too, so a bought car came
				# back as [0.0, 1.0] and chassis_owned(1) said false -- the
				# player was charged 220,000 again for a car they already owned.
				var oc: Variant = career.get("owned_chassis", [0])
				if oc is Array:
					var clean: Array = [0]
					for v in (oc as Array):
						clean.append(int(v))
					career["owned_chassis"] = clean
				else:
					career["owned_chassis"] = [0]
				if career.get("upgrades", {}) is Dictionary:
					var upg: Dictionary = career["upgrades"]
					for uk: String in upg.keys():
						upg[uk] = int(upg[uk])
	chapter_index = clampi(int(career.get("chapter", 0)), 0, STORY["chapters"].size() - 1)


func save_career() -> void:
	career["chapter"] = chapter_index
	career["takedowns"] = int(career.get("takedowns", 0))
	career["drift_total"] = int(career.get("drift_total", 0))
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


# ------------------------------------------------ rivals bound to your lap
## The pace multiplier a rival needs to match `target_lap` on this circuit.
## ai_speed scales the ideal-lap speed profile, and a lap time scales roughly
## with 1/pace, so the mapping is approximately reciprocal. Measured on Katwe
## (ideal 29.0 s) the real curve is flatter than 1/x -- x1.10 laps in 26.3 s
## where 1/x would predict 26.4, so a straight reciprocal is honest here.
func pace_for_lap(target_lap: float) -> float:
	# Measured on Katwe with tools/pace_bind, pace -> lap is NOT a reciprocal:
	#   pace 0.89 -> 25.5 s   pace 1.00 -> 22.0 s   pace 1.10 -> 21.3 s
	# The curve is steep below the ideal lap (the AI starts hitting corners it
	# cannot take) and flat above it, so a straight ideal/target -- which is
	# what this function used to do -- under-paces the field by 20%. Fit two
	# straight lines through those measured points instead: slope -32 s per
	# unit of pace up to 1.0, then -8 s per unit above it.
	var ideal: float = maxf(1.0, float(ideal_lap()["time"]))
	var t: float = clampf(target_lap, ideal * 0.80, ideal * 2.0)
	var pivot_lap: float = ideal * 0.765   # measured: pace 1.00 laps in 22.0 s
	var pivot_pace := 1.0
	var pace: float
	if t >= pivot_lap:
		pace = pivot_pace - (t - pivot_lap) * 0.031
	else:
		pace = pivot_pace + (pivot_lap - t) * 0.0157
	return clampf(pace, 0.60, 1.60)


## The reference lap the field is built around: your own best lap on this
## circuit, if you have set one. Until then a rival you beat last time stays
## beatable, and after that the field steps up to your pace and stops being a
## procession. Measured before this: the field sat at a fixed fraction of the
## circuit, so a good driver beat it by ten seconds forever, and a bad one was
## last forever. Neither is a race.
func reference_lap() -> float:
	var il := ideal_lap()
	var ideal: float = float(il["time"])
	var mine: float = 0.0
	# best_lap is keyed by CHAPTER id ("ch1") -- the same key commit_lap_best
	# writes. (_best_lap_by_track is a separate, district-keyed cache for the
	# ghost and is not the player's record.)
	var key: String = str(current_chapter()["id"])
	var best: Dictionary = career.get("best_lap", {})
	if best.has(key):
		mine = float(best[key])
	if mine <= 0.0 and player != null and float(player.best_lap) > 0.0:
		mine = float(player.best_lap)
	# A brand new career has no lap to be measured against, so the field is set
	# from the circuit itself: a first race you win by driving well, not by
	# turning up. Measured with the bot driver (26.0 s laps on Katwe), a ladder
	# of ideal*1.05 put the leaders on 31.5 s and handed the player a 12 s win,
	# which is not a race. At 0.98 the leaders lap ~27.5 and the win costs
	# something. A human's first attempt is slower than the bot's, so this is
	# the forgiving end of the scale, not the harsh one.
	if mine <= 0.0:
		return ideal * 0.98
	# Floor at 85% of the ideal lap. An earlier floor of 92% made the mapping
	# non-monotone -- a 25.0 s best and a 23.0 s best both clamped to 26.48 and
	# gave the same field -- and it was wrong anyway: the AI runs nitro, so it
	# can beat a solve that assumes no boost (measured: pace 0.86 laps in 25.2 s
	# against an ideal of 28.8).
	return clampf(mine, ideal * 0.85, ideal * 2.4)


# ------------------------------------------------------- rivals pace model
## The fastest a car *can* lap this circuit, per metre: a cornering ceiling at
## every point from the bend over the next 25 m, then an acceleration pass
## forward and a braking pass backward. This is the track's honest lap, and it
## is what rival pace is scaled against, so a rival is "95% of a perfect lap"
## rather than a bare speed number that says nothing about the circuit.
func ideal_lap() -> Dictionary:
	var n := n_pts
	if n < 8 or track_len <= 1.0:
		return {"time": 60.0, "vmax": PackedFloat32Array()}
	var ds: float = track_len / float(n)
	var lat: float = lat_grip() * 1.45
	# Nick the top speed a driver actually averages, not the nitro peak. Using
	# nitro_speed_of() here (331 km/h) made the ideal lap a number nobody could
	# approach: rivals have no nitro supply, so they measured 73-80% of a target
	# that assumed permanent boost, and the whole field looked slow.
	var vtop: float = top_speed() * 1.12
	var acc: float = ACCEL * accel_mul()
	var brk: float = ACCEL * 1.4
	var vmax := PackedFloat32Array()
	vmax.resize(n)
	for i in n:
		var a: Vector3 = track_tan[i]
		var b: Vector3 = track_tan[(i + maxi(2, int(25.0 / ds))) % n]
		var bend: float = absf(angle_diff(atan2(b.x, b.z), atan2(a.x, a.z)))
		var r: float = 25.0 / maxf(bend, 0.0001)
		vmax[i] = minf(vtop, sqrt(lat * r))
	for k in 2:
		for i in n:
			var j: int = (i + 1) % n
			vmax[j] = minf(vmax[j], sqrt(vmax[i] * vmax[i] + 2.0 * acc * ds))
	for k in 2:
		for i in n:
			var j: int = (i + 1) % n
			vmax[i] = minf(vmax[i], sqrt(vmax[j] * vmax[j] + 2.0 * brk * ds))
	var t := 0.0
	for i in n:
		t += ds / maxf(1.0, vmax[i])
	return {"time": t, "vmax": vmax}


## Cornering ceiling at a point, from the ideal-lap solve. Rivals cap themselves
## at this every frame: the reason the whole field used to sail into hairpins at
## 190 km/h and bounce off the barrier -- and so stop being a race -- is that
## "drive at 1.0 x ai_speed and steer" has no notion of how fast the corner is.
func corner_cap(at_prog: float) -> float:
	if _ideal_vmax.is_empty() or _ideal_len != track_len:
		var il := ideal_lap()
		_ideal_vmax = il["vmax"]
		_ideal_len = track_len
	var i: int = index_at_distance(at_prog)
	# The vmax array already contains a backward braking pass, so reading it at
	# the car's own position makes the AI brake *before* the corner rather than
	# in it. Reading the raw cornering limit instead was the difference between
	# a rival that laps cleanly and one that arrives at 300 km/h, runs wide and
	# spends most of the lap pinned against the barrier clamp.
	return float(_ideal_vmax[clampi(i, 0, _ideal_vmax.size() - 1)]) * 1.18


# ------------------------------------------------------------ derived stats
func top_speed() -> float:
	return MAX_SPEED * (1.0 + 0.05 * float(upg("engine"))) * float(chassis()["speed"])


func nitro_speed_of() -> float:
	return NITRO_SPEED * (1.0 + 0.05 * float(upg("engine")))


## Tyres get a little stickier as they are upgraded, so a maxed car can carry
## more speed into a hairpin -- the "TYRES: steering" upgrade finally does
## something you can feel, not just a turn-rate multiplier.
func lat_grip() -> float:
	return LAT_GRIP * (1.0 + 0.06 * float(upg("tyres"))) * float(chassis()["grip"])


func accel_mul() -> float:
	return (1.0 + 0.07 * float(upg("weight"))) * float(chassis()["accel"])


func turn_mul() -> float:
	return (1.0 + 0.045 * float(upg("tyres"))) * float(chassis()["turn"])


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
			# A takedown used to fire on "I am faster than you and closing",
			# which is true of EVERY OVERTAKE. The player merely passing the
			# field took out all four rivals: each lost 58% of its speed, ate a
			# 1.6 s stun and got a random heading spin, so two of them were still
			# a lap down at the flag and the race had no field left in it.
			#
			# A takedown is now a deliberate rear-end shunt: you have to be
			# genuinely faster, actually closing, and lined up behind the car -
			# within 30 degrees of its heading. Side-by-side contact is just
			# contact.
			if rel > 7.0 and a.speed > b.speed + 9.0 and b.stun <= 0.0 and _lined_up(a, b):
				takedown(b, a)
			elif rel < -7.0 and b.speed > a.speed + 9.0 and a.stun <= 0.0 and _lined_up(b, a):
				takedown(a, b)


## Is the attacker pointing at the victim's tail? A shunt from behind reads as a
## takedown; a clip alongside it does not.
func _lined_up(by: CarState, victim: CarState) -> bool:
	var h: float = absf(angle_diff(by.heading, victim.heading))
	if h > 0.30:
		return false
	var fwd := Vector3(sin(victim.heading), 0.0, cos(victim.heading))
	var to_victim: Vector3 = victim.pos - by.pos
	to_victim.y = 0.0
	return fwd.dot(to_victim.normalized()) > 0.85


func takedown(victim: CarState, by: CarState) -> void:
	# A takedown has to read as an event. Longer stun, more speed lost, a bigger
	# spin, and the camera takes a hit so the player feels they did something.
	victim.stun = 1.6
	victim.speed *= 0.42
	victim.heading += randf_range(-0.35, 0.35)
	victim.drifting = false
	victim.drift_score = 0.0
	shake = maxf(shake, 0.72)
	spawn_puff(victim.pos)
	kick_body(victim, 1.0)
	takedown_burst(victim.pos)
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


# ------------------------------------------------------------ impact burst
## A short, bright ring plus sparks at the point of contact. One shared mesh,
## one shared material, and the nodes live for a fifth of a second.
var _bursts: Array = []


func takedown_burst(pos: Vector3) -> void:
	_nitro_resources()
	for i in 7:
		var sp := MeshInstance3D.new()
		sp.mesh = _ring_mesh
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sp.position = pos + Vector3(randf_range(-0.6, 0.6), randf_range(0.2, 1.0), randf_range(-0.6, 0.6))
		sp.scale = Vector3.ONE * 0.28
		add_child(sp)
		_bursts.append({ "node": sp, "life": 0.22, "vel": Vector3(
			randf_range(-3.0, 3.0), randf_range(1.0, 4.5), randf_range(-3.0, 3.0)) })
	flash("TAKEDOWN", 0.9)


func tick_bursts(delta: float) -> void:
	if _bursts.is_empty():
		return
	var keep: Array = []
	for e: Dictionary in _bursts:
		var n: Variant = e["node"]
		if n == null or not is_instance_valid(n):
			continue
		e["life"] = float(e["life"]) - delta
		if float(e["life"]) <= 0.0:
			(n as Node).queue_free()
			continue
		keep.append(e)
		var m := n as MeshInstance3D
		m.position += (e["vel"] as Vector3) * delta
		m.scale = Vector3.ONE * (0.28 + float(e["life"]) * 1.2)
		m.transparency = clampf(1.0 - float(e["life"]) / 0.22, 0.0, 1.0)
	_bursts = keep


# ------------------------------------------------------------ slipstream
## Sit in a rival's wake and you get pulled along. This is the mechanic that
## makes NFS overtakes feel earned: follow close, build a draft, then slingshot
## past with a nitro top-up. It is also a real racing effect, not a gimmick --
## the tow is worth roughly 8 km/h at full charge.
var slip := 0.0
var _slip_msg_cd := 0.0


func tick_slipstream(delta: float) -> void:
	if player == null or state != GState.RACE:
		slip = maxf(0.0, slip - delta * 0.85)
		return
	_slip_msg_cd = maxf(0.0, _slip_msg_cd - delta)
	var fwd := Vector3(sin(player.heading), 0.0, cos(player.heading))
	var best := 0.0
	for c in cars:
		if c.is_player or c.finished:
			continue
		var rel: Vector3 = c.pos - player.pos
		var ahead: float = rel.dot(fwd)
		# must be in front, close, and roughly in line -- not off to one side
		if ahead < 2.0 or ahead > 26.0:
			continue
		var side: float = absf(rel.dot(Vector3(fwd.z, 0.0, -fwd.x)))
		var lane: float = clampf(1.0 - side / 3.4, 0.0, 1.0)
		if lane <= 0.0:
			continue
		var gap: float = clampf(1.0 - (ahead - 2.0) / 24.0, 0.0, 1.0)
		var q: float = lane * gap * clampf(player.speed / MAX_SPEED, 0.0, 1.0)
		best = maxf(best, q)
	if best > 0.12:
		# charges fast up close, bleeds slower than it builds
		slip = minf(1.0, slip + delta * (0.9 + best * 1.6))
		if slip > 0.35 and _slip_msg_cd <= 0.0 and player.speed > MAX_SPEED * 0.6:
			_slip_msg_cd = 4.5
			flash("SLIPSTREAM", 0.9)
	elif slip <= 0.0:
		slip = 0.0
	slip = maxf(0.0, slip - delta * 0.12)


## How much extra top speed the draft is worth right now (m/s).
func slip_bonus() -> float:
	return slip * 2.4


# ------------------------------------------------------------ near miss
## Threading past a rival at speed is the single most repeatable thrill in an
## arcade racer, and the base game said nothing when you did it. A near miss
## pays a little nitro, flashes, and pops the frame.
var _near_cd := 0.0


func tick_near_miss(delta: float) -> void:
	if _near_cd > 0.0:
		_near_cd -= delta
	if player == null or state != GState.RACE:
		return
	if _near_cd > 0.0 or player.speed < MAX_SPEED * 0.55:
		return
	for c in cars:
		if c.is_player or c.finished:
			continue
		var d: float = player.pos.distance_to(c.pos)
		if d < 3.05 and d > 1.35:
			_near_cd = 0.9
			player.nitro = minf(1.0, player.nitro + 0.05)
			shake = maxf(shake, 0.16)
			flash("NEAR MISS  + NITRO", 0.7)
			play_action("res://assets/sfx/whoosh.wav", -12.0)
			return


## Called from advance() when the road edge clamps a car.
func wall_hit(c: CarState, delta: float) -> void:
	c.speed *= 1.0 - clampf(2.6 * delta, 0.0, 0.45)
	if c.into_wall > 0.45:
		c.wall_t += delta
		kick_body(c, 0.35 + c.into_wall * 0.3)
		if c.is_player:
			# the harder the hit, the harder the frame shakes
			shake = maxf(shake, 0.28 + c.into_wall * 0.42)
			if c.wall_t > 0.7:
				c.wall_t = 0.0
				play_action("res://assets/sfx/crash.wav", -10.0)
	elif c.is_player:
		shake = maxf(shake, 0.12)


# ------------------------------------------------------------ nitro juice
## A burst of light and a shockwave the frame the bottle is fired, plus a
## ribbon of light under the car while it burns. Both are cheap: the shockwave
## is one ring mesh that exists for a third of a second, the trail is one
## stretched quad that follows the car. Compared with the per-puff allocation
## that used to happen in a drift, this is nothing.
static var _ring_mesh: TorusMesh = null
static var _ring_mat: StandardMaterial3D = null
static var _trail_mesh: QuadMesh = null
static var _trail_mat: StandardMaterial3D = null
var _nitro_trail: MeshInstance3D = null


func _nitro_resources() -> void:
	if _ring_mesh == null:
		_ring_mesh = TorusMesh.new()
		_ring_mesh.inner_radius = 0.62
		_ring_mesh.outer_radius = 0.78
		_ring_mesh.rings = 18
		_ring_mesh.ring_segments = 6
		_ring_mat = StandardMaterial3D.new()
		_ring_mat.albedo_color = Color(0.45, 0.80, 1.0, 0.85)
		_ring_mat.emission_enabled = true
		_ring_mat.emission = Color(0.35, 0.75, 1.0)
		_ring_mat.emission_energy_multiplier = 3.0
		_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_ring_mesh.material = _ring_mat
	if _trail_mesh == null:
		_trail_mesh = QuadMesh.new()
		_trail_mesh.size = Vector2(1.5, 9.0)
		_trail_mesh.orientation = PlaneMesh.FACE_Y
		_trail_mat = StandardMaterial3D.new()
		_trail_mat.albedo_color = Color(0.40, 0.85, 1.0, 0.55)
		_trail_mat.emission_enabled = true
		_trail_mat.emission = Color(0.30, 0.70, 1.0)
		_trail_mat.emission_energy_multiplier = 2.4
		_trail_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_trail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_trail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_trail_mesh.material = _trail_mat


## The frame the bottle is fired.
func nitro_fire() -> void:
	_nitro_resources()
	if player == null:
		return
	var ring := MeshInstance3D.new()
	ring.mesh = _ring_mesh
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = player.pos + Vector3(0, 0.45, 0)
	ring.scale = Vector3.ONE * 0.7
	add_child(ring)
	_nitro_rings.append({ "node": ring, "life": 0.34 })
	flash("NITRO", 0.5)


## A ribbon of light dragged under the car while it burns.
func nitro_trail(p: CarState, _delta: float) -> void:
	_nitro_resources()
	if _nitro_trail == null or not is_instance_valid(_nitro_trail):
		_nitro_trail = MeshInstance3D.new()
		_nitro_trail.mesh = _trail_mesh
		_nitro_trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_nitro_trail)
	_nitro_trail.visible = true
	var fwd := Vector3(sin(p.heading), 0.0, cos(p.heading))
	_nitro_trail.position = p.pos - fwd * 4.2 + Vector3(0, 0.35, 0)
	_nitro_trail.rotation.y = p.heading


var _nitro_rings: Array = []


## Expands and fades the shockwave rings. Called once a frame from the race tick.
func tick_nitro_fx(delta: float) -> void:
	if _nitro_trail != null and is_instance_valid(_nitro_trail):
		var burning: bool = player != null and player.nitro_active \
			and state == GState.RACE
		_nitro_trail.visible = burning
	if _nitro_rings.is_empty():
		return
	var keep: Array = []
	for e: Dictionary in _nitro_rings:
		var n: Variant = e["node"]
		if n == null or not is_instance_valid(n):
			continue
		e["life"] = float(e["life"]) - delta
		if float(e["life"]) <= 0.0:
			(n as Node).queue_free()
			continue
		keep.append(e)
		var t: float = 1.0 - float(e["life"]) / 0.34
		(n as Node3D).scale = Vector3.ONE * (0.7 + t * 4.2)
		var a: float = clampf(1.0 - t, 0.0, 1.0) * 0.85
		(n as MeshInstance3D).transparency = 1.0 - a
	_nitro_rings = keep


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
	# Payout was score*9*tier, which banked ~50,000 every couple of seconds of
	# drifting: a single race paid 287x the 140,000 prize for winning it, and
	# every upgrade in the game was affordable before the first corner ended.
	# Money now comes mostly from finishing; drifting is a tip, not a salary.
	var payout := int(p.drift_score * 0.55) * maxi(1, tier)
	p.nitro = min(1.0, p.nitro + 0.06 * float(tier))
	career["drift_total"] = int(career.get("drift_total", 0)) + int(p.drift_score)
	add_money(payout)
	flash("%s  +%s" % [drift_tier_name(tier), format_money(payout)], 1.1)
	on_drift_banked(tier, int(p.drift_score * 1.8))
	if tier >= 2:
		shake = maxf(shake, 0.3)
	play_action("res://assets/sfx/tire_skid_loop.wav", -8.0, 1.0 + 0.1 * float(tier))
	p.drift_score = 0.0


# ------------------------------------------------------------- the chassis
## Two cars, and the choice is real. The hatchback is the hero the story puts
## you in: light, agile, forgiving. The vaan is a heavier, faster machine with
## slower steering and less grip, bought once and then kept -- it is the reward
## the 7-chapter story was missing, and the reason to spend prize money on
## something other than a fourth engine tier.
##
## `speed` and `accel` multiply the player's own top speed and acceleration,
## `grip` and `turn` multiply cornering grip and steering rate. Rivals are
## unaffected: they race their own cars.
const CHASSIS := [
	{"id": "hero", "name": "BRAVO'S HATCHBACK", "cost": 0,
		"speed": 1.00, "accel": 1.00, "grip": 1.00, "turn": 1.00,
		"blurb": "Light and forgiving. The car that got you here."},
	{"id": "vaan", "name": "KAMPALA VAAN", "cost": 220000,
		"speed": 1.11, "accel": 0.93, "grip": 0.94, "turn": 0.90,
		"blurb": "More top end, less stick. Faster on the open road."},
]


func chassis_index() -> int:
	return clampi(int(career.get("chassis", 0)), 0, CHASSIS.size() - 1)


func chassis() -> Dictionary:
	return CHASSIS[chassis_index()]


func chassis_owned(i: int) -> bool:
	var owned: Array = career.get("owned_chassis", [0])
	for v in owned:
		if int(v) == i:
			return true
	return false


func chassis_cost(i: int) -> int:
	if i < 0 or i >= CHASSIS.size():
		return -1
	if chassis_owned(i) or i == chassis_index():
		return -1
	return int(CHASSIS[i]["cost"])


func select_chassis(i: int) -> void:
	if i < 0 or i >= CHASSIS.size() or i == chassis_index():
		return
	var cost := chassis_cost(i)
	if cost > 0 and money() < cost:
		garage_msg("NOT ENOUGH FOR THE %s" % str(CHASSIS[i]["name"]))
		play_action("res://assets/sfx/countdown_beep.wav", -14.0, 0.7)
		return
	if cost > 0:
		career["money"] = money() - cost
		var owned: Array = career.get("owned_chassis", [0])
		owned.append(i)
		career["owned_chassis"] = owned
		garage_msg("BOUGHT THE %s" % str(CHASSIS[i]["name"]))
		play_action("res://assets/sfx/reward.wav", -8.0, 1.05)
	career["chassis"] = i
	save_career()
	# the body changes, so the car has to be rebuilt -- but only the player's,
	# and only between races, which is exactly where the garage sits
	build_cars()


# ------------------------------------------------------------ paint shop
## Six paints, and the choice lives in the career save so it survives a
## reinstall and reaches the cloud save like every other career field. The
## livery pass already tints the body panels from one colour, so this is a
## re-tint rather than a new art pipeline.
const PAINTS := [
	{"name": "KATWE RED", "col": Color(0.92, 0.13, 0.16)},
	{"name": "NILE BLUE", "col": Color(0.12, 0.45, 0.95)},
	{"name": "GOLD", "col": Color(0.98, 0.74, 0.12)},
	{"name": "MATATU GREEN", "col": Color(0.16, 0.72, 0.34)},
	{"name": "NIGHT", "col": Color(0.16, 0.16, 0.20)},
	{"name": "PEARL", "col": Color(0.92, 0.93, 0.95)},
]


func paint_index() -> int:
	return clampi(int(career.get("paint", 0)), 0, PAINTS.size() - 1)


func paint_color() -> Color:
	return PAINTS[paint_index()]["col"]


func paint_cost(i: int) -> int:
	if i == paint_index():
		return -1
	return 12000


func select_paint(i: int) -> void:
	if i < 0 or i >= PAINTS.size() or i == paint_index():
		return
	var cost := paint_cost(i)
	if cost > 0 and money() < cost:
		garage_msg("NOT ENOUGH FOR THAT PAINT")
		return
	if cost > 0:
		career["money"] = money() - cost
	career["paint"] = i
	save_career()
	_repaint_player()


## Re-tints the car in place: no rebuild, so the garage does not hitch.
func _repaint_player() -> void:
	if player == null or player.node == null or not is_instance_valid(player.node):
		return
	var model := player.node.get_node_or_null("Model")
	if model != null:
		_apply_livery(model as Node3D, paint_color())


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
	# The minimap has to fit too: on a portrait phone 170*s is wider than the
	# screen. Shrink it to a fraction of the width when it has to be.
	var mm_w := minf(170.0 * s, vp.x * 0.42)
	var mm_h := mm_w * 0.76
	var box := Rect2(maxf(10.0 * s, vp.x - mm_w - 20.0 * s), 20.0 * s, mm_w, mm_h)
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
	# Each band is offset by 4 px, which left a 4 px gap between them and read
	# as four separate translucent columns down the side of the frame at night.
	# Overlap the bands and fade them outward instead.
	var blue := Color(0.22, 0.55, 1.0, 0.26)
	var w := 26.0 * s
	for i in 8:
		var a := blue
		a.a = blue.a * (1.0 - float(i) / 8.0)
		var t := float(i) * w
		c.draw_rect(Rect2(0.0, 0.0, t + w, vp.y), a)
		c.draw_rect(Rect2(vp.x - t - w, 0.0, t + w, vp.y), a)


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


# ------------------------------------------------------------ results card
## Finishing a race used to dump plain text on the screen and then drop the
## player into the garage mid-frame, so what you actually saw was the garage
## painter with a stray "Best lap:" caption on top of it. A race you just won
## is the one moment an arcade racer is allowed to show off: this is a proper
## card with the finishing position, the split to the car ahead, your lap, and
## the prize, and it is the thing you tap to continue.
var result_rect := Rect2()
var _result_shown_t := 0.0
var _result_place := 1
var _result_prize := 0
var _result_gap := -1.0          # seconds behind the winner, -1 = you won
var _result_best := -1.0
var _result_total := 0.0
var _result_new_best := false


func capture_result() -> void:
	# Labels are siblings drawn after the painter, so the speed readout used to
	# sit on the tarmac outside the result card. Hide the race furniture.
	for l: Label in [speed_lbl, lap_lbl, pos_lbl, time_lbl, result_lbl, count_lbl, flash_lbl]:
		if l != null:
			l.visible = false
	_result_place = finish_rank
	_result_prize = int(PRIZE[clampi(finish_rank - 1, 0, PRIZE.size() - 1)])
	_result_best = player.best_lap if player != null else -1.0
	_result_total = player.total_time if player != null else 0.0
	_result_new_best = commit_lap_best()
	# split to the car directly ahead: the number that tells you whether the
	# race was close or a walkover
	_result_gap = -1.0
	if _result_place > 1:
		var order := cars.duplicate()
		order.sort_custom(func(a, b):
			if a.lap != b.lap:
				return a.lap > b.lap
			return a.prog > b.prog)
		for i in order.size():
			var c: CarState = order[i]
			if c.is_player and i > 0:
				var ahead: CarState = order[i - 1]
				if ahead.total_time > 0.0 and player.total_time > 0.0:
					_result_gap = player.total_time - ahead.total_time
				break
	_result_shown_t = 0.0


func draw_results(c: Control) -> void:
	if player == null:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var s := minf(vp.x, vp.y) / 720.0
	var f: Font = ThemeDB.fallback_font
	var t: float = clampf(_result_shown_t / 0.35, 0.0, 1.0)
	var names := ["1st", "2nd", "3rd", "4th", "5th"]
	var w := minf(640.0 * s, vp.x * 0.90)
	# Height from the content, and computed from the SAME numbers the rows use,
	# so the button can never land on top of them. The first attempt shrunk the
	# box to a guessed constant and the CONTINUE button sat on the prize row.
	var head_h := 54.0
	var sub_h := 30.0
	var rows_top := 46.0
	var row_h := 34.0
	var rows_n := 3.0
	var best_h := 30.0 if _result_new_best else 0.0
	var btn_h := 62.0
	var pad_top := 22.0
	var pad_bot := 26.0
	var content_h := head_h + sub_h + rows_top + row_h * rows_n + best_h + btn_h + pad_top + pad_bot
	var h := minf(content_h * s, vp.y * 0.86)
	var box := Rect2(vp.x * 0.5 - w * 0.5, vp.y * 0.5 - h * 0.5, w, h)
	# slide + fade in, because a card that appears instantly reads as a glitch
	box.position.y += (1.0 - t) * 26.0 * s
	c.draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.02, 0.05, 0.62 * t))
	c.draw_rect(box.grow(3.0 * s), Color(0.0, 0.0, 0.0, 0.65 * t))
	c.draw_rect(box, Color(0.04, 0.05, 0.09, 0.94 * t))
	# a colour band across the top: gold for a win, steel for anything else
	var band: Color = Color(1.0, 0.78, 0.18) if _result_place == 1 else Color(0.55, 0.68, 0.85)
	c.draw_rect(Rect2(box.position, Vector2(box.size.x, 6.0 * s)), band)
	var y := box.position.y + 54.0 * s
	var head := "%s PLACE" % names[clampi(_result_place - 1, 0, 4)]
	c.draw_string(f, Vector2(box.position.x, y), head, HORIZONTAL_ALIGNMENT_CENTER,
		box.size.x, int(52.0 * s), band)
	y += 30.0 * s
	# The split line has to be true for every outcome. It used to claim "clear
	# of the field" on a 2nd place whenever the gap could not be computed,
	# which is the sort of small lie that makes a results screen feel fake.
	var sub := ""
	if _result_place == 1:
		var margin := _margin_to_second()
		sub = "clear of the field by %.2fs" % margin if margin > 0.0 else "race won"
	else:
		if _result_gap >= 0.0:
			sub = "%.2fs behind the car ahead" % _result_gap
		else:
			sub = "finished %s of %d" % [names[clampi(_result_place - 1, 0, 4)], cars.size()]
	c.draw_string(f, Vector2(box.position.x, y), sub, HORIZONTAL_ALIGNMENT_CENTER,
		box.size.x, int(19.0 * s), Color(0.82, 0.88, 1.0, 0.9 * t))
	# ---- stat rows
	y += 46.0 * s
	var best_txt := "%.2fs" % _result_best if _result_best >= 0.0 else "--"
	var rows := [
		["BEST LAP", best_txt],
		["RACE TIME", "%.2fs" % _result_total],
		["PRIZE", "+" + format_money(_result_prize)],
	]
	var left: float = box.position.x + 40.0 * s
	var right: float = box.end.x - 40.0 * s
	for r: Array in rows:
		c.draw_string(f, Vector2(left, y), str(r[0]), HORIZONTAL_ALIGNMENT_LEFT, -1,
			int(19.0 * s), Color(0.62, 0.70, 0.85, 0.95 * t))
		var col := Color(1, 1, 1, t)
		if str(r[0]) == "PRIZE":
			col = Color(0.35, 1.0, 0.55, t)
		c.draw_string(f, Vector2(right - 260.0 * s, y), str(r[1]), HORIZONTAL_ALIGNMENT_RIGHT,
			260.0 * s, int(22.0 * s), col)
		y += 34.0 * s
	if _result_new_best:
		y += 4.0 * s
		c.draw_string(f, Vector2(box.position.x, y), "NEW BEST LAP", HORIZONTAL_ALIGNMENT_CENTER,
			box.size.x, int(17.0 * s), Color(1.0, 0.85, 0.30, (0.6 + 0.4 * sin(menu_t * 6.0)) * t))
		y += 26.0 * s
	# ---- continue button, thumb-sized
	var bw := minf(300.0 * s, box.size.x * 0.7)
	var bh := 62.0 * s
	result_rect = Rect2(box.position.x + box.size.x * 0.5 - bw * 0.5,
		box.end.y - bh - 26.0 * s, bw, bh)
	c.draw_rect(result_rect, Color(1.0, 0.55, 0.10, 0.92 * t))
	c.draw_rect(result_rect, Color(1, 1, 1, 0.55 * t), false, 2.0 * s)
	c.draw_string(f, result_rect.position + Vector2(0, bh * 0.5 + 11.0 * s), "CONTINUE",
		HORIZONTAL_ALIGNMENT_CENTER, bw, int(26.0 * s), Color(0.06, 0.05, 0.04, t))


func _margin_to_second() -> float:
	if player == null:
		return 0.0
	var best := -1.0
	for c: CarState in cars:
		if c.is_player:
			continue
		if c.total_time > 0.0 and (best < 0.0 or c.total_time < best):
			best = c.total_time
	if best < 0.0 or player.total_time <= 0.0:
		return 0.0
	return best - player.total_time


func tick_results(delta: float) -> void:
	_result_shown_t += delta


## CONTINUE from the result card. The garage is the next beat in every arcade
## racer for a reason: it is where the prize money you just earned can be spent
## on the car that has to win the next chapter.
func leave_results() -> void:
	# a tap on the card before it has finished sliding in should not fire by
	# accident: the same thumb that crossed the line is still on the screen
	if _result_shown_t < 0.35:
		return
	open_garage()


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
	# Same scale the painter uses. This was min(w,h)/720 while draw_garage used
	# h/720, so on a portrait phone every label was drawn 78% larger than the
	# box laid out for it and the whole screen overlapped itself -- the chassis
	# row just made it obvious. Layout and paint must share one number.
	var s := vp.y / 720.0
	# Everything has to fit between the header and the footer, so row height is
	# derived from the space that is actually left. Fixed 84*s rows pushed the
	# RACE button off the bottom of a 2340x1080 phone.
	var top := vp.y * 0.27
	# Reserve the tail of the screen for the car row, the paint row and the RACE
	# button BEFORE sizing the upgrade rows: adding the chassis row pushed RACE
	# off the bottom of a 720-high screen, which the garage gate caught.
	var tail := 210.0 * s + 54.0 * s
	var budget := vp.y - top - 150.0 * s - tail
	var row_h := clampf(budget / float(UPGRADES.size()) - 10.0 * s, 44.0 * s, 74.0 * s)
	var wide := minf(600.0 * s, vp.x * 0.86)
	for i in UPGRADES.size():
		garage_rects["up%d" % i] = Rect2(vp.x * 0.5 - wide * 0.5,
			top + float(i) * (row_h + 10.0 * s), wide, row_h)
	var after := top + float(UPGRADES.size()) * (row_h + 10.0 * s)
	# chassis chooser sits between the upgrades and the paint: one row, two
	# cards, each naming the car and what it costs
	var card_w := minf(280.0 * s, (wide - 16.0 * s) * 0.5)
	for i in CHASSIS.size():
		garage_rects["chassis%d" % i] = Rect2(
			vp.x * 0.5 - (card_w * float(CHASSIS.size()) + 16.0 * s) * 0.5
				+ float(i) * (card_w + 16.0 * s),
			after + 20.0 * s, card_w, 52.0 * s)
	after += 52.0 * s + 40.0 * s
	var sw := minf(64.0 * s, (wide - 50.0 * s) / 6.0)
	var gapx := 10.0 * s
	var run := sw * 6.0 + gapx * 5.0
	for i in PAINTS.size():
		garage_rects["paint%d" % i] = Rect2(
			vp.x * 0.5 - run * 0.5 + float(i) * (sw + gapx),
			after + 34.0 * s, sw, sw)
	garage_rects["go"] = Rect2(vp.x * 0.5 - minf(220.0 * s, vp.x * 0.42),
		minf(after + 30.0 * s + sw + 12.0 * s, vp.y - 74.0 * s),
		minf(440.0 * s, vp.x * 0.84), 62.0 * s)


func draw_garage(c: Control) -> void:
	var vp: Vector2 = c.get_viewport_rect().size
	var s := vp.y / 720.0
	layout_garage(vp)
	c.draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.03, 0.06, 0.82))
	var f: Font = ThemeDB.fallback_font
	var ch := current_chapter()
	# Header stack, top to bottom, each on its own line so nothing can collide:
	#   title / wallet / stat bars / graphics / hint / upgrade rows / paint / race
	var y := vp.y * 0.075
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, y), "GARAGE  -  after \"%s\"" % str(ch["title"]),
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(26.0 * s), Color(0.85, 0.92, 1.0))
	y += 34.0 * s
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, y), format_money(money()),
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(34.0 * s), Color(0.35, 1.0, 0.55))
	# ---- stat bars: a purchase visibly moves a number instead of a pip
	y += 16.0 * s
	var stats := [
		{"label": "SPEED", "v": (top_speed() / 52.0 - 1.0) / 0.30},
		{"label": "GRIP", "v": (turn_mul() - 1.0) / 0.32},
		{"label": "NITRO", "v": float(upg("nitro")) / 3.0},
		{"label": "ACCEL", "v": (accel_mul() - 1.0) / 0.28},
	]
	var bar_w := minf(120.0 * s, vp.x * 0.13)
	var gap_b := 22.0 * s
	var total := (bar_w + gap_b) * float(stats.size()) - gap_b
	for i in stats.size():
		var st: Dictionary = stats[i]
		var x := vp.x * 0.5 - total * 0.5 + float(i) * (bar_w + gap_b)
		c.draw_string(f, Vector2(x, y), str(st["label"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, int(12.0 * s), Color(1, 1, 1, 0.62))
		var filled: float = clampf(float(st["v"]), 0.05, 1.0)
		c.draw_rect(Rect2(x, y + 4.0 * s, bar_w, 8.0 * s), Color(1, 1, 1, 0.14))
		c.draw_rect(Rect2(x, y + 4.0 * s, bar_w * filled, 8.0 * s),
			Color(0.35, 1.0, 0.6) if filled > 0.66 else Color(1.0, 0.78, 0.25))
	y += 26.0 * s
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, y),
		"GRAPHICS: %s   (Q to change)" % quality_label(),
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(15.0 * s), Color(0.55, 0.85, 1.0))
	y += 20.0 * s
	c.draw_string(f, Vector2(vp.x * 0.5 - 400.0 * s, y),
		"Tap a part to buy  \u2022  1-4 on keyboard  \u2022  SPACE to race",
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(14.0 * s), Color(1, 1, 1, 0.45))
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
		HORIZONTAL_ALIGNMENT_CENTER, 800.0 * s, int(14.0 * s), cc)
	for i in UPGRADES.size():
		var row: Dictionary = UPGRADES[i]
		var id := str(row["id"])
		var r: Rect2 = garage_rects["up%d" % i]
		var lvl := upg(id)
		var mx := upg_max(id)
		c.draw_rect(r, Color(0.10, 0.14, 0.22, 0.92))
		c.draw_rect(r, Color(0.35, 0.55, 0.85, 0.55), false, 1.5 * s)
		c.draw_string(f, r.position + Vector2(16.0 * s, 26.0 * s), str(row["name"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, int(21.0 * s), Color(1, 1, 1))
		c.draw_string(f, r.position + Vector2(16.0 * s, r.size.y - 10.0 * s), str(row["desc"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, int(13.0 * s), Color(1, 1, 1, 0.5))
		for k in mx:
			var pr := Rect2(r.position + Vector2(150.0 * s + float(k) * 24.0 * s, 24.0 * s), Vector2(18.0 * s, 18.0 * s))
			var on := k < lvl
			c.draw_rect(pr, Color(0.35, 1.0, 0.6) if on else Color(1, 1, 1, 0.18))
		var cost := upg_cost(id)
		var label := "MAX" if cost < 0 else format_money(cost)
		var col := Color(1, 1, 1, 0.35)
		if cost >= 0:
			col = Color(0.35, 1.0, 0.55) if money() >= cost else Color(1.0, 0.45, 0.45)
		# The price gets its own column to the RIGHT of the upgrade pips, and the
		# font shrinks until it fits there. On a 720-wide portrait screen the
		# pips and a 9-character money string overlapped, which read as a
		# rendering bug rather than a price. Measured, not guessed:
		# format_money() is "UGX 175,000" -- eleven glyphs.
		var price_w := r.size.x * 0.38
		var px := float(r.size.x) - price_w - 16.0 * s
		var pf := int(19.0 * s)
		while pf > 10 and f.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, pf).x > price_w:
			pf -= 1
		c.draw_string(f, r.position + Vector2(px, 40.0 * s), label,
			HORIZONTAL_ALIGNMENT_RIGHT, price_w, pf, col)
	# ---- chassis chooser
	var c0: Rect2 = garage_rects["chassis0"]
	c.draw_string(f, Vector2(vp.x * 0.5 - 300.0 * s, c0.position.y - 8.0 * s),
		"CAR", HORIZONTAL_ALIGNMENT_CENTER, 600.0 * s, int(15.0 * s),
		Color(1, 1, 1, 0.55))
	for i in CHASSIS.size():
		var cr2: Rect2 = garage_rects["chassis%d" % i]
		var picked: bool = i == chassis_index()
		var owned := chassis_owned(i)
		var cost := chassis_cost(i)
		var tint: Color = Color(0.10, 0.12, 0.18, 0.95)
		if picked:
			tint = Color(0.12, 0.30, 0.20, 0.98)
		c.draw_rect(cr2, tint)
		var edge := Color(1, 1, 1, 0.95) if picked else Color(1, 1, 1, 0.18)
		c.draw_rect(cr2, edge, false, 2.5 * s if picked else 1.5 * s)
		# "BRAVO'S HATCHBACK" is 17 glyphs and ran to the very edge of its card
		# (and past it at portrait scale). Shrink to fit rather than clip.
		var nm: String = str(CHASSIS[i]["name"])
		var nf := int(16.0 * s)
		while nf > 9 and f.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, nf).x > cr2.size.x - 12.0 * s:
			nf -= 1
		c.draw_string(f, cr2.position + Vector2(0, 24.0 * s), nm,
			HORIZONTAL_ALIGNMENT_CENTER, cr2.size.x, nf,
			Color(0.95, 0.98, 1.0) if picked else Color(0.75, 0.80, 0.88))
		var sub := "DRIVING"
		var subcol := Color(0.45, 1.0, 0.6)
		if not picked:
			if owned:
				sub = "TAP TO DRIVE"
				subcol = Color(0.7, 0.85, 1.0)
			elif cost > 0:
				sub = format_money(cost)
				subcol = Color(0.35, 1.0, 0.55) if money() >= cost else Color(1.0, 0.45, 0.45)
		c.draw_string(f, cr2.position + Vector2(0, 44.0 * s), sub,
			HORIZONTAL_ALIGNMENT_CENTER, cr2.size.x, int(14.0 * s), subcol)
	# the chosen car's character, in one line under the row
	c.draw_string(f, Vector2(vp.x * 0.5 - 320.0 * s, c0.position.y + c0.size.y + 16.0 * s),
		str(chassis()["blurb"]), HORIZONTAL_ALIGNMENT_CENTER, 640.0 * s,
		int(13.0 * s), Color(1, 1, 1, 0.45))
	# ---- paint shop row
	var first_paint: Rect2 = garage_rects["paint0"]
	c.draw_string(f, Vector2(vp.x * 0.5 - 300.0 * s, first_paint.position.y - 10.0 * s),
		"PAINT", HORIZONTAL_ALIGNMENT_CENTER, 600.0 * s, int(15.0 * s),
		Color(1, 1, 1, 0.55))
	for i in PAINTS.size():
		var pr: Rect2 = garage_rects["paint%d" % i]
		c.draw_rect(pr, PAINTS[i]["col"])
		if i == paint_index():
			c.draw_rect(pr.grow(3.0 * s), Color(1, 1, 1, 0.95), false, 2.5 * s)
			c.draw_rect(pr.grow(-pr.size.x * 0.34), Color(1, 1, 1, 0.85))
		else:
			c.draw_rect(pr, Color(0, 0, 0, 0.35), false, 1.5 * s)
		if paint_cost(i) > 0 and money() < paint_cost(i):
			c.draw_rect(pr, Color(0, 0, 0, 0.55))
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
	# the same space the garage was drawn in (see touch_space)
	layout_garage(touch_space())
	if garage_rects.get("go", Rect2()).has_point(pos):
		close_garage()
		return
	for i in CHASSIS.size():
		if (garage_rects.get("chassis%d" % i, Rect2()) as Rect2).has_point(pos):
			select_chassis(i)
			return
	for i in PAINTS.size():
		if (garage_rects["paint%d" % i] as Rect2).has_point(pos):
			select_paint(i)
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
		KEY_Q:
			flash("GRAPHICS: " + cycle_quality_pref(), 1.4)
			return true
		KEY_SPACE, KEY_ENTER, KEY_ESCAPE:
			close_garage()
			return true
	return true


# ------------------------------------------------------------ responsive HUD
## Re-anchors every HUD label for the current viewport. The base game
## hard-coded 1280x720, which put the speedo off-screen on a phone.
var _minimap_reserve := 0.0


func layout_hud(vp: Vector2) -> void:
	_hud_vp = vp
	_touch_vp = vp
	# the button rects must be current before any HUD readout is placed relative
	# to them, otherwise the first frame places labels against an empty dict and
	# they never get corrected (layout_hud only reruns on a size change)
	if touch_ui_active():
		layout_buttons(vp)
	# Scale off the short side. Deriving it from height alone made every readout
	# three times its intended size the moment the phone was upright.
	var s := clampf(minf(vp.x, vp.y) / 720.0, 0.7, 2.4)
	# The scale above follows the SHORT side of the screen, which is right for
	# every HUD readout pinned to a corner. Full-width captions are different:
	# a 20:9 phone is 1600 px wide at that height, and a 74 px * 2.2 title is
	# wider than the screen, so "NITRO RUSH" rendered as "NITRO RUS" with the
	# tagline running off the right edge. Captions get their own cap, measured
	# against the width the text actually has to fit in.
	var ws := clampf(vp.x / 1280.0, 0.5, 2.0)
	var wide_s := minf(s, ws)
	var pad := 24.0 * s
	if speed_lbl != null:
		speed_lbl.add_theme_font_size_override("font_size", int(34.0 * s))
		var spd_w := 220.0 * s
		speed_lbl.size = Vector2(spd_w, 46.0 * s)
		speed_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		# Bottom-right, but the minimap reserved 200*s to its right unconditionally,
		# which on a portrait phone (720 wide, tall enough that s is 2.17) put the
		# readout at x = -242: off the left edge entirely. Reserve the minimap's
		# space only when there is room for it.
		var reserve := 200.0 * s
		var x := vp.x - spd_w - pad - reserve
		if x < pad:
			reserve = 0.0
			x = maxf(pad, vp.x - spd_w - pad)
		_minimap_reserve = reserve
		speed_lbl.position = Vector2(x, vp.y - 62.0 * s - 12.0 * s)
		# With the touch overlay up the dial already reads speed, and the text
		# label underneath it landed on the DRIFT pedal. Same number twice was
		# never earning its space; on a phone it does not fit at all.
		speed_lbl.visible = not touch_ui_active()
	if lap_lbl != null:
		lap_lbl.add_theme_font_size_override("font_size", int(24.0 * s))
		var lap_y := vp.y - 56.0 * s
		if touch_ui_active():
			# lift it above the steering pad instead of printing it through it
			var top := vp.y
			for key in btn_rects:
				top = minf(top, (btn_rects[key] as Rect2).position.y)
			lap_y = minf(lap_y, top - 34.0 * s)
		lap_lbl.position = Vector2(pad, lap_y)
	if pos_lbl != null:
		pos_lbl.add_theme_font_size_override("font_size", int(28.0 * s))
		pos_lbl.position = Vector2(pad, pad)
	if time_lbl != null:
		# top centre, clear of both the position readout and the minimap
		time_lbl.add_theme_font_size_override("font_size", int(32.0 * s))
		time_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		time_lbl.size = Vector2(300.0 * s, 44.0 * s)
		time_lbl.position = Vector2(vp.x * 0.5 - 150.0 * s, pad)
	# Captions span the frame, so they must fit its width, not just its height.
	if title_lbl != null:
		title_lbl.add_theme_font_size_override("font_size", int(74.0 * wide_s))
		title_lbl.size = Vector2(vp.x, 120.0 * wide_s)
		title_lbl.position = Vector2(0.0, 140.0 * wide_s)
	if sub_lbl != null:
		sub_lbl.add_theme_font_size_override("font_size", int(30.0 * wide_s))
		sub_lbl.size = Vector2(vp.x, 48.0 * wide_s)
		sub_lbl.position = Vector2(0.0, 220.0 * wide_s)
	if hint_lbl != null:
		hint_lbl.add_theme_font_size_override("font_size", int(22.0 * wide_s))
		hint_lbl.size = Vector2(vp.x, 40.0 * wide_s)
		hint_lbl.position = Vector2(0.0, 300.0 * wide_s)
		# a long tagline wraps instead of being cut by the screen edge
		hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if flash_lbl != null:
		flash_lbl.add_theme_font_size_override("font_size", int(34.0 * s))
		# the drift readout owns the centre of the screen now, so the money
		# pop has to sit above it rather than through it
		flash_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		flash_lbl.size = Vector2(vp.x, 44.0 * s)
		flash_lbl.position = Vector2(0.0, vp.y * 0.105)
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
## Rebuilds the circuit for a new chapter. Split in two so the frame that
## changes chapter only pays for the track, and the scenery lands on the next
## frame while the intro is on screen -- the same reason the boot is staged.
func rebuild_world_for_chapter(dress: bool = true) -> void:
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
	_restyle_road(current_district())
	if not dress:
		return
	build_city()
	upgrade_sky()
	repaint_ground()
	dress_city()
	build_barriers()
	build_presence()
	var p: Variant = player
	if p != null:
		var idx := index_at_distance(track_len - 3.0)
		p.pos = track_pts[idx]
		p.heading = atan2(track_tan[idx].x, track_tan[idx].z)
		p.vel_heading = p.heading


## Drift smoke. Every puff used to allocate a SphereMesh, a StandardMaterial3D,
## an ImporterMesh instance and a fresh RID triplet; two puffs per car per 50 ms
## meant the garbage collector was the busiest thing in a drift, and a collection
## is a visible hitch. The mesh and the material are identical for every puff in
## the game, so they are created once and shared.
static var _puff_mesh: SphereMesh = null
static var _puff_mat: StandardMaterial3D = null


func _puff_resources() -> void:
	if _puff_mesh != null:
		return
	_puff_mesh = SphereMesh.new()
	_puff_mesh.radius = 0.13
	_puff_mesh.height = 0.26
	_puff_mat = StandardMaterial3D.new()
	_puff_mat.albedo_color = Color(0.78, 0.77, 0.75, 0.16)
	_puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_puff_mesh.material = _puff_mat


func spawn_smoke(pos: Vector3) -> void:
	_puff_resources()
	var m := MeshInstance3D.new()
	# shared mesh and material; only the transform is per puff
	m.mesh = _puff_mesh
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
		# The garage is part of the career, not a local cosmetic. A restore that
		# dropped the car the player paid 220,000 for would be the worst kind of
		# bug: silent, expensive, and only visible on a new device.
		"paint": int(career.get("paint", 0)),
		"chassis": int(career.get("chassis", 0)),
		"owned_chassis": career.get("owned_chassis", [0]),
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
		career["paint"] = int(row.get("paint", career.get("paint", 0)))
		career["chassis"] = int(row.get("chassis", career.get("chassis", 0)))
		var oc: Variant = row.get("owned_chassis", career.get("owned_chassis", [0]))
		career["owned_chassis"] = oc if oc is Array else [0]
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
			var v := 0.50 + n * 0.22
			var c := Color(v, v, v * 1.02)
			# centre dashes: 3 m of paint, 3 m of gap along the 12 m tile
			var across := absf(float(x) / float(w) - 0.5)
			if across < 0.010:
				var seg := int(float(y) / float(h) * 4.0) % 2
				if seg == 0:
					c = Color(0.98, 0.98, 0.94)
			# solid edge lines just inside the barriers
			if across > 0.472 and across < 0.492:
				c = Color(0.96, 0.96, 0.92)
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
	# A faint district tint, never a multiply: the texture already carries the
	# asphalt value and the lane paint, and tinting it dark erases the paint.
	# The tint is applied toward the district colour from white so the paint
	# stays bright.
	var road_tint: Color = d.get("road", Color(0.2, 0.18, 0.17)).lightened(0.55)
	mat.albedo_color = Color(1, 1, 1).lerp(road_tint, 0.30)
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
	var count := int(18.0 * fast) + 5
	var rng := RandomNumberGenerator.new()
	rng.seed = 991
	for i in count:
		var ang := rng.randf_range(0.0, TAU)
		# start well out toward the corner and run off the edge of the frame
		var inner := rng.randf_range(0.95, 1.15) * vp.y
		var length := rng.randf_range(0.10, 0.22) * vp.y * (0.6 + fast)
		var dir := Vector2(cos(ang), sin(ang))
		var a := inner / vp.y
		var alpha := clampf((a - 0.92) * 2.6, 0.0, 1.0) * 0.22 * fast
		var col := Color(0.80, 0.92, 1.0, alpha)
		if boosting:
			col = Color(0.60, 0.84, 1.0, alpha * 1.5)
		# The streaks also travel: a static starburst reads as a decal, a
		# starburst whose lines are sliding outward reads as speed.
		var travel := fmod(menu_t * (0.9 + fast * 1.6) + float(i) * 0.137, 1.0)
		inner += travel * length * 0.45
		c.draw_line(centre + dir * inner, centre + dir * (inner + length), col,
			clampf(1.0 + fast * 1.5, 1.0, 2.5))


# ------------------------------------------------------------ tachometer
## Asphalt puts a tacho in the bottom corner; NFS puts speed there. This is a
## needle cluster with a redline that reads at a glance on a phone screen.
## The tacho and the touch pedals were laid out independently and on a phone
## they landed on top of each other: the speedo dial sat over the DRIFT button.
## Both now derive from one place, and the dial is pinned into the corner that
## the button layout leaves free rather than the one that looked good on a
## desktop window.
func tacho_radius(vp: Vector2) -> float:
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	return 62.0 * s


func tacho_centre(vp: Vector2, r: float) -> Vector2:
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	if is_upright(vp):
		# portrait: pinned bottom-left, above the steering row. Below the
		# horizon line the frame is road, so the dial costs nothing there;
		# floating it mid-screen put it over the one part of the picture the
		# player is actually reading.
		# stack it above the nitro bar, which sits above the pedals
		var top := vp.y
		for key in btn_rects:
			top = minf(top, (btn_rects[key] as Rect2).position.y)
		var bar_top: float = top - 56.0 * s - 34.0 * s
		return Vector2(r + 16.0 * s, bar_top - r - 10.0 * s)
	# landscape: the steering pad takes the bottom-left, the pedals the
	# bottom-right. Sit the dial just above the pedals, hard against the edge.
	var top := vp.y
	for key in ["BRAKE", "DRIFT", "NITRO"]:
		if btn_rects.has(key):
			top = minf(top, (btn_rects[key] as Rect2).position.y)
	var floor_y := top - r - 10.0 * s
	if floor_y < r + 14.0 * s:
		floor_y = vp.y * 0.5
	return Vector2(vp.x - r - 14.0 * s, floor_y)


func draw_tacho(c: Control, p: CarState) -> void:
	var vp: Vector2 = c.get_viewport_rect().size
	var s := clampf(vp.y / 720.0, 0.7, 2.4)
	var r := tacho_radius(vp)
	var centre := tacho_centre(vp, r)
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
		# the money popup already shows the figure, so this only escalates.
		# It used to add 12,000 per link on top of an already inflated drift
		# payout; a chained corner was worth more than winning the race.
		add_money(600 * (drift_chain - 1))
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
	var pos := Vector2(vp.x * 0.5 - 150.0 * s, vp.y * 0.408)
	var fs := int(24.0 * s * pop)
	# outlined, because a gold readout over a gold sunset is invisible
	for off: Vector2 in [Vector2(-2, 0), Vector2(2, 0), Vector2(0, -2), Vector2(0, 2)]:
		c.draw_string(ThemeDB.fallback_font, pos + off, txt,
			HORIZONTAL_ALIGNMENT_CENTER, 300.0 * s, fs, Color(0.02, 0.02, 0.04, 0.75))
	c.draw_string(ThemeDB.fallback_font, pos, txt,
		HORIZONTAL_ALIGNMENT_CENTER, 300.0 * s, fs, col)


# ------------------------------------------------------------ nitro pickups
## Asphalt scatters nitro canisters on the racing line. These sit on the road,
## respawn after a while, and refill boost when driven through.
const PICKUP_COUNT := 14
const PICKUP_RADIUS := 2.6
const PICKUP_REFILL := 0.09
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
	build_boost_gates()


# ------------------------------------------------------------ boost gates
## Bright chevrons painted across the racing line in the fastest part of the
## lap. Driving through one pays a chunk of nitro and a short shove, so taking
## the right line is worth something even when the tank is full. This is the
## cheapest sense of "the track is rewarding me" a racer can have.
var boost_gates: Array = []
var _gate_root: Node3D = null


func build_boost_gates() -> void:
	if _gate_root != null and is_instance_valid(_gate_root):
		_gate_root.queue_free()
	boost_gates.clear()
	_gate_root = Node3D.new()
	_gate_root.name = "BoostGates"
	add_child(_gate_root)
	if track_pts.size() < 16 or track_len < 200.0:
		return
	var quad := QuadMesh.new()
	quad.size = Vector2(ROAD_HALF * 1.7, 1.5)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.55, 0.08, 0.55)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.45, 0.05)
	mat.emission_energy_multiplier = 2.2
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = mat
	# Two vertical rails plus the chevron on the tarmac: a gate has to be legible
	# from 200 m away or it is a free boost the player never sees coming. The
	# rails are the silhouette, the chevron is the thing that reads once you are
	# on top of it.
	# Solid, saturated bars rather than alpha-blended ones: with bloom on, a
	# translucent emissive slab washes out to pale beige and stops reading as a
	# gate at all. Opaque and dimmer keeps the orange.
	# Boxes, not quads: a quad is single-sided, so a post facing along the track
	# is invisible from the one direction the player always arrives from.
	var rail := BoxMesh.new()
	rail.size = Vector3(0.8, 8.2, 0.6)
	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color(1.0, 0.42, 0.06)
	rail_mat.emission_enabled = true
	rail_mat.emission = Color(1.0, 0.38, 0.04)
	rail_mat.emission_energy_multiplier = 1.15
	rail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rail.material = rail_mat
	# the crossbar that turns two posts into an arch: the silhouette is what
	# makes a gate visible over a crest or behind traffic
	var bar := BoxMesh.new()
	bar.size = Vector3(ROAD_HALF * 2.7 + 1.6, 1.15, 0.6)
	bar.material = rail_mat
	# spread the four gates round the lap but bias them onto straighter road, so
	# driving through one is a decision rather than a reflex on a blind corner
	var chosen: Array = []
	for cand in 12:
		var d := (float(cand) + 0.62) / 12.0 * track_len
		var cidx := index_at_distance(d)
		var ahead := index_at_distance(fposmod(d + 40.0, track_len))
		var t0: Vector3 = track_tan[cidx]
		var t1: Vector3 = track_tan[ahead]
		if t0.dot(t1) < 0.86:
			continue
		var near := false
		for c in chosen:
			if absf(float(c) - d) < track_len * 0.12:
				near = true
		if near:
			continue
		chosen.append(d)
		if chosen.size() >= 4:
			break
	for d in chosen:
		var idx := index_at_distance(float(d))
		var node := MeshInstance3D.new()
		node.mesh = quad
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# laid flat on the road, angled across it like a chevron
		node.position = track_pts[idx] + Vector3(0, 0.04, 0)
		var tan: Vector3 = track_tan[idx]
		var yaw := atan2(tan.x, tan.z)
		node.rotation.y = yaw
		node.rotation.x = -PI * 0.5
		_gate_root.add_child(node)
		# the two uprights, set just outside the lane
		var side := Vector3(tan.z, 0.0, -tan.x).normalized()
		for sgn in [-1.0, 1.0]:
			var r := MeshInstance3D.new()
			r.mesh = rail
			r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			r.position = track_pts[idx] + side * sgn * ROAD_HALF * 1.35 + Vector3(0, 3.0, 0)
			r.rotation.y = yaw
			_gate_root.add_child(r)
		var cap := MeshInstance3D.new()
		cap.mesh = bar
		cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cap.position = track_pts[idx] + Vector3(0, 7.2, 0)
		cap.rotation.y = yaw
		_gate_root.add_child(cap)
		boost_gates.append({ "node": node, "prog": cum[idx], "cooldown": 0.0 })


func tick_boost_gates(delta: float) -> void:
	if boost_gates.is_empty() or player == null or state != GState.RACE:
		return
	for g in boost_gates:
		var cd: float = float(g["cooldown"]) - delta
		g["cooldown"] = maxf(0.0, cd)
		var node: MeshInstance3D = g["node"]
		if is_instance_valid(node):
			# a slow pulse so the gates read as live rather than painted
			node.transparency = 0.35 + 0.3 * (0.5 + 0.5 * sin(menu_t * 4.0))
		if cd > 0.0:
			continue
		var gap: float = absf(wrapf(float(g["prog"]) - player.prog, -track_len * 0.5, track_len * 0.5))
		if gap < 3.2:
			g["cooldown"] = 4.0
			player.nitro = minf(1.0, player.nitro + 0.14)
			player.speed = minf(player.speed + 4.5, nitro_speed_of() + slip_bonus())
			shake = maxf(shake, 0.14)
			flash("BOOST", 0.55)
			play_action("res://assets/sfx/nitro_burst.wav", -13.0, 1.15)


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
	return lerpf(6.0, 7.9, t)


## Radial speed vignette: the corners darken and a faint blue wash pulls the eye
## to the centre as the car goes faster. Cheap (six filled rects per side), and
## it is the thing that makes 250 km/h feel different from 120.
func draw_speed_vignette(c: Control) -> void:
	if player == null or state != GState.RACE:
		return
	var fast: float = clampf((player.speed / MAX_SPEED - 0.35) / 0.65, 0.0, 1.0)
	var boosting := nitro_held() and player.nitro > 0.0
	if boosting:
		fast = minf(1.0, fast + 0.35)
	if fast <= 0.02:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	var bands := 7
	var maxw: float = vp.y * 0.22 * fast
	var tint := Color(0.05, 0.10, 0.22, 0.30 * fast)
	if boosting:
		tint = Color(0.10, 0.24, 0.45, 0.34 * fast)
	for i in bands:
		var t := float(i) / float(bands)
		var w: float = maxw * (1.0 - t)
		var a := tint
		a.a = tint.a * t
		# left and right, then a thinner pair top and bottom so the frame is
		# framed rather than letterboxed
		c.draw_rect(Rect2(0.0, 0.0, w, vp.y), a)
		c.draw_rect(Rect2(vp.x - w, 0.0, w, vp.y), a)
		var h: float = w * 0.55
		var b := tint
		b.a = tint.a * t * 0.7
		c.draw_rect(Rect2(0.0, 0.0, vp.x, h * (1.0 - t)), b)
		c.draw_rect(Rect2(0.0, vp.y - h * (1.0 - t), vp.x, h * (1.0 - t)), b)

# ============================================================
#  NITRO RUSH - part p22: PRESENCE PASS
#
#  The previous pass closed the *structural* gaps (road paint, tacho, drift
#  chains, pickups). This one closes the ones that are about the world feeling
#  alive and the car feeling physical -- the two things that most separate a
#  real arcade racer from a demo:
#
#    1. the car does not react to anything (no roll, no dive, no squat)
#    2. impacts are invisible (barriers are felt but never seen)
#    3. drifts leave no mark on the tarmac
#    4. the city ends exactly at the loop, so every horizon is empty
#    5. no roadside art: no signs, no bunting, no crowd, no start lights
#    6. one flat light grade for every district
#    7. the engine is a single unchanging hum (no gears, no wind)
# ============================================================

# ------------------------------------------------------------ roots
var _presence_root: Node3D = null
var _crowd_mm: MultiMeshInstance3D = null
var _crowd_data: Array = []
var _start_lights: Array = []
var _skid_mm: MultiMeshInstance3D = null
var _skid_slots: Array = []
## Indices of slots that are currently fading. The per-frame update walks this
## instead of all SKID_MAX slots: on a low tier most of the pool is empty, and
## a Dictionary lookup per empty slot per frame was the single most expensive
## thing in the frame (110 us of a 540 us budget).
var _skid_live: Array = []
var _skid_head := 0
var _travel_root: Node3D = null
var _travel_cells := {}
var _travel_blocked := {}
var _travel_t := 0.0
var _audio_wind: AudioStreamPlayer = null

const SKID_MAX := 288
const SKID_LIFE := 9.0
const CROWD_COUNT := 140
const TRAVEL_CELL := 24.0
const TRAVEL_RANGE := 96.0


## Builds everything this pass adds to the world. Safe to call twice: each
## section frees its own previous root first.
func build_presence() -> void:
	# car instance ids are recycled by build_cars(), so the per-car caches have
	# to be dropped or a rebuilt car inherits a corpse's roll angle
	_body_state.clear()
	_last_heading.clear()
	_last_speed.clear()
	_last_y.clear()
	_skid_last.clear()
	build_street_art()
	build_crowd()
	build_skid_layer()
	build_verge()
	texture_ground()
	build_travel_city()
	build_horizon_ring()
	apply_night_pass()
	build_presence_audio()


# ------------------------------------------------------------ street art
## Signboards, festival bunting and the start gantry's countdown lights.
## Asphalt and NFS both use roadside signage to sell place; a bare circuit
## reads as a tech demo no matter how good the tarmac is.
const SIGN_WORDS := [
	"KATWE", "OWINO", "ROLEX 2K", "BODA STAGE", "WORKSHOP", "FUEL",
	"JINJA RD", "NILE", "MARKET", "SIMBA", "MBALE", "SIPI",
]
const SIGN_TINTS := [
	Color(1.0, 0.78, 0.16), Color(0.25, 0.95, 0.72), Color(1.0, 0.35, 0.45),
	Color(0.40, 0.72, 1.0), Color(0.95, 0.95, 0.92),
]


func build_street_art() -> void:
	var root := Node3D.new()
	root.name = "StreetArt"
	add_child(root)
	if track_len <= 0.0:
		return
	# On the tight circuits the barrier line runs close enough to the racing
	# surface that a 7 m board at the verge would sit in it. Signage only where
	# there is genuinely room outside the wall.
	var boards := 14 if ROAD_HALF >= 8.2 else 8
	for i in boards:
		var idx := index_at_distance((float(i) + 0.35) / float(boards) * track_len)
		var side := 1.0 if i % 2 == 0 else -1.0
		var word: String = SIGN_WORDS[i % SIGN_WORDS.size()]
		var tint: Color = SIGN_TINTS[i % SIGN_TINTS.size()]
		root.add_child(_make_signboard(idx, side, word, tint))
	# bunting across the road: Ugandan flag colours, only on the wider circuits
	if ROAD_HALF > 8.5:
		for k in 5:
			var bi := index_at_distance((float(k) + 0.5) / 5.0 * track_len)
			var bunting := _make_bunting(bi)
			if bunting != null:
				root.add_child(bunting)
	build_start_lights(root)


func _make_signboard(idx: int, side: float, text: String, tint: Color) -> Node3D:
	var root := Node3D.new()
	var p: Vector3 = track_pts[idx] + right_of(idx) * side * (ROAD_HALF + 3.6)
	root.position = p
	var yaw := atan2(track_tan[idx].x, track_tan[idx].z)
	# a billboard has to face the traffic that reads it, and angle in toward
	# the carriageway rather than stand parallel to the barrier
	root.rotation.y = yaw + PI + (-0.42 if side > 0.0 else 0.42)

	var panel := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(6.2, 2.5, 0.32)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint.darkened(0.62)
	mat.roughness = 0.55
	mat.metallic = 0.25
	bm.material = mat
	panel.mesh = bm
	panel.position = Vector3(0.0, 7.6, 0.0)
	root.add_child(panel)

	var leg_mat := StandardMaterial3D.new()
	leg_mat.albedo_color = Color(0.30, 0.30, 0.34)
	leg_mat.roughness = 0.7
	for s: float in [-1.0, 1.0]:
		var leg := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.16
		cm.bottom_radius = 0.24
		cm.height = 7.6
		cm.material = leg_mat
		leg.mesh = cm
		leg.position = Vector3(s * 2.3, 3.8, 0.0)
		root.add_child(leg)

	# Label3D is a real 3D label with an outline, which is how you get legible
	# signage without authoring a texture for every word.
	var lbl := Label3D.new()
	lbl.text = text
	lbl.font_size = 120
	lbl.pixel_size = 0.0095
	lbl.outline_size = 22
	lbl.double_sided = false
	lbl.modulate = tint
	lbl.outline_modulate = Color(0.02, 0.02, 0.03, 0.9)
	lbl.position = Vector3(0.0, 7.6, 0.20)
	root.add_child(lbl)
	return root


## A sagging line of little triangular flags across the carriageway.
func _make_bunting(idx: int) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var span: float = ROAD_HALF * 2.0 + 5.0
	var a: Vector3 = track_pts[idx]
	var r: Vector3 = right_of(idx)
	var base := Vector3(0, 6.4, 0)
	var cols := [Color(0.10, 0.10, 0.10), Color(0.98, 0.78, 0.10), Color(0.86, 0.16, 0.18)]
	var flags := 13
	for k in flags:
		var t0 := float(k) / float(flags)
		var t1 := float(k + 1) / float(flags)
		var tm := (t0 + t1) * 0.5
		var p0: Vector3 = a - r * (span * 0.5) + r * span * t0 + base
		var p1: Vector3 = a - r * (span * 0.5) + r * span * t1 + base
		var pm: Vector3 = a - r * (span * 0.5) + r * span * tm + base
		var sag0 := -sin(t0 * PI) * 0.85
		var sag1 := -sin(t1 * PI) * 0.85
		var sagm := -sin(tm * PI) * 0.85
		st.set_color(cols[k % cols.size()])
		st.add_vertex(p0 + Vector3(0, sag0, 0))
		st.add_vertex(p1 + Vector3(0, sag1, 0))
		st.add_vertex(pm + Vector3(0, sagm - 0.62, 0))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Five lamps on the gantry that count the field down, like a real start rig.
func build_start_lights(root: Node3D) -> void:
	_start_lights.clear()
	if track_pts.is_empty():
		return
	var p: Vector3 = track_pts[0]
	var r: Vector3 = right_of(0)
	for k in 5:
		var mi := MeshInstance3D.new()
		# one mesh per lamp: a single shared SphereMesh meant every lamp got the
		# same material and they could never light one at a time
		var mesh := SphereMesh.new()
		mesh.radius = 0.34
		mesh.height = 0.68
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.12, 0.05, 0.05)
		mat.emission_enabled = true
		mat.emission = Color(0.25, 0.05, 0.03)
		mat.emission_energy_multiplier = 0.2
		mesh.material = mat
		mi.mesh = mesh
		mi.position = p + r * (float(k) - 2.0) * 1.15 + Vector3(0, 8.0, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		_start_lights.append(mi)
	update_start_lights(0.0)


func update_start_lights(_delta: float) -> void:
	if _start_lights.is_empty():
		return
	var lit := 0
	var green := false
	if state == GState.COUNTDOWN:
		lit = clampi(1 + int(state_t / 0.75), 0, 5)
	elif state == GState.RACE:
		if race_time < 1.2:
			lit = 5
			green = true
		else:
			lit = 0
	for k in _start_lights.size():
		var mi: MeshInstance3D = _start_lights[k]
		if not is_instance_valid(mi):
			continue
		var mat: StandardMaterial3D = mi.get_active_material(0)
		if mat == null:
			continue
		var on := k < lit
		if on and green:
			mat.emission = Color(0.25, 1.0, 0.35)
			mat.emission_energy_multiplier = 2.6
			mat.albedo_color = Color(0.16, 0.55, 0.22)
		elif on:
			mat.emission = Color(1.0, 0.16, 0.10)
			mat.emission_energy_multiplier = 2.4
			mat.albedo_color = Color(0.55, 0.10, 0.08)
		else:
			mat.emission = Color(0.25, 0.05, 0.03)
			mat.emission_energy_multiplier = 0.2
			mat.albedo_color = Color(0.12, 0.05, 0.05)


# ------------------------------------------------------------ crowd
## Spectators lining the barriers. They are one MultiMesh, so this is a single
## draw call, and they bob on a per-instance phase so the verge is not static.
func build_crowd() -> void:
	if _crowd_mm != null and is_instance_valid(_crowd_mm):
		_crowd_mm.queue_free()
	_crowd_data.clear()
	_crowd_pos.clear()
	_crowd_scale.clear()
	_crowd_phase.clear()
	_crowd_near.clear()
	if track_len <= 0.0:
		return
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.26
	mesh.height = 1.05
	# default is 64 radial segments and 8 rings: ~2200 triangles per spectator,
	# which came to 312k triangles for the whole crowd -- more than the entire
	# city. At the size a spectator appears on a phone screen, six segments is
	# indistinguishable and costs 60 triangles.
	mesh.radial_segments = 6
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.85
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = CROWD_COUNT
	var shirts := [
		Color(0.92, 0.24, 0.20), Color(0.98, 0.80, 0.16), Color(0.20, 0.62, 0.92),
		Color(0.30, 0.80, 0.44), Color(0.95, 0.95, 0.96), Color(0.72, 0.30, 0.86),
		Color(0.30, 0.32, 0.36),
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 90_217
	for i in CROWD_COUNT:
		# cluster at corners: a crowd stands where the cars slow down
		var d := float(i) / float(CROWD_COUNT) * track_len
		var idx := index_at_distance(d)
		var side := 1.0 if i % 2 == 0 else -1.0
		var off: float = ROAD_HALF + rng.randf_range(1.9, 4.6)
		var p: Vector3 = track_pts[idx] + right_of(idx) * side * off
		var s := rng.randf_range(0.88, 1.14)
		var wp := p + Vector3(0, 0.52 * s, 0)
		_crowd_data.append({
			"pos": wp,
			"scale": s,
			"phase": rng.randf() * TAU,
		})
		# flat parallel arrays for the per-frame update (see update_crowd)
		_crowd_pos.append(wp)
		_crowd_scale.append(s)
		_crowd_phase.append(rng.randf() * TAU)
		_crowd_near.append(i)
		mm.set_instance_color(i, shirts[rng.randi() % shirts.size()])
	_crowd_mm = MultiMeshInstance3D.new()
	_crowd_mm.multimesh = mm
	_crowd_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_crowd_mm.name = "Crowd"
	add_child(_crowd_mm)
	update_crowd(0.0)


## Flat copies of the crowd data. Iterating typed arrays of Vector3/float is
## far cheaper in GDScript than reading four keys out of a Dictionary per
## spectator per update.
var _crowd_pos: Array[Vector3] = []
var _crowd_scale: Array[float] = []
var _crowd_phase: Array[float] = []
var _crowd_near: Array[int] = []


func update_crowd(_delta: float) -> void:
	if _crowd_mm == null or not is_instance_valid(_crowd_mm):
		return
	var mm := _crowd_mm.multimesh
	if mm == null:
		return
	var visible_n: int = mini(mm.visible_instance_count, _crowd_data.size())
	if visible_n <= 0:
		return
	if cam != null:
		# distance cap: a spectator further than this is under two pixels tall
		# and its bob cannot be seen at all
		var eye := cam.global_position
		var cap := 0
		var d2 := 3600.0
		for i in visible_n:
			var e0: Dictionary = _crowd_data[i]
			if (e0["pos"] as Vector3).distance_squared_to(eye) < d2:
				cap += 1
		visible_n = cap
	# 140 spectators x 60 fps of transform writes is 8400 writes a second for a
	# 5 cm bob on figures that are a few pixels tall. The bob is a sine, so
	# evaluating it at 30 Hz and skipping the rest is invisible in motion and
	# halves the cost again.
	_crowd_t += get_process_delta_time()
	if _crowd_t < 0.033:
		return
	_crowd_t = 0.0
	var t := menu_t
	# The bob is one sine per spectator, all at 3.4 rad/s, each with a fixed
	# phase. Rather than a sin() plus four Dictionary reads per spectator per
	# update, keep the positions and scales in flat arrays and only re-evaluate
	# the ones near enough to be seen -- a 5 cm bob on a figure two pixels tall
	# is not visible, and that is most of a 140-strong crowd.
	var eye := cam.global_position if cam != null else Vector3.ZERO
	var near2 := 3600.0
	for i in _crowd_near:
		var s: float = _crowd_scale[i]
		var p0: Vector3 = _crowd_pos[i]
		if p0.distance_squared_to(eye) > near2:
			continue
		var bob := sin(t * 3.4 + _crowd_phase[i]) * 0.055
		mm.set_instance_transform(i, Transform3D(
			Basis().scaled(Vector3(s, s * (1.0 + bob * 0.5), s)),
			p0 + Vector3(0, bob, 0)))


# ------------------------------------------------------------ skid marks
## Drifts and hard braking lay rubber on the tarmac. This is the single
## cheapest thing that makes a driving game look real, and both references
## do it constantly.
func build_skid_layer() -> void:
	if _skid_mm != null and is_instance_valid(_skid_mm):
		_skid_mm.queue_free()
	_skid_slots.clear()
	_skid_live.clear()
	_skid_head = 0
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.035, 0.033, 0.036, 0.75)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = quad
	mm.instance_count = SKID_MAX
	var zero := Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO)
	for i in SKID_MAX:
		mm.set_instance_transform(i, zero)
		mm.set_instance_color(i, Color(1, 1, 1, 0))
		_skid_slots.append({ "used": false, "life": 0.0 })
	_skid_mm = MultiMeshInstance3D.new()
	_skid_mm.multimesh = mm
	_skid_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_skid_mm.name = "SkidMarks"
	add_child(_skid_mm)


func _skid_emit(a: Vector3, b: Vector3) -> void:
	if _skid_mm == null or not is_instance_valid(_skid_mm):
		return
	var seg := b - a
	var length := seg.length()
	if length < 0.05:
		return
	var d := seg / length
	var side := Vector3(-d.z, 0.0, d.x)
	var slot: int = _skid_head
	_skid_head = (_skid_head + 1) % SKID_MAX
	_skid_slots[slot]["used"] = true
	_skid_slots[slot]["life"] = SKID_LIFE
	_skid_slots[slot]["a"] = 0.9
	if not _skid_live.has(slot):
		_skid_live.append(slot)
	var basis := Basis(side * 0.30, d * length, Vector3.UP)
	_skid_mm.multimesh.set_instance_transform(slot,
		Transform3D(basis, (a + b) * 0.5 + Vector3(0, 0.022, 0)))
	_skid_mm.multimesh.set_instance_color(slot, Color(1, 1, 1, 0.9))


func step_skid(delta: float) -> void:
	if _skid_mm == null or not is_instance_valid(_skid_mm):
		return
	var mm := _skid_mm.multimesh
	if mm == null:
		return
	# Every used slot was writing an instance colour every single frame: 288
	# colour writes plus 288 Dictionary lookups per frame, and each write marks
	# the whole MultiMesh buffer dirty for the renderer. The colour only changes
	# in the 2 s fade window and on the frame a slot dies, so track the alpha
	# that was last written and skip the write when nothing changed.
	if _skid_live.is_empty():
		return
	var keep: Array = []
	for i: int in _skid_live:
		var s: Dictionary = _skid_slots[i]
		var life: float = float(s["life"]) - delta
		s["life"] = life
		if life <= 0.0:
			s["used"] = false
			s["a"] = -1.0
			mm.set_instance_color(i, Color(1, 1, 1, 0))
			mm.set_instance_transform(i,
				Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO))
			continue
		keep.append(i)
		# fade over the last two seconds only, so fresh marks stay dark
		var f: float = clampf(life / 2.0, 0.0, 1.0)
		var a: float = f * 0.9
		if absf(a - float(s.get("a", -1.0))) > 0.01:
			s["a"] = a
			mm.set_instance_color(i, Color(1, 1, 1, a))
	_skid_live = keep


## Called per car from update_visuals: lays two ribbons from the rear tyres
## whenever the car is sliding or stood on the brakes.
func update_skid_marks(c: CarState) -> void:
	if c.node == null or not is_instance_valid(c.node):
		return
	var laying: bool = c.drifting and c.speed > 7.0
	if c.is_player and brake_held() and c.speed > 12.0:
		laying = true
	var fwd := Vector3(sin(c.heading), 0.0, cos(c.heading))
	var right := Vector3(fwd.z, 0.0, -fwd.x)
	var back := c.pos - fwd * 1.35
	var left_pt := back - right * 0.78 + Vector3(0, 0.0, 0)
	var right_pt := back + right * 0.78
	var key: int = c.get_instance_id()
	if not laying:
		_skid_last.erase(key)
		return
	if not _skid_last.has(key):
		_skid_last[key] = { "l": left_pt, "r": right_pt }
		return
	# distance_to() is a sqrt; the comparison below only needs the square. This
	# runs for every car every frame, so the sqrt is worth removing.
	var prev: Dictionary = _skid_last[key]
	var pl: Vector3 = prev["l"]
	var pr: Vector3 = prev["r"]
	if pl.distance_squared_to(left_pt) < 0.2025:
		return
	if pl.distance_squared_to(left_pt) < 25.0:
		_skid_emit(pl, left_pt)
	if pr.distance_squared_to(right_pt) < 25.0:
		_skid_emit(pr, right_pt)
	_skid_last[key] = { "l": left_pt, "r": right_pt }


var _skid_last := {}


# ------------------------------------------------------------ travelling city
## The circuit is a closed loop about a kilometre round, and the old city ring
## stopped dead at its edge, so the horizon was always empty. This keeps a
## ring of buildings alive around the camera and recycles them as you move, so
## the city is effectively endless and a lap feels like crossing a city.
func build_travel_city() -> void:
	if _travel_root != null and is_instance_valid(_travel_root):
		_travel_root.queue_free()
	_travel_root = Node3D.new()
	_travel_root.name = "TravelCity"
	add_child(_travel_root)
	_travel_cells.clear()
	_travel_t = 0.0
	_compute_travel_blocked()
	_travel_scatter(track_pts[0] if not track_pts.is_empty() else Vector3.ZERO)


## Cells the circuit passes through are left empty, so a tower never lands in
## the racing surface or the pit straight.
func _compute_travel_blocked() -> void:
	_travel_blocked.clear()
	for i in range(0, n_pts, 3):
		var p: Vector3 = track_pts[i]
		var gx := int(floor(p.x / TRAVEL_CELL))
		var gz := int(floor(p.z / TRAVEL_CELL))
		# two rings: a block authored 24 m away can still reach 7 m inward, so
		# one clear cell is not enough to keep the racing surface open
		for dx in range(-2, 3):
			for dz in range(-2, 3):
				_travel_blocked[_cell_key(gx + dx, gz + dz)] = true


func _cell_key(gx: int, gz: int) -> String:
	return "%d|%d" % [gx, gz]


var _travel_cell := Vector2i(999999, 999999)


## Builds at most TRAVEL_CELLS_PER_SWEEP missing cells per call. The scan covers
## an 9x9 grid and used to build every missing cell in a single frame: on the
## first sweep after a chapter change that was ~40 MultiMesh allocations in one
## update, measured at 1.7 ms peak -- a visible hitch, and exactly the kind of
## thing that reads as a stutter on a phone. The grid refills over the next few
## sweeps instead, which is invisible because the fog is already there.
const TRAVEL_CELLS_PER_SWEEP := 2


func _travel_scatter(around: Vector3) -> void:
	if _travel_root == null or not is_instance_valid(_travel_root):
		return
	var span := int(ceil(TRAVEL_RANGE / TRAVEL_CELL))
	var cx := int(floor(around.x / TRAVEL_CELL))
	var cz := int(floor(around.z / TRAVEL_CELL))
	var built := 0
	for dx in range(-span, span + 1):
		for dz in range(-span, span + 1):
			if built >= TRAVEL_CELLS_PER_SWEEP:
				break
			var gx := cx + dx
			var gz := cz + dz
			var key := _cell_key(gx, gz)
			if _travel_cells.has(key) or _travel_blocked.has(key):
				continue
			var cell := _make_travel_cell(gx, gz, key)
			if cell != null:
				_travel_cells[key] = cell
				built += 1
	# recycle: anything that has fallen a long way behind the camera
	var cull := TRAVEL_RANGE * 1.45
	var dead := []
	for key in _travel_cells.keys():
		var node: Node3D = _travel_cells[key]
		if not is_instance_valid(node):
			dead.append(key)
			continue
		if node.position.distance_to(around) > cull:
			node.queue_free()
			dead.append(key)
	for key in dead:
		_travel_cells.erase(key)


## How tall this cell is allowed to build. Distance from the origin is a proxy
## for distance from the circuit (the loop is centred on it), so the core of the
## city is towers and the edge is low sprawl: one silhouette that falls away to
## the horizon instead of a plateau of identical blocks at the same height.
func skyline_height_scale(gx: int, gz: int) -> float:
	var base := Vector3((float(gx) + 0.5) * TRAVEL_CELL, 0.0, (float(gz) + 0.5) * TRAVEL_CELL)
	var r := Vector2(base.x, base.z).length()
	# 0.42 downtown -> 1.0 edge; clamped so both ends are still plausible
	return clampf(0.42 + r / 260.0, 0.42, 1.0)


## One material per district, shared by every travel cell. Each cell used to
## allocate its own StandardMaterial3D and BoxMesh, which leaks a shader variant
## per cell into the batching and defeats the point of a MultiMesh.
var _travel_mat_cache := {}
var _travel_mesh: BoxMesh = null


func travel_block_material(d: Dictionary) -> StandardMaterial3D:
	var id := str(d.get("id", "katwe"))
	if _travel_mat_cache.has(id):
		return _travel_mat_cache[id]
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.78
	mat.metallic = 0.12
	_travel_mat_cache[id] = mat
	return mat


func _make_travel_cell(gx: int, gz: int, _key: String) -> Node3D:
	var d := current_district()
	var hscale := skyline_height_scale(gx, gz)
	var rng := RandomNumberGenerator.new()
	# deterministic per cell: the same block always looks the same, even after
	# it has been recycled and rebuilt
	rng.seed = hash(_key) ^ 0x5f3a
	var per_cell := 7
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	if _travel_mesh == null:
		_travel_mesh = BoxMesh.new()
		_travel_mesh.size = Vector3.ONE
	_travel_mesh.material = travel_block_material(d)
	mm.mesh = _travel_mesh
	mm.instance_count = per_cell
	var base := Vector3((float(gx) + 0.5) * TRAVEL_CELL, 0.0, (float(gz) + 0.5) * TRAVEL_CELL)
	# tint off the district so the skyline belongs to the place
	var tint: Color = d.get("road", Color(0.2, 0.2, 0.24))
	var accent: Color = d.get("line_a", Color(1.0, 0.8, 0.2))
	for i in per_cell:
		var w := rng.randf_range(7.0, 15.0)
		var dep := rng.randf_range(7.0, 15.0)
		var tall := rng.randf() < 0.16
		var h := rng.randf_range(22.0, 58.0) if tall else rng.randf_range(6.0, 24.0)
		h *= hscale
		var ox := rng.randf_range(-TRAVEL_CELL * 0.42, TRAVEL_CELL * 0.42)
		var oz := rng.randf_range(-TRAVEL_CELL * 0.42, TRAVEL_CELL * 0.42)
		var pos := Vector3(ox, h * 0.5, oz)
		mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(w, h, dep)), pos))
		# cooler and slightly darker than the ground, so a block reads against
		# the dirt instead of dissolving into it
		var shade := rng.randf_range(0.10, 0.30)
		var col := tint.lightened(shade) * Color(0.86, 0.92, 1.06)
		if rng.randf() < 0.14:
			# a few windows lit with the district's neon, so the skyline glows
			col = col.lerp(accent, rng.randf_range(0.25, 0.55))
		mm.set_instance_color(i, col)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	_apply_windows(mi)
	mi.position = base
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("cell", base)
	_travel_root.add_child(mi)
	return mi


func update_travel_city(delta: float) -> void:
	if _travel_root == null or not is_instance_valid(_travel_root):
		return
	_travel_t += delta
	if _travel_t < 0.4:
		return
	_travel_t = 0.0
	var focus: Vector3 = cam.global_position if cam != null else Vector3.ZERO
	# _travel_scatter walks a (2*span+1)^2 grid around the camera and allocates a
	# city block for every cell that has none. Re-running it while the camera is
	# still inside the same cell does the same work and finds nothing new, and
	# that is what produced the 2.7 ms spikes in the CPU bench: a whole grid
	# walk plus a block build landing on a single frame. Only re-scan when the
	# camera has crossed into a new cell.
	var cell := Vector2i(int(floor(focus.x / TRAVEL_CELL)), int(floor(focus.z / TRAVEL_CELL)))
	if cell == _travel_cell and _travel_cells.size() > 0:
		return
	_travel_cell = cell
	_travel_scatter(focus)


# ------------------------------------------------------------ light grade
## One grade for every district was the flattest thing left in the image.
## Night districts get a cold, contrasty, bloomy grade; golden hour gets warm
## saturation and softer shadows.
func grade_district() -> void:
	var d := current_district()
	var sun_e: float = float(d.get("sun_energy", 1.5))
	var night: float = clampf(1.0 - sun_e / 1.9, 0.0, 1.0)
	for child in get_children():
		if child is WorldEnvironment:
			var we := child as WorldEnvironment
			if we.environment == null:
				continue
			var env := we.environment
			# Punchier grade: more contrast, more saturation, a stronger bloom at
			# night. The old values were safe and made everything read as flat
			# pastel; an arcade racer's frame should look like a poster.
			env.glow_enabled = true
			env.glow_intensity = lerpf(0.85, 1.55, night)
			env.glow_strength = lerpf(1.0, 1.25, night)
			env.glow_bloom = lerpf(0.06, 0.22, night)
			env.glow_hdr_threshold = lerpf(1.05, 0.78, night)
			env.adjustment_enabled = true
			env.adjustment_brightness = lerpf(1.04, 0.96, night)
			env.adjustment_contrast = lerpf(1.14, 1.30, night)
			env.adjustment_saturation = lerpf(1.22, 1.34, night)
			# Per-district air. One fog density for every circuit was the last
			# thing still making the seven places look like the same street at
			# different times of day: Katwe should be a smelter, Sipi a cloud,
			# the expressway an open night with the lake in it.
			var base_fog: float = float(d.get("fog", 0.0018))
			# The fog used to BE the horizon colour, and the sky is the horizon
			# colour, so a distant building converged to exactly the sky behind
			# it: the city dissolved into a flat orange wash about 120 m out and
			# the circuit had no depth at all. Distance should read cooler and
			# greyer than the sky, the way it does with real aerial perspective.
			var fog_col: Color = (d["horizon"] as Color).lerp(d["sky"] as Color, 0.22)
			var fog_lum: float = fog_col.get_luminance()
			fog_col = fog_col.lerp(Color(fog_lum, fog_lum, fog_lum), 0.40).darkened(0.10)
			env.fog_light_color = fog_col
			env.fog_density = base_fog * lerpf(1.0, 1.25, night)
			env.fog_sky_affect = 0.18
			# Aerial perspective: fog that starts near the camera is weather,
			# fog that ramps in over the back half of the frame is distance.
			env.fog_aerial_perspective = 0.55
			env.fog_sun_scatter = 0.22
			# height fog puts the haze in the river valleys and below the cliff
			# roads instead of uniformly over the whole world
			var haze: float = float(d.get("haze", 0.0))
			if quality >= Q.LOW and haze > 0.01:
				env.fog_height = 9.0
				env.fog_height_density = haze * 0.35
				env.fog_density = base_fog * 0.8
			else:
				env.fog_height = 0.0
				env.fog_height_density = 0.0
		elif child is DirectionalLight3D:
			var sun := child as DirectionalLight3D
			sun.light_color = d["sun"]
			sun.light_energy = float(d["sun_energy"])
			sun.shadow_enabled = true
			# the sun angle is a district parameter: a golden-hour sun sits on
			# the axle, a Katwe morning is high and hard, an expressway night is
			# a low moon throwing long shadows across the tarmac
			sun.rotation_degrees = Vector3(float(d.get("sun_pitch", -42.0)),
				float(d.get("sun_yaw", 34.0)), 0.0)
			sun.directional_shadow_max_distance = 140.0
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			# 0.03 was low enough to give the road self-shadow acne, which
			# painted the tarmac black in bands. The normal bias is what
			# actually fixes a large flat plane under a wide shadow frustum.
			sun.shadow_bias = 0.14
			sun.shadow_normal_bias = 1.8
			sun.shadow_blur = 1.4
			sun.light_angular_distance = 1.6


# ------------------------------------------------------------ drivetrain feel
## Body roll, dive and squat. None of this touches the physics: it is pure
## presentation, which is exactly how arcade racers sell weight.
var _body_state := {}
var _last_heading := {}
var _last_speed := {}
var _last_y := {}


func presence_visuals(c: CarState, delta: float) -> void:
	if c.node == null or not is_instance_valid(c.node):
		return
	var model := c.node.get_node_or_null("Model")
	if model == null:
		return
	var key: int = c.get_instance_id()
	if not _body_state.has(key):
		_body_state[key] = {
			"roll": 0.0, "pitch": 0.0, "bump": 0.0, "squash": 0.0,
			"base_pos": (model as Node3D).position,
			"base_scale": (model as Node3D).scale,
			"phase": randf() * TAU,
		}
		_last_heading[key] = c.heading
		_last_speed[key] = c.speed
		_last_y[key] = c.pos.y
	var st: Dictionary = _body_state[key]

	# --- yaw rate drives roll; the car leans out of the corner, like a real one
	var yaw_rate: float = angle_diff(c.heading, float(_last_heading[key])) / maxf(delta, 0.0001)
	_last_heading[key] = c.heading
	var want_roll: float = clampf(-yaw_rate * c.speed * 0.0055, -0.16, 0.16)
	want_roll += clampf(c.slip * 0.16 * signf(c.drift_dir if c.drifting else 0.0), -0.08, 0.08)

	# --- longitudinal load transfer: nose lifts under power, dives on the brakes
	var accel: float = (c.speed - float(_last_speed[key])) / maxf(delta, 0.0001)
	_last_speed[key] = c.speed
	var want_pitch: float = clampf(-accel * 0.0042, -0.075, 0.09)

	# --- hill thump: the road lifting or dropping under the car reads as a bump
	var dy: float = c.pos.y - float(_last_y[key])
	_last_y[key] = c.pos.y
	if absf(dy) > 0.16:
		st["bump"] = minf(0.9, float(st["bump"]) + absf(dy) * 0.55)
		st["squash"] = minf(1.0, float(st["squash"]) + absf(dy) * 0.9)
		# rolling over a crest kicks up dust when the car is quick
		if c.speed > 22.0 and randf() < 0.5:
			_spawn_dust(c.pos, 1)

	# --- spring back to rest
	st["roll"] = lerpf(float(st["roll"]), want_roll, clampf(delta * 7.0, 0.0, 1.0))
	st["pitch"] = lerpf(float(st["pitch"]), want_pitch, clampf(delta * 6.0, 0.0, 1.0))
	st["bump"] = lerpf(float(st["bump"]), 0.0, clampf(delta * 6.5, 0.0, 1.0))
	st["squash"] = lerpf(float(st["squash"]), 0.0, clampf(delta * 9.0, 0.0, 1.0))

	var m3 := model as Node3D
	var base_pos: Vector3 = st["base_pos"]
	var base_scale: Vector3 = st["base_scale"]
	m3.position = base_pos + Vector3(0.0, float(st["bump"]) * 0.16, 0.0)
	m3.rotation.z = float(st["roll"])
	m3.rotation.x = float(st["pitch"])
	var sq: float = float(st["squash"])
	m3.scale = Vector3(base_scale.x * (1.0 + sq * 0.05), base_scale.y * (1.0 - sq * 0.09), base_scale.z * (1.0 + sq * 0.05))

	# --- wheels: spin and steer (the base game never animated the GLB wheels)
	if c.is_player and state == GState.RACE:
		animate_wheels(c.node, c.speed, steer_input(), delta)
	else:
		animate_wheels(c.node, c.speed, 0.0, delta)

	update_skid_marks(c)


## Called from wall_hit and takedown: an impact has to be *seen*, not just felt.
func kick_body(c: CarState, amount: float) -> void:
	var key: int = c.get_instance_id()
	if not _body_state.has(key):
		return
	var st: Dictionary = _body_state[key]
	st["squash"] = minf(1.0, float(st["squash"]) + amount)
	st["roll"] = clampf(float(st["roll"]) + randf_range(-0.09, 0.09) * amount, -0.2, 0.2)
	st["pitch"] = clampf(float(st["pitch"]) + amount * 0.05, -0.12, 0.12)
	_spawn_dust(c.pos, 3 if amount > 0.5 else 1)


## Tan dust, distinct from drift smoke and nitro flame.
static var _dust_mesh: SphereMesh = null


## Same reasoning as the drift smoke: one mesh and one material for the life of
## the process instead of one per puff.
func _dust_resources() -> void:
	if _dust_mesh != null:
		return
	_dust_mesh = SphereMesh.new()
	_dust_mesh.radius = 0.20
	_dust_mesh.height = 0.40
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.52, 0.44, 0.33, 0.22)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_dust_mesh.material = mat


func _spawn_dust(pos: Vector3, n: int) -> void:
	_dust_resources()
	for i in n:
		var m := MeshInstance3D.new()
		m.mesh = _dust_mesh
		m.position = pos + Vector3(randf_range(-0.7, 0.7), 0.22, randf_range(-0.7, 0.7))
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(m)
		puffs.append({ "node": m, "life": 0.5 })


# ------------------------------------------------------------ audio presence
## A faked gearbox and wind rush. The old engine was one unchanging hum, which
## is the most obvious "this is a prototype" audio cue there is.
var _gear := 1


func build_presence_audio() -> void:
	var st: AudioStream = _looped_wav("res://assets/sfx/wind_loop.wav")
	if st == null:
		return
	if _audio_wind != null and is_instance_valid(_audio_wind):
		_audio_wind.queue_free()
	_audio_wind = AudioStreamPlayer.new()
	_audio_wind.stream = st
	_audio_wind.volume_db = -50.0
	add_child(_audio_wind)
	_audio_wind.play()


func _looped_wav(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	var s: AudioStream = load(path)
	if s is AudioStreamWAV:
		var w := (s as AudioStreamWAV).duplicate() as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		var chans: int = 2 if w.stereo else 1
		w.loop_end = int(w.data.size() / (2 * chans))
		return w
	return s


func update_drivetrain(p: CarState, delta: float) -> void:
	if p == null:
		return
	var v: float = clampf(p.speed / maxf(top_speed(), 1.0), 0.0, 1.0)
	var g: int = 1 + int(floor(v * 5.99))
	if g > _gear:
		play_action("res://assets/sfx/gear_shift.wav", -13.0, 0.92)
	_gear = g
	if audio_engine != null:
		# each gear sweeps its own band, so the engine note rises and drops
		var band: float = clampf(v * 5.99 - float(_gear - 1), 0.0, 1.0)
		audio_engine.pitch_scale = lerpf(0.78, 1.55, band) * lerpf(0.95, 1.08, float(_gear - 1) / 5.0)
	if _audio_wind != null and is_instance_valid(_audio_wind):
		var want: float = -46.0 + 30.0 * clampf(v, 0.0, 1.35)
		_audio_wind.volume_db = lerpf(_audio_wind.volume_db, want, clampf(delta * 5.0, 0.0, 1.0))


# ------------------------------------------------------------ lens wisps
## Streaks at the very edge of the frame that stretch with speed. The radial
## speed lines sell velocity in the middle of the screen; these crowd the
## border the way a real chase camera's lens does, which is most of why the
## reference shots read as fast even standing still.
var _wisps: Array = []


func draw_lens_wisps(c: Control) -> void:
	if player == null:
		return
	var v: float = clampf(player.speed / maxf(top_speed(), 1.0), 0.0, 1.30)
	var boost: float = 0.0
	if player.drifting or (nitro_held() and player.nitro > 0.0):
		boost = 0.35
	var f: float = clampf((v - 0.20) / 0.80, 0.0, 1.0) + boost
	if f <= 0.02:
		return
	var vp: Vector2 = c.get_viewport_rect().size
	if _wisps.is_empty():
		var rng := RandomNumberGenerator.new()
		rng.seed = 7_313
		for i in 34:
			_wisps.append({
				"a": rng.randf() * TAU,
				"r": rng.randf_range(0.62, 1.0),
				"len": rng.randf_range(0.10, 0.26),
				"t": rng.randf_range(0.0, 1.0),
				"w": rng.randf_range(0.8, 2.2),
			})
	var centre := vp * 0.5
	var reach: float = vp.length() * 0.55
	for w in _wisps:
		var a: float = float(w["a"]) + sin(menu_t * 0.2 + float(w["t"]) * TAU) * 0.05
		var dir := Vector2(cos(a), sin(a) * 0.62)
		var near: float = float(w["r"]) * reach * 0.82
		var l: float = float(w["len"]) * reach * (0.35 + f * 1.5)
		var p0 := centre + dir * near
		var p1 := centre + dir * (near + l)
		var alpha: float = clampf(f * 0.34, 0.0, 0.52) * (0.5 + 0.5 * float(w["t"]))
		c.draw_line(p0, p1, Color(1.0, 1.0, 1.0, alpha), float(w["w"]) * (0.6 + f * 0.9), true)


# ------------------------------------------------------------ verge + ground
## Two things that were killing the wide shot: the road met the ground at a
## hard edge with nothing in between, and the ground itself was one flat
## colour to the horizon. Real streets stop being road and start being dirt
## with a kerb in between, and the dirt has texture.
const VERGE_W := 2.8


func build_verge() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := StandardMaterial3D.new()
	top.albedo_color = Color(0.19, 0.18, 0.17)
	top.roughness = 0.95
	st.set_material(top)
	if track_pts.is_empty():
		return
	var guard: int = n_pts
	for side: float in [-1.0, 1.0]:
		for i in guard:
			var j := (i + 1) % guard
			var ri: Vector3 = right_of(i) * side
			var rj: Vector3 = right_of(j) * side
			var a: Vector3 = track_pts[i]
			var b: Vector3 = track_pts[j]
			var y_top := 0.09
			var ai: Vector3 = a + ri * ROAD_HALF
			var ao: Vector3 = a + ri * (ROAD_HALF + VERGE_W)
			var bi: Vector3 = b + rj * ROAD_HALF
			var bo: Vector3 = b + rj * (ROAD_HALF + VERGE_W)
			# flat top of the verge, slightly proud of the tarmac
			st.set_normal(Vector3.UP)
			st.add_vertex(ai + Vector3(0, y_top, 0))
			st.add_vertex(ao + Vector3(0, y_top, 0))
			st.add_vertex(bo + Vector3(0, y_top, 0))
			st.add_vertex(ai + Vector3(0, y_top, 0))
			st.add_vertex(bo + Vector3(0, y_top, 0))
			st.add_vertex(bi + Vector3(0, y_top, 0))
			# outer face, so the verge reads as raised rather than floating
			st.set_normal(ri)
			st.add_vertex(ao + Vector3(0, y_top, 0))
			st.add_vertex(ao + Vector3(0, -0.16, 0))
			st.add_vertex(bo + Vector3(0, -0.16, 0))
			st.add_vertex(ao + Vector3(0, y_top, 0))
			st.add_vertex(bo + Vector3(0, -0.16, 0))
			st.add_vertex(bo + Vector3(0, y_top, 0))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.name = "Verge"
	add_child(mi)


## A tiling dirt texture under everything, so the world is not one flat fill.
func texture_ground() -> void:
	var d := current_district()
	var noise := FastNoiseLite.new()
	noise.seed = 4242
	noise.frequency = 0.045
	noise.fractal_octaves = 4
	var size := 192
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	# the texture is a *modulation*, not the final colour: it stays near grey
	# and the material albedo carries the dirt tone. Feeding a bright base into
	# the texture with a white albedo blew the ground out into a flat orange
	# plane across the whole shot.
	var base: Color = Color(0.72, 0.70, 0.68)
	for y in size:
		for x in size:
			var n := noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var v := 0.52 + n * 0.46
			var c := Color(base.r * v, base.g * v, base.b * v)
			img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	for child in get_children():
		if not (child is MeshInstance3D):
			continue
		var mi := child as MeshInstance3D
		if mi.mesh is PlaneMesh and (mi.mesh as PlaneMesh).size.x >= 1000.0:
			var mat := StandardMaterial3D.new()
			mat.albedo_texture = tex
			var dirt: Color = (d.get("road", Color(0.2, 0.18, 0.17)) * 1.7).lerp(Color(0.34, 0.30, 0.26), 0.6)
			mat.albedo_color = dirt.darkened(0.30)
			mat.uv1_scale = Vector3(340.0, 340.0, 1.0)
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			mat.roughness = 1.0
			mi.material_override = mat


# ------------------------------------------------------------ windows
## The travelling blocks were featureless slabs, which reads as untextured
## geometry rather than a skyline. A generated window grid costs one image and
## turns every one of them into a building.
var _window_tex: ImageTexture = null


func _make_window_texture() -> ImageTexture:
	if _window_tex != null:
		return _window_tex
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	var cols := 8
	var rows := 12
	var cw := size / cols
	var ch := size / rows
	for y in size:
		for x in size:
			var in_window := (x % cw) < int(cw * 0.62) and (y % ch) < int(ch * 0.5)
			if not in_window:
				# facade: mid grey, slightly noisier toward the bottom
				var f := 0.62 + rng.randf() * 0.05
				img.set_pixel(x, y, Color(f, f, f * 1.01))
			else:
				# most windows dark, a scattering lit warm
				if rng.randf() < 0.22:
					img.set_pixel(x, y, Color(1.0, 0.86, 0.55))
				else:
					img.set_pixel(x, y, Color(0.22, 0.24, 0.30))
	_window_tex = ImageTexture.create_from_image(img)
	return _window_tex


func _apply_windows(mi: MultiMeshInstance3D) -> void:
	if mi == null or mi.multimesh == null:
		return
	var mesh := mi.multimesh.mesh
	if mesh == null:
		return
	for i in mesh.get_surface_count():
		var src: Variant = mesh.surface_get_material(i)
		if not (src is StandardMaterial3D):
			continue
		var mat: StandardMaterial3D = (src as StandardMaterial3D).duplicate()
		mat.albedo_texture = _make_window_texture()
		# BoxMesh's uvs are 0..1 per face; scale so a block gets a plausible
		# number of storeys instead of one giant window
		mat.uv1_scale = Vector3(5.0, 11.0, 1.0)
		mat.vertex_color_use_as_albedo = true
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		mesh.surface_set_material(i, mat)


# ------------------------------------------------------------ horizon
## A flat ground plane meeting the sky in a straight line is the clearest
## "unfinished" tell in a wide shot. A single low-poly ridge ring at distance
## sits in the haze and gives every horizon a shape.
var _horizon_root: Node3D = null


func build_horizon_ring() -> void:
	if _horizon_root != null and is_instance_valid(_horizon_root):
		_horizon_root.queue_free()
	_horizon_root = Node3D.new()
	_horizon_root.name = "Horizon"
	add_child(_horizon_root)
	var d := current_district()
	# the ridge is almost the colour of the haze, only a shade darker, so it
	# reads as distance rather than as a wall
	var haz: Color = (d["horizon"] as Color).lerp(d["sky"] as Color, 0.42)
	# Three ridges, not one. A single ring at a single radius is a curtain: it
	# has no depth because every hill sits at the same distance and gets the
	# same amount of fog. Separate noise per layer and separate radii mean the
	# eye gets three planes of parallax, and the near one can carry pylons.
	var layers := [
		{ "r": 360.0, "h0": 20.0, "h1": 62.0, "shade": 0.30, "segs": 56, "base": -26.0, "seed": 8123 },
		{ "r": 620.0, "h0": 24.0, "h1": 96.0, "shade": 0.18, "segs": 72, "base": -30.0, "seed": 31_337 },
		{ "r": 860.0, "h0": 28.0, "h1": 130.0, "shade": 0.06, "segs": 72, "base": -34.0, "seed": 55_001 },
	]
	for L: Dictionary in layers:
		var segs := int(L["segs"])
		var radius: float = float(L["r"])
		var rng := RandomNumberGenerator.new()
		rng.seed = int(L["seed"])
		# two octaves, so a ridge has a big shape and a ragged edge on top of it
		var coarse: Array = []
		var fine: Array = []
		for i in segs + 1:
			coarse.append(rng.randf_range(0.0, 1.0))
			fine.append(rng.randf_range(0.0, 1.0))
		var heights: Array = []
		for i in segs + 1:
			var c: float = float(coarse[i])
			var f: float = float(fine[i % segs])
			var t: float = c * 0.72 + f * 0.28
			heights.append(lerpf(float(L["h0"]), float(L["h1"]), t))
		var shade: float = float(L["shade"])
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in segs:
			var a0 := TAU * float(i) / float(segs)
			var a1 := TAU * float(i + 1) / float(segs)
			var h0: float = float(heights[i])
			var h1: float = float(heights[i + 1])
			var p0 := Vector3(cos(a0), 0.0, sin(a0)) * radius
			var p1 := Vector3(cos(a1), 0.0, sin(a1)) * radius
			# lean the ridge tops inward so the silhouette is not a cylinder
			var t0 := p0 * 0.968
			var t1 := p1 * 0.968
			var col := haz.darkened(shade)
			var base: float = float(L["base"])
			st.set_color(col)
			st.add_vertex(Vector3(p0.x, base, p0.z))
			st.add_vertex(Vector3(p1.x, base, p1.z))
			st.add_vertex(Vector3(t1.x, h1, t1.z))
			st.set_color(col)
			st.add_vertex(Vector3(p0.x, base, p0.z))
			st.add_vertex(Vector3(t1.x, h1, t1.z))
			st.add_vertex(Vector3(t0.x, h0, t0.z))
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		st.set_material(mat)
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_horizon_root.add_child(mi)
	# Transmission pylons between the near ridge and the circuit. Kampala's
	# skyline is a lattice of them and they are the one silhouette you can put
	# against the sky for the price of two boxes; without them the horizon is
	# scenery, with them it is a place.
	if quality > Q.POTATO:
		var pylon_mat := StandardMaterial3D.new()
		pylon_mat.albedo_color = haz.darkened(0.46)
		pylon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = 9_177
		for i in 11:
			var a := TAU * float(i) / 11.0 + rng2.randf_range(-0.10, 0.10)
			var rr := rng2.randf_range(150.0, 250.0)
			var at := Vector3(cos(a) * rr, 0.0, sin(a) * rr)
			var mast := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.45
			cm.bottom_radius = 1.5
			cm.height = 30.0
			cm.radial_segments = 4
			cm.rings = 1
			cm.material = pylon_mat
			mast.mesh = cm
			mast.position = at + Vector3(0, 15.0, 0)
			mast.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_horizon_root.add_child(mast)
			var arm := MeshInstance3D.new()
			var am := BoxMesh.new()
			am.size = Vector3(9.0, 0.55, 0.55)
			am.material = pylon_mat
			arm.mesh = am
			arm.position = at + Vector3(0, 24.0, 0)
			arm.rotation.y = -a
			arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_horizon_root.add_child(arm)


# ------------------------------------------------------------ night pass
## Night districts were crushing to near-black: the sun drops to 0.5 energy,
## there is no ambient fill and nothing on the road emits. NFS keeps the hero
## car readable at night with a key light on the car and lit windows in the
## skyline, so this does the same two things.
var _night_key: OmniLight3D = null
var _head_l: SpotLight3D = null
var _head_r: SpotLight3D = null


func is_night() -> bool:
	return float(current_district().get("sun_energy", 1.5)) < 0.90


func apply_night_pass() -> void:
	var night := is_night()
	for child in get_children():
		if not (child is WorldEnvironment):
			continue
		var we := child as WorldEnvironment
		if we.environment == null:
			continue
		var env := we.environment
		if night:
			# a cold ambient fill so surfaces exist at all, still far below day
			env.ambient_light_color = (current_district()["ambient"] as Color).lerp(Color(0.42, 0.50, 0.78), 0.5)
			env.ambient_light_energy = 2.15
			env.background_color = (current_district()["sky"] as Color) * 1.9
		else:
			env.ambient_light_energy = 1.05
	_lit_windows(night)
	_car_lights(night)


## At night the window grid becomes emissive, which is what turns a block of
## dark boxes into a skyline.
func _lit_windows(night: bool) -> void:
	if _travel_root == null or not is_instance_valid(_travel_root):
		return
	for mi in _travel_root.get_children():
		if not (mi is MultiMeshInstance3D):
			continue
		var mm := (mi as MultiMeshInstance3D).multimesh
		if mm == null:
			continue
		var mres: Variant = mm.mesh
		if mres == null or not (mres is Mesh):
			continue
		var lm := mres as Mesh
		for s in lm.get_surface_count():
			var mat: Variant = lm.surface_get_material(s)
			if not (mat is StandardMaterial3D):
				continue
			var std := (mat as StandardMaterial3D)
			if night:
				std.emission_enabled = true
				std.emission_texture = _make_window_texture()
				std.emission = Color(1.0, 0.82, 0.52)
				std.emission_energy_multiplier = 1.35
				std.albedo_color = Color(0.32, 0.34, 0.42)
			else:
				std.emission_enabled = false
				std.albedo_color = Color(1, 1, 1)


## A soft key light riding above the player car, plus headlights that actually
## throw down the road. Rebuilt whenever build_cars() makes a new hero.
func _car_lights(night: bool) -> void:
	if player == null or player.node == null or not is_instance_valid(player.node):
		return
	var root: Node3D = player.node
	if not night:
		_brighten_car_materials(root, false)
		for n in root.get_children():
			if n is Light3D:
				n.queue_free()
		return
	_brighten_car_materials(root, true)
	if root.get_node_or_null("NightKey") != null:
		return
	var key := OmniLight3D.new()
	key.name = "NightKey"
	key.light_color = Color(0.72, 0.82, 1.0)
	key.light_energy = 2.4
	key.omni_range = 16.0
	key.omni_attenuation = 1.4
	key.position = Vector3(0.0, 4.2, 1.2)
	key.shadow_enabled = false
	root.add_child(key)
	for side: float in [-0.62, 0.62]:
		var sp := SpotLight3D.new()
		sp.light_color = Color(1.0, 0.96, 0.86)
		sp.light_energy = 3.6
		sp.spot_range = 46.0
		sp.spot_angle = 34.0
		sp.spot_angle_attenuation = 0.75
		sp.shadow_enabled = false
		sp.position = Vector3(side, 0.72, 2.0)
		sp.rotation_degrees = Vector3(-7.0, 0.0, 0.0)
		root.add_child(sp)


## Body panels are authored metallic so sunlight glints off them. At night
## there is no sky for a metal surface to reflect, so the hero car turned into
## a silhouette -- which is the exact thing NFS never does. Give the panels a
## little self-emission and less metal after dark, and undo it by day.
func _brighten_car_materials(root: Node3D, night: bool) -> void:
	var model := root.get_node_or_null("Model")
	if model == null:
		return
	for mi in (model as Node3D).find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mi as MeshInstance3D
		if mesh_inst == null:
			continue
		var bm: Variant = mesh_inst.mesh
		if bm == null or not (bm is Mesh):
			continue
		for i in (bm as Mesh).get_surface_count():
			var mat: Variant = mesh_inst.get_surface_override_material(i)
			if not (mat is StandardMaterial3D):
				mat = (bm as Mesh).surface_get_material(i)
			if not (mat is StandardMaterial3D):
				continue
			var std := mat as StandardMaterial3D
			if std.resource_name.to_lower().contains("roda"):
				continue
			if night:
				if not std.has_meta("day_albedo"):
					std.set_meta("day_albedo", std.albedo_color)
					std.set_meta("day_metal", std.metallic)
				std.metallic = minf(std.metallic, 0.22)
				std.roughness = maxf(std.roughness, 0.42)
				std.emission_enabled = true
				std.emission_texture = std.albedo_texture
				std.emission = (std.albedo_color as Color).lightened(0.30)
				std.emission_energy_multiplier = 0.55
			elif std.has_meta("day_albedo"):
				std.albedo_color = std.get_meta("day_albedo")
				std.metallic = float(std.get_meta("day_metal"))
				std.emission_texture = null
				std.emission_energy_multiplier = 0.0


## The ridge has to travel with the camera. It is centred on the origin, and
## the Expressway circuit is wider than the ring, so the car drives outside it
## and the ridge shows up as walls slicing across the frame edges.
func update_horizon() -> void:
	if _horizon_root == null or not is_instance_valid(_horizon_root):
		return
	if cam == null:
		return
	_horizon_root.position = Vector3(cam.global_position.x, 0.0, cam.global_position.z)


# ------------------------------------------------------------ staged boot
## Runs the world build one slice per frame. Nothing here changes what is
## built, only when: the point is that no single frame does all of it.
var _boot_stage := 0
var _boot_done := false
var _boot_watchdog := 0.0
var _boot_first_frame := -1
var _boot_stage_ms := 0
var _boot_stage_started := 0
var _boot_stage_budget_ms := 9000
var _boot_started_ms := 0
var _boot_log: Array = []
const BOOT_STAGES := 10


func tick_boot(delta: float) -> void:
	if _boot_done:
		return
	if _boot_started_ms == 0:
		_boot_started_ms = Time.get_ticks_msec()
	# Watchdog. A stage that throws or blocks would otherwise leave the player
	# on the loading screen forever, because the stage counter only advances at
	# the end of that stage. Skipping a stuck stage costs some scenery;
	# freezing costs the whole game.
	var now_ms := Time.get_ticks_msec()
	if _boot_stage_started == 0:
		_boot_stage_started = now_ms
	# This measures ONE stage, not the boot: the clock is restarted at the end
	# of every stage body and after every skip. It used to be set once and
	# never advanced, so once total boot passed 9 s the comparison stayed true
	# forever and the remaining stages were skipped one per frame in a burst --
	# including the stage that creates the HUD, the menu and every label. On a
	# slow phone that produced a game with no interface at all, silently, on
	# every launch.
	var spent := now_ms - _boot_stage_started
	if spent > _boot_stage_budget_ms:
		print("[Boot] stage %d stalled (%d ms), skipping" % [_boot_stage, spent])
		_boot_log.append("skip %d after %d ms" % [_boot_stage, spent])
		_boot_stage += 1
		# A skipped stage may cost scenery. It may never cost the interface.
		_ensure_core_ui()
		_boot_stage_started = now_ms
		if _boot_stage >= BOOT_STAGES:
			_finish_boot()
		return
	_boot_stage_ms = now_ms
	match _boot_stage:
		0:
			# the earliest possible proof of life
			hud_check_resize()
			show_boot_message("NITRO RUSH", "K A M P A L A", "loading...")
			_boot_stage = 1
			_boot_stage_started = Time.get_ticks_msec()
		1:
			build_world()
			build_track()
			_boot_stage = 2
			_boot_stage_started = Time.get_ticks_msec()
		2:
			apply_road_texture()
			build_pickups()
			_show_loading("building the road")
			_boot_stage = 3
			_boot_stage_started = Time.get_ticks_msec()
		3:
			build_city()
			build_start_line()
			_boot_stage = 4
			_boot_stage_started = Time.get_ticks_msec()
		4:
			load_fleet()
			_boot_stage = 5
			_boot_stage_started = Time.get_ticks_msec()
		5:
			build_cars()
			_show_loading("bringing out the cars")
			_boot_stage = 6
			_boot_stage_started = Time.get_ticks_msec()
		6:
			# Interface first: audio synthesis is the slowest thing in the
			# boot on a weak CPU, and it used to run before the HUD, so a
			# slow device could stall the stage before the interface existed.
			build_hud()
			build_audio()
			build_story_audio()
			_boot_stage = 7
			_boot_stage_started = Time.get_ticks_msec()
		7:
			apply_district()
			_boot_stage = 8
			_boot_stage_started = Time.get_ticks_msec()
		8:
			build_presence()
			_show_loading("painting the city")
			_boot_stage = 9
			_boot_stage_started = Time.get_ticks_msec()
		9:
			_boot_stage = BOOT_STAGES
			_boot_stage_started = 0
			_finish_boot()
			return



## The interface is not scenery. Whatever the watchdog decides about the rest
## of the build, the player must reach the menu with a HUD, a frame painter
## and labels, because every frame writes into those labels and every tap
## needs a way out. Called on the skip path and from _finish_boot.
func _ensure_core_ui() -> void:
	if painter == null or not is_instance_valid(painter):
		build_hud()
		_boot_log.append("core ui rebuilt after a skipped stage")
	if speed_lbl == null or not is_instance_valid(speed_lbl):
		build_hud()
	if music_player == null or not is_instance_valid(music_player):
		build_story_audio()
	if audio_engine == null or not is_instance_valid(audio_engine):
		build_audio()


## Completes the boot exactly once. Everything in here is best-effort: if the
## saved-quality read or the cloud pull fails, the player still gets a game.
func _finish_boot() -> void:
	if _boot_done:
		return
	_boot_done = true
	_boot_log.append("boot done in %d ms" % (Time.get_ticks_msec() - _boot_started_ms))
	_save_boot_log()
	# The boot already built the world for this chapter (track, city, cars), so
	# record that. Without this the first tap rebuilt everything synchronously
	# -- about a second on this machine and several on a phone -- and that
	# freeze is what looked like the game hanging on a loading screen.
	_built_chapter = chapter_index
	_safe_call("layout_hud", [get_viewport().get_visible_rect().size])
	_safe_call("start_menu_intro", [])
	_safe_call("load_ghost", [])
	var pref := saved_quality()
	if pref >= 0:
		quality_lock = pref
		apply_quality(pref, "saved preference")
	else:
		apply_quality(detect_quality(), "boot detection")
	# menu is usable from here; the cloud copy arrives whenever it arrives
	cloud_pull()


## Calls a method and swallows a failure, logging it instead of dying. Boot is
## the one place where a missing piece must never stop the game.
func _safe_call(what: String, args: Array) -> Variant:
	if not has_method(what):
		print("[Boot] missing %s, skipped" % what)
		return null
	var res: Variant = callv(what, args)
	return res


func _save_boot_log() -> void:
	var f := FileAccess.open("user://boot.log", FileAccess.WRITE)
	if f == null:
		return
	f.store_string("\n".join(_boot_log))
	f.close()


## Title and subtitle without the full menu, so a slow device is looking at
## something deliberate rather than a black screen while it builds.
func show_boot_message(title: String, sub: String, hint: String) -> void:
	if title_lbl != null:
		title_lbl.text = title
		title_lbl.visible = true
	if sub_lbl != null:
		sub_lbl.text = sub
		sub_lbl.visible = true
	if hint_lbl != null:
		hint_lbl.text = hint
		hint_lbl.visible = true
	if painter != null:
		painter.queue_redraw()


func _show_loading(what: String) -> void:
	# Never over a live race HUD. The in-race world build used to re-show the
	# boot caption, which left "bringing out the cars..." printed through the
	# countdown on a phone: indistinguishable from a stuck loading screen.
	if state != GState.MENU and state != GState.GARAGE:
		return
	if hint_lbl != null:
		var pct := int(round(float(_boot_stage) / float(BOOT_STAGES) * 100.0))
		hint_lbl.text = "%s...  %d%%" % [what, pct]
		hint_lbl.visible = true


## Chapter changes use the same loading line as the boot, so a rebuild in
## progress always looks like loading rather than like a frozen game.
func hide_loading() -> void:
	if hint_lbl != null:
		# restore the tagline rather than blanking it: the caption shares this
		# label with the menu, so leaving it empty blanked the menu on the way
		# back from a race
		hint_lbl.text = default_hint()
		hint_lbl.visible = state == GState.MENU


## Puts the menu into its finished state once the world exists.
func start_menu_intro() -> void:
	if title_lbl != null:
		title_lbl.text = "NITRO RUSH"
		title_lbl.visible = true
	if sub_lbl != null:
		sub_lbl.text = "K A M P A L A"
		sub_lbl.visible = true
	if hint_lbl != null:
		hint_lbl.text = default_hint()
		hint_lbl.visible = true
	state = GState.MENU
	state_t = 0.0


# ============================================================
#  PERFORMANCE — adaptive quality for low-end Android
#  The target is a locked 30 fps on a phone with 2 GB of RAM and a Mali-400
#  class GPU, and a stable 60 where the hardware allows it. Rather than a
#  static "low" setting that makes a good phone look bad, this measures the
#  real frame time every second and moves between four quality tiers.
# ============================================================

enum Q { POTATO, LOW, MEDIUM, HIGH }
var quality: int = Q.MEDIUM
var quality_lock := -1            # tools pin a tier; -1 means adaptive
var _frame_ms_avg := 16.7
var _perf_t := 0.0
var _perf_frames := 0
var _perf_cooldown := 0.0
var _dpr_applied := 1.0
var _bench_done := false
var frame_budget_ms := 33.0        # 30 fps floor
var _worst_frame_ms := 0.0
var _hitch_count := 0

## Render scale per tier. This is the single most effective lever on a weak
## mobile GPU: fill rate, not polygon count, is what a Mali-400 runs out of.
const Q_SCALE := [0.55, 0.68, 0.82, 1.0]
const Q_CROWD := [0, 40, 90, 140]
const Q_TRAVEL := [1, 1, 2, 2]
const Q_SKID := [0, 64, 180, 288]
const Q_SHADOW := [0, 512, 1024, 2048]


func is_low_end() -> bool:
	return quality <= Q.LOW


## Picks a starting tier from the hardware before a single frame is drawn.
## OS.get_processor_count() and the adapter name are the only reliable cheap
## signals available at boot on Android.
func detect_quality() -> int:
	var cpus: int = OS.get_processor_count()
	var adapter: String = RenderingServer.get_video_adapter_name().to_lower()
	var tier: int = Q.HIGH
	if OS.has_feature("mobile"):
		tier = Q.MEDIUM
		if cpus <= 4:
			tier = Q.LOW
		if cpus <= 2:
			tier = Q.POTATO
		# known slow / software renderers
		for bad: String in ["mali-4", "adreno (tm) 3", "adreno (tm) 4", "powervr sgx",
				"videocore", "swiftshader", "llvmpipe", "softpipe"]:
			if adapter.contains(bad):
				tier = Q.LOW if tier > Q.LOW else tier
				break
	if cpus <= 2 and tier > Q.LOW:
		tier = Q.LOW
	return tier


func apply_quality(tier: int, reason: String = "") -> void:
	quality = clampi(tier, Q.POTATO, Q.HIGH)
	print("[Perf] quality -> %d (%s) adapter=%s cpus=%d" % [
		quality, reason, RenderingServer.get_video_adapter_name(), OS.get_processor_count()])
	# render resolution
	var want: float = float(Q_SCALE[quality])
	var vp := get_viewport()
	if vp != null:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = want
	_dpr_applied = want
	# shadows
	for c in get_children():
		if c is DirectionalLight3D:
			var sun := c as DirectionalLight3D
			sun.shadow_enabled = quality >= Q.MEDIUM
			# A car's own contact shadow is the difference between "a model
			# pasted on the road" and "a car driving". Only the player gets a
			# real shadow: rivals stay on their cheap baked blob, because five
			# shadow-casting cars is the most expensive thing in the frame.
			if player != null and player.node != null and is_instance_valid(player.node):
				for gi in player.node.find_children("*", "GeometryInstance3D", true, false):
					if gi is MeshInstance3D:
						(gi as MeshInstance3D).cast_shadow = \
							GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality >= Q.MEDIUM \
							else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if int(Q_SHADOW[quality]) > 0:
				ProjectSettings.set_setting("rendering/lights_and_shadows/directional_shadow/size",
					int(Q_SHADOW[quality]))
			sun.directional_shadow_max_distance = 60.0 if is_low_end() else 140.0
	# crowd density
	if _crowd_mm != null and is_instance_valid(_crowd_mm):
		_crowd_mm.visible = quality >= Q.LOW
		if _crowd_mm.multimesh != null:
			_crowd_mm.multimesh.visible_instance_count = int(Q_CROWD[quality])
	# world density: fewer recycled city blocks on weak GPUs
	if _travel_root != null and is_instance_valid(_travel_root):
		var keep_all := quality >= Q.MEDIUM
		for i in _travel_root.get_child_count():
			var ch := _travel_root.get_child(i)
			if ch is MultiMeshInstance3D:
				(ch as MultiMeshInstance3D).visible = true
		if not keep_all:
			var n := _travel_root.get_child_count()
			for i in n:
				var ch := _travel_root.get_child(i)
				if ch is MultiMeshInstance3D and i % 2 == 1:
					(ch as MultiMeshInstance3D).visible = false
	# skid marks
	if _skid_mm != null and is_instance_valid(_skid_mm):
		_skid_mm.visible = int(Q_SKID[quality]) > 0
		if _skid_mm.multimesh != null:
			_skid_mm.multimesh.visible_instance_count = int(Q_SKID[quality])
	# effects and glow
	for c in get_children():
		if c is WorldEnvironment:
			var env := (c as WorldEnvironment).environment
			if env != null:
				env.glow_enabled = quality >= Q.LOW
				env.ssao_enabled = false          # never on this renderer
				env.fog_enabled = quality >= Q.LOW
	# Anti-aliasing. project.godot ships with every AA off, so until now the
	# frame had none at all: every edge crawled and sparkled as the car moved,
	# which at 200 km/h reads as cheap rather than fast. Measured on 4.7.2, the
	# gl_compatibility renderer only implements MSAA -- TAA and FXAA both warn
	# "not available for this renderer" and quietly do nothing -- so this is one
	# lever, not three, and it goes where the pixels are thin leaves and rails.
	var aa := Viewport.MSAA_DISABLED
	match quality:
		Q.HIGH:
			aa = Viewport.MSAA_4X
		Q.MEDIUM:
			aa = Viewport.MSAA_2X
	var root_vp := get_viewport()
	if root_vp != null:
		root_vp.msaa_3d = aa
		root_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		root_vp.use_taa = false
		root_vp.use_debanding = quality >= Q.MEDIUM
	# Tonemapping and reflections. Filmic keeps the neon highlights of the night
	# districts from clipping to white, which is what the glow pass feeds on.
	for child in get_children():
		if child is WorldEnvironment:
			var we2 := child as WorldEnvironment
			if we2.environment != null:
				we2.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
				we2.environment.reflected_light_source = \
					Environment.REFLECTION_SOURCE_SKY if quality >= Q.MEDIUM \
					else Environment.REFLECTION_SOURCE_DISABLED
	# HUD effects
	_low_effects = quality <= Q.LOW


var _low_effects := false


## Measures real frame time and moves a tier when the budget is missed or
## badly beaten. Hysteresis is deliberate: oscillating quality is worse than
## sitting one tier too low.
func tick_perf(delta: float) -> void:
	if not _boot_done:
		return
	if quality_lock >= 0:
		if quality != quality_lock:
			apply_quality(quality_lock, "locked")
		return
	if _boot_first_frame < 0:
		_boot_first_frame = Time.get_ticks_msec()
	var ms := delta * 1000.0
	# ignore the huge delta after a load or a pause
	if ms > 250.0:
		return
	_frame_ms_avg = lerpf(_frame_ms_avg, ms, 0.06)
	if ms > _worst_frame_ms:
		_worst_frame_ms = ms
	if ms > frame_budget_ms * 2.2:
		_hitch_count += 1
	_perf_frames += 1
	_perf_t += delta
	_perf_cooldown = maxf(0.0, _perf_cooldown - delta)
	if _perf_t < 2.0 or _perf_cooldown > 0.0:
		return
	_perf_t = 0.0
	var target_ms: float = frame_budget_ms
	# chasing 60 is pointless on a 30 fps device; hold the tier once stable
	if _frame_ms_avg > target_ms * 1.12 and quality > Q.POTATO:
		apply_quality(quality - 1, "%.1fms over budget" % _frame_ms_avg)
		_perf_cooldown = 6.0
	elif _frame_ms_avg < target_ms * 0.55 and quality < Q.HIGH and _bench_done:
		apply_quality(quality + 1, "%.1fms has headroom" % _frame_ms_avg)
		_perf_cooldown = 10.0
	_bench_done = true


## Written to a file on the phone so a support report can be read without a
## debugger attached. This is how the next round of tuning gets its evidence.
func write_perf_report(extra: String = "") -> void:
	var path := "user://perf_report.txt"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_line("Nitro Rush performance report")
	f.store_line("built: %s" % Time.get_datetime_string_from_system())
	f.store_line("adapter: %s (%s)" % [
		RenderingServer.get_video_adapter_name(),
		RenderingServer.get_video_adapter_vendor()])
	f.store_line("api: %s" % RenderingServer.get_video_adapter_api_version())
	f.store_line("cpus: %d" % OS.get_processor_count())
	f.store_line("os: %s" % OS.get_version())
	f.store_line("model: %s" % OS.get_model_name())
	f.store_line("screen: %s" % str(DisplayServer.screen_get_size()))
	f.store_line("quality tier: %d" % quality)
	f.store_line("avg frame: %.2f ms (%.0f fps)" % [_frame_ms_avg, 1000.0 / maxf(_frame_ms_avg, 0.01)])
	f.store_line("worst frame: %.2f ms" % _worst_frame_ms)
	f.store_line("hitches over 2.2x budget: %d" % _hitch_count)
	f.store_line("render scale: %.2f" % _dpr_applied)
	f.store_line(extra)
	f.close()


# ============================================================
#  GHOST RIVAL — your own best lap, racing you
#  NFS and Asphalt both keep a ghost/rival as the reason to run a track
#  again. This records the player's best lap as a position trace and replays
#  it as a translucent car next to you, so a solo time trial has an opponent.
# ============================================================

var ghost_path := "user://ghost_%s.json"
var ghost: Node3D = null
var ghost_trace: Array = []          # [t, angle, speed] per sample
var ghost_t := 0.0
var ghost_playing := false
## Metres between you and your best lap: positive means it is ahead.
var ghost_gap := 0.0
var ghost_visible_gap := false
var _ghost_rec := []                 # this lap's trace
var _ghost_rec_t := 0.0
var _ghost_sample := 0
var _ghost_lap_start := 0.0
var _best_lap_by_track := {}
# cached solve of the current circuit's ideal lap; invalidated by track length
var _ideal_vmax := PackedFloat32Array()
var _ideal_len := -1.0


func _ghost_file() -> String:
	var d := current_district()
	return ghost_path % str(d.get("id", "katwe"))


func load_ghost() -> void:
	ghost_trace.clear()
	var p := _ghost_file()
	if not FileAccess.file_exists(p):
		return
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_ARRAY:
		return
	for row: Variant in data:
		if typeof(row) == TYPE_ARRAY and (row as Array).size() >= 3:
			ghost_trace.append(row)


func save_ghost() -> void:
	if _ghost_rec.size() < 8:
		return
	var f := FileAccess.open(_ghost_file(), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(_ghost_rec))
	f.close()


## Called every racing frame. Samples at 20 Hz, which is plenty for a car.
func tick_ghost(p: CarState, delta: float) -> void:
	if p == null:
		return
	if state == GState.RACE and not p.finished:
		_ghost_rec_t += delta
		if _ghost_rec_t >= 0.05:
			_ghost_rec_t = 0.0
			_ghost_rec.append([
				snappedf(race_time - _ghost_lap_start, 0.01),
				snappedf(p.heading, 0.001),
				snappedf(p.prog, 0.1),
			])
	# replay
	if not ghost_playing or ghost_trace.is_empty():
		return
	ghost_t += delta
	var i := 0
	while i < ghost_trace.size() - 1 and float(ghost_trace[i][0]) < ghost_t:
		i += 1
	if i >= ghost_trace.size() - 1:
		_set_ghost_visible(false)
		ghost_visible_gap = false
		return
	var a: Array = ghost_trace[i]
	var nxt: Array = ghost_trace[mini(i + 1, ghost_trace.size() - 1)]
	var t0: float = float(a[0])
	var t1: float = float(nxt[0])
	var k: float = 0.0
	if t1 > t0:
		k = clampf((ghost_t - t0) / (t1 - t0), 0.0, 1.0)
	var prog: float = lerpf(float(a[2]), float(nxt[2]), k)
	var hd: float = lerp_angle(float(a[1]), float(nxt[1]), k)
	var idx := index_at_distance(prog)
	_ensure_ghost()
	if ghost == null or not is_instance_valid(ghost):
		return
	_set_ghost_visible(prog > 0.0 and state != GState.MENU)
	ghost.position = Vector3(track_pts[idx].x, track_pts[idx].y, track_pts[idx].z)
	ghost.rotation.y = hd
	# ---- the ghost as a rival, not scenery. How far ahead or behind your
	# best lap you are right now: without a number this is a decoration, with
	# one it is something to chase.
	ghost_gap = wrapf(prog - p.prog, -track_len * 0.5, track_len * 0.5)
	ghost_visible_gap = true


func _ensure_ghost() -> void:
	if OS.get_cmdline_user_args().has("--noghost"):
		return
	if ghost != null and is_instance_valid(ghost):
		return
	ghost = Node3D.new()
	ghost.name = "Ghost"
	# A rival that is ahead of you, not a second player: a translucent shell in
	# the same proportions as the real cars, so it reads as a car rather than
	# the flat blue slab it used to be. Three boxes, 36 triangles, no shadows.
	var shell := StandardMaterial3D.new()
	shell.albedo_color = Color(0.45, 0.85, 1.0, 0.22)
	shell.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shell.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shell.emission_enabled = true
	shell.emission = Color(0.30, 0.75, 1.0)
	shell.emission_energy_multiplier = 0.85
	shell.cull_mode = BaseMaterial3D.CULL_DISABLED
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.82, 0.62, 4.15)
	bm.material = shell
	body.mesh = bm
	body.position.y = 0.52
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost.add_child(body)
	var cab := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(1.55, 0.5, 1.9)
	cm.material = shell
	cab.mesh = cm
	cab.position = Vector3(0.0, 1.02, -0.22)
	cab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost.add_child(cab)
	var tail := MeshInstance3D.new()
	var tm := BoxMesh.new()
	tm.size = Vector3(1.5, 0.12, 0.1)
	var tail_mat := StandardMaterial3D.new()
	tail_mat.albedo_color = Color(1.0, 0.35, 0.35)
	tail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1.0, 0.3, 0.3)
	tm.material = tail_mat
	tail.mesh = tm
	tail.position = Vector3(0.0, 0.66, 2.05)
	tail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost.add_child(tail)


func _set_ghost_visible(v: bool) -> void:
	if ghost != null and is_instance_valid(ghost):
		ghost.visible = v


## Called when a lap completes: keep the trace if it beat the stored ghost.
func ghost_on_lap(lap_time: float) -> void:
	var better := true
	if not ghost_trace.is_empty():
		var stored: float = float(ghost_trace[ghost_trace.size() - 1][0])
		better = lap_time < stored
	if better and _ghost_rec.size() > 20:
		ghost_trace = _ghost_rec.duplicate(true)
		save_ghost()
	_best_lap_by_track[str(current_district().get("id", "katwe"))] = lap_time
	_ghost_rec = []
	_ghost_rec_t = 0.0
	ghost_t = 0.0
	ghost_playing = not ghost_trace.is_empty()
	_ensure_ghost()
	_set_ghost_visible(false)


func ghost_start_lap() -> void:
	_ghost_lap_start = race_time
	_ghost_rec = []
	_ghost_rec_t = 0.0
	ghost_t = 0.0
	ghost_playing = not ghost_trace.is_empty()


# ------------------------------------------------------------ quality setting
## The solver picks a tier on its own, but a player who knows their phone is
## weak should not have to trust an auto-detector. Persisted with the career.
const QUALITY_NAMES := ["POTATO", "LOW", "MEDIUM", "HIGH"]


func saved_quality() -> int:
	var v: Variant = career.get("quality", -1)
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return clampi(int(v), -1, Q.HIGH)
	return -1


func set_quality_pref(tier: int) -> void:
	# -1 restores automatic
	career["quality"] = clampi(tier, -1, Q.HIGH)
	save_career()
	if tier < 0:
		quality_lock = -1
		apply_quality(detect_quality(), "auto (player)")
	else:
		quality_lock = tier
		apply_quality(tier, "player choice")


## Called from the garage. Cycles AUTO -> POTATO -> LOW -> MEDIUM -> HIGH.
func cycle_quality_pref() -> String:
	var cur := int(career.get("quality", -1))
	var nxt := cur + 1
	if nxt > Q.HIGH:
		nxt = -1
	set_quality_pref(nxt)
	return "AUTO" if nxt < 0 else str(QUALITY_NAMES[nxt])


func quality_label() -> String:
	var v := saved_quality()
	return "AUTO" if v < 0 else str(QUALITY_NAMES[v])


# ============================================================
#  CULLING AND DRAW-CALL REDUCTION
#
#  Measured before this section existed: 1395-2717 draw calls per frame and
#  ~450k primitives. Draw call count, not polygon count, is what makes a phone
#  stutter -- each one is a state change and a command buffer entry.
#
#  The breakdown put ~2100 of those calls in KampalaCity alone. The CC0 kit
#  ships 1369 materials across 1396 primitives: roughly one material per part,
#  so a single house costs 12-15 draw calls all by itself.
#
#  Fix: bake every part's albedo into vertex colours and collapse each kit
#  model to ONE surface with ONE material, then draw all copies of that model
#  through a single MultiMesh. 174 separately-instanced buildings become ~50
#  draw calls for the entire city.
# ============================================================

var _kit_merged := {}      # path -> merged single-surface Mesh
var _kit_chunks: Array = []     # [{node, center, radius}]
var _city_pending: Array = []   # buckets still waiting to be baked
var _city_material: StandardMaterial3D = null
var _crowd_t := 0.0
var _cull_eye := Vector3(9999, 9999, 9999)
var _cull_t := 0.0

# The lap is split into chunks and every building in a chunk is baked into one
# mesh with a single material. That means one draw call per chunk instead of
# one per building or one per model, *and* Godot still gets a correct bounding
# box per chunk, so its own frustum culling throws away everything behind the
# car. One MultiMesh spanning the whole lap looked cheaper on paper but lost
# that frustum test and cost more triangles than it saved.
const CITY_CHUNKS := 44
const CULL_FAR_BY_TIER := [170.0, 230.0, 300.0, 400.0]


func cull_far() -> float:
	return float(CULL_FAR_BY_TIER[clampi(quality, 0, 3)])


## Bake one GLB model into a single surface, tinting its vertices with the
## material colour so the whole kit can share one material at runtime.
func _merge_kit_model(path: String) -> Mesh:
	if _kit_merged.has(path):
		return _kit_merged[path]
	var ps: PackedScene = null
	if ResourceLoader.exists(path):
		ps = load(path) as PackedScene
	if ps == null:
		return null
	var inst := ps.instantiate()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	var merged := 0
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m == null or m.mesh == null:
			continue
		var xf := m.transform
		var par := m.get_parent()
		while par != null and par != inst:
			if par is Node3D:
				xf = (par as Node3D).transform * xf
			par = par.get_parent()
		for si in (m.mesh as Mesh).get_surface_count():
			var arr: Array = (m.mesh as Mesh).surface_get_arrays(si)
			if arr.size() < Mesh.ARRAY_MAX or arr[Mesh.ARRAY_VERTEX] == null:
				continue
			var mat: Variant = m.get_surface_override_material(si)
			if mat == null:
				mat = (m.mesh as Mesh).surface_get_material(si)
			var col := Color(0.7, 0.7, 0.7)
			if mat is StandardMaterial3D:
				col = (mat as StandardMaterial3D).albedo_color
			elif mat is BaseMaterial3D:
				col = (mat as BaseMaterial3D).albedo_color
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var cols := PackedColorArray()
			cols.resize(verts.size())
			cols.fill(col)
			var out_v := PackedVector3Array()
			out_v.resize(verts.size())
			for i in verts.size():
				out_v[i] = xf * verts[i]
			st.set_color(col)
			for i in verts.size():
				st.set_color(col)
				if norms.size() > i:
					st.set_normal((xf.basis * norms[i]).normalized())
				if uvs.size() > i:
					st.set_uv(uvs[i])
				st.add_vertex(out_v[i])
			if idx.size() >= 3:
				for k in range(0, idx.size(), 3):
					st.add_index(merged + idx[k])
					st.add_index(merged + idx[k + 1])
					st.add_index(merged + idx[k + 2])
				merged += verts.size()
	inst.queue_free()
	var out := st.commit()
	_kit_merged[path] = out
	return out


## Starts the city bake. The actual merging happens a few chunks at a time in
## tick_city_bake(), because baking 44 chunks in one frame is a ~250 ms freeze
## on this machine and well over a second on a phone -- which is exactly the
## kind of stall that makes a game feel like it is still loading.
func build_kit_instances() -> bool:
	for c in _kit_chunks:
		var raw0: Variant = c.get("node")
		if raw0 != null and is_instance_valid(raw0):
			(raw0 as Node).queue_free()
	_kit_chunks.clear()
	_city_pending.clear()
	if track_len <= 0.0:
		return false
	var root := get_node_or_null("KampalaCity")
	if root == null:
		print("[Cull] no KampalaCity node")
		return false
	if DisplayServer.get_name() == "headless":
		# the dummy renderer has no mesh storage, so a committed SurfaceTool
		# comes back with zero surfaces and Godot logs a null-mesh error for
		# every chunk. Headless runs (CI soak tests) use the plain path.
		return false
	# gather every placement, bucketed by chunk index
	var buckets := {}
	var count := 0
	for plan: Dictionary in DRESS_PLAN:
		var models := _kit_models(str(plan["dir"]))
		if models.is_empty():
			continue
		for i in int(plan["count"]):
			var d := randf() * track_len
			var idx := index_at_distance(d)
			var base: Vector3 = track_pts[idx]
			var tangent: Vector3 = track_tan[idx]
			var side := 1.0 if randf() < 0.5 else -1.0
			var right := Vector3(-tangent.z, 0.0, tangent.x)
			var near: float = maxf(float(plan["near"]), ROAD_HALF + 7.0)
			var offset := randf_range(near, maxf(near + 1.0, float(plan["far"])))
			var pos := base + right * offset * side
			var yaw := atan2(tangent.x, tangent.z)
			var rot := yaw + (PI if side > 0.0 else 0.0) + randf_range(-0.3, 0.3)
			# Clear the racing surface properly. A kit building is ~10 m wide
			# after scaling, so a piece placed 7 m off the centreline hung over
			# the tarmac: on the Sipi cliff road one filled half the frame.
			pos += right * side * 6.5
			var s := randf_range(3.8, 5.4)
			var ci := int(d / track_len * float(CITY_CHUNKS)) % CITY_CHUNKS
			if not buckets.has(ci):
				buckets[ci] = []
			(buckets[ci] as Array).append({
				"path": models[randi() % models.size()],
				"pos": pos, "yaw": rot, "scale": s,
			})
			count += 1
	if _city_material == null:
		_city_material = StandardMaterial3D.new()
		_city_material.vertex_color_use_as_albedo = true
		_city_material.roughness = 0.88
		_city_material.metallic = 0.04
	var keys: Array = buckets.keys()
	keys.sort()
	for ci in keys:
		_city_pending.append({ "ci": ci, "items": buckets[ci] })
	_city_count = count
	_city_baked = 0
	tick_city_bake()
	return true


var _city_count := 0
var _city_baked := 0
const CITY_CHUNKS_PER_FRAME := 6


## Bakes a slice of the pending city chunks. Called every frame until the queue
## is empty, so the city fills in over a handful of frames instead of stalling.
func tick_city_bake() -> void:
	if _city_pending.is_empty():
		return
	var root := get_node_or_null("KampalaCity")
	if root == null or not root.is_inside_tree():
		_city_pending.clear()
		return
	var budget := CITY_CHUNKS_PER_FRAME
	while budget > 0 and not _city_pending.is_empty():
		budget -= 1
		var job: Dictionary = _city_pending.pop_front()
		_bake_chunk(root, int(job["ci"]), job["items"] as Array)
	if _city_pending.is_empty():
		print("[Cull] city baked into %d chunks (%d pieces)" % [_city_baked, _city_count])


func _bake_chunk(root: Node3D, ci: int, items: Array) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	var base_index := 0
	var any := false
	for e: Dictionary in items:
		var mesh := _merge_kit_model(str(e["path"]))
		if mesh == null:
			continue
		var arr: Array = mesh.surface_get_arrays(0)
		if arr.size() < Mesh.ARRAY_MAX or arr[Mesh.ARRAY_VERTEX] == null:
			continue
		var b := Basis(Vector3.UP, float(e["yaw"])).scaled(Vector3.ONE * float(e["scale"]))
		var xf := Transform3D(b, e["pos"])
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		for i in verts.size():
			st.set_color(cols[i] if cols.size() > i else Color(0.7, 0.7, 0.7))
			if norms.size() > i:
				st.set_normal((b * norms[i]).normalized())
			if uvs.size() > i:
				st.set_uv(uvs[i])
			st.add_vertex(xf * verts[i])
		if idx.size() >= 3:
			for k in range(0, idx.size(), 3):
				st.add_index(base_index + idx[k])
				st.add_index(base_index + idx[k + 1])
				st.add_index(base_index + idx[k + 2])
		base_index += verts.size()
		any = true
	if not any:
		return
	var chunk_mesh := st.commit()
	if chunk_mesh == null or chunk_mesh.get_surface_count() == 0:
		return
	chunk_mesh.surface_set_material(0, _city_material)
	var mi2 := MeshInstance3D.new()
	mi2.name = "Chunk_%d" % ci
	mi2.mesh = chunk_mesh
	root.add_child(mi2)
	var box: AABB = chunk_mesh.get_aabb()
	_kit_chunks.append({
		"node": mi2,
		"center": box.get_center(),
		"radius": box.size.length() * 0.5,
	})
	_city_baked += 1


## Distance cull for the baked chunks. Godot handles the frustum; this only
## has to switch off the far end of the lap, which is what stops the city from
## growing with draw distance.
func cull_update(delta: float) -> void:
	_cull_t += delta
	if _cull_t < 0.15:
		return
	_cull_t = 0.0
	if cam == null:
		return
	var eye := cam.global_position
	if eye.distance_squared_to(_cull_eye) < 36.0:
		return
	_cull_eye = eye
	cull_cars()
	var far := cull_far()
	var far2 := far * far
	# a chapter change frees the old chunks; prune the dead entries instead of
	# touching them every sweep
	var live: Array = []
	for c in _kit_chunks:
		var raw: Variant = c.get("node")
		if raw == null or not is_instance_valid(raw):
			continue
		var n := raw as Node3D
		if n.is_queued_for_deletion() or not n.is_inside_tree():
			continue
		live.append(c)
		var centre: Vector3 = c.get("center")
		var rad: float = float(c.get("radius"))
		var d2 := centre.distance_squared_to(eye)
		n.visible = d2 < pow(far + rad, 2.0)
	_kit_chunks = live


# ------------------------------------------------------------ car LOD
## Cars are the single biggest draw-call cost left: 15 meshes and ~36
## surfaces each, and every surface is submitted once for colour and once for
## the shadow map. Five cars is over 300 draw calls.
##
## The player's car always gets full detail. A rival more than a chase-length
## away is 20 pixels wide on a phone, so it gets a two-surface body and cab
## instead. That is what every racing game does; it is not a shortcut, it is
## the only way to afford the cars you can actually see.
const CAR_LOD_DIST := 85.0
var _car_proxies := {}


func _make_car_proxy(root: Node3D, tint: Color) -> Node3D:
	var proxy := Node3D.new()
	proxy.name = "CarProxy"
	var length: float = float(root.get_meta("car_length", 4.3))
	var width: float = float(root.get_meta("car_width", 1.9))
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = tint.darkened(0.12)
	body_mat.roughness = 0.45
	body_mat.metallic = 0.25
	# body: sits on the road, so the proxy does not hover
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(width, 0.95, length)
	bm.material = body_mat
	body.mesh = bm
	body.position.y = 0.48
	proxy.add_child(body)
	# cabin, same length fraction as a real hatchback
	var cab := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(width * 0.86, 0.55, length * 0.46)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = tint.darkened(0.55)
	glass.roughness = 0.15
	glass.metallic = 0.7
	cm.material = glass
	cab.mesh = cm
	cab.position = Vector3(0.0, 1.17, -length * 0.05)
	proxy.add_child(cab)
	proxy.visible = false
	return proxy


## Swaps each car between the real model and its proxy by distance.
func cull_cars() -> void:
	if cam == null or cars.is_empty():
		return
	var eye := cam.global_position
	var d2 := CAR_LOD_DIST * CAR_LOD_DIST
	# rebuilds free the car nodes, so drop any proxy whose owner is gone
	for k in _car_proxies.keys():
		if not is_instance_valid(k):
			_car_proxies.erase(k)
		else:
			var pv: Variant = _car_proxies[k]
			if pv == null or not is_instance_valid(pv):
				_car_proxies.erase(k)
	for c in cars:
		if c.node == null or not is_instance_valid(c.node):
			continue
		var root: Node3D = c.node
		if c.is_player:
			continue
		var model := root.get_node_or_null("Model") as Node3D
		if model == null:
			continue
		if not _car_proxies.has(root):
			var px := _make_car_proxy(root, c.color)
			root.add_child(px)
			_car_proxies[root] = px
		# CarState.pos is the authority; node.global_position lags a frame and
		# is stale mid-rebuild, which made a rival sitting right beside you
		# render as a proxy box.
		var far := (c.pos as Vector3).distance_squared_to(eye) > d2
		var proxy: Node3D = _car_proxies[root]
		if not is_instance_valid(proxy):
			_car_proxies.erase(root)
			continue
		model.visible = not far
		proxy.visible = far
		if far:
			# keep the proxy tinted to the current livery
			var b0 := proxy.get_child(0) as MeshInstance3D
			if b0 != null and b0.mesh != null:
				var m: Variant = b0.get_active_material(0)
				if m is StandardMaterial3D:
					(m as StandardMaterial3D).albedo_color = (c.color as Color).darkened(0.12)
			if c.flame_l != null and is_instance_valid(c.flame_l):
				c.flame_l.visible = false
			if c.flame_r != null and is_instance_valid(c.flame_r):
				c.flame_r.visible = false
