shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Woven tournament table tennis net with white cotton top tape and dynamic tremor.
uniform float net_width = 1.83;
uniform float net_height = 0.1525;
uniform float tape_height = 0.015;
uniform float impact_x = 0.0;
uniform float tremor_amp = 0.0;
uniform float tremor_phase = 0.0;

varying vec2 net_uv;

void vertex() {
	net_uv = UV;
	float x = (UV.x - 0.5) * net_width;
	float local = 1.0 - smoothstep(0.0, 0.18, abs(x - impact_x));
	float pinned = smoothstep(0.0, 0.06, net_width * 0.5 - abs(x)) * (1.0 - UV.y);
	float decay = 1.0 - smoothstep(0.0, 0.16, tremor_phase);
	float wave = sin(tremor_phase * TAU * 9.0) * tremor_amp * local * pinned * decay;
	VERTEX.z += wave * 0.012;
	VERTEX.y -= wave * 0.005;
}

void fragment() {
	// UV.y = 0 at top of net, UV.y = 1 at bottom of net
	float y_m = net_uv.y * net_height;
	float x_m = net_uv.x * net_width;

	float dy = max(fwidth(y_m), 0.0004);
	float dx = max(fwidth(x_m), 0.0004);

	// Top white cotton tape (15mm)
	float is_tape = 1.0 - smoothstep(tape_height - dy, tape_height + dy, y_m);

	// Bottom dark tension cord (3mm)
	float is_cord = smoothstep(net_height - 0.004 - dy, net_height - 0.002 + dy, y_m);

	// Woven square mesh (~13.5 mm cell pitch, ~1.25 mm dark nylon threads)
	float pitch = 0.0135;
	vec2 cell = abs(fract(vec2(x_m, y_m) / pitch) - 0.5) * pitch;
	float half_thread = 0.00072;
	float tx = 1.0 - smoothstep(half_thread - dx, half_thread + dx, cell.x);
	float ty = 1.0 - smoothstep(half_thread - dy, half_thread + dy, cell.y);
	// Slight knot thickening where threads cross
	float mesh_alpha = clamp(max(tx, ty) * 0.86 + (tx * ty) * 0.14, 0.0, 0.94);

	// Subtle horizontal stitch line near bottom of white tape
	float stitch_y = abs(y_m - (tape_height - 0.0024));
	float stitch_dash = step(0.35, fract(x_m * 110.0));
	float stitch = (1.0 - smoothstep(0.0004, 0.001, stitch_y)) * stitch_dash * 0.12;

	// Dark fine fabric weave on tape
	float weave = 0.96 + 0.04 * sin(x_m * 900.0) * sin(y_m * 900.0);

	vec3 tape_col = vec3(0.72, 0.76, 0.81) * weave * (1.0 - stitch);
	vec3 mesh_col = vec3(0.08, 0.095, 0.115);

	float alpha = max(is_tape, max(is_cord * 0.95, mesh_alpha));
	if (alpha < 0.05) {
		discard;
	}

	ALBEDO = mix(mesh_col, tape_col, is_tape);
	ALPHA = alpha;
	ROUGHNESS = mix(0.72, 0.85, is_tape);
	METALLIC = 0.0;
	SPECULAR = 0.25;
}
