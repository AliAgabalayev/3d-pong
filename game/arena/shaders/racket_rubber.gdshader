shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Authentic inverted table tennis rubber:
// - Real micro-pimple normal perturbation + tactile satin clearcoat sheen
// - Subtle gentle normal curvature across the face so tilting reveals unmistakable 3D angle
// - Rich crimson red & readable charcoal-obsidian black rubber (never a flat Vantablack cutout!)
// - Sleek, refined outer bevel rim on the opponent's flying racket (legible at 3.5-4m, never toy-like)

uniform vec3 rubber_color : source_color = vec3(0.64, 0.058, 0.075);
uniform float is_black_side = 0.0;
uniform float flash_amount = 0.0;
uniform float opponent_rim = 0.0;
uniform vec3 rim_color : source_color = vec3(0.50, 0.82, 1.0);
uniform float breath = 0.0;

varying vec3 local_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	local_pos = VERTEX;
	// Subtle ergonomic pillow curvature on the face normal (~7.5 deg toward outer rim)
	// so broadcast lights roll visibly across BOTH red and black faces as the racket tilts.
	float face_sign = sign(NORMAL.z);
	if (abs(NORMAL.z) > 0.85) {
		NORMAL = normalize(vec3(VERTEX.x * 1.65, VERTEX.y * 1.65, face_sign));
	}
}

void fragment() {
	// Fine pimple-in micro-texture (~1.6mm pitch) with analytical bump gradient
	vec2 gp = local_pos.xy * 600.0;
	vec2 gf = fract(gp) - 0.5;
	float r_pimple = length(gf);
	float dot_pat = smoothstep(0.45, 0.12, r_pimple);
	float micro = hash21(floor(local_pos.xy * 980.0));

	vec2 pimple_grad = gf * smoothstep(0.46, 0.18, r_pimple) * (1.0 - smoothstep(0.18, 0.0, r_pimple));
	vec3 bump_view = normalize(NORMAL + TANGENT * (pimple_grad.x * 0.24) + BINORMAL * (pimple_grad.y * 0.24));
	NORMAL = mix(NORMAL, bump_view, 0.60);

	// Subtle embossed matte pro stamp zone near bottom of blade (brand-free geometric emblem)
	float band = smoothstep(-0.052, -0.055, local_pos.y) * smoothstep(-0.075, -0.072, local_pos.y);
	float arch_band = band * (1.0 - smoothstep(0.032, 0.038, abs(local_pos.x)));
	float box_edge_y = smoothstep(0.0010, 0.0003, abs(abs(local_pos.y + 0.064) - 0.0065));
	float box_edge_x = smoothstep(0.0010, 0.0003, abs(abs(local_pos.x) - 0.024));
	float in_box_x = 1.0 - smoothstep(0.024, 0.025, abs(local_pos.x));
	float in_box_y = 1.0 - smoothstep(0.0065, 0.0075, abs(local_pos.y + 0.064));
	float frame_mark = max(box_edge_y * in_box_x, box_edge_x * in_box_y) * arch_band;

	float edge_r = clamp(length(local_pos.xy / vec2(0.075, 0.079)), 0.0, 1.0);

	vec3 col = rubber_color;
	col *= mix(0.93, 1.07, dot_pat * 0.65 + micro * 0.35);
	col = mix(col, col * 0.78, arch_band * 0.42);
	col = mix(col, mix(vec3(0.82, 0.54, 0.40), vec3(0.32, 0.36, 0.44), is_black_side), frame_mark * 0.26);

	// Tight sleek outer bevel rim on opponent's rubber (crisp & tasteful up close, readable at 3.8m)
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 3.2);
	float outer_band = smoothstep(0.88, 0.99, edge_r);

	float opp_rim_glow = opponent_rim * (fresnel * 0.34 + outer_band * 0.22) * (0.88 + 0.12 * breath);
	// Subtle face-angle directional sheen on black rubber so black side NEVER disappears into black hall
	float angle_sheen = mix(0.0, (0.036 + 0.058 * ndotv) * (0.40 + 0.60 * opponent_rim), is_black_side);

	// Crisp localized impact glint (never washes out red rubber into pink!)
	float r_center = length(local_pos.xy);
	float sweet_spot = exp(-dot(local_pos.xy * 22.0, local_pos.xy * 22.0));
	float impact_ring = exp(-pow((r_center - 0.032) * 55.0, 2.0));
	float f_clamp = clamp(flash_amount, 0.0, 1.0);
	vec3 player_glint = mix(vec3(0.95, 0.28, 0.14), vec3(0.58, 0.74, 0.94), is_black_side);
	vec3 glint_col = mix(player_glint, rim_color, opponent_rim * 0.72);

	float rough = clamp(mix(0.36, 0.26, is_black_side) - 0.05 * arch_band + 0.055 * (1.0 - dot_pat) - 0.05 * f_clamp * sweet_spot, 0.18, 0.48);

	// Calm top bevel clearcoat slightly ONLY on player's racket so top rim doesn't flash stark white;
	// keep opponent's racket specular & rim 100% unchanged!
	float bevel_calm = mix(smoothstep(0.88, 0.99, edge_r) * (1.0 - opponent_rim), 0.0, 0.0);
	ALBEDO = col;
	METALLIC = mix(0.02, 0.07, is_black_side);
	SPECULAR = mix(0.52, 0.74, is_black_side) * (1.0 - 0.45 * bevel_calm);
	ROUGHNESS = clamp(rough + 0.22 * bevel_calm, 0.18, 0.70);
	CLEARCOAT = (mix(0.22, 0.46, is_black_side) + opponent_rim * 0.08) * (1.0 - 0.75 * bevel_calm);
	CLEARCOAT_ROUGHNESS = mix(0.36, 0.23, is_black_side);
	EMISSION = rim_color * opp_rim_glow
		+ vec3(0.14, 0.19, 0.27) * angle_sheen
		+ glint_col * f_clamp * (0.14 * sweet_spot + 0.16 * impact_ring + 0.20 * fresnel);
}
