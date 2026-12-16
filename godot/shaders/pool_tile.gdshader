// Pool floor and walls: the atlas region from pool.gd, an optional mosaic grout grid,
// and underwater lighting. Sunlight is dimmed per channel along its refracted path
// down from the surface and broken up by caustics; the diffuse light from above is
// done here too (ambient_light_disabled) so it can fade with depth.
shader_type spatial;
render_mode ambient_light_disabled;

#include "res://shaders/water.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_texture = false;
uniform vec4 region = vec4(0.0, 0.0, 1.0, 1.0);  // atlas x, y, w, h
uniform vec3 tint : source_color = vec3(0.7, 0.85, 0.95);
uniform float roughness = 0.6;
// Mosaic grout lines in world space. 0 cell size turns them off.
uniform float grout_cell = 0.0;
uniform float grout_width = 0.07;   // fraction of a cell
uniform vec3 grout_color : source_color = vec3(0.55, 0.6, 0.62);
// The sun's light_color already includes the water it crossed down to this depth.
uniform float sun_ref_depth = 1.0;

varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	UV = UV * region.zw + region.xy;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Each mosaic tile is a slightly different shade.
float tile_shade(vec2 p) {
	return 1.0 + 0.08 * (water_hash2(floor(p / grout_cell)).x - 0.5);
}

// 1 on a grout line, 0 on a tile. Fades to the average when the cells get close to
// a pixel in size, so the grid doesn't shimmer in the distance.
float grout(vec2 p) {
	vec2 c = p / grout_cell;
	vec2 fw = max(fwidth(c), vec2(1e-5));
	vec2 d = abs(fract(c) - 0.5);  // 0.5 at a line
	vec2 line = smoothstep(0.5 - grout_width * 0.5 - fw, 0.5 - grout_width * 0.5 + fw, d);
	float g = max(line.x, line.y);
	float avg = 1.0 - (1.0 - grout_width) * (1.0 - grout_width);
	return mix(g, avg, smoothstep(0.25, 0.6, max(fw.x, fw.y)));
}

void fragment() {
	vec3 a = tint;
	if (has_texture) {
		a *= texture(albedo_tex, UV).rgb;
	}
	if (grout_cell > 0.0) {
		vec3 n = abs(wnormal);
		vec2 p = n.y > 0.5 ? wpos.xz : (n.x > 0.5 ? wpos.zy : wpos.xy);
		a = mix(a * tile_shade(p), a * grout_color, grout(p));
	}
	ALBEDO = a;
	ROUGHNESS = roughness;
	float depth = water_level - wpos.y;
	if (depth > 0.0) {
		EMISSION = a * water_ambient_at(depth, wnormal);
	} else {
		EMISSION = a * water_ambient * mix(0.15, 1.0, clamp(wnormal.y * 0.5 + 0.5, 0.0, 1.0));
	}
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	vec3 light = ndl * ATTENUATION * LIGHT_COLOR / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		float depth = water_level - wpos.y;
		if (depth > 0.0) {
			float path = depth / max(sun_dir_water.y, 0.1);
			light *= exp(-water_kd * (path - sun_ref_depth));
			light *= caustic_factor(wpos, path, TIME);
		} else {
			light *= exp(water_kd * sun_ref_depth);
		}
	}
	DIFFUSE_LIGHT += light;
}
