extends Node3D

## Procedural tournament table tennis racket.
## Frame: origin = head centre, +Z = red forehand normal, handle along -Y,
## head approx 0.150m x 0.158m.
## API: set_style("player" | "opponent"), flash(strength)

const HEAD_HALF_X := 0.075
const HEAD_HALF_Y := 0.079
const WOOD_HALF_Z := 0.0033
const RUBBER_THICK := 0.0039
const EDGE_CONTOUR_STEPS := 56
const TRAIL_POINTS := 10
const TRAIL_LIFE := 0.11

var _style: String = "player"
var _flash_energy: float = 0.0
var _time_acc: float = 0.0

var _red_mat: ShaderMaterial
var _black_mat: ShaderMaterial
var _wood_mat: ShaderMaterial
var _edge_mat: ShaderMaterial
var _ply_mat: StandardMaterial3D
var _accent_mat: StandardMaterial3D

var _trail_mesh: MeshInstance3D
var _trail_imm: ImmediateMesh
var _trail_mat: StandardMaterial3D
var _trail_top_pts: Array[Vector3] = []
var _trail_bot_pts: Array[Vector3] = []
var _trail_times: Array[float] = []
var _last_head_pos: Vector3 = Vector3.ZERO
var _has_last_pos: bool = false


func _ready() -> void:
	_build_racket()
	set_style(_style)
	_last_head_pos = global_position
	_has_last_pos = true


func set_style(style: String) -> void:
	_style = style
	var is_opp := (style == "opponent")
	var rim_val := 1.0 if is_opp else 0.0

	if _red_mat:
		_red_mat.set_shader_parameter("opponent_rim", rim_val)
	if _black_mat:
		_black_mat.set_shader_parameter("opponent_rim", rim_val)
	if _wood_mat:
		_wood_mat.set_shader_parameter("opponent_rim", rim_val)
	if _edge_mat:
		_edge_mat.set_shader_parameter("opponent_rim", rim_val)
	if _accent_mat:
		_accent_mat.emission_enabled = is_opp
		_accent_mat.emission = Color(0.36, 0.74, 0.98)
		_accent_mat.emission_energy_multiplier = 0.65 if is_opp else 0.0
	if _trail_mesh:
		_trail_mesh.visible = is_opp
		if not is_opp and _trail_imm:
			_trail_imm.clear_surfaces()
			_trail_top_pts.clear()
			_trail_bot_pts.clear()
			_trail_times.clear()


# The head travels on the simulated path. Roll only the two in-plane axes.
var _roll := 0.0
var _roll_plan := -INF
var _follow_side := 0.0
var _release := 0.0
var _release_at := -INF
var _last_clock := 0.0
var _rate := 1.0


func stroke_basis(face: Basis, opp: Opponent, rate: float) -> Basis:
	var clock := opp.time / rate
	if rate != _rate:
		# The ball speed was changed in a pause: go on from the roll on the screen, on the new clock.
		_rate = rate
		_last_clock = clock
		_roll_plan = -INF
		_release = _roll
		_release_at = clock
	if clock < _last_clock:
		_roll = 0.0
		_roll_plan = -INF
		_release_at = -INF
	_last_clock = clock
	var plan := opp.plan
	if plan.is_empty() and _roll == 0.0 and _roll_plan == -INF:
		return face
	if not plan.is_empty() and opp.time >= plan.start:
		var t: float = (opp.time - plan.t) / rate
		if _roll_plan != plan.t:
			_roll_plan = plan.t
			_release = _roll
			_release_at = clock
		_follow_side = -1.0 if plan.p.x < 0.0 else 1.0
		# Match angular speed across the two cubic segments at impact.
		var angle := 0.0
		if t < -0.15:
			angle = -24.0 * smoothstep(-0.30, -0.15, t)
		elif t < 0.0:
			angle = bezier_interpolate(-24.0, -24.0, -12.0, 0.0, (t + 0.15) / 0.15)
		elif t < 0.095:
			angle = bezier_interpolate(0.0, 7.6, 18.0, 18.0, t / 0.095)
		else:
			angle = 18.0 * (1.0 - smoothstep(0.095, 0.315, t))
		var ease := smoothstep(0.0, minf(0.08, maxf(0.001, (plan.t - plan.start) / rate)), clock - _release_at)
		_roll = lerpf(_release, deg_to_rad(angle * _follow_side), ease)
	elif _roll_plan != -INF and opp.time >= _roll_plan + Opponent.FOLLOW:
		# The plan expires before the end of visual recovery.
		var t := (opp.time - _roll_plan) / rate
		_roll = deg_to_rad(18.0 * _follow_side) * (1.0 - smoothstep(0.095, 0.315, t))
		if t >= 0.315:
			_roll_plan = -INF
			_release = 0.0
	else:
		if _roll_plan != -INF:
			_roll_plan = -INF
			_release_at = clock
			_release = _roll
		_roll = _release * (1.0 - smoothstep(0.0, 0.16, clock - _release_at))
	var x := face.x * cos(_roll) + face.y * sin(_roll)
	return Basis(x, face.z.cross(x), face.z)


