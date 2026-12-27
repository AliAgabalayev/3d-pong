extends Node3D

## Dark professional broadcast table tennis arena.
## World origin: (0,0,0) on floor under net center.
## Table: 2.74m x 1.525m, top at y = 0.76m. Net: 0.1525m high above table, overhang 0.1525m each side.
## API: react(event: String, strength: float), set_quality(level: int)

const TABLE_LENGTH := 2.74
const TABLE_WIDTH := 1.525
const TABLE_HALF_L := 1.37
const TABLE_HALF_W := 0.7625
const TABLE_TOP_Y := 0.76
const SLAB_THICKNESS := 0.026
const NET_HEIGHT := 0.1525
const NET_OVERHANG := 0.1525
const NET_TOTAL_W := 1.83

var _quality: int = 1
var _time_acc: float = 0.0

var _env: Environment
var _world_env: WorldEnvironment
var _key_spot: SpotLight3D
var _side_spot_l: SpotLight3D
var _side_spot_r: SpotLight3D
var _player_fill: SpotLight3D
var _opp_accent_spot: SpotLight3D
var _stands_hint_light: SpotLight3D
var _under_bounce: OmniLight3D
var _refl_probe: ReflectionProbe

var _table_top_mat: ShaderMaterial
var _net_mat: ShaderMaterial
var _floor_mat: ShaderMaterial
var _led_mats: Array[ShaderMaterial] = []
var _beam_nodes: Array[MeshInstance3D] = []
var _beam_mats: Array[ShaderMaterial] = []
var _beam_base_xforms: Array[Transform3D] = []
var _beam_base_intensities: Array[float] = []
var _rig_emit_mat: StandardMaterial3D
var _crowd_mm: MultiMeshInstance3D
var _crowd_mat: ShaderMaterial
var _crowd_atlas_tex: ImageTexture

# Dynamic reaction states
var _led_pulse: float = 0.0
var _celebration_mix: float = 0.0
var _celebration_target: float = 0.0
var _celebration_wave: float = -1.0
var _lost_mix: float = 0.0
var _rally_heat: float = 0.0
var _table_flash := 0.0
var _bounce_left := 0.0
var _net_tremor: float = 0.0
var _net_phase := 0.16
var _key_kick: float = 0.0
var _crowd_cheer: float = 0.0
var _crowd_base_y: float = 0.0


func _ready() -> void:
	_build_environment()
	_build_lighting()
	_build_floor()
	_build_table()
	_build_net()
	_build_led_barriers()
	_build_hall_and_stands()
	_build_overhead_rig_and_beams()
	set_quality(_quality)


func bounce_at(pos: Vector3) -> void:
	_table_top_mat.set_shader_parameter("impact_xz", Vector2(pos.x, pos.z))


func react(event: String, strength: float = 1.0) -> void:
	var s := clampf(strength, 0.0, 1.5)
	match event:
		"hit":
			_led_pulse = maxf(_led_pulse, 0.30 * s)
			_key_kick = maxf(_key_kick, 0.55 * s)
		"bounce":
			_table_flash = 0.35 * s
			_bounce_left = 0.085
			_led_pulse = maxf(_led_pulse, 0.18 * s)
		"net":
			_net_tremor = clampf(s, 0.65, 1.0)
			_net_phase = 0.0
			_led_pulse = maxf(_led_pulse, 0.22 * s)
		"rally":
			# Smooth broadcast tension escalation during long rallies (4+ shots) — never hides the ball!
			_rally_heat = clampf(maxf(_rally_heat, s * 0.85) + 0.12 * s, 0.0, 1.0)
			_led_pulse = maxf(_led_pulse, 0.28 * s)
		"point_won":
			# Choreographed broadcast stadium celebration (triggered after rally ends!)
			var cs := clampf(s, 0.35, 1.25)
			_celebration_target = cs
			_celebration_mix = maxf(_celebration_mix, 0.85 * cs)
			_celebration_wave = 0.0
			_lost_mix = 0.0
			_led_pulse = 1.35 * cs
			_key_kick = 2.4 * cs
			_crowd_cheer = cs
			_rally_heat = 0.0
		"point_lost":
			_celebration_target = 0.0
			_celebration_mix = 0.0
			_celebration_wave = -1.0
			_lost_mix = clampf(s, 0.4, 1.0)
			_led_pulse = 0.55 * clampf(s, 0.5, 1.2)
			_key_kick = -2.0
			_crowd_cheer = 0.22
			_rally_heat = 0.0


func net_at(x: float) -> void:
	_net_mat.set_shader_parameter("impact_x", x)


func set_quality(level: int) -> void:
	_quality = clampi(level, 0, 1)
	var is_normal := (_quality >= 1)

	if _env:
		_env.glow_enabled = is_normal
		_env.fog_enabled = is_normal
		_env.ssao_enabled = false

	if _key_spot:
		_key_spot.shadow_enabled = true
		_key_spot.shadow_blur = 1.8 if is_normal else 1.0

	if _refl_probe:
		_refl_probe.visible = is_normal

	for beam in _beam_nodes:
		beam.visible = is_normal

	if _crowd_mm:
		_crowd_mm.visible = is_normal

	if _stands_hint_light:
		_stands_hint_light.visible = is_normal


