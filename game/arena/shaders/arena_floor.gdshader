shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Dark reflective Taraflex-style tournament sports floor.
// Satin dark charcoal-slate vinyl with micro-pebble grain, subtle roll seams,
// crisp court boundary line, and physically-matched subtle LED bounce tint.

uniform vec3 floor_color : source_color = vec3(0.030, 0.036, 0.048);
uniform vec3 court_inner_color : source_color = vec3(0.044, 0.054, 0.072);
uniform vec3 line_color : source_color = vec3(0.14, 0.20, 0.28);
uniform float base_roughness = 0.24;
uniform float accent_glow = 0.0;
uniform float celebration_mix = 0.0;
uniform vec3 accent_color : source_color = vec3(0.16, 0.54, 0.86);
uniform vec3 secondary_color : source_color = vec3(0.84, 0.54, 0.18);

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 19.19);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;

	float half_x = 3.85;
	float half_z = 5.45;
	float ax = abs(p.x);
	float az = abs(p.y);

	float dx = max(fwidth(p.x), 0.002);
	float dz = max(fwidth(p.y), 0.002);

	float in_court = (1.0 - smoothstep(half_x - dx, half_x + dx, ax))
		* (1.0 - smoothstep(half_z - dz, half_z + dz, az));

	float line_x = (1.0 - smoothstep(0.012 - dx, 0.022 + dx, abs(ax - half_x)))
		* (1.0 - smoothstep(half_z + 0.02, half_z + 0.03, az));
	float line_z = (1.0 - smoothstep(0.012 - dz, 0.022 + dz, abs(az - half_z)))
		* (1.0 - smoothstep(half_x + 0.02, half_x + 0.03, ax));
	float court_line = max(line_x, line_z);

	// Subtle Taraflex vinyl roll seams (1.8m roll widths)
	float seam = 1.0 - smoothstep(0.002, 0.008, abs(fract(p.x / 1.8 + 0.5) - 0.5) * 1.8);

	// Micro pebble vinyl texture + subtle play scuffing
	float grain = noise2(p * 54.0);
	float broad = noise2(p * 1.4);
	float scuff = noise2(p * 6.5 + vec2(3.1, 7.4));

	// Natural contact darkening under table footprint
	float under_table = (1.0 - smoothstep(0.72, 1.32, ax)) * (1.0 - smoothstep(1.32, 1.92, az));

	vec3 base = mix(floor_color, court_inner_color, in_court);
	base *= (0.91 + 0.14 * broad + 0.05 * grain);
	base *= (1.0 - seam * 0.14);
	base *= (1.0 - under_table * 0.28);
	base = mix(base, line_color, court_line * 0.52);

	// Subtle physically-matched perimeter LED floor bounce (never a glowing moat!)
	float dist_court = max(ax / half_x, az / half_z);
	float edge_hint = smoothstep(0.88, 1.0, dist_court) * (1.0 - smoothstep(1.0, 1.08, dist_court));
	float side_bias = smoothstep(1.6, 3.4, ax);
	vec3 bounce_col = mix(accent_color, secondary_color, celebration_mix);

	ALBEDO = base;
	METALLIC = 0.07;
	SPECULAR = 0.52;
	ROUGHNESS = clamp(base_roughness + 0.10 * scuff + 0.04 * grain - 0.02 * in_court, 0.17, 0.44);
	EMISSION = bounce_col * edge_hint * (0.018 + accent_glow * 0.042) * (0.25 + 0.75 * side_bias);
}