func flash(strength: float = 1.0) -> void:
	_flash_energy = maxf(_flash_energy, clampf(strength, 0.15, 1.2))
	_apply_flash_uniforms()


func _process(delta: float) -> void:
	_time_acc += delta

	if _flash_energy > 0.001:
		_flash_energy = maxf(_flash_energy - delta * 8.0, 0.0)
		_apply_flash_uniforms()

	if _style == "opponent":
		var breath := 0.5 + 0.5 * sin(_time_acc * 2.4)
		if _red_mat:
			_red_mat.set_shader_parameter("breath", breath)
		if _black_mat:
			_black_mat.set_shader_parameter("breath", breath)
		if _wood_mat:
			_wood_mat.set_shader_parameter("breath", breath)
		if _edge_mat:
			_edge_mat.set_shader_parameter("breath", breath)
		_update_opponent_trail(delta)


func _apply_flash_uniforms() -> void:
	if _red_mat:
		_red_mat.set_shader_parameter("flash_amount", _flash_energy)
	if _black_mat:
		_black_mat.set_shader_parameter("flash_amount", _flash_energy)
	if _edge_mat:
		_edge_mat.set_shader_parameter("flash_amount", _flash_energy)


func _update_opponent_trail(delta: float) -> void:
	if not _trail_imm:
		return
	_trail_imm.clear_surfaces()

	var head_pos := global_position
	var speed := 0.0
	if _has_last_pos and delta > 0.0001:
		speed = head_pos.distance_to(_last_head_pos) / delta
	if _has_last_pos and head_pos.distance_to(_last_head_pos) > 0.75:
		_trail_top_pts.clear()
		_trail_bot_pts.clear()
		_trail_times.clear()
	_last_head_pos = head_pos
	_has_last_pos = true

	var p_top := to_global(Vector3(0.0, HEAD_HALF_Y * 0.90, 0.0))
	var p_bot := to_global(Vector3(0.0, -HEAD_HALF_Y * 0.60, 0.0))

	if _trail_top_pts.is_empty() or _trail_top_pts[_trail_top_pts.size() - 1].distance_to(p_top) > 0.01:
		_trail_top_pts.append(p_top)
		_trail_bot_pts.append(p_bot)
		_trail_times.append(_time_acc)

	while _trail_top_pts.size() > TRAIL_POINTS or (not _trail_times.is_empty() and (_time_acc - _trail_times[0]) > TRAIL_LIFE):
		_trail_top_pts.pop_front()
		_trail_bot_pts.pop_front()
		_trail_times.pop_front()

	var speed_vis := clampf((speed - 0.65) / 4.0, 0.0, 1.0)
	if _trail_top_pts.size() < 2 or speed_vis < 0.05:
		return

	_trail_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var count := _trail_top_pts.size()
	for i in range(count):
		var age := (_time_acc - _trail_times[i]) / TRAIL_LIFE
		var t := clampf(1.0 - age, 0.0, 1.0)
		var idx_t := float(i) / float(count - 1)
		var alpha := 0.11 * speed_vis * pow(t * idx_t, 1.9)
		if i == count - 1:
			alpha *= 0.30
		var col := Color(0.30, 0.70, 0.96, alpha)
		_trail_imm.surface_set_color(col)
		_trail_imm.surface_add_vertex(_trail_top_pts[i])
		_trail_imm.surface_set_color(Color(0.22, 0.54, 0.86, alpha * 0.55))
		_trail_imm.surface_add_vertex(_trail_bot_pts[i])
	_trail_imm.surface_end()