func _process(delta: float) -> void:
	_time_acc += delta

	_led_pulse = maxf(_led_pulse - delta * 2.0, 0.0)
	_rally_heat = maxf(_rally_heat - delta * 0.14, 0.0)
	_bounce_left = maxf(_bounce_left - delta, 0.0)
	_key_kick = lerpf(_key_kick, 0.0, clampf(delta * 2.6, 0.0, 1.0))
	_lost_mix = maxf(_lost_mix - delta * 0.85, 0.0)

	if _celebration_target > 0.01:
		_celebration_target = maxf(_celebration_target - delta * 0.52, 0.0)
	_celebration_mix = lerpf(_celebration_mix, _celebration_target, clampf(delta * 3.0, 0.0, 1.0))
	if _celebration_wave >= 0.0:
		_celebration_wave += delta * 1.15
		if _celebration_wave > 1.45:
			_celebration_wave = -1.0

	if _net_phase < 0.16:
		_net_phase = minf(0.16, _net_phase + delta)
		if _net_mat:
			_net_mat.set_shader_parameter("tremor_amp", _net_tremor)
			_net_mat.set_shader_parameter("tremor_phase", _net_phase)

	if _table_flash > 0.0:
		if _bounce_left == 0.0:
			_table_flash = 0.0
		_table_top_mat.set_shader_parameter("impact_flash", _table_flash * pow(_bounce_left / 0.085, 2))

	var total_led_energy := _led_pulse + _rally_heat * 0.55
	for m in _led_mats:
		m.set_shader_parameter("pulse_energy", total_led_energy)
		m.set_shader_parameter("rally_energy", _rally_heat)
		m.set_shader_parameter("celebration_mix", _celebration_mix)
		m.set_shader_parameter("lost_mix", _lost_mix)
		m.set_shader_parameter("wave_progress", _celebration_wave)

	if _floor_mat:
		_floor_mat.set_shader_parameter("accent_glow", clampf(total_led_energy * 0.65 + _celebration_mix * 0.55, 0.0, 1.4))
		_floor_mat.set_shader_parameter("celebration_mix", _celebration_mix)

	# Overhead key & rig dynamic broadcast response (safe during play, dramatic on point_won!)
	if _key_spot:
		_key_spot.light_energy = 21.0 + _key_kick * 2.2 + _rally_heat * 1.6
		var warm_tint := Color(1.0, 0.985, 0.96).lerp(Color(1.0, 0.93, 0.80), _celebration_mix * 0.55)
		_key_spot.light_color = warm_tint.lerp(Color(0.84, 0.88, 0.96), _lost_mix * 0.35)

	if _rig_emit_mat:
		_rig_emit_mat.emission_energy_multiplier = 2.4 + _celebration_mix * 1.8 + _rally_heat * 0.55

	# Stands wash gently swells in crisp warm champagne-gold on point_won so distant crowd visibly reacts
	if _stands_hint_light:
		_stands_hint_light.light_energy = 7.6 + _celebration_mix * 4.2 + _rally_heat * 1.4 - _lost_mix * 2.2
		_stands_hint_light.light_color = Color(0.46, 0.64, 0.90).lerp(Color(0.98, 0.84, 0.56), _celebration_mix * 0.55)

	# Drive realistic crowd shader reaction (a subset of spectators stand & raise arms on point_won!)
	if _crowd_cheer > 0.001:
		_crowd_cheer = maxf(_crowd_cheer - delta * 0.58, 0.0)
	if _crowd_mat:
		_crowd_mat.set_shader_parameter("cheer_amount", clampf(_crowd_cheer, 0.0, 1.0))
		_crowd_mat.set_shader_parameter("celebration_mix", _celebration_mix)

	# Volumetric light beams sweep smoothly & shift crisp champagne-gold on point_won, and intensify on long rallies!
	for i in range(_beam_nodes.size()):
		var b_node := _beam_nodes[i]
		var b_mat := _beam_mats[i]
		var base_int := _beam_base_intensities[i]
		var base_col := Color(0.72, 0.86, 1.0) if i < 2 else Color(0.86, 0.92, 1.0)
		var rally_col := base_col.lerp(Color(0.48, 0.80, 1.0), _rally_heat * 0.55)
		var final_col := rally_col.lerp(Color(1.0, 0.88, 0.62), _celebration_mix * 0.78)
		final_col = final_col.lerp(Color(0.65, 0.32, 0.40), _lost_mix * 0.55)
		b_mat.set_shader_parameter("beam_color", final_col)
		b_mat.set_shader_parameter("intensity", base_int * (1.0 + _rally_heat * 0.55 + _celebration_mix * 1.05 - _lost_mix * 0.35))
		# Graceful inward theatrical sweep ONLY during post-point celebration (never moving during a stroke!)
		if _celebration_mix > 0.005:
			var side_sign := -1.0 if (i % 2 == 0) else 1.0
			var sweep_angle := side_sign * sin(minf(_celebration_mix, 1.0) * PI * 0.75) * 0.14
			b_node.global_transform = _beam_base_xforms[i].rotated_local(Vector3.FORWARD, sweep_angle)
		else:
			b_node.global_transform = _beam_base_xforms[i]


func _build_environment() -> void:
	_world_env = WorldEnvironment.new()
	_world_env.name = "WorldEnvironment"
	_env = Environment.new()

	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.010, 0.014, 0.022)

	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.15, 0.21, 0.32)
	_env.ambient_light_energy = 0.28

	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_exposure = 1.05
	_env.tonemap_white = 6.5

	# Subtle dark hall haze beginning well behind the table
	_env.fog_enabled = true
	_env.fog_mode = Environment.FOG_MODE_DEPTH
	_env.fog_light_color = Color(0.018, 0.028, 0.044)
	_env.fog_light_energy = 0.90
	_env.fog_density = 0.52
	_env.fog_depth_begin = 7.5
	_env.fog_depth_end = 28.0
	_env.fog_depth_curve = 1.35

	# Restrained cinema bloom only for overhead fixtures & specular accents
	_env.glow_enabled = true
	_env.glow_normalized = true
	_env.glow_intensity = 0.36
	_env.glow_strength = 0.65
	_env.glow_bloom = 0.12
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	_env.glow_hdr_threshold = 1.25

	_world_env.environment = _env
	add_child(_world_env)


func _build_lighting() -> void:
	var lights := Node3D.new()
	lights.name = "Lights"
	add_child(lights)

	# 1. Primary overhead broadcast spotlight — silky falloff island of light on the table
	_key_spot = SpotLight3D.new()
	_key_spot.name = "KeyOverheadSpot"
	_key_spot.position = Vector3(0.0, 5.55, 0.0)
	_key_spot.light_color = Color(1.0, 0.985, 0.96)
	_key_spot.light_energy = 21.0
	_key_spot.spot_range = 16.0
	_key_spot.spot_attenuation = 1.30
	_key_spot.spot_angle = 50.0
	_key_spot.spot_angle_attenuation = 2.35
	_key_spot.shadow_enabled = true
	_key_spot.shadow_bias = 0.022
	_key_spot.shadow_normal_bias = 1.2
	_key_spot.shadow_blur = 1.8
	lights.add_child(_key_spot)
	_key_spot.look_at(Vector3(0.0, TABLE_TOP_Y, 0.0), Vector3.FORWARD)

	# 2 & 3. Twin offset broadcast side-key spotlights (soft wide penumbra, zero center table glare!)
	_side_spot_l = SpotLight3D.new()
	_side_spot_l.name = "SideBroadcastSpotL"
	_side_spot_l.position = Vector3(-2.65, 5.05, -0.55)
	_side_spot_l.light_color = Color(0.86, 0.93, 1.0)
	_side_spot_l.light_energy = 9.5
	_side_spot_l.spot_range = 16.0
	_side_spot_l.spot_attenuation = 1.40
	_side_spot_l.spot_angle = 54.0
	_side_spot_l.spot_angle_attenuation = 2.45
	_side_spot_l.shadow_enabled = false
	lights.add_child(_side_spot_l)
	_side_spot_l.look_at(Vector3(0.15, TABLE_TOP_Y, 0.0), Vector3.UP)

	_side_spot_r = SpotLight3D.new()
	_side_spot_r.name = "SideBroadcastSpotR"
	_side_spot_r.position = Vector3(+2.65, 5.05, -0.55)
	_side_spot_r.light_color = Color(0.86, 0.93, 1.0)
	_side_spot_r.light_energy = 9.5
	_side_spot_r.spot_range = 16.0
	_side_spot_r.spot_attenuation = 1.40
	_side_spot_r.spot_angle = 54.0
	_side_spot_r.spot_angle_attenuation = 2.45
	_side_spot_r.shadow_enabled = false
	lights.add_child(_side_spot_r)
	_side_spot_r.look_at(Vector3(-0.15, TABLE_TOP_Y, 0.0), Vector3.UP)

	# 4. Player-foreground key/fill positioned to roll a crisp satin highlight across the player's red/black rubber
	_player_fill = SpotLight3D.new()
	_player_fill.name = "PlayerForegroundFill"
	_player_fill.position = Vector3(0.65, 2.55, 2.35)
	_player_fill.light_color = Color(1.0, 0.97, 0.93)
	_player_fill.light_energy = 7.2
	_player_fill.spot_range = 9.0
	_player_fill.spot_attenuation = 1.45
	_player_fill.spot_angle = 52.0
	_player_fill.spot_angle_attenuation = 1.75
	_player_fill.shadow_enabled = false
	lights.add_child(_player_fill)
	_player_fill.look_at(Vector3(0.0, 1.00, 1.55), Vector3.UP)

	# 4b. Dedicated subtle opponent-zone accent light so opponent's red & black faces catch directional sheen at 3.5m
	_opp_accent_spot = SpotLight3D.new()
	_opp_accent_spot.name = "OpponentRacketKey"
	_opp_accent_spot.position = Vector3(-1.10, 3.25, 0.25)
	_opp_accent_spot.light_color = Color(0.88, 0.94, 1.0)
	_opp_accent_spot.light_energy = 4.6
	_opp_accent_spot.spot_range = 7.5
	_opp_accent_spot.spot_attenuation = 1.55
	_opp_accent_spot.spot_angle = 40.0
	_opp_accent_spot.spot_angle_attenuation = 1.9
	_opp_accent_spot.shadow_enabled = false
	lights.add_child(_opp_accent_spot)
	_opp_accent_spot.look_at(Vector3(0.0, 1.02, -1.55), Vector3.UP)

	# 5. Soft upper-hall architectural wash: brings back a restrained hint of tiered stands & audience
	# while leaving the lower central acoustic wall behind the ball completely dark and calm!
	_stands_hint_light = SpotLight3D.new()
	_stands_hint_light.name = "StandsHintWash"
	_stands_hint_light.position = Vector3(0.0, 9.8, -4.2)
	_stands_hint_light.light_color = Color(0.46, 0.64, 0.90)
	_stands_hint_light.light_energy = 7.8
	_stands_hint_light.spot_range = 25.0
	_stands_hint_light.spot_attenuation = 1.15
	_stands_hint_light.spot_angle = 74.0
	_stands_hint_light.spot_angle_attenuation = 1.75
	_stands_hint_light.shadow_enabled = false
	lights.add_child(_stands_hint_light)
	_stands_hint_light.look_at(Vector3(0.0, 4.4, -12.0), Vector3.UP)

	# 6. Diffuse-only under-table fill (light_specular=0 eliminates the artificial shiny dot on floor!)
	_under_bounce = OmniLight3D.new()
	_under_bounce.name = "UnderTableBounce"
	_under_bounce.position = Vector3(0.0, 0.56, 0.0)
	_under_bounce.light_color = Color(0.45, 0.60, 0.82)
	_under_bounce.light_energy = 0.28
	_under_bounce.light_specular = 0.0
	_under_bounce.omni_range = 3.6
	_under_bounce.omni_attenuation = 1.4
	_under_bounce.shadow_enabled = false
	lights.add_child(_under_bounce)

	# 7. Baked once-on-startup ReflectionProbe (0 per-frame FPS cost, crisp reflections on floor & metal)
	_refl_probe = ReflectionProbe.new()
	_refl_probe.name = "ArenaReflectionProbe"
	_refl_probe.position = Vector3(0.0, 2.3, 0.0)
	_refl_probe.size = Vector3(16.0, 9.0, 20.0)
	_refl_probe.update_mode = ReflectionProbe.UPDATE_ONCE
	_refl_probe.interior = true
	_refl_probe.box_projection = true
	_refl_probe.intensity = 1.15
	_refl_probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	add_child(_refl_probe)


