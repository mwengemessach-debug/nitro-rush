extends Node3D
# ============================================================
#  NITRO RUSH - procedural arcade racer inspired by Asphalt Nitro
#  Everything (track, cars, city, HUD, audio) is generated in code.
#  Godot 4.x, no external assets. Car forward = local +Z.
#
#  Gameplay loop (the Asphalt Nitro formula):
#   - auto-throttle arcade handling
#   - hold DRIFT through corners to charge your NITRO meter
#   - long drifts award a mini-boost on release
#   - fire NITRO for a huge speed burst, FOV kick and shake
#   - 3 laps against 4 rubber-band AI rivals
# ============================================================

const TOTAL_LAPS := 3
const RIVAL_COUNT := 4
const MAX_SPEED := 52.0        # m/s (~187 km/h)
const NITRO_SPEED := 78.0      # m/s (~280 km/h)
const ACCEL := 24.0
const TURN_RATE := 1.6
const DRIFT_TURN_RATE := 2.9
const ROAD_HALF := 10.0
const NITRO_DRAIN := 0.28
const DRIFT_FILL := 0.32
const SEG := 4.0

enum GState { MENU, COUNTDOWN, RACE, FINISH }

var state: int = GState.MENU
var state_t := 0.0
var race_time := 0.0
var go_timer := 3.2
var paused := false
var finish_rank := 1
var menu_t := 0.0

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
var vignette: ColorRect = null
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
    var lap := 1
    var seg := 0
    var prog := 0.0
    var prev_prog := 0.0
    var lap_start := 0.0
    var best_lap := -1.0
    var total_time := 0.0
    var finished := false
    var is_player := false
    var cname := "RIVAL"
    var ai_offset := 0.0
    var ai_speed := 46.0
    var color := Color(1.0, 0.2, 0.1)
    var flame_l: MeshInstance3D = null
    var flame_r: MeshInstance3D = null
    var smoke_t := 0.0

class HUDPainter extends Control:
    var paint_cb: Callable = Callable()
    func _draw() -> void:
        if paint_cb.is_valid():
            paint_cb.call(self)

func _ready() -> void:
    randomize()
    process_mode = Node.PROCESS_MODE_ALWAYS
    build_world()
    build_track()
    build_city()
    build_start_line()
    build_cars()
    build_audio()
    build_hud()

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
    pm.size = Vector2(1200.0, 1200.0)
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

func build_track() -> void:
    var radii := [150.0, 178.0, 138.0, 190.0, 152.0, 128.0, 168.0, 146.0, 162.0, 132.0, 182.0, 150.0]
    var n := radii.size()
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
    add_child(mi)

# ============================================================
#  Neon city (MultiMesh buildings) + start gantry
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
#  Cars: procedural body + wheels + nitro flames (forward = +Z)
# ============================================================
const CAR_COLORS := [
    Color(0.95, 0.15, 0.2),
    Color(0.2, 0.6, 1.0),
    Color(1.0, 0.75, 0.1),
    Color(0.3, 0.95, 0.4),
    Color(0.8, 0.25, 0.9),
]

