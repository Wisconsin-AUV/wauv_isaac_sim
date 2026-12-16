// Ordinary opaque material (colour or texture, roughness, metallic) lit the way the pool
// tiles are: sunlight dimmed along its refracted path down from the surface and broken
// up by caustics, and diffuse light from above that fades with depth. For props and
// the sub, so they sit in the same light as the pool. scripts/prop.gd makes these.
shader_type spatial;
render_mode ambient_light_disabled;

#include "res://shaders/water.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_texture = false;
uniform vec2 uv_scale = vec2(1.0);
uniform float roughness = 0.7;
uniform float metallic = 0.0;
uniform vec3 emission : source_color = vec3(0.0);
uniform float sun_ref_depth = 1.0;  // the sun's light_color already includes 1 m of water

varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	UV *= uv_scale;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 a = albedo;
	if (has_texture) {
		a *= texture(albedo_tex, UV);
	}
	ALBEDO = a.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	float depth = water_level - wpos.y;
	vec3 n = normalize(wnormal) * (FRONT_FACING ? 1.0 : -1.0);
	vec3 amb = depth > 0.0 ? water_ambient_at(depth, n)
			: water_ambient * mix(0.15, 1.0, clamp(n.y * 0.5 + 0.5, 0.0, 1.0));
	EMISSION = a.rgb * amb * (1.0 - metallic * 0.8) + emission;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	vec3 l = ndl * ATTENUATION * LIGHT_COLOR / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		float depth = water_level - wpos.y;
		if (depth > 0.0) {
			float path = depth / max(sun_dir_water.y, 0.1);
			l *= exp(-water_kd * (path - sun_ref_depth)) * caustic_factor(wpos, path, TIME);
		} else {
			l *= exp(water_kd * sun_ref_depth);
		}
	}
	DIFFUSE_LIGHT += l * (1.0 - metallic);
	// Cheap Blinn-Phong highlight so wet plastic and metal catch the light.
	vec3 h = normalize(VIEW + LIGHT);
	float shin = exp2(10.0 * (1.0 - roughness) + 1.0);
	SPECULAR_LIGHT += l * pow(clamp(dot(NORMAL, h), 0.0, 1.0), shin) * (shin + 8.0) / 25.0
			* mix(0.04, 1.0, metallic);
}