func _build_floor() -> void:
	var floor_inst := MeshInstance3D.new()
	floor_inst.name = "ArenaFloor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(36.0, 42.0)
	floor_inst.mesh = plane

	_floor_mat = ShaderMaterial.new()
	_floor_mat.shader = load("res://arena/shaders/arena_floor.gdshader")
	floor_inst.material_override = _floor_mat
	add_child(floor_inst)


func _build_table() -> void:
	var table_root := Node3D.new()
	table_root.name = "Table"
	add_child(table_root)

	_table_top_mat = ShaderMaterial.new()
	_table_top_mat.shader = load("res://arena/shaders/table_top.gdshader")

	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.075, 0.092, 0.125)
	trim_mat.roughness = 0.28
	trim_mat.metallic = 0.72

	var apron_mat := StandardMaterial3D.new()
	apron_mat.albedo_color = Color(0.052, 0.058, 0.074)
	apron_mat.roughness = 0.44
	apron_mat.metallic = 0.55

	var leg_mat := StandardMaterial3D.new()
	leg_mat.albedo_color = Color(0.068, 0.078, 0.098)
	leg_mat.roughness = 0.34
	leg_mat.metallic = 0.62

	var accent_strip_mat := StandardMaterial3D.new()
	accent_strip_mat.albedo_color = Color(0.16, 0.54, 0.84)
	accent_strip_mat.roughness = 0.25
	accent_strip_mat.metallic = 0.35
	accent_strip_mat.emission_enabled = true
	accent_strip_mat.emission = Color(0.16, 0.56, 0.88)
	accent_strip_mat.emission_energy_multiplier = 0.36

	var foot_mat := StandardMaterial3D.new()
	foot_mat.albedo_color = Color(0.032, 0.035, 0.042)
	foot_mat.roughness = 0.76
	foot_mat.metallic = 0.10

	# 1. Playing surface top slab with 3.8mm bevelled edges
	var top_mesh := MeshInstance3D.new()
	top_mesh.name = "PlayingSurface"
	top_mesh.mesh = _build_bevelled_table_top()
	top_mesh.material_override = _table_top_mat
	top_mesh.position = Vector3(0.0, TABLE_TOP_Y, 0.0)
	table_root.add_child(top_mesh)

	# 2. Chamfered anodized side edge band around slab
	var edge_band := MeshInstance3D.new()
	edge_band.name = "TableEdgeTrim"
	edge_band.mesh = _build_table_edge_band()
	edge_band.material_override = trim_mat
	edge_band.position = Vector3(0.0, TABLE_TOP_Y, 0.0)
	table_root.add_child(edge_band)

	# 3. Recessed structural steel apron under slab
	var apron := MeshInstance3D.new()
	apron.name = "TableApron"
	var apron_box := BoxMesh.new()
	apron_box.size = Vector3(TABLE_WIDTH - 0.045, 0.056, TABLE_LENGTH - 0.045)
	apron.mesh = apron_box
	apron.position = Vector3(0.0, TABLE_TOP_Y - SLAB_THICKNESS - 0.028, 0.0)
	apron.material_override = apron_mat
	table_root.add_child(apron)

	# 4. Sculptural pro tournament twin-arch pedestal legs
	for side_z: float in [-1.0, 1.0]:
		var ped := Node3D.new()
		ped.name = "Pedestal_%s" % ("Opp" if side_z < 0.0 else "Player")
		ped.position = Vector3(0.0, 0.0, side_z * 0.76)
		table_root.add_child(ped)

		for side_x: float in [-1.0, 1.0]:
			var leg := MeshInstance3D.new()
			var leg_box := BoxMesh.new()
			leg_box.size = Vector3(0.078, 0.69, 0.135)
			leg.mesh = leg_box
			leg.position = Vector3(side_x * 0.56, 0.345, 0.0)
			leg.rotation.z = side_x * 0.115
			leg.material_override = leg_mat
			ped.add_child(leg)

			var foot := MeshInstance3D.new()
			var foot_cyl := CylinderMesh.new()
			foot_cyl.top_radius = 0.042
			foot_cyl.bottom_radius = 0.048
			foot_cyl.height = 0.024
			foot_cyl.radial_segments = 16
			foot.mesh = foot_cyl
			foot.position = Vector3(side_x * 0.598, 0.012, 0.0)
			foot.material_override = foot_mat
			ped.add_child(foot)

		var cross := MeshInstance3D.new()
		var cross_box := BoxMesh.new()
		cross_box.size = Vector3(1.06, 0.088, 0.085)
		cross.mesh = cross_box
		cross.position = Vector3(0.0, 0.38, 0.0)
		cross.material_override = leg_mat
		ped.add_child(cross)

		var strip := MeshInstance3D.new()
		var strip_box := BoxMesh.new()
		strip_box.size = Vector3(0.76, 0.008, 0.006)
		strip.mesh = strip_box
		strip.position = Vector3(0.0, 0.38, side_z * 0.044)
		strip.material_override = accent_strip_mat
		ped.add_child(strip)

	# 5. Central longitudinal under-frame spine
	var spine := MeshInstance3D.new()
	spine.name = "CenterSpine"
	var spine_box := BoxMesh.new()
	spine_box.size = Vector3(0.11, 0.075, 1.56)
	spine.mesh = spine_box
	spine.position = Vector3(0.0, 0.625, 0.0)
	spine.material_override = apron_mat
	table_root.add_child(spine)


