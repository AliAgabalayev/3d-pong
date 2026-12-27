shader_type canvas_item;

// Camera projection and the HUD share logical viewport pixels.
uniform vec3 ball = vec3(-1000.0, -1000.0, 0.0);
uniform vec2 viewport_size = vec2(1920.0, 1080.0);

void fragment() {
	if (ball.z > 0.0) {
		float gap = distance(SCREEN_UV * viewport_size, ball.xy) - ball.z;
		COLOR.a *= smoothstep(5.0, 21.0, gap);
	}
}
