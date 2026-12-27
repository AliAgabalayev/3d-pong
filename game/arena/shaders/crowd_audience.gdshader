shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Soft out-of-focus human audience silhouettes in a dark championship hall.
// Uses an 8-pose procedural SDF silhouette atlas (6 seated poses + 2 arm-raised/cheering poses).
// INSTANCE_CUSTOM: x = seated pose [0..5], y = cheer responder [0 or 1], z = distance haze [0..1], w = phase

uniform sampler2D pose_atlas : filter_linear, repeat_disable;
uniform float cheer_amount = 0.0;
uniform float celebration_mix = 0.0;
uniform vec3 haze_color : source_color = vec3(0.014, 0.019, 0.029);
uniform vec3 hall_tint : source_color = vec3(0.24, 0.34, 0.48);
uniform vec3 win_tint : source_color = vec3(0.54, 0.42, 0.22);

varying vec2 tile_uv;
varying float v_haze;
varying float v_cheer_blend;
varying float v_pose_b;
varying float v_y;
varying vec3 v_col;

void vertex() {
	float pose_a = floor(INSTANCE_CUSTOM.x + 0.5);
	float is_responder = INSTANCE_CUSTOM.y;
	v_haze = INSTANCE_CUSTOM.z;
	float phase = INSTANCE_CUSTOM.w;

	// Only ~20% of spectators stand slightly & raise arms when player wins a point!
	float resp_cheer = is_responder * smoothstep(0.15, 0.85, cheer_amount);
	v_cheer_blend = resp_cheer;
	v_pose_b = 6.0 + mod(pose_a, 2.0);  // tile 6 (arms raised) or tile 7 (clapping/cheering)

	// Subtle organic seated breathing/sway; responders rise ~0.16m when cheering
	float sway = sin(TIME * 1.15 + phase * 6.2831) * 0.009 * (1.0 - UV.y);
	float excite_bob = resp_cheer * abs(sin(TIME * 7.5 + phase * 12.0)) * 0.025;
	VERTEX.x += sway;
	VERTEX.y += resp_cheer * 0.16 + excite_bob;

	// UV.y = 0 at top of head, UV.y = 1 at bottom cut-off behind seat row
	v_y = UV.y;
	tile_uv = vec2((pose_a + UV.x) / 8.0, UV.y);
	v_col = COLOR.rgb;
}

void fragment() {
	vec4 s_a = texture(pose_atlas, tile_uv);
	// Blend smoothly to cheering/arms-raised pose for responding spectators during point_won
	vec2 uv_b = vec2((v_pose_b + fract(tile_uv.x * 8.0)) / 8.0, tile_uv.y);
	vec4 s_b = texture(pose_atlas, uv_b);
	vec4 sample = mix(s_a, s_b, v_cheer_blend);

	// Soft bottom tuck cleanly behind the seat row in front; lower overall contrast & smooth distance haze
	float row_clip = 1.0 - smoothstep(0.76, 0.96, v_y);
	float alpha = sample.a * row_clip * mix(0.74, 0.30, v_haze);
	if (alpha < 0.015) {
		discard;
	}

	// Subtle top-down dim arena rim shading (sample.r = baked soft crown/shoulder contour light)
	float top_shade = sample.r;
	vec3 light_col = mix(hall_tint, win_tint, celebration_mix * 0.70);
	// Much lower contrast than the table: dark muted clothing melting into hall haze
	vec3 person_col = v_col * (0.48 + 0.52 * top_shade) + light_col * top_shade * (0.10 + 0.06 * celebration_mix);
	person_col = mix(person_col, haze_color, clamp(v_haze * 0.72 + 0.12, 0.0, 0.90));

	ALBEDO = person_col;
	ROUGHNESS = 0.96;
	METALLIC = 0.0;
	SPECULAR = 0.02;
	EMISSION = person_col * (0.20 + 0.12 * celebration_mix) * (1.0 - v_haze * 0.42);
	ALPHA = alpha;
}