func _build_bevelled_table_top() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var hw := TABLE_HALF_W
	var hl := TABLE_HALF_L
	var bev := 0.0038
	var iw := hw - bev
	var il := hl - bev

	var t0 := Vector3(-iw, 0.0, -il)
	var t1 := Vector3(+iw, 0.0, -il)
	var t2 := Vector3(+iw, 0.0, +il)
	var t3 := Vector3(-iw, 0.0, +il)

	var b0 := Vector3(-hw, -bev, -hl)
	var b1 := Vector3(+hw, -bev, -hl)
	var b2 := Vector3(+hw, -bev, +hl)
	var b3 := Vector3(-hw, -bev, +hl)

	_st_quad_n(st, t0, t1, t2, t3, Vector3.UP)
	_st_quad_n(st, b0, b1, t1, t0, Vector3(0.0, 0.7071, -0.7071))
	_st_quad_n(st, b1, b2, t2, t1, Vector3(0.7071, 0.7071, 0.0))
	_st_quad_n(st, b2, b3, t3, t2, Vector3(0.0, 0.7071, 0.7071))
	_st_quad_n(st, b3, b0, t0, t3, Vector3(-0.7071, 0.7071, 0.0))

	return st.commit()


func _build_table_edge_band() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var hw := TABLE_HALF_W
	var hl := TABLE_HALF_L
	var y_top := -0.0038
	var y_bot := -SLAB_THICKNESS

	var u0 := Vector3(-hw, y_top, -hl)
	var u1 := Vector3(+hw, y_top, -hl)
	var u2 := Vector3(+hw, y_top, +hl)
	var u3 := Vector3(-hw, y_top, +hl)

	var d0 := Vector3(-hw, y_bot, -hl)
	var d1 := Vector3(+hw, y_bot, -hl)
	var d2 := Vector3(+hw, y_bot, +hl)
	var d3 := Vector3(-hw, y_bot, +hl)

	_st_quad_n(st, d0, d1, u1, u0, Vector3.FORWARD)
	_st_quad_n(st, d1, d2, u2, u1, Vector3.RIGHT)
	_st_quad_n(st, d2, d3, u3, u2, Vector3.BACK)
	_st_quad_n(st, d3, d0, u0, u3, Vector3.LEFT)
	_st_quad_n(st, d3, d2, d1, d0, Vector3.DOWN)

	return st.commit()


func _st_quad_n(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3) -> void:
	st.set_normal(nrm); st.add_vertex(a)
	st.set_normal(nrm); st.add_vertex(b)
	st.set_normal(nrm); st.add_vertex(c)
	st.set_normal(nrm); st.add_vertex(a)
	st.set_normal(nrm); st.add_vertex(c)
	st.set_normal(nrm); st.add_vertex(d)


func _build_net() -> void:
	var net_root := Node3D.new()
	net_root.name = "NetAssembly"
	add_child(net_root)

	var net_inst := MeshInstance3D.new()
	net_inst.name = "NetMesh"
	var plane := PlaneMesh.new()
	plane.size = Vector2(NET_TOTAL_W, NET_HEIGHT)
	plane.subdivide_width = 36
	plane.subdivide_depth = 6
	plane.orientation = PlaneMesh.FACE_Z
	net_inst.mesh = plane
	net_inst.position = Vector3(0.0, TABLE_TOP_Y + NET_HEIGHT * 0.5, 0.0)
	net_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_net_mat = ShaderMaterial.new()
	_net_mat.shader = load("res://arena/shaders/net_mesh.gdshader")
	net_inst.material_override = _net_mat
	net_root.add_child(net_inst)

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.11, 0.125, 0.15)
	post_mat.roughness = 0.28
	post_mat.metallic = 0.78

	var sleeve_mat := StandardMaterial3D.new()
	sleeve_mat.albedo_color = Color(0.055, 0.062, 0.075)
	sleeve_mat.roughness = 0.85
	sleeve_mat.metallic = 0.0

	var chrome_mat := StandardMaterial3D.new()
	chrome_mat.albedo_color = Color(0.72, 0.76, 0.80)
	chrome_mat.roughness = 0.22
	chrome_mat.metallic = 0.90

	var post_x := TABLE_HALF_W + NET_OVERHANG  # 0.915m
	for s: float in [-1.0, 1.0]:
		var side_node := Node3D.new()
		side_node.name = "NetPost_%s" % ("L" if s < 0.0 else "R")
		net_root.add_child(side_node)

		var post := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.0085
		cyl.bottom_radius = 0.0095
		cyl.height = NET_HEIGHT + 0.028
		cyl.radial_segments = 16
		post.mesh = cyl
		post.position = Vector3(s * post_x, TABLE_TOP_Y + NET_HEIGHT * 0.5 - 0.005, 0.0)
		post.material_override = post_mat
		side_node.add_child(post)

		# Fabric sleeve sliding onto post where net terminates
		var sleeve := MeshInstance3D.new()
		var sl_cyl := CylinderMesh.new()
		sl_cyl.top_radius = 0.0108
		sl_cyl.bottom_radius = 0.0108
		sl_cyl.height = NET_HEIGHT - 0.016
		sl_cyl.radial_segments = 14
		sleeve.mesh = sl_cyl
		sleeve.position = Vector3(s * (post_x - 0.004), TABLE_TOP_Y + (NET_HEIGHT - 0.016) * 0.5, 0.0)
		sleeve.material_override = sleeve_mat
		side_node.add_child(sleeve)

		var cap := MeshInstance3D.new()
		var cap_cyl := CylinderMesh.new()
		cap_cyl.top_radius = 0.0095
		cap_cyl.bottom_radius = 0.0095
		cap_cyl.height = 0.008
		cap_cyl.radial_segments = 16
		cap.mesh = cap_cyl
		cap.position = Vector3(s * post_x, TABLE_TOP_Y + NET_HEIGHT + 0.007, 0.0)
		cap.material_override = chrome_mat
		side_node.add_child(cap)

		var arm := MeshInstance3D.new()
		var arm_box := BoxMesh.new()
		arm_box.size = Vector3(NET_OVERHANG + 0.03, 0.014, 0.026)
		arm.mesh = arm_box
		arm.position = Vector3(s * (TABLE_HALF_W + NET_OVERHANG * 0.5 - 0.005), TABLE_TOP_Y - 0.008, 0.0)
		arm.material_override = post_mat
		side_node.add_child(arm)

		var jaw := MeshInstance3D.new()
		var jaw_box := BoxMesh.new()
		jaw_box.size = Vector3(0.055, 0.044, 0.032)
		jaw.mesh = jaw_box
		jaw.position = Vector3(s * (TABLE_HALF_W - 0.012), TABLE_TOP_Y - 0.034, 0.0)
		jaw.material_override = post_mat
		side_node.add_child(jaw)

		var screw := MeshInstance3D.new()
		var screw_cyl := CylinderMesh.new()
		screw_cyl.top_radius = 0.004
		screw_cyl.bottom_radius = 0.004
		screw_cyl.height = 0.048
		screw.mesh = screw_cyl
		screw.position = Vector3(s * (TABLE_HALF_W - 0.022), TABLE_TOP_Y - 0.068, 0.0)
		screw.material_override = chrome_mat
		side_node.add_child(screw)


