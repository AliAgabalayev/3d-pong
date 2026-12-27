shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Pro tournament racket edge tape + visible thin sponge/blade thickness detail.
// Player side: calm matte dark graphite edge tape with a thin, understated gunmetal pinstripe.
// Opponent side: UNCHANGED crisp luminous rim legible from 3.5-4m.

uniform float opponent_rim = 0.0;
uniform float breath = 0.0;
uniform float flash_amount = 0.0;
uniform vec3 rim_color : source_color = vec3(0.52, 0.82, 1.0);

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float az = abs(local_pos.z);

	// Subtle woven fabric edge-tape texture around perimeter
	float weave = 0.92 + 0.08 * sin(local_pos.x * 1600.0 + local_pos.y * 1600.0) * sin(local_pos.z * 2400.0);

	// Player edge tape: calm matte dark charcoal fabric tape with subtle thin slate pinstripe (no harsh white rim!)
	// Opponent edge tape: UNCHANGED crisp luminous piping legible from 3.5-4m.
	float player_stripe = 1.0 - smoothstep(0.00022, 0.00058, az);
	float opp_stripe = 1.0 - smoothstep(0.00060, 0.00140, az);
	float center_stripe = mix(player_stripe, opp_stripe, opponent_rim);

	float sponge_edge = smoothstep(0.0042, 0.0052, az);

	vec3 tape_col = mix(vec3(0.052, 0.058, 0.070), vec3(0.15, 0.165, 0.195), opponent_rim) * weave;
	vec3 stripe_col = mix(vec3(0.18, 0.20, 0.24), vec3(0.68, 0.72, 0.78), opponent_rim);
	vec3 sponge_col = mix(vec3(0.42, 0.34, 0.24), vec3(0.14, 0.14, 0.15), step(local_pos.z, 0.0));

	vec3 col = mix(tape_col, stripe_col, center_stripe * mix(0.32, 0.72, opponent_rim));
	col = mix(col, sponge_col, sponge_edge * mix(0.12, 0.45, opponent_rim));

	// Opponent's flying racket rim: EXACTLY preserved!
	float opp_pipe = (0.45 + 0.55 * opp_stripe) * (0.88 + 0.12 * breath);
	vec3 opp_emit = rim_color * opponent_rim * (0.88 * opp_pipe + 0.50 * flash_amount);

	// Subtle warm metallic glint on player's thin pinstripe only during impact flash
	vec3 player_emit = vec3(0.80, 0.72, 0.58) * (1.0 - opponent_rim) * player_stripe * flash_amount * 0.14;

	ALBEDO = col;
	METALLIC = mix(0.05, mix(0.16, 0.72, opponent_rim), center_stripe);
	ROUGHNESS = mix(mix(0.74, 0.46, opponent_rim), mix(0.56, 0.24, opponent_rim), center_stripe);
	SPECULAR = mix(0.22, 0.60, opponent_rim);
	EMISSION = opp_emit + player_emit;
}
