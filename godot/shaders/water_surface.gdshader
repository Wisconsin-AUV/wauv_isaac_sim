// The water surface at y = water_level.
// From below: rippled normals; inside Snell's window (about 48.6 deg from straight up)
// the world above shows through, refracted and squeezed; outside it the surface is a
// mirror (total internal reflection) of the pool below. The camera-to-surface water
// path is applied here because this draws after the water volume pass.
// From above: a Fresnel reflection of the sky blended over the (already attenuated)
// water.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

#include "res://shaders/water.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform float ripple_height = 0.004;   // metres
uniform float ripple_length = 0.6;     // metres, longest wave
uniform float ripple_speed = 1.0;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Slope of a sum of travelling waves; d(height)/dx, d(height)/dz.
vec2 ripple_slope(vec2 p, float t, int n) {
	vec2 g = vec2(0.0);
	float len = ripple_length;
	float amp = ripple_height;
	float ang = 0.4;
	for (int i = 0; i < n; i++) {
		vec2 d = vec2(cos(ang), sin(ang));
		float k = 6.2831 / len;
		float w = sqrt(9.81 * k) * ripple_speed;  // deep-water dispersion
		g += d * (amp * k * cos(dot(d, p) * k - w * t));
		len *= 0.67;
		amp *= 0.7;
		ang += 2.4;
	}
	return g;
}

vec3 world_at(vec2 uv, mat4 inv_proj, mat4 inv_view) {
	float depth = texture(depth_tex, uv).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, depth);
#endif
	vec4 v = inv_proj * vec4(ndc, 1.0);
	v.xyz /= v.w;
	return (inv_view * vec4(v.xyz, 1.0)).xyz;
}

vec2 screen_of(vec3 world, mat4 view, mat4 proj) {
	vec4 c = proj * (view * vec4(world, 1.0));
	return c.xy / c.w * 0.5 + 0.5;
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD;
	vec2 g = ripple_slope(wpos.xz, TIME, water_quality > 0 ? 7 : 3);
	vec3 n = normalize(vec3(-g.x, 1.0, -g.y));
	// The mirror image only follows the longer waves: the short ones would scatter a
	// thin pipe's reflection into per-pixel sparkle that a real camera averages out.
	vec2 g_lo = ripple_slope(wpos.xz, TIME, 3);
	vec3 n_lo = normalize(vec3(-g_lo.x, 1.0, -g_lo.y));
	vec3 i = normalize(wpos - cam);

	if (cam.y < water_level) {
		vec3 col;
		vec3 t = refract(i, -n, WATER_IOR);
		// Mirror image of the pool, used for the reflected part everywhere.
		vec3 refl = water_veil;
		if (water_quality > 0) {
			vec3 r = reflect(i, -n_lo);
			vec2 uv = screen_of(wpos + r * 2.0, VIEW_MATRIX, PROJECTION_MATRIX);
			if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
				vec3 hit = world_at(uv, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
				if (hit.y < water_level) {
					vec3 c = texture(screen_tex, uv).rgb;
					// The mirror image lies as far beyond the surface as the hit is below it.
					refl = water_apply(c, distance(wpos, hit));
				}
			}
		}
		if (dot(t, t) < 1e-6) {
			col = refl;  // total internal reflection
		} else {
			// Fresnel for water to air, Schlick on the angle in air.
			float cos_t = clamp(t.y, 0.0, 1.0);
			float f = 0.02 + 0.98 * pow(1.0 - cos_t, 5.0);
			vec3 above = above_water_radiance(wpos, t);
			// Geometry above the water (the deck) along the refracted ray, if on screen.
			vec2 uv = screen_of(wpos + t * 3.0, VIEW_MATRIX, PROJECTION_MATRIX);
			if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
				vec3 hit = world_at(uv, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
				if (hit.y > water_level && distance(hit, cam) < 200.0) {
					above = texture(screen_tex, uv).rgb;
				}
			}
			col = mix(above, refl, f);
		}
		ALBEDO = water_apply(col, distance(cam, wpos));
		ALPHA = 1.0;
	} else {
		float cos_i = clamp(dot(-i, n), 0.0, 1.0);
		float f = 0.02 + 0.98 * pow(1.0 - cos_i, 5.0);
		ALBEDO = above_water_radiance(wpos, reflect(i, n));
		ALPHA = f;
	}
}