func make_car(color: Color) -> Node3D:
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
    sp.position = Vector3(0, 1.0, -2.0)
    root.add_child(sp)
    var sp_post := MeshInstance3D.new()
    var sp_pm := BoxMesh.new()
    sp_pm.size = Vector3(1.4, 0.3, 0.12)
    var sp_pmat := StandardMaterial3D.new()
    sp_pmat.albedo_color = Color(0.1, 0.1, 0.1)
    sp_pmat.roughness = 0.5
    sp_pm.material = sp_pmat
    sp_post.mesh = sp_pm
    sp_post.position = Vector3(0, 0.85, -2.0)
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
        cs.cname = "YOU" if cs.is_player else "RIVAL %d" % k
        cs.node = make_car(cs.color)
        add_child(cs.node)
        cs.flame_l = cs.node.get_meta("flame_l")
        cs.flame_r = cs.node.get_meta("flame_r")
        # starting grid: 2-wide, just past the start line
        var row := k / 2
        var col := k % 2
        var ahead := float(row) * 7.0 + 4.0
        var idx := index_at_distance(ahead)
        var lat := (0.5 if col == 0 else -0.5) * 5.0
        cs.pos = track_pts[idx] + right_of(idx) * lat
        cs.heading = atan2(track_tan[idx].x, track_tan[idx].z)
        cs.seg = idx
        cs.lap = 1
        cs.prog = cum[idx]
        cs.prev_prog = cs.prog
        cs.ai_speed = randf_range(0.90, 1.02) * MAX_SPEED * 0.92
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
        var v := int(clamp((1.0 - ph) * 0.35 + sin(TAU * ph * 2.0) * 0.18, -1.0, 1.0) * 20000)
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
#  HUD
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
    vignette = ColorRect.new()
    vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
    vignette.color = Color(0, 0, 0, 0)
    vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(vignette)
    title_lbl = make_label("NITRO RUSH", 72, Color(0.3, 0.9, 1.0))
    title_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
    title_lbl.position.y = 140
    add_child(title_lbl)
    sub_lbl = make_label("Drift to charge nitro  •  Boost past rivals", 22, Color(1, 1, 1, 0.85))
    sub_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
    sub_lbl.position.y = 220
    add_child(sub_lbl)
    hint_lbl = make_label("Press SPACE or tap the screen to race", 26, Color(1, 0.4, 0.6))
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
    if state == GState.RACE or state == GState.COUNTDOWN:
        draw_touch_buttons(c)
        if player != null:
            draw_nitro_meter(c, player)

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
    if event is InputEventKey and event.pressed and not event.echo:
        match event.keycode:
            KEY_ESCAPE:
                if state == GState.RACE or state == GState.COUNTDOWN:
                    paused = not paused
                    paused_lbl.visible = paused
                    get_tree().paused = paused
            KEY_SPACE:
                if state == GState.MENU:
                    start_race()
                elif state == GState.FINISH:
                    restart()
            KEY_ENTER, KEY_R:
                if state == GState.FINISH:
                    restart()
    if event is InputEventMouseButton and event.pressed:
        if state == GState.MENU:
            start_race()
        elif state == GState.FINISH:
            restart()
    if event is InputEventScreenTouch:
        if state == GState.MENU:
            start_race()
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
        c.lap_start = 0.0
        c.speed = 0.0
        c.nitro = 0.3
        c.drifting = false
        c.drift_time = 0.0
        c.finished = false
        c.lap = 1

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
    menu_t += delta
    if state == GState.MENU:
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
            update_visuals(c)
        follow_camera(delta, false)
        check_finish_order()
        step_puffs(delta)
    elif state == GState.FINISH:
        state_t += delta
        for c in cars:
            if not c.finished:
                step_ai(c, delta)
            update_visuals(c)
        follow_camera(delta, false)
        step_puffs(delta)
    if flash_t > 0.0:
        flash_t -= delta
        flash_lbl.modulate.a = clamp(flash_t, 0.0, 1.0)
        if flash_t <= 0.0:
            flash_lbl.visible = false
    if audio_engine != null and player != null:
        var vol := -30.0 + 16.0 * clamp(player.speed / MAX_SPEED, 0.0, 1.4)
        audio_engine.volume_db = lerpf(audio_engine.volume_db, vol, delta * 4.0)
    if shake > 0.0:
        shake = max(0.0, shake - delta * 2.5)
    update_hud()
    painter.queue_redraw()

func update_countdown() -> void:
    var rem := go_timer - state_t
    if rem > 2.4:
        count_lbl.text = "3"
    elif rem > 1.2:
        count_lbl.text = "2"
    elif rem > 0.4:
        count_lbl.text = "1"
    else:
        count_lbl.text = "GO!"
        count_lbl.modulate = Color(0.3, 1.0, 0.4)
    if state_t >= go_timer:
        state = GState.RACE
        race_time = 0.0
        for c in cars:
            c.lap_start = 0.0

func step_player(p: CarState, delta: float) -> void:
    if p.finished:
        step_coast(p, delta)
        return
    var steer := steer_input()
    var boosting := false
    if nitro_held() and p.nitro > 0.0:
        boosting = true
        p.nitro = max(0.0, p.nitro - NITRO_DRAIN * delta)
        if not audio_nitro.playing:
            audio_nitro.play()
    var want_drift := drift_held() and absf(steer) > 0.1 and p.speed > 14.0
    if want_drift and not p.drifting:
        p.drifting = true
        p.drift_time = 0.0
    if p.drifting:
        if drift_held() and p.speed > 10.0:
            p.drift_time += delta
            p.nitro = min(1.0, p.nitro + DRIFT_FILL * delta)
        else:
            p.drifting = false
            if p.drift_time > 0.9:
                p.speed = min(p.speed + 9.0, NITRO_SPEED)
                flash("DRIFT BOOST!", 0.9)
                shake = 0.4
            p.drift_time = 0.0
    var target := MAX_SPEED
    if boosting:
        target = NITRO_SPEED
        shake = max(shake, 0.25)
    if brake_held():
        p.speed = max(0.0, p.speed - 30.0 * delta)
    else:
        p.speed = move_toward(p.speed, target, ACCEL * delta * (1.6 if boosting else 1.0))
    if p.drifting:
        p.speed = min(p.speed, MAX_SPEED * 0.85)
    var rate := DRIFT_TURN_RATE if p.drifting else TURN_RATE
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