func _build_led_barriers() -> void:
	# Low tournament court surround barriers (0.64m tall) framing the floor.
	# Far barrier dims its central corridor so NOTHING distracts behind the ball or opponent racket.
	var barriers := Node3D.new()
	barriers.name = "LEDBarriers"
	add_child(barriers)

	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color(0.028, 0.032, 0.042)
	frame_mat.roughness = 0.52
	frame_mat.metallic = 0.45

	var configs := [
		# [pos, rot_y, length, dim_center]
		[Vector3(0.0, 0.32, -5.65), 0.0, 8.2, 1.0],
		[Vector3(0.0, 0.32, 5.65), PI, 8.2, 0.0],
		[Vector3(-4.15, 0.32, 0.0), PI * 0.5, 11.1, 0.0],
		[Vector3(4.15, 0.32, 0.0), -PI * 0.5, 11.1, 0.0],
	]

	var led_shader := load("res://arena/shaders/led_board.gdshader")
	for cfg in configs:
		var pos: Vector3 = cfg[0]
		var rot_y: float = cfg[1]
		var length: float = cfg[2]
		var dim_c: float = cfg[3]

		var holder := Node3D.new()
		holder.position = pos
		holder.rotation.y = rot_y
		barriers.add_child(holder)

		var body := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(length, 0.64, 0.09)
		body.mesh = box
		body.material_override = frame_mat
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(body)

		var face := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(length - 0.04, 0.58)
		face.mesh = q
		face.position = Vector3(0.0, 0.0, 0.047)
		face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		var mat := ShaderMaterial.new()
		mat.shader = led_shader
		mat.set_shader_parameter("board_length", length)
		mat.set_shader_parameter("dim_center", dim_c)
		face.material_override = mat
		_led_mats.append(mat)
		holder.add_child(face)


