shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Professional ITTF / WTT tournament playing surface:
// Deep anti-glare matte midnight-navy blue for maximum white-ball contrast,
// razor-sharp anti-aliased 20mm border & 3mm center line, fine micro-lacquer texture.

uniform vec3 base_color : source_color = vec3(0.036, 0.084, 0.175);
uniform vec3 line_color : source_color = vec3(0.86, 0.88, 0.91);
uniform float half_width = 0.7625;
uniform float half_length = 1.37;
uniform float border_width = 0.020;
uniform float center_line_width = 0.003;
uniform float surface_roughness = 0.56;
uniform vec2 impact_xz;
uniform float impact_flash = 0.0;

varying vec3 local_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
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
	local_pos = VERTEX;
}

void fragment() {
	float ax = abs(local_pos.x);
	float az = abs(local_pos.z);

	float dx = max(fwidth(local_pos.x), 0.0004);
	float dz = max(fwidth(local_pos.z), 0.0004);

	// 20mm white border & 3mm center line
	float side_line = smoothstep(half_width - border_width - dx, half_width - border_width + dx, ax);
	float end_line = smoothstep(half_length - border_width - dz, half_length - border_width + dz, az);
	float center_line = 1.0 - smoothstep(center_line_width * 0.5 - dx, center_line_width * 0.5 + dx, ax);

	// Keep paint strictly on flat top, leaving the 3.8mm outer bevel dark navy/trim
	float inside_top = (1.0 - smoothstep(half_width - 0.0045, half_width - 0.0025, ax))
		* (1.0 - smoothstep(half_length - 0.0045, half_length - 0.0025, az));
	float line_mask = max(max(side_line, end_line), center_line) * inside_top;

	// Subtle matte lacquer micro-texture + gentle bounce zone wear
	float fine = value_noise(local_pos.xz * 280.0);
	float broad = value_noise(local_pos.xz * 5.2);
	float play_zone = exp(-dot(local_pos.xz * vec2(1.6, 0.85), local_pos.xz * vec2(1.6, 0.85)));

	vec3 blue_col = base_color * (0.95 + 0.07 * broad + 0.025 * fine);
	float edge_grad = clamp(length(local_pos.xz / vec2(half_width, half_length)), 0.0, 1.0);
	blue_col *= mix(1.05, 0.90, edge_grad * edge_grad);
	// Darken outer chamfer slightly so edge bevel catches rim highlight cleanly
	blue_col = mix(blue_col * 0.55, blue_col, inside_top);

	vec3 col = mix(blue_col, line_color, line_mask);
	if (impact_flash > 0.0) {
		vec2 offset = (local_pos.xz - impact_xz) / 0.045;
		col += vec3(0.010, 0.022, 0.036) * impact_flash * exp2(-dot(offset, offset)) * (1.0 - line_mask);
	}

	ALBEDO = col;
	METALLIC = 0.02;
	SPECULAR = 0.30;
	ROUGHNESS = mix(surface_roughness - 0.04 * play_zone + 0.04 * fine, 0.62, line_mask);
}
