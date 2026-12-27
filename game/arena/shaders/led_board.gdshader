shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Brand-free low perimeter LED court boards with travelling broadcast celebration wave
// and rally tension escalation. Central corridor behind ball/opponent stays dark & calm during play.

uniform vec3 panel_dark : source_color = vec3(0.018, 0.022, 0.030);
uniform vec3 accent_color : source_color = vec3(0.16, 0.58, 0.90);
uniform vec3 secondary_color : source_color = vec3(0.92, 0.62, 0.18);
uniform vec3 lost_color : source_color = vec3(0.75, 0.18, 0.24);
uniform float pulse_energy = 0.0;
uniform float rally_energy = 0.0;
uniform float celebration_mix = 0.0;
uniform float lost_mix = 0.0;
uniform float wave_progress = -1.0;  // 0..1 travelling celebration wave
uniform float board_length = 4.0;
uniform float dim_center = 0.0;

void fragment() {
	float x_m = UV.x * board_length;
	float centered_x = (UV.x - 0.5) * board_length;
	float norm_center = abs(UV.x - 0.5) * 2.0;  // 0 at center, 1 at ends

	// Fine LED dot-matrix grid
	vec2 px = fract(vec2(x_m * 64.0, UV.y * 44.0)) - 0.5;
	float dot_mask = smoothstep(0.46, 0.18, max(abs(px.x), abs(px.y)));

	// Low-profile architectural strip near bottom + subtle mid-chevrons accelerating slightly on long rallies
	float bot_bar = smoothstep(0.84, 0.88, UV.y) * (1.0 - smoothstep(0.92, 0.95, UV.y));
	float thin_sub = smoothstep(0.74, 0.76, UV.y) * (1.0 - smoothstep(0.78, 0.80, UV.y));

	float speed = 0.032 + rally_energy * 0.085 + celebration_mix * 0.10;
	float diag = fract(x_m * 0.28 - TIME * speed + UV.y * 0.18);
	float chev = smoothstep(0.0, 0.025, diag) * (1.0 - smoothstep(0.048, 0.080, diag));
	float mid_band = smoothstep(0.28, 0.38, UV.y) * (1.0 - smoothstep(0.72, 0.80, UV.y));

	// Vertical panel module seams every 1.0m
	float seam = smoothstep(0.008, 0.018, abs(fract(x_m) - 0.5));

	// Keep far-end central sightline behind table/opponent calm during active play!
	// During point_won celebration (rally over), allow the golden wave to sweep cleanly across!
	float play_dim = smoothstep(1.35, 3.1, abs(centered_x)) * 0.88 + 0.12;
	float center_mask = mix(1.0, mix(play_dim, 0.75, celebration_mix), dim_center);

	// Travelling championship wave pulse on point_won (sweeps from center outward / down flanks)
	float wave_dist = abs(norm_center - wave_progress);
	float wave_band = exp(-wave_dist * wave_dist * 32.0) * step(0.0, wave_progress) * step(wave_progress, 1.35);
	float wave_vert = smoothstep(0.14, 0.28, UV.y) * (1.0 - smoothstep(0.86, 0.96, UV.y));

	vec3 active_col = mix(accent_color, secondary_color, celebration_mix);
	active_col = mix(active_col, lost_color, lost_mix * 0.75);

	float base_emit = (bot_bar * (0.48 + 0.22 * rally_energy) + thin_sub * (0.18 + 0.20 * rally_energy)
		+ chev * mid_band * (0.18 + 0.26 * rally_energy)) * dot_mask * seam * center_mask;
	float wave_emit = wave_band * wave_vert * dot_mask * seam * celebration_mix * 1.45;
	float boost = 1.0 + pulse_energy * 1.15;

	ALBEDO = panel_dark * (0.82 + 0.18 * seam);
	ROUGHNESS = 0.46;
	METALLIC = 0.14;
	EMISSION = active_col * (base_emit * 0.60 * boost + wave_emit);
}