func _build_hall_and_stands() -> void:
	var hall := Node3D.new()
	hall.name = "ArenaHall"
	add_child(hall)

	# Ultra-matte deep obsidian acoustic backdrop wall right behind court — pure calm behind ball
	var backdrop_mat := StandardMaterial3D.new()
	backdrop_mat.albedo_color = Color(0.016, 0.022, 0.034)
	backdrop_mat.roughness = 0.94
	backdrop_mat.metallic = 0.04

	# Tiered concrete stadium risers with subtle architectural readability in upper dark hall
	var riser_mat := StandardMaterial3D.new()
	riser_mat.albedo_color = Color(0.048, 0.062, 0.088)
	riser_mat.roughness = 0.84
	riser_mat.metallic = 0.08

	# Architectural balcony fascia trim catching faint upper-hall wash
	var fascia_mat := StandardMaterial3D.new()
	fascia_mat.albedo_color = Color(0.075, 0.095, 0.132)
	fascia_mat.roughness = 0.60
	fascia_mat.metallic = 0.28

	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.042, 0.052, 0.072)
	pillar_mat.roughness = 0.65
	pillar_mat.metallic = 0.35

	var step_dot_mat := StandardMaterial3D.new()
	step_dot_mat.albedo_color = Color(0.85, 0.62, 0.32)
	step_dot_mat.emission_enabled = true
	step_dot_mat.emission = Color(0.85, 0.60, 0.28)
	step_dot_mat.emission_energy_multiplier = 0.42

	# 1. Clean acoustic perimeter wall (height 2.15m) behind far LED board
	var far_wall := MeshInstance3D.new()
	var fw_box := BoxMesh.new()
	fw_box.size = Vector3(24.0, 2.15, 0.35)
	far_wall.mesh = fw_box
	far_wall.position = Vector3(0.0, 1.075, -6.55)
	far_wall.material_override = backdrop_mat
	far_wall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(far_wall)

	# Subtle top rail capping the acoustic wall before tiered seating rises
	var wall_cap := MeshInstance3D.new()
	var wc_box := BoxMesh.new()
	wc_box.size = Vector3(24.0, 0.09, 0.42)
	wall_cap.mesh = wc_box
	wall_cap.position = Vector3(0.0, 2.18, -6.55)
	wall_cap.material_override = fascia_mat
	wall_cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(wall_cap)

	# Outer dark hall enclosure walls & ceiling
	var outer_back := MeshInstance3D.new()
	var ob_box := BoxMesh.new()
	ob_box.size = Vector3(36.0, 14.0, 0.5)
	outer_back.mesh = ob_box
	outer_back.position = Vector3(0.0, 7.0, -18.5)
	outer_back.material_override = backdrop_mat
	outer_back.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(outer_back)

	for sx: float in [-1.0, 1.0]:
		var side_w := MeshInstance3D.new()
		var sw_box := BoxMesh.new()
		sw_box.size = Vector3(0.5, 14.0, 38.0)
		side_w.mesh = sw_box
		side_w.position = Vector3(sx * 16.5, 7.0, 0.0)
		side_w.material_override = backdrop_mat
		side_w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hall.add_child(side_w)

	var ceiling := MeshInstance3D.new()
	var ceil_box := BoxMesh.new()
	ceil_box.size = Vector3(36.0, 0.5, 38.0)
	ceiling.mesh = ceil_box
	ceiling.position = Vector3(0.0, 12.2, 0.0)
	ceiling.material_override = backdrop_mat
	ceiling.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(ceiling)

	# 2. Tiered dark arena stands + soft out-of-focus human audience silhouettes
	var crowd_transforms: Array[Transform3D] = []
	var crowd_colors: Array[Color] = []
	var crowd_customs: Array[Color] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 42071

	var seat_back_mat := StandardMaterial3D.new()
	seat_back_mat.albedo_color = Color(0.022, 0.028, 0.040)
	seat_back_mat.roughness = 0.90
	seat_back_mat.metallic = 0.04

	# Far stand tiers (7 full rows rising cleanly above the dark acoustic wall)
	for tier in range(7):
		var ty := 2.25 + tier * 0.68
		var tz := -7.5 - tier * 1.18
		var riser := MeshInstance3D.new()
		var r_box := BoxMesh.new()
		r_box.size = Vector3(24.0, 0.68, 1.18)
		riser.mesh = r_box
		riser.position = Vector3(0.0, ty - 0.34, tz)
		riser.material_override = riser_mat
		riser.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hall.add_child(riser)

		# Dark seat-row front barrier / seat-back ridge physically cutting off spectators' lower torsos!
		var seat_bar := MeshInstance3D.new()
		var sb_box := BoxMesh.new()
		sb_box.size = Vector3(24.0, 0.44, 0.12)
		seat_bar.mesh = sb_box
		seat_bar.position = Vector3(0.0, ty + 0.22, tz + 0.44)
		seat_bar.material_override = seat_back_mat
		seat_bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hall.add_child(seat_bar)

		# Subtle warm stair dots anchored on concrete aisles far outside central ball sightline
		for ax: float in [-5.4, 5.4]:
			var dot := MeshInstance3D.new()
			var db := BoxMesh.new()
			db.size = Vector3(0.20, 0.015, 0.015)
			dot.mesh = db
			dot.position = Vector3(ax, ty - 0.04, tz + 0.60)
			dot.material_override = step_dot_mat
			dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			hall.add_child(dot)

		# Full rows (~0.50m seat pitch) with natural irregular gaps (clumps of 2-5 people + occasional empty seats)
		var x := -11.0
		var gap_streak := 0
		var tier_haze := clampf(float(tier) / 6.8 + 0.16, 0.0, 0.94)
		while x <= 11.0:
			if absf(absf(x) - 5.4) > 0.60:
				var fill_prob := 0.87 if gap_streak == 0 else 0.60
				if rng.randf() < fill_prob:
					gap_streak = 0
					var jx := rng.randf_range(-0.045, 0.045)
					var h_scale := rng.randf_range(0.91, 1.09)
					var w_scale := rng.randf_range(0.92, 1.08)
					var lean_z := rng.randf_range(-0.08, 0.08)
					var yaw := rng.randf_range(-0.14, 0.14)
					var basis := Basis.IDENTITY.rotated(Vector3.UP, yaw).rotated(Vector3.FORWARD, lean_z)
					basis = basis.scaled(Vector3(w_scale, h_scale, 1.0))
					# Seated low behind seat_bar (bar top is ty+0.44 -> torso cleanly cut off by row in front!)
					var pos := Vector3(x + jx, ty + 0.42 + (h_scale - 1.0) * 0.26, tz + 0.18 + rng.randf_range(-0.05, 0.05))
					crowd_transforms.append(Transform3D(basis, pos))
					var v := rng.randf_range(0.044, 0.080)
					var tint_r := rng.randf_range(0.84, 1.08)
					var tint_b := rng.randf_range(0.95, 1.18)
					crowd_colors.append(Color(v * tint_r, v * 0.94, v * tint_b))
					var pose_idx := float(rng.randi_range(0, 5))
					var is_responder := 1.0 if rng.randf() < 0.18 else 0.0
					crowd_customs.append(Color(pose_idx, is_responder, tier_haze, rng.randf()))
				else:
					gap_streak += 1
			x += 0.50

	# Side stand tiers (left and right flanks, 6 full rows)
	for sx: float in [-1.0, 1.0]:
		for tier in range(6):
			var ty := 1.45 + tier * 0.68
			var tx := sx * (6.8 + tier * 1.18)
			var riser := MeshInstance3D.new()
			var r_box := BoxMesh.new()
			r_box.size = Vector3(1.18, 0.68, 18.0)
			riser.mesh = r_box
			riser.position = Vector3(tx, ty - 0.34, -1.5)
			riser.material_override = riser_mat
			riser.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			hall.add_child(riser)

			var seat_bar := MeshInstance3D.new()
			var sb_box := BoxMesh.new()
			sb_box.size = Vector3(0.10, 0.36, 18.0)
			seat_bar.mesh = sb_box
			seat_bar.position = Vector3(tx - sx * 0.44, ty + 0.18, -1.5)
			seat_bar.material_override = seat_back_mat
			seat_bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			hall.add_child(seat_bar)

			var z := -7.6
			var tier_haze := clampf(float(tier) / 6.5 + 0.18, 0.0, 0.94)
			while z <= 4.4:
				if rng.randf() < 0.80:
					var h_scale := rng.randf_range(0.92, 1.08)
					var w_scale := rng.randf_range(0.92, 1.08)
					# Angle side billboards subtly toward player's eye so silhouettes read naturally without edge-on flattening
					var face_yaw := -sx * PI * 0.38 + rng.randf_range(-0.12, 0.12)
					var lean_z := rng.randf_range(-0.07, 0.07)
					var basis := Basis.IDENTITY.rotated(Vector3.UP, face_yaw).rotated(Vector3.FORWARD, lean_z)
					basis = basis.scaled(Vector3(w_scale, h_scale, 1.0))
					var pos := Vector3(tx - sx * 0.16, ty + 0.48 + (h_scale - 1.0) * 0.28, z + rng.randf_range(-0.05, 0.05))
					crowd_transforms.append(Transform3D(basis, pos))
					var v := rng.randf_range(0.032, 0.064)
					crowd_colors.append(Color(v * rng.randf_range(0.84, 1.06), v * 0.94, v * rng.randf_range(0.95, 1.18)))
					var pose_idx := float(rng.randi_range(0, 5))
					var is_responder := 1.0 if rng.randf() < 0.18 else 0.0
					crowd_customs.append(Color(pose_idx, is_responder, tier_haze, rng.randf()))
				z += 0.56

	# 3. Architectural arena ribs, faint upper gallery & high roof truss vault (breaks up flat black top edge!)
	for sx: float in [-1.0, 1.0]:
		for iz: float in [-12.0, -6.0, 0.0, 6.0]:
			var col := MeshInstance3D.new()
			var c_box := BoxMesh.new()
			c_box.size = Vector3(0.45, 12.0, 0.45)
			col.mesh = c_box
			col.position = Vector3(sx * 14.8, 6.0, iz)
			col.material_override = pillar_mat
			col.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			hall.add_child(col)

	var vault_truss_mat := StandardMaterial3D.new()
	vault_truss_mat.albedo_color = Color(0.052, 0.068, 0.092)
	vault_truss_mat.roughness = 0.50
	vault_truss_mat.metallic = 0.58
	vault_truss_mat.emission_enabled = true
	vault_truss_mat.emission = Color(0.030, 0.044, 0.064)
	vault_truss_mat.emission_energy_multiplier = 0.55

	# Faint stadium roof space-truss & high upper gallery rim framing ONLY the very top edge of the 1920x1080 view
	# (camera top ray hits y~3.9m at z=-6.8 and y~5.5m at z=-13.0 -> stays cleanly above rows 0-3 and far from ball!)
	var roof_chord_near := MeshInstance3D.new()
	var rcn_box := BoxMesh.new()
	rcn_box.size = Vector3(26.0, 0.09, 0.14)
	roof_chord_near.mesh = rcn_box
	roof_chord_near.position = Vector3(0.0, 4.18, -7.8)
	roof_chord_near.material_override = vault_truss_mat
	roof_chord_near.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(roof_chord_near)

	var roof_chord_top := MeshInstance3D.new()
	var rct_box := BoxMesh.new()
	rct_box.size = Vector3(26.0, 0.08, 0.12)
	roof_chord_top.mesh = rct_box
	roof_chord_top.position = Vector3(0.0, 4.62, -7.8)
	roof_chord_top.material_override = vault_truss_mat
	roof_chord_top.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(roof_chord_top)

	for ix in range(-8, 9):
		var strut := MeshInstance3D.new()
		var st_box := BoxMesh.new()
		st_box.size = Vector3(0.045, 0.62, 0.045)
		strut.mesh = st_box
		strut.position = Vector3(float(ix) * 1.35, 4.40, -7.8)
		strut.rotation.z = 0.62 if (ix % 2 == 0) else -0.62
		strut.material_override = vault_truss_mat
		strut.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hall.add_child(strut)

	# Faint receding roof rafters & upper tier fascia above the back stands (y=5.4..6.2, z=-11..-16)
	var upper_gallery := MeshInstance3D.new()
	var ug_box := BoxMesh.new()
	ug_box.size = Vector3(28.0, 0.28, 0.55)
	upper_gallery.mesh = ug_box
	upper_gallery.position = Vector3(0.0, 5.75, -15.4)
	upper_gallery.material_override = vault_truss_mat
	upper_gallery.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hall.add_child(upper_gallery)

	for px_roof: float in [-8.2, -4.1, 0.0, 4.1, 8.2]:
		var purlin := MeshInstance3D.new()
		var pu_box := BoxMesh.new()
		pu_box.size = Vector3(0.08, 0.10, 9.5)
		purlin.mesh = pu_box
		purlin.position = Vector3(px_roof, 5.05, -12.0)
		purlin.rotation.x = 0.20
		purlin.material_override = vault_truss_mat
		purlin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hall.add_child(purlin)

	# 4. Single-draw-call MultiMesh soft out-of-focus human silhouette billboards
	_crowd_mm = MultiMeshInstance3D.new()
	_crowd_mm.name = "CrowdSilhouettes"
	_crowd_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var quad := QuadMesh.new()
	quad.size = Vector2(0.64, 0.80)  # Exact human scale: head ~0.23m tall, shoulders ~0.42-0.46m wide

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = crowd_transforms.size()
	for i in range(crowd_transforms.size()):
		mm.set_instance_transform(i, crowd_transforms[i])
		mm.set_instance_color(i, crowd_colors[i])
		mm.set_instance_custom_data(i, crowd_customs[i])

	_crowd_atlas_tex = _build_crowd_atlas_texture()
	_crowd_mat = ShaderMaterial.new()
	_crowd_mat.shader = load("res://arena/shaders/crowd_audience.gdshader")
	_crowd_mat.set_shader_parameter("pose_atlas", _crowd_atlas_tex)
	_crowd_mm.material_override = _crowd_mat
	_crowd_mm.multimesh = mm
	_crowd_base_y = 0.0
	hall.add_child(_crowd_mm)