## Realistic ITTF blade head contour: smooth rounded ovoid tapering gently into a flat neck join
## at y = -0.078 (width ~44mm) where the wooden handle scales sit cleanly flush against the blade.
func _blade_outline_points() -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in range(EDGE_CONTOUR_STEPS):
		var ang := (float(i) / float(EDGE_CONTOUR_STEPS)) * TAU
		var s := sin(ang)
		var c := cos(ang)
		var x := c * HEAD_HALF_X
		var y := s * HEAD_HALF_Y
		if y < -0.012:
			var t := clampf((-y - 0.012) / (HEAD_HALF_Y - 0.012), 0.0, 1.0)
			# Smooth ergonomic shoulder narrowing into neck (no harsh corners!)
			var taper := 1.0 - 0.42 * pow(t, 1.55)
			x *= taper
			y = lerpf(y, -0.0775, pow(t, 2.8) * 0.14)
		pts.append(Vector2(x, y))
	return pts


func _build_racket() -> void:
	_red_mat = ShaderMaterial.new()
	_red_mat.shader = load("res://arena/shaders/racket_rubber.gdshader")
	_red_mat.set_shader_parameter("rubber_color", Color(0.64, 0.058, 0.075))
	_red_mat.set_shader_parameter("is_black_side", 0.0)

	_black_mat = ShaderMaterial.new()
	_black_mat.shader = load("res://arena/shaders/racket_rubber.gdshader")
	_black_mat.set_shader_parameter("rubber_color", Color(0.115, 0.125, 0.145))
	_black_mat.set_shader_parameter("is_black_side", 1.0)

	_wood_mat = ShaderMaterial.new()
	_wood_mat.shader = load("res://arena/shaders/racket_wood.gdshader")

	_edge_mat = ShaderMaterial.new()
	_edge_mat.shader = load("res://arena/shaders/racket_edge.gdshader")

	# Natural oiled-limba wood tone for the narrow exposed throat crescent between rubber and handle
	_ply_mat = StandardMaterial3D.new()
	_ply_mat.albedo_color = Color(0.54, 0.39, 0.24)
	_ply_mat.roughness = 0.54
	_ply_mat.metallic = 0.0

	_accent_mat = StandardMaterial3D.new()
	_accent_mat.albedo_color = Color(0.18, 0.22, 0.28)
	_accent_mat.roughness = 0.24
	_accent_mat.metallic = 0.85

	var contour := _blade_outline_points()

	# 1. Protective edge tape rim around blade head
	var core_inst := MeshInstance3D.new()
	core_inst.name = "BladeCore"
	core_inst.mesh = _build_blade_edge_mesh(contour)
	core_inst.material_override = _edge_mat
	add_child(core_inst)

	# 2. Forehand Red Rubber (+Z face) with crisp chamfered edge
	var red_inst := MeshInstance3D.new()
	red_inst.name = "ForehandRedRubber"
	red_inst.mesh = _build_rubber_sheet_mesh(contour, +1.0)
	red_inst.material_override = _red_mat
	add_child(red_inst)

	# 3. Backhand Black Rubber (-Z face) with crisp chamfered edge
	var black_inst := MeshInstance3D.new()
	black_inst.name = "BackhandBlackRubber"
	black_inst.mesh = _build_rubber_sheet_mesh(contour, -1.0)
	black_inst.material_override = _black_mat
	add_child(black_inst)

	# 4. Subtle contoured wood blade throat (tucked cleanly inside neck silhouette — no protruding triangles!)
	var throat_inst := MeshInstance3D.new()
	throat_inst.name = "BladeThroat"
	throat_inst.mesh = _build_throat_mesh()
	throat_inst.material_override = _ply_mat
	add_child(throat_inst)

	# 5. Ergonomic flared wooden handle along -Y
	var handle_inst := MeshInstance3D.new()
	handle_inst.name = "WoodHandle"
	handle_inst.mesh = _build_handle_mesh()
	handle_inst.material_override = _wood_mat
	add_child(handle_inst)

	# 6. Subtle brushed-metal butt medallion
	var butt_inst := MeshInstance3D.new()
	butt_inst.name = "HandleButtCap"
	var butt_mesh := CylinderMesh.new()
	butt_mesh.top_radius = 0.0112
	butt_mesh.bottom_radius = 0.0112
	butt_mesh.height = 0.0020
	butt_mesh.radial_segments = 20
	butt_inst.mesh = butt_mesh
	butt_inst.position = Vector3(0.0, -0.1842, 0.0)
	butt_inst.scale = Vector3(1.38, 1.0, 0.90)
	butt_inst.material_override = _accent_mat
	add_child(butt_inst)

	# 7. Subtle world-space opponent motion ribbon trail
	_trail_mesh = MeshInstance3D.new()
	_trail_mesh.name = "OpponentTrail"
	_trail_mesh.top_level = true
	_trail_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_trail_imm = ImmediateMesh.new()
	_trail_mesh.mesh = _trail_imm
	_trail_mat = StandardMaterial3D.new()
	_trail_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_trail_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_trail_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_trail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_trail_mat.vertex_color_use_as_albedo = true
	_trail_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_trail_mesh.material_override = _trail_mat
	_trail_mesh.visible = false
	add_child(_trail_mesh)


