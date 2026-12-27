shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Procedural oiled-wood grain for table tennis handle with refined twin dark walnut/slate inlays
// and tight subtle Fresnel rim for opponent's flying racket.

uniform vec3 wood_light : source_color = vec3(0.58, 0.40, 0.23);
uniform vec3 wood_dark : source_color = vec3(0.28, 0.16, 0.082);
uniform vec3 inlay_color : source_color = vec3(0.11, 0.14, 0.20);
uniform float opponent_rim = 0.0;
uniform vec3 rim_color : source_color = vec3(0.32, 0.72, 0.98);
uniform float breath = 0.0;

varying vec3 local_pos;

float hash31(vec3 p) {
	p = fract(p * vec3(443.897, 441.423, 437.195));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i + vec3(0,0,0));
	float n100 = hash31(i + vec3(1,0,0));
	float n010 = hash31(i + vec3(0,1,0));
	float n110 = hash31(i + vec3(1,1,0));
	float n001 = hash31(i + vec3(0,0,1));
	float n101 = hash31(i + vec3(1,0,1));
	float n011 = hash31(i + vec3(0,1,1));
	float n111 = hash31(i + vec3(1,1,1));
	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	float nxy0 = mix(nx00, nx10, f.y);
	float nxy1 = mix(nx01, nx11, f.y);
	return mix(nxy0, nxy1, f.z);
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec3 wp = vec3(local_pos.x * 110.0, local_pos.y * 13.0, local_pos.z * 110.0);
	float warp = noise3(wp * 0.65) * 2.2 + noise3(wp * 2.1) * 0.65;
	float rings = sin((length(local_pos.xz * 125.0 + vec2(1.4, -0.8)) + warp) * 3.0);
	float grain = smoothstep(-0.72, 0.72, rings);

	float pores = noise3(vec3(local_pos.x * 460.0, local_pos.y * 50.0, local_pos.z * 460.0));

	vec3 col = mix(wood_dark, wood_light, grain * 0.72 + 0.16);
	col *= (0.91 + 0.15 * pores);

	// Subtle twin classic pro-blade inlay stripes running lengthwise down the grip face
	float ax = abs(local_pos.x);
	float in_handle = smoothstep(-0.082, -0.092, local_pos.y) * smoothstep(-0.183, -0.175, local_pos.y);
	float stripe = (1.0 - smoothstep(0.0014, 0.0021, abs(ax - 0.0052))) * in_handle;
	float face_mask = smoothstep(0.005, 0.009, abs(local_pos.z));
	col = mix(col, inlay_color * (0.88 + 0.20 * pores), stripe * face_mask * 0.72);

	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 4.2);

	ALBEDO = col;
	METALLIC = 0.0;
	SPECULAR = 0.34;
	ROUGHNESS = clamp(0.54 + 0.12 * (1.0 - pores) - 0.06 * grain, 0.40, 0.74);
	EMISSION = rim_color * opponent_rim * fresnel * (0.24 + 0.08 * breath);
}
