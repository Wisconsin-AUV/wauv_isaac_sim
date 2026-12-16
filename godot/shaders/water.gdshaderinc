// Water model shared by the water volume pass, the surface and the pool tiles.
// Values come from global shader parameters (project.godot [shader_globals]),
// which scripts/underwater_env.gd sets per preset.
//
// Light reaching the camera through L metres of water:
//   out = in * T + veil * (1 - T),   T = exp(-water_extinction * L)
// water_extinction is the beam attenuation (absorption + scattering). veil is the
// radiance of an infinitely long water path: light scattered into the line of sight.
// Light coming down from the surface fades with water_kd per metre instead, which is
// smaller than the beam attenuation because forward-scattered light still arrives.

global uniform float water_level;
global uniform vec3 water_extinction;
global uniform vec3 water_veil;
global uniform vec3 water_kd;
global uniform vec3 water_ambient;   // diffuse light just below the surface, from above
global uniform vec3 water_sky;       // sky, or ceiling between its lamps
global uniform float water_ceiling;  // ceiling height above the water, 0 = open sky
global uniform vec3 sun_dir_water;   // towards the sun, after refraction into the water
global uniform float caustic_strength;
global uniform float caustic_scale;  // caustic cells per metre at the surface
global uniform float caustic_blur;   // extra line width per metre of depth
global uniform int water_quality;    // 0 low, 1 high

const float WATER_IOR = 1.333;

// Length of the part of segment a-b that lies under the water.
float underwater_length(vec3 a, vec3 b) {
	float da = water_level - a.y;
	float db = water_level - b.y;
	float len = distance(a, b);
	if (da <= 0.0 && db <= 0.0) {
		return 0.0;
	}
	if (da >= 0.0 && db >= 0.0) {
		return len;
	}
	return len * max(da, db) / abs(da - db);
}

vec3 water_transmittance(float L) {
	return exp(-water_extinction * L);
}

vec3 water_apply(vec3 color, float L) {
	vec3 t = water_transmittance(L);
	return color * t + water_veil * (1.0 - t);
}

vec2 water_hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

// Distance to the nearest cell edge of an animated Voronoi pattern. Refraction through
// a rippled surface bunches light into a net of bright lines; the cell edges stand in
// for those lines.
float caustic_edge(vec2 p, float t) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	float f1 = 8.0;
	float f2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = water_hash2(ip + g);
			o = 0.5 + 0.42 * sin(t + 6.2831 * o);
			float d = length(g + o - fp);
			if (d < f1) {
				f2 = f1;
				f1 = d;
			} else if (d < f2) {
				f2 = d;
			}
		}
	}
	return f2 - f1;
}

// Multiplier on direct sunlight for a point `depth_path` metres (along the refracted
// sun ray) below the surface. Averages to 1, so caustics move light around rather
// than add it: cells get (1 - k) of the light and the lines the rest. Lines widen
// with depth as the focus of the ripple lenses spreads, which lowers their peak.
float caustic_factor(vec3 world_pos, float depth_path, float time) {
	if (caustic_strength <= 0.0 || depth_path <= 0.0) {
		return 1.0;
	}
	// Where this point's sunlight came through the surface, in caustic cells.
	vec2 s = (world_pos.xz + sun_dir_water.xz / max(sun_dir_water.y, 0.1) * (water_level - world_pos.y)) * caustic_scale;
	// Bend the straight cell edges into the curved lines real caustics have.
	s += 0.25 * vec2(sin(s.y * 1.7 + time * 0.6), sin(s.x * 1.9 - time * 0.5));
	float w = 0.03 + caustic_blur * depth_path;
	float l = 1.0 - smoothstep(0.0, w, caustic_edge(s, time * 0.8));
	if (water_quality > 0) {
		float l2 = 1.0 - smoothstep(0.0, w, caustic_edge(s * 1.31 + vec2(17.3, 5.1), 2.0 - time * 0.6));
		l = 0.5 * (l + l2);
	}
	// Mean of l over the pattern, measured numerically for these cells.
	float mean = 1.3 * w * (1.0 - 0.5 * w);
	float k = clamp(caustic_strength * exp(-depth_path / 10.0), 0.0, 1.0);
	return (1.0 - k) + k * l / mean;
}

// Downwelling diffuse light on a surface with world normal n, at the given depth.
// Faces looking up get the full sky; vertical walls about half; floors seen from
// below a little light scattered back up.
vec3 water_ambient_at(float depth, vec3 n) {
	float up = clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
	return water_ambient * exp(-water_kd * max(depth, 0.0)) * mix(0.15, 1.0, up);
}

// Radiance coming down towards the water from direction dir (unit, pointing up, in
// air) at surface point p. Indoors a white ceiling with a grid of lamp panels;
// outdoors a sky that brightens towards the horizon, plus the sun.
vec3 above_water_radiance(vec3 p, vec3 dir) {
	float up = max(dir.y, 0.0);
	if (water_ceiling > 0.0) {
		if (up < 0.05) {
			return water_sky * 0.35;  // the far walls of the hall
		}
		vec2 h = p.xz + dir.xz / up * water_ceiling;
		vec2 cell = abs(fract(h / vec2(6.0, 4.0)) - 0.5) * vec2(6.0, 4.0);
		float lamp = step(cell.x, 0.7) * step(cell.y, 0.3);
		return water_sky * (mix(0.35, 1.0, smoothstep(0.05, 0.4, up)) + 6.0 * lamp);
	}
	vec3 sun_h = vec3(sun_dir_water.x, 0.0, sun_dir_water.z) * WATER_IOR;
	vec3 sun_air = vec3(sun_h.x, sqrt(max(1.0 - dot(sun_h, sun_h), 0.0)), sun_h.z);
	vec3 sky = water_sky * mix(1.6, 1.0, sqrt(up));
	return sky + vec3(60.0) * smoothstep(0.9995, 0.9999, dot(dir, sun_air));
}