func _build_blade_edge_mesh(contour: PackedVector2Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := contour.size()
	var z_half := WOOD_HALF_Z + RUBBER_THICK * 0.56

	for i in range(n):
		var p0 := contour[i]
		var p1 := contour[(i + 1) % n]
		var v00 := Vector3(p0.x, p0.y, -z_half)
		var v10 := Vector3(p1.x, p1.y, -z_half)
		var v01 := Vector3(p0.x, p0.y, +z_half)
		var v11 := Vector3(p1.x, p1.y, +z_half)

		var e := Vector2(p1.x - p0.x, p1.y - p0.y)
		var out2 := Vector2(e.y, -e.x).normalized()
		if out2.dot(p0) < 0.0:
			out2 = -out2
		var nrm := Vector3(out2.x, out2.y, 0.0)

		# Clockwise viewed from outside the rim: v00 (p0,-z) -> v01 (p0,+z) -> v11 (p1,+z) -> v10 (p1,-z)
		st.set_normal(nrm); st.add_vertex(v00)
		st.set_normal(nrm); st.add_vertex(v01)
		st.set_normal(nrm); st.add_vertex(v11)

		st.set_normal(nrm); st.add_vertex(v00)
		st.set_normal(nrm); st.add_vertex(v11)
		st.set_normal(nrm); st.add_vertex(v10)

	return st.commit()


func _build_rubber_sheet_mesh(contour: PackedVector2Array, side_sign: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := contour.size()

	var z_base := side_sign * (WOOD_HALF_Z + RUBBER_THICK * 0.44)
	var z_top := side_sign * (WOOD_HALF_Z + RUBBER_THICK)
	var bevel_scale := 0.962
	var face_nrm := Vector3(0.0, 0.0, side_sign)
	var center := Vector3(0.0, 0.0, z_top)

	for i in range(n):
		var p0 := contour[i]
		var p1 := contour[(i + 1) % n]

		var b0 := Vector3(p0.x, p0.y, z_base)
		var b1 := Vector3(p1.x, p1.y, z_base)
		var t0 := Vector3(p0.x * bevel_scale, p0.y * bevel_scale, z_top)
		var t1 := Vector3(p1.x * bevel_scale, p1.y * bevel_scale, z_top)

		# Godot uses clockwise front-face winding. Contour p0->p1 is CCW viewed from +Z,
		# so +Z front face is center->t1->t0 (CW), and -Z front face is center->t0->t1 (CW).
		if side_sign > 0.0:
			st.set_normal(face_nrm); st.add_vertex(center)
			st.set_normal(face_nrm); st.add_vertex(t1)
			st.set_normal(face_nrm); st.add_vertex(t0)
		else:
			st.set_normal(face_nrm); st.add_vertex(center)
			st.set_normal(face_nrm); st.add_vertex(t0)
			st.set_normal(face_nrm); st.add_vertex(t1)

		var bev_nrm := (Vector3(p0.x, p0.y, 0.0).normalized() * 0.65 + face_nrm * 0.76).normalized()
		if side_sign > 0.0:
			st.set_normal(bev_nrm); st.add_vertex(b0)
			st.set_normal(bev_nrm); st.add_vertex(t0)
			st.set_normal(bev_nrm); st.add_vertex(t1)
			st.set_normal(bev_nrm); st.add_vertex(b0)
			st.set_normal(bev_nrm); st.add_vertex(t1)
			st.set_normal(bev_nrm); st.add_vertex(b1)
		else:
			st.set_normal(bev_nrm); st.add_vertex(b0)
			st.set_normal(bev_nrm); st.add_vertex(t1)
			st.set_normal(bev_nrm); st.add_vertex(t0)
			st.set_normal(bev_nrm); st.add_vertex(b0)
			st.set_normal(bev_nrm); st.add_vertex(b1)
			st.set_normal(bev_nrm); st.add_vertex(t1)

	return st.commit()


func _build_throat_mesh() -> ArrayMesh:
	# Compact smooth wooden blade tang bridging the lower edge of the blade head into the handle grip
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Concave curved profile matching real table tennis blade throat (width tapers 21mm -> 13.5mm)
	var stations := [
		[-0.072, 0.022, WOOD_HALF_Z],
		[-0.077, 0.019, WOOD_HALF_Z],
		[-0.082, 0.0155, WOOD_HALF_Z],
		[-0.088, 0.0138, WOOD_HALF_Z],
		[-0.096, 0.0134, WOOD_HALF_Z],
	]
	var segs := 16
	var rings: Array = []
	for s in stations:
		var y: float = s[0]
		var rx: float = s[1]
		var rz: float = s[2]
		var ring := PackedVector3Array()
		for j in range(segs):
			var a := (float(j) / float(segs)) * TAU
			var c := cos(a)
			var sn := sin(a)
			var sx := signf(c) * pow(absf(c), 0.72) * rx
			var sz := signf(sn) * pow(absf(sn), 0.55) * rz
			ring.append(Vector3(sx, y, sz))
		rings.append(ring)

	for r in range(rings.size() - 1):
		var r0: PackedVector3Array = rings[r]
		var r1: PackedVector3Array = rings[r + 1]
		for j in range(segs):
			var jn := (j + 1) % segs
			_add_quad(st, r0[j], r1[j], r1[jn], r0[jn])

	st.generate_normals()
	return st.commit()


func _build_handle_mesh() -> ArrayMesh:
	# Ergonomic flared (FL) wooden table tennis handle lofted cleanly along -Y
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var stations := [
		[-0.075, 0.0136, 0.0072],
		[-0.080, 0.0136, 0.0106],
		[-0.088, 0.0134, 0.0118],
		[-0.105, 0.0133, 0.0120],
		[-0.128, 0.0142, 0.0123],
		[-0.152, 0.0158, 0.0128],
		[-0.174, 0.0176, 0.0132],
		[-0.181, 0.0177, 0.0129],
		[-0.184, 0.0150, 0.0106],
	]
	var segs := 28
	var rings: Array = []

	for s in stations:
		var y: float = s[0]
		var rx: float = s[1]
		var rz: float = s[2]
		var ring := PackedVector3Array()
		for j in range(segs):
			var a := (float(j) / float(segs)) * TAU
			var c := cos(a)
			var sn := sin(a)
			var sx := signf(c) * pow(absf(c), 0.86) * rx
			var sz := signf(sn) * pow(absf(sn), 0.86) * rz
			ring.append(Vector3(sx, y, sz))
		rings.append(ring)

	for r in range(rings.size() - 1):
		var r0: PackedVector3Array = rings[r]
		var r1: PackedVector3Array = rings[r + 1]
		for j in range(segs):
			var jn := (j + 1) % segs
			_add_quad(st, r0[j], r1[j], r1[jn], r0[jn])

	var top_ring: PackedVector3Array = rings[0]
	var top_center := Vector3(0.0, stations[0][0], 0.0)
	for j in range(segs):
		var jn := (j + 1) % segs
		st.add_vertex(top_center)
		st.add_vertex(top_ring[jn])
		st.add_vertex(top_ring[j])

	var bot_ring: PackedVector3Array = rings[rings.size() - 1]
	var bot_center := Vector3(0.0, stations[stations.size() - 1][0] - 0.0006, 0.0)
	for j in range(segs):
		var jn := (j + 1) % segs
		st.add_vertex(bot_center)
		st.add_vertex(bot_ring[j])
		st.add_vertex(bot_ring[jn])

	st.generate_normals()
	return st.commit()


func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
	st.add_vertex(a)
	st.add_vertex(c)
	st.add_vertex(d)
