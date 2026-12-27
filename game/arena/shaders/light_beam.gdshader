shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;

// Ultra-soft volumetric broadcast light shaft descending from high side trusses.
// High-order Fresnel and smooth vertical feathering eliminate all hard geometric cone lines.

uniform vec3 beam_color : source_color = vec3(0.74, 0.86, 1.0);
uniform float intensity = 0.045;

void fragment() {
	// Smooth vertical feathering at both top and bottom
	float top_fade = smoothstep(0.0, 0.22, UV.y);
	float bot_fade = pow(clamp(1.0 - UV.y, 0.0, 1.0), 1.85);
	float v_fade = top_fade * bot_fade;

	// High-order grazing-angle fade completely hides cylinder silhouette edges
	float ndotv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge_fade = pow(clamp(ndotv, 0.0, 1.0), 3.4);

	float shimmer = 0.94 + 0.06 * sin(UV.x * 12.566 + TIME * 0.20) * cos(UV.y * 7.0 - TIME * 0.12);

	float alpha = v_fade * edge_fade * intensity * shimmer;
	ALBEDO = beam_color * alpha;
	ALPHA = 1.0;
}
