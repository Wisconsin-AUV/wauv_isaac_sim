// Auto-exposure meter. Draws into a never-cleared 1x1 HDR viewport, so blending with
// `response` gives a moving average of the raw eye's log mean colour. Read by zed_sensor.
shader_type canvas_item;
render_mode blend_mix;

uniform sampler2D raw : filter_linear, repeat_disable;
uniform float response = 1.0;  // blend weight of this frame (1 = no memory)

void fragment() {
	vec3 acc = vec3(0.0);
	for (int y = 0; y < 9; y++) {
		for (int x = 0; x < 16; x++) {
			vec2 uv = (vec2(float(x), float(y)) + 0.5) / vec2(16.0, 9.0);
			acc += log(max(texture(raw, uv).rgb, vec3(1e-4)));
		}
	}
	COLOR = vec4(acc / 144.0, response);
}