func step_ai(c: CarState, delta: float) -> void:
    var gap: float = player.prog - c.prog
    var bias := clamp(gap / 60.0, -0.12, 0.18)
    var target: float = c.ai_speed * (1.0 + bias)
    c.speed = move_toward(c.speed, target, 18.0 * delta)
    var look_d: float = clamp(c.speed * 0.55, 8.0, 60.0)
    var pt := point_at_distance(c.prog + look_d)
    var idx := index_at_distance(c.prog + look_d)
    pt += right_of(idx) * c.ai_offset
    var want := atan2(pt.x - c.pos.x, pt.z - c.pos.z)
    var diff := angle_diff(want, c.heading)
    c.heading += clamp(diff, -2.2 * delta, 2.2 * delta)
    advance(c, delta, false)

func advance(c: CarState, delta: float, boosting: bool) -> void:
    var dir := Vector3(sin(c.heading), 0.0, cos(c.heading))
    c.pos += dir * c.speed * delta
    var idx := index_at_distance(c.prog + c.speed * delta)
    var cl := point_at_distance(c.prog + c.speed * delta)
    var r := Vector3(-track_tan[idx].z, 0.0, track_tan[idx].x)
    var lat := (c.pos - cl).dot(r)
    if absf(lat) > ROAD_HALF - 1.2:
        c.pos = cl + r * signf(lat) * (ROAD_HALF - 1.2)
        if c.is_player and c.speed > 25.0:
            shake = max(shake, 0.3)
    c.seg = idx
    c.prev_prog = c.prog
    c.prog = fposmod(c.prog + c.speed * delta, track_len)
    if c.prev_prog > track_len * 0.75 and c.prog < track_len * 0.25:
        on_lap(c)
    if boosting and c.is_player:
        c.smoke_t -= delta
        if c.smoke_t <= 0.0:
            c.smoke_t = 0.05
            spawn_puff(c.pos)

func on_lap(c: CarState) -> void:
    c.lap += 1
    if c.lap > TOTAL_LAPS and not c.finished:
        c.finished = true
        c.total_time = race_time
        if c.is_player:
            finish_player()
    elif c.is_player and not c.finished:
        var lt := race_time - c.lap_start
        if c.best_lap < 0.0 or lt < c.best_lap:
            c.best_lap = lt
        c.lap_start = race_time
        flash("LAP %d / %d" % [c.lap, TOTAL_LAPS], 1.0)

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
    var a := menu_t * 0.15
    var c0 := track_pts[0]
    cam.position = Vector3(c0.x + cos(a) * 70.0, 34.0, c0.z + sin(a) * 70.0)
    cam.look_at(c0, Vector3.UP)

func follow_camera(delta: float, fixed: bool) -> void:
    if player == null:
        return
    var target_fov := 68.0 + clamp(player.speed / MAX_SPEED, 0.0, 1.5) * 10.0
    if nitro_held() and player.nitro > 0.0:
        target_fov += 12.0
    cam.fov = lerpf(cam.fov, target_fov, delta * 5.0)
    var back := 12.0 if fixed else 9.5
    var dir := Vector3(sin(player.heading), 0.0, cos(player.heading))
    var want := player.pos + dir * -back + Vector3(0, 4.2, 0)
    cam.position = cam.position.lerp(want, clamp(delta * 8.0, 0.0, 1.0))
    var look := player.pos + dir * 8.0 + Vector3(0, 1.5, 0)
    if shake > 0.01:
        look += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * shake * 0.8
        cam.position += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * shake * 0.4
    cam.look_at(look, Vector3.UP)

# ============================================================
#  Per-car visuals
# ============================================================
func update_visuals(c: CarState) -> void:
    if c.node == null or not is_instance_valid(c.node):
        return
    c.node.position = c.pos
    c.node.rotation.y = c.heading
    var steer_vis := 0.0
    if c.is_player and state == GState.RACE:
        steer_vis = steer_input()
    for ch in c.node.get_children():
        if ch is MeshInstance3D and ch.has_meta("front"):
            ch.rotation.y = lerpf(ch.rotation.y, steer_vis * 0.45, 0.3)

func update_all_visuals() -> void:
    for c in cars:
        update_visuals(c)

# ============================================================
#  Smoke puffs (nitro trail)
# ============================================================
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
            var k := 1.0 - p["life"] / 0.5
            n.scale = Vector3.ONE * (1.0 + k * 2.0)
            var mat: StandardMaterial3D = n.get_active_material(0)
            if mat != null:
                mat.albedo_color.a = clamp(p["life"] / 0.5, 0.0, 1.0) * 0.5
    for p in dead:
        puffs.erase(p)

# ============================================================
#  HUD text update
# ============================================================
func update_hud() -> void:
    if player == null:
        return
    speed_lbl.text = "%d km/h" % int(round(player.speed * 3.6))
    if state == GState.RACE or state == GState.COUNTDOWN:
        lap_lbl.text = "LAP %d / %d" % [clamp(player.lap, 1, TOTAL_LAPS), TOTAL_LAPS]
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
