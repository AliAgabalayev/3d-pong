extends Node3D

## High-visibility 40mm ITTF table tennis ball with speed-dependent trail
## and height-aware table/floor contact shadow.

const BALL_RADIUS := 0.02
const TABLE_HALF_X := 0.7625
const TABLE_HALF_Z := 1.37
const TABLE_TOP_Y := 0.76
const MAX_TRAIL_POINTS := 16
const TRAIL_LIFETIME := 0.14

var _ball_mesh: MeshInstance3D
var _ball_mat: ShaderMaterial
var _shadow_mesh: MeshInstance3D
var _shadow_mat: ShaderMaterial
var _trail_mesh: MeshInstance3D
var _trail_imm: ImmediateMesh
var _trail_mat: StandardMaterial3D

var _velocity: Vector3 = Vector3.ZERO
var _spin: Vector3 = Vector3.ZERO
var _last_pos: Vector3 = Vector3.ZERO
var _has_last_pos: bool = false
var _time_acc: float = 0.0

var _trail_pts: Array[Vector3] = []
var _trail_times: Array[float] = []


func _ready() -> void:
	_build_visuals()
	_last_pos = global_position
	_has_last_pos = true
	_update_shadow()


func _build_visuals() -> void:
	# 1. Ball sphere (radius 0.02m)
	_ball_mesh = MeshInstance3D.new()
	_ball_mesh.name = "BallMesh"
	var sphere := SphereMesh.new()
	sphere.radius = BALL_RADIUS
	sphere.height = BALL_RADIUS * 2.0
	sphere.radial_segments = 24
	sphere.rings = 16
	_ball_mesh.mesh = sphere
	_ball_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	_ball_mat = ShaderMaterial.new()
	_ball_mat.shader = load("res://arena/shaders/ball_surface.gdshader")
	_ball_mesh.material_override = _ball_mat
	add_child(_ball_mesh)

	# 2. Height-aware soft drop shadow projected onto table or floor (world space)
	_shadow_mesh = MeshInstance3D.new()
	_shadow_mesh.name = "BallShadow"
	_shadow_mesh.top_level = true
	_shadow_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.orientation = PlaneMesh.FACE_Y
	_shadow_mesh.mesh = quad

	_shadow_mat = ShaderMaterial.new()
	_shadow_mat.shader = load("res://arena/shaders/ball_shadow.gdshader")
	_shadow_mesh.material_override = _shadow_mat
	add_child(_shadow_mesh)

	# 3. Thin speed-dependent world-space trail ribbon
	_trail_mesh = MeshInstance3D.new()
	_trail_mesh.name = "BallTrail"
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
	_trail_mat.no_depth_test = false
	_trail_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_trail_mesh.material_override = _trail_mat
	add_child(_trail_mesh)


func set_motion(velocity: Vector3, spin: Vector3 = Vector3.ZERO) -> void:
	_velocity = velocity
	_spin = spin


func teleport() -> void:
	_trail_pts.clear()
	_trail_times.clear()
	if _trail_imm:
		_trail_imm.clear_surfaces()
	_last_pos = global_position
	_has_last_pos = true
	_update_shadow()


func _process(delta: float) -> void:
	_time_acc += delta
	var pos := global_position

	# Derive effective speed (prefer explicit set_motion, fallback to position delta)
	var speed := _velocity.length()
	if speed < 0.05 and _has_last_pos and delta > 0.0001:
		speed = pos.distance_to(_last_pos) / delta

	# Rotate visual ball mesh by spin (or mild natural roll from velocity)
	if _ball_mesh:
		var ang_vel := _spin
		if ang_vel.length_squared() < 0.01 and speed > 0.5:
			var vel_dir := _velocity.normalized() if _velocity.length_squared() > 0.01 else Vector3.FORWARD
			ang_vel = vel_dir.cross(Vector3.UP) * (speed * 8.0)
		var ang_mag := ang_vel.length()
		if ang_mag > 0.01:
			_ball_mesh.rotate(ang_vel / ang_mag, ang_mag * delta)

	# Subtle speed highlight boost on ball surface for fast smashes
	if _ball_mat:
		var glow := clampf((speed - 5.0) / 10.0, 0.0, 1.0)
		_ball_mat.set_shader_parameter("speed_glow", glow)

	# Detect sudden large jump as implicit teleport safety
	if _has_last_pos and pos.distance_to(_last_pos) > 0.65:
		_trail_pts.clear()
		_trail_times.clear()

	_update_trail(pos, speed)
	_update_shadow()

	_last_pos = pos
	_has_last_pos = true


