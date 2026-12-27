shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Soft height-aware ball shadow projected cleanly onto table or floor,
// clipped strictly to table edges when on the table.

uniform float shadow_opacity = 0.65;
uniform float softness = 0.45;
uniform float clip_to_table = 1.0;
uniform float half_table_x = 0.7625;
uniform float half_table_z = 1.37;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 centered = UV * 2.0 - 1.0;
	float r = length(centered);
	float falloff = 1.0 - smoothstep(1.0 - softness, 1.0, r);
	falloff = pow(clamp(falloff, 0.0, 1.0), 1.35);

	// Clip strictly to table top bounds when shadow is on the table
	float inside_table = step(abs(world_pos.x), half_table_x) * step(abs(world_pos.z), half_table_z);
	float clip = mix(1.0, inside_table, clip_to_table);

	float a = falloff * shadow_opacity * clip;
	if (a < 0.005) {
		discard;
	}
	ALBEDO = vec3(0.01, 0.018, 0.032);
	ALPHA = a;
}