## Generates a procedural 512x128 RGBA8 texture atlas (8 tiles of 64x128) of anatomically proportioned,
## out-of-focus human audience silhouettes: 6 varied seated poses + 2 arm-raised/cheering poses.
## Quad world size is 0.64m x 0.80m -> head ~0.23m high (29% height), shoulders ~0.42-0.46m wide (66-72% width).
func _build_crowd_atlas_texture() -> ImageTexture:
	const TILE_W := 64
	const TILE_H := 128
	const TILES := 8
	var img := Image.create(TILE_W * TILES, TILE_H, false, Image.FORMAT_RGBA8)

	# Pose parameters: [head_dx, head_dy, shoulder_w, shoulder_tilt, arm_mode]
	# arm_mode: 0=relaxed seated, 1=leaning forward, 2=broad/jacket seated, 3=asymmetric cheer one arm up, 4=standing clap
	var poses := [
		[0.00, 0.00, 0.34,  0.00, 0],  # 0: upright neutral seated
		[-0.02, 0.02, 0.33, -0.02, 1], # 1: slight forward lean left
		[0.03, 0.01, 0.35,  0.02, 0],  # 2: relaxed right lean
		[-0.02, -0.01, 0.31, 0.01, 2], # 3: narrower shoulders, slightly taller head/hair
		[0.01, 0.02, 0.37, -0.01, 2],  # 4: broad jacket shoulders
		[0.02, 0.04, 0.34,  0.02, 1],  # 5: slightly slouched relaxed
		[-0.01, -0.03, 0.35, -0.02, 3],# 6: CHEER - asymmetric arm raised + other arm bent cheering (never cactus!)
		[0.01, -0.02, 0.36, 0.01, 4],  # 7: CHEER - standing taller, elbows out clapping!
	]

	for tile_i in range(TILES):
		var p: Array = poses[tile_i]
		var hdx: float = p[0]
		var hdy: float = p[1]
		var sh_w: float = p[2]    # half-width in normalized [-0.5, +0.5] tile coords (0.34 -> 0.435m wide!)
		var sh_tilt: float = p[3]
		var arm_mode: int = p[4]

		var alpha_buf := PackedFloat32Array()
		var shade_buf := PackedFloat32Array()
		alpha_buf.resize(TILE_W * TILE_H)
		shade_buf.resize(TILE_W * TILE_H)

		for py in range(TILE_H):
			var v := (float(py) + 0.5) / float(TILE_H)
			for px in range(TILE_W):
				var u := (float(px) + 0.5) / float(TILE_W) - 0.5

				# 1. Anatomical human head + natural hair volume (~0.23m high, ~0.185m wide -> never pinhead!)
				var hx := (u - hdx) / 0.148
				var hy := (v - (0.21 + hdy)) / 0.138
				if hy > 0.18:
					hx *= (1.0 + (hy - 0.18) * 0.24)
				var d_head := sqrt(hx * hx + hy * hy) - 1.0

				# 2. Short natural human neck (~0.105m wide, bridging chin cleanly into collar/trapezius)
				var nx := absf(u - hdx * 0.7) - 0.082
				var ny := absf(v - (0.355 + hdy)) - 0.038
				var d_neck := maxf(nx, ny)

				# 3. Realistic sloped human shoulders (~0.42-0.46m wide) starting right below chin/collar
				var sh_top := 0.385 + hdy + u * sh_tilt + pow(absf(u) / maxf(sh_w, 0.1), 1.85) * 0.105
				var d_torso_x := absf(u) - sh_w * (1.0 + maxf(0.0, v - 0.55) * 0.06)
				var d_torso_y := sh_top - v
				var d_torso := maxf(d_torso_x, d_torso_y)
				if d_torso_x > -0.075 and d_torso_y > -0.075:
					var cx := maxf(d_torso_x + 0.075, 0.0)
					var cy := maxf(d_torso_y + 0.075, 0.0)
					d_torso = sqrt(cx * cx + cy * cy) - 0.075

				var d := _smin(d_head, _smin(d_neck, d_torso, 0.052), 0.038)

				# 4. Natural asymmetric arm silhouettes for cheering / seated posture
				if arm_mode == 3:
					# Right arm raised enthusiastically, left elbow raised slightly lower — natural human celebration!
					var d_arm_r := _sd_capsule(Vector2(u, v), Vector2(+sh_w * 0.82, 0.50), Vector2(+0.42, 0.12), 0.048)
					var d_arm_l := _sd_capsule(Vector2(u, v), Vector2(-sh_w * 0.85, 0.52), Vector2(-0.40, 0.32), 0.050)
					d = _smin(d, minf(d_arm_l, d_arm_r), 0.040)
				elif arm_mode == 4:
					# Clapping posture: arms raised modestly at chest/shoulder height, slight asymmetry
					var d_arm_l := _sd_capsule(Vector2(u, v), Vector2(-sh_w * 0.88, 0.54), Vector2(-0.32, 0.34), 0.052)
					var d_arm_r := _sd_capsule(Vector2(u, v), Vector2(+sh_w * 0.88, 0.52), Vector2(+0.34, 0.28), 0.052)
					d = _smin(d, minf(d_arm_l, d_arm_r), 0.042)
				elif arm_mode == 1:
					# Leaning slightly forward with natural arm width
					var d_sh_extra := _sd_capsule(Vector2(u, v), Vector2(-sh_w * 0.90, 0.55), Vector2(-sh_w * 0.84, 0.94), 0.062)
					var d_sh_extra2 := _sd_capsule(Vector2(u, v), Vector2(+sh_w * 0.90, 0.55), Vector2(+sh_w * 0.84, 0.94), 0.062)
					d = _smin(d, minf(d_sh_extra, d_sh_extra2), 0.035)

				var a := clampf(0.5 - d * 20.0, 0.0, 1.0)
				var top_rim := clampf(1.0 - (v - 0.10) * 1.45, 0.12, 1.0)
				var crown := clampf(1.0 - absf(d) * 8.0, 0.0, 1.0) * clampf(1.0 - v * 1.25, 0.0, 1.0)
				var shade := clampf(top_rim * 0.72 + crown * 0.38, 0.08, 1.0)

				var idx := py * TILE_W + px
				alpha_buf[idx] = a
				shade_buf[idx] = shade

		# 3-pass separable soft box blur for genuine distant out-of-focus bokeh softness!
		for _pass in range(3):
			var tmp_a := alpha_buf.duplicate()
			var tmp_s := shade_buf.duplicate()
			# Horizontal pass
			for py in range(TILE_H):
				var row := py * TILE_W
				for px in range(TILE_W):
					var sa := 0.0
					var ss := 0.0
					for k in range(-2, 3):
						var sx := clampi(px + k, 0, TILE_W - 1)
						sa += tmp_a[row + sx]
						ss += tmp_s[row + sx]
					alpha_buf[row + px] = sa * 0.2
					shade_buf[row + px] = ss * 0.2
			# Vertical pass
			tmp_a = alpha_buf.duplicate()
			tmp_s = shade_buf.duplicate()
			for py in range(TILE_H):
				for px in range(TILE_W):
					var sa := 0.0
					var ss := 0.0
					for k in range(-2, 3):
						var sy := clampi(py + k, 0, TILE_H - 1)
						sa += tmp_a[sy * TILE_W + px]
						ss += tmp_s[sy * TILE_W + px]
					alpha_buf[py * TILE_W + px] = sa * 0.2
					shade_buf[py * TILE_W + px] = ss * 0.2

		# Write tile into atlas Image
		var x_off := tile_i * TILE_W
		for py in range(TILE_H):
			for px in range(TILE_W):
				var idx := py * TILE_W + px
				var sh := shade_buf[idx]
				var al := alpha_buf[idx]
				img.set_pixel(x_off + px, py, Color(sh, sh, sh, al))

	return ImageTexture.create_from_image(img)


