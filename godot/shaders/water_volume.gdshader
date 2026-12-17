// Full-screen pass: Beer-Lambert plus veil over the underwater part of each view ray to
// the opaque scene. Drawn first among transparents (render_priority -100), so later
// transparents handle their own water path.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

#include "res://shaders/water.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
// Blur with distance, in mip levels per metre of water.
uniform float haze_blur = 0.12;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view.xyz /= view.w;
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 p = (INV_VIEW_MATRIX * vec4(view.xyz, 1.0)).xyz;
	// No geometry, take a point far along the ray.
	if (-view.z > 900.0 || view.w == 0.0) {
		p = cam + normalize(p - cam) * 1000.0;
	}
	float L = underwater_length(cam, p);
	vec3 col;
	if (water_quality > 0) {
		col = textureLod(screen_tex, SCREEN_UV, min(L * haze_blur, 3.0)).rgb;
	} else {
		col = texture(screen_tex, SCREEN_UV).rgb;
	}
	ALBEDO = water_apply(col, L);
	ALPHA = 1.0;
}
