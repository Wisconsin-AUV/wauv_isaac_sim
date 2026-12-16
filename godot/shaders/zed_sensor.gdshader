// ZED X Mini image pipeline applied to a rendered (rectified, distortion-free) eye.
// In order: motion smear during the exposure, auto exposure split into exposure time
// and analog gain, white balance, lens/port vignetting, sensor noise, then the
// camera's sRGB-like tone curve. The 8-bit output viewport does the quantisation.
shader_type canvas_item;
render_mode blend_disabled;

uniform sampler2D raw : filter_linear, repeat_disable;
uniform bool raw_is_srgb = false;     // non-HDR viewports hold sRGB-encoded values
uniform sampler2D meter : filter_nearest, repeat_disable;
uniform bool auto_exposure = true;
uniform float manual_gain = 1.0;      // total gain when auto_exposure is off
uniform float ae_target = 0.2;        // linear mean luminance the AE aims for
uniform float exposure_ref_ms = 4.0;  // exposure time that gives gain 1
uniform float exposure_max_ms = 16.0; // can't exceed the frame time
uniform float exposure_min_ms = 0.1;
uniform float gain_max = 16.0;
// Image motion in UV per millisecond of exposure, from the camera's angular velocity.
uniform vec2 smear_uv_per_ms = vec2(0.0);
uniform int smear_taps = 8;
uniform vec3 wb_gains = vec3(1.0);
uniform float awb_strength = 0.0;     // 0 fixed white balance, 1 full grey world
// cos^k falloff with the angle off the optical axis (in water, so it is mild).
uniform float vignette_power = 2.0;
uniform vec2 tan_half_fov = vec2(0.73, 0.41);
// Noise in linear output units at analog gain 1. Shot noise grows with
// sqrt(signal * gain), read noise with the gain.
uniform float shot_noise = 0.006;
uniform float read_noise = 0.002;
// The SDK image is soft: demosaicing, denoising and H.264. Blur radius in pixels.
uniform float softness = 0.5;
uniform float frame = 0.0;

uvec3 pcg3d(uvec3 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return v;
}

vec3 gauss3(vec2 px) {
	uvec3 h1 = pcg3d(uvec3(uvec2(px), uint(frame)));
	uvec3 h2 = pcg3d(h1 ^ uvec3(0x9e3779b9u));
	vec3 u1 = max(vec3(h1) / 4294967295.0, vec3(1e-7));
	vec3 u2 = vec3(h2) / 4294967295.0;
	return sqrt(-2.0 * log(u1)) * cos(6.2831853 * u2);
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

vec3 to_srgb(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

vec3 sample_raw(vec2 uv) {
	vec3 c = texture(raw, uv).rgb;
	return raw_is_srgb ? to_linear(c) : c;
}

void fragment() {
	float total = manual_gain;
	vec3 mean = vec3(1.0);
	if (auto_exposure) {
		mean = exp(texelFetch(meter, ivec2(0), 0).rgb);
		total = ae_target / max(dot(mean, vec3(0.2126, 0.7152, 0.0722)), 1e-4);
	}
	// Longer exposure first, then analog gain once the exposure time runs out.
	float t_ms = clamp(total * exposure_ref_ms, exposure_min_ms, exposure_max_ms);
	float gain = clamp(total * exposure_ref_ms / t_ms, 1.0, gain_max);
	total = gain * t_ms / exposure_ref_ms;

	vec2 smear = smear_uv_per_ms * t_ms;
	vec3 c;
	vec2 smear_px = smear / SCREEN_PIXEL_SIZE;
	if (smear_taps > 1 && dot(smear_px, smear_px) > 0.25) {
		c = vec3(0.0);
		for (int k = 0; k < smear_taps; k++) {
			c += sample_raw(UV + smear * (float(k) / float(smear_taps - 1) - 0.5));
		}
		c /= float(smear_taps);
	} else {
		vec2 o = SCREEN_PIXEL_SIZE * softness;
		c = 0.25 * (sample_raw(UV + vec2(o.x, o.y)) + sample_raw(UV + vec2(-o.x, o.y))
				+ sample_raw(UV + vec2(o.x, -o.y)) + sample_raw(UV + vec2(-o.x, -o.y)));
	}
	c *= total;

	if (awb_strength > 0.0) {
		float grey = dot(mean, vec3(0.2126, 0.7152, 0.0722));
		c *= mix(vec3(1.0), grey / max(mean, vec3(1e-4)), awb_strength);
	}
	c *= wb_gains;

	vec2 tan_xy = (UV * 2.0 - 1.0) * tan_half_fov;
	float cos_a = inversesqrt(1.0 + dot(tan_xy, tan_xy));
	c *= pow(cos_a, vignette_power);

	vec3 sigma = sqrt(max(c, vec3(0.0)) * gain * shot_noise * shot_noise + read_noise * read_noise * gain * gain);
	c += sigma * gauss3(FRAGCOORD.xy);

	COLOR = vec4(to_srgb(c), 1.0);
}