func _smin(a: float, b: float, k: float) -> float:
	var h := clampf(0.5 + 0.5 * (b - a) / maxf(k, 0.0001), 0.0, 1.0)
	return lerpf(b, a, h) - k * h * (1.0 - h)


func _sd_capsule(p: Vector2, a: Vector2, b: Vector2, r: float) -> float:
	var pa := p - a
	var ba := b - a
	var h := clampf(pa.dot(ba) / maxf(ba.dot(ba), 0.0001), 0.0, 1.0)
	return (pa - ba * h).length() - r


func _build_overhead_rig_and_beams() -> void:
	var rig := Node3D.new()
	rig.name = "OverheadRig"
	add_child(rig)

	var truss_mat := StandardMaterial3D.new()
	truss_mat.albedo_color = Color(0.04, 0.046, 0.060)
	truss_mat.roughness = 0.48
	truss_mat.metallic = 0.72

	_rig_emit_mat = StandardMaterial3D.new()
	_rig_emit_mat.albedo_color = Color(0.95, 0.97, 1.0)
	_rig_emit_mat.emission_enabled = true
	_rig_emit_mat.emission = Color(0.95, 0.97, 1.0)
	_rig_emit_mat.emission_energy_multiplier = 2.4
	_rig_emit_mat.roughness = 0.2

	var rig_y := 5.65

	var truss_bars := [
		[Vector3(0.0, rig_y, -2.5), Vector3(4.8, 0.16, 0.16)],
		[Vector3(0.0, rig_y, +2.5), Vector3(4.8, 0.16, 0.16)],
		[Vector3(-2.4, rig_y, 0.0), Vector3(0.16, 0.16, 5.16)],
		[Vector3(+2.4, rig_y, 0.0), Vector3(0.16, 0.16, 5.16)],
		[Vector3(0.0, rig_y, 0.0), Vector3(4.7, 0.12, 0.12)],
	]
	for tb in truss_bars:
		var bar := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = tb[1]
		bar.mesh = b
		bar.position = tb[0]
		bar.material_override = truss_mat
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rig.add_child(bar)

	for sx: float in [-2.3, 2.3]:
		for sz: float in [-2.4, 2.4]:
			var cable := MeshInstance3D.new()
			var cc := CylinderMesh.new()
			cc.top_radius = 0.015
			cc.bottom_radius = 0.015
			cc.height = 6.5
			cc.radial_segments = 6
			cable.mesh = cc
			cable.position = Vector3(sx, rig_y + 3.25, sz)
			cable.material_override = truss_mat
			cable.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			rig.add_child(cable)

	var fixture_positions := [
		Vector3(-1.35, rig_y - 0.10, -1.2),
		Vector3(+1.35, rig_y - 0.10, -1.2),
		Vector3(-1.35, rig_y - 0.10, +1.2),
		Vector3(+1.35, rig_y - 0.10, +1.2),
	]
	for fp in fixture_positions:
		var housing := MeshInstance3D.new()
		var hb := BoxMesh.new()
		hb.size = Vector3(1.15, 0.10, 0.42)
		housing.mesh = hb
		housing.position = fp + Vector3(0.0, 0.04, 0.0)
		housing.material_override = truss_mat
		housing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rig.add_child(housing)

		var panel := MeshInstance3D.new()
		var pq := QuadMesh.new()
		pq.size = Vector2(1.06, 0.34)
		pq.orientation = PlaneMesh.FACE_Y
		panel.mesh = pq
		panel.position = fp - Vector3(0.0, 0.015, 0.0)
		panel.rotation.x = PI
		panel.material_override = _rig_emit_mat
		panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rig.add_child(panel)

	# Focused soft broadcast light shafts flanking the table cleanly (crisp champagne/ice shafts, zero surface intersections!)
	var beam_shader := load("res://arena/shaders/light_beam.gdshader")
	var beam_specs := [
		# [top_pos, target_pos, top_r, bot_r, intensity, color]
		[Vector3(-3.2, 6.2, -2.9), Vector3(-1.95, 0.85, -1.65), 0.18, 1.08, 0.044, Color(0.72, 0.86, 1.0)],
		[Vector3(+3.2, 6.2, -2.9), Vector3(+1.95, 0.85, -1.65), 0.18, 1.08, 0.044, Color(0.72, 0.86, 1.0)],
		[Vector3(-2.7, 5.8, -0.3), Vector3(-1.75, 0.85, -0.15), 0.17, 0.98, 0.032, Color(0.86, 0.92, 1.0)],
		[Vector3(+2.7, 5.8, -0.3), Vector3(+1.75, 0.85, -0.15), 0.17, 0.98, 0.032, Color(0.86, 0.92, 1.0)],
	]
	for spec in beam_specs:
		var top_p: Vector3 = spec[0]
		var tgt_p: Vector3 = spec[1]
		var dir := (tgt_p - top_p)
		var length := dir.length()
		var mid := (top_p + tgt_p) * 0.5

		var cone := CylinderMesh.new()
		cone.top_radius = spec[2]
		cone.bottom_radius = spec[3]
		cone.height = length
		cone.radial_segments = 24
		cone.rings = 1
		cone.cap_top = false
		cone.cap_bottom = false

		var b_inst := MeshInstance3D.new()
		b_inst.name = "LightBeam"
		b_inst.mesh = cone
		b_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var bm := ShaderMaterial.new()
		bm.shader = beam_shader
		bm.set_shader_parameter("intensity", spec[4])
		bm.set_shader_parameter("beam_color", spec[5])
		b_inst.material_override = bm
		rig.add_child(b_inst)

		var up_axis := (-dir).normalized()
		var right_axis := up_axis.cross(Vector3.FORWARD)
		if right_axis.length_squared() < 0.001:
			right_axis = up_axis.cross(Vector3.RIGHT)
		right_axis = right_axis.normalized()
		var fwd_axis := right_axis.cross(up_axis).normalized()
		var base_xf := Transform3D(Basis(right_axis, up_axis, fwd_axis), mid)
		b_inst.global_transform = base_xf
		_beam_nodes.append(b_inst)
		_beam_mats.append(bm)
		_beam_base_xforms.append(base_xf)
		_beam_base_intensities.append(spec[4])