func _update_shadow() -> void:
	if not _shadow_mesh or not _shadow_mat:
		return
	var pos := global_position
	var over_table := absf(pos.x) <= TABLE_HALF_X + 0.08 and absf(pos.z) <= TABLE_HALF_Z + 0.08 and pos.y >= TABLE_TOP_Y - 0.04

	var surface_y := TABLE_TOP_Y + 0.0014 if over_table else 0.0025
	var height := maxf(pos.y - surface_y, 0.0)

	if pos.y < -0.02 or height > 2.4:
		_shadow_mesh.visible = false
		return

	_shadow_mesh.visible = true
	_shadow_mesh.global_position = Vector3(pos.x, surface_y, pos.z)
	_shadow_mesh.global_rotation = Vector3.ZERO

	# Crisp tight shadow close to surface, softly widening & lightening with height
	var h_norm := clampf(height / 1.15, 0.0, 1.0)
	var diameter := lerpf(0.056, 0.165, pow(h_norm, 0.72))
	_shadow_mesh.scale = Vector3(diameter, 1.0, diameter)

	var opacity := lerpf(0.68, 0.16, pow(h_norm, 0.65))
	if not over_table:
		opacity *= 0.72
	var softness := lerpf(0.36, 0.78, h_norm)

	_shadow_mat.set_shader_parameter("shadow_opacity", opacity)
	_shadow_mat.set_shader_parameter("softness", softness)
	_shadow_mat.set_shader_parameter("clip_to_table", 1.0 if over_table else 0.0)


func _update_trail(pos: Vector3, speed: float) -> void:
	if not _trail_imm:
		return
	_trail_imm.clear_surfaces()

	# Record sample if moved enough
	if _trail_pts.is_empty() or _trail_pts[_trail_pts.size() - 1].distance_to(pos) > 0.008:
		_trail_pts.append(pos)
		_trail_times.append(_time_acc)

	# Speed-dependent trail duration: invisible when slow, crisp streak when fast
	var speed_factor := clampf((speed - 2.0) / 8.5, 0.0, 1.0)
	var active_life := lerpf(0.025, TRAIL_LIFETIME, speed_factor)

	while _trail_pts.size() > MAX_TRAIL_POINTS or (not _trail_times.is_empty() and (_time_acc - _trail_times[0]) > active_life):
		_trail_pts.pop_front()
		_trail_times.pop_front()

	if _trail_pts.size() < 2 or speed_factor < 0.04:
		return

	var cam := get_viewport().get_camera_3d()
	var cam_pos := cam.global_position if cam else Vector3(0.0, 1.45, 2.3)

	var base_half_w := lerpf(0.0020, 0.0088, speed_factor)
	var max_alpha := lerpf(0.04, 0.22, pow(speed_factor, 1.2))
	var smash_mix := clampf((speed - 8.5) / 6.0, 0.0, 1.0)
	var head_col := Color(0.94, 0.97, 1.0).lerp(Color(1.0, 0.92, 0.78), smash_mix * 0.55)
	var tail_col := Color(0.45, 0.72, 0.98).lerp(Color(0.98, 0.72, 0.42), smash_mix * 0.55)

	_trail_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var count := _trail_pts.size()
	for i in range(count):
		var p := _trail_pts[i]
		var age := (_time_acc - _trail_times[i]) / maxf(active_life, 0.001)
		var t := clampf(1.0 - age, 0.0, 1.0)
		var index_t := float(i) / float(count - 1)
		var weight := t * index_t

		var dir: Vector3
		if i == 0:
			dir = (_trail_pts[1] - p).normalized()
		elif i == count - 1:
			dir = (p - _trail_pts[i - 1]).normalized()
		else:
			dir = (_trail_pts[i + 1] - _trail_pts[i - 1]).normalized()

		var to_cam := (cam_pos - p).normalized()
		var side := dir.cross(to_cam)
		if side.length_squared() < 0.0001:
			side = Vector3.RIGHT
		else:
			side = side.normalized()

		# Smooth taper from thin tail to slightly narrower-than-ball head
		var half_w := base_half_w * (0.12 + 0.88 * pow(weight, 0.75))
		var alpha := max_alpha * pow(weight, 1.75)
		# Pull trail head slightly behind ball center so it never covers the crisp ball edge
		var pt := p - dir * (BALL_RADIUS * 0.75 * index_t)
		var col := tail_col.lerp(head_col, weight)
		col.a = alpha

		_trail_imm.surface_set_color(col)
		_trail_imm.surface_add_vertex(pt - side * half_w)
		_trail_imm.surface_set_color(col)
		_trail_imm.surface_add_vertex(pt + side * half_w)

	_trail_imm.surface_end()
