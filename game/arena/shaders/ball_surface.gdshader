shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// High-visibility 40mm ITTF 3-star matte-satin white table tennis ball.
// Always the clearest object in the frame: crisp white albedo, subtle spin seam,
// and gentle self-lift so it never gets lost in shadow.

uniform vec3 ball_color : source_color = vec3(0.985, 0.985, 0.97);
uniform float speed_glow = 0.0;

varying vec3 local_nrm;

void vertex() {
	local_nrm = normalize(VERTEX);
}

void fragment() {
	// Subtle equatorial manufacturing seam & minimal 3-dot emblem so spin reads up close
	float seam = 1.0 - smoothstep(0.015, 0.04, abs(local_nrm.y));
	// Tiny minimalist mark on one pole (three small muted dots)
	vec2 pole = local_nrm.xz / max(0.3, local_nrm.y + 0.4);
	float on_top = smoothstep(0.78, 0.90, local_nrm.y);
	float d1 = 1.0 - smoothstep(0.045, 0.075, length(pole - vec2(0.0, 0.0)));
	float d2 = 1.0 - smoothstep(0.035, 0.06, length(pole - vec2(-0.11, 0.0)));
	float d3 = 1.0 - smoothstep(0.035, 0.06, length(pole - vec2(0.11, 0.0)));
	float mark = clamp((d1 + d2 + d3) * on_top, 0.0, 1.0);

	vec3 col = ball_color;
	col = mix(col, vec3(0.90, 0.90, 0.88), seam * 0.25);
	col = mix(col, vec3(0.72, 0.74, 0.78), mark * 0.45);

	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - ndotv, 2.2);

	ALBEDO = col;
	METALLIC = 0.0;
	SPECULAR = 0.42;
	ROUGHNESS = 0.36;
	// Gentle luminance floor so the ball pops effortlessly against the dark hall from any angle
	EMISSION = col * (0.24 + 0.14 * rim + 0.10 * speed_glow);
}
