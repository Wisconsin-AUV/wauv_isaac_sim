extends Node3D
## Underwater look: lighting presets, the water volume pass, and the pool materials.
##
## One water model is shared by every shader through global shader parameters
## (declared in project.godot [shader_globals], see shaders/water.gdshaderinc):
## absorption and haze between the camera and what it sees (water_volume), sunlight
## dimmed and broken into caustics on its way down (pool_tile), and the surface with
## Snell's window from below (water_surface). Godot's own fog is off, so above the
## water nothing is fogged.
##
## User args (after `--`):
##   --env=home|woollett   lighting preset (default home)
##   --quality=high|low    low is forced under gl_compatibility

const PoolScript := preload("res://scripts/pool.gd")
const VolumeShader := preload("res://shaders/water_volume.gdshader")
const SurfaceShader := preload("res://shaders/water_surface.gdshader")
const TileShader := preload("res://shaders/pool_tile.gdshader")

## Presets. Colours are linear. extinction/kd are per metre (red, green, blue).
## "home" is tuned against ZED X Mini frames from the team's indoor pool: overhead
## lamps, so light comes from nearly straight up, caustics are faint and soft, and
## the camera sees a white ceiling through Snell's window. "woollett" is the outdoor
## RoboSub pool: sun at mid-afternoon height, sharp strong caustics, blue sky.
const PRESETS := {
	"home": {
		"extinction": Vector3(0.75, 0.16, 0.12),
		"kd": Vector3(0.22, 0.06, 0.03),
		"veil": Vector3(0.0, 0.33, 0.62),
		"tile_tint": Vector3(0.85, 0.88, 0.88),
		"ambient": Vector3(1.0, 1.0, 1.0),
		"sky": Vector3(1.6, 1.6, 1.55),
		"sun_elevation": 78.0,
		"sun_azimuth": 30.0,
		"sun_energy": 1.6,
		"shadow_blur": 4.0,
		"caustic_strength": 0.3,
		"caustic_scale": 1.6,
		"caustic_blur": 0.16,
		"grout_cell": 0.05,
		"ceiling": 8.0,
	},
	"woollett": {
		"extinction": Vector3(0.42, 0.06, 0.045),
		"kd": Vector3(0.36, 0.045, 0.03),
		"veil": Vector3(0.0, 0.36, 0.55),
		"ambient": Vector3(0.75, 0.85, 1.0),
		"sky": Vector3(1.4, 2.0, 3.0),
		"sun_elevation": 55.0,
		"sun_azimuth": -30.0,
		"sun_energy": 3.5,
		"shadow_blur": 1.0,
		"caustic_strength": 0.55,
		"caustic_scale": 3.0,
		"caustic_blur": 0.02,
		"grout_cell": 0.0,
		"ceiling": 0.0,
		"tile_tint": Vector3(0.8, 0.88, 0.92),
	},
}

var preset_name := "home"
var high_quality := true
var preset: Dictionary
## Shared by the chase camera (filmic). The ZED eyes use camera_environment().
var environment: Environment
var sun: DirectionalLight3D


func _init() -> void:
	preset_name = user_arg("env", "home")
	if not PRESETS.has(preset_name):
		push_warning("[underwater] unknown --env=%s, using home" % preset_name)
		preset_name = "home"
	preset = PRESETS[preset_name]
	high_quality = is_high_quality()
	# The pool is built after this node enters the tree, so the hooks are in place.
	PoolScript.tile_material_hook = _tile_material
	PoolScript.water_material_hook = _water_material


func _ready() -> void:
	name = "UnderwaterEnv"
	_set_globals()

	environment = _make_environment(false)
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = environment
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = preset.sun_energy
	# light_color carries the water down to 1 m (pool_tile's sun_ref_depth), so props
	# with plain materials get a sensible underwater tint without a custom shader.
	var t1: Vector3 = _exp3(-preset.kd)
	sun.light_color = Color(t1.x, t1.y, t1.z)
	sun.basis = Basis.looking_at(-sun_dir_water(), Vector3.BACK)
	sun.shadow_enabled = high_quality
	sun.shadow_blur = preset.shadow_blur
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)

	var quad := MeshInstance3D.new()
	quad.name = "WaterVolume"
	var mesh := QuadMesh.new()
	mesh.size = Vector2(2.0, 2.0)
	quad.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = VolumeShader
	mat.render_priority = -100
	quad.material_override = mat
	quad.extra_cull_margin = 16384.0
	quad.ignore_occlusion_culling = true
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(quad)
	print("[underwater] env=%s quality=%s renderer=%s" % [preset_name, "high" if high_quality else "low",
		RenderingServer.get_current_rendering_method()])


## Environment for a camera. hdr_linear: no tonemapping, values above 1 kept, for the
## ZED sensor pass to expose itself.
func camera_environment() -> Environment:
	return _make_environment(true)


## Unit vector towards the sun inside the water (refracted at the surface).
func sun_dir_water() -> Vector3:
	var zenith_air := deg_to_rad(90.0 - float(preset.sun_elevation))
	var zenith_water := asin(sin(zenith_air) / 1.333)
	var az := deg_to_rad(float(preset.sun_azimuth))
	return Vector3(sin(zenith_water) * sin(az), cos(zenith_water), sin(zenith_water) * cos(az))


func _make_environment(linear: bool) -> Environment:
	var env := Environment.new()
	var sky: Vector3 = preset.sky
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(sky.x, sky.y, sky.z)
	# Props with ordinary materials see the diffuse light at mid depth; the pool
	# tiles do their own depth-dependent ambient in pool_tile.gdshader.
	var amb: Vector3 = preset.ambient * _exp3(-preset.kd)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(amb.x, amb.y, amb.z)
	env.ambient_light_energy = 0.6
	env.fog_enabled = false
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR if linear else Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.0 if linear else 0.7
	return env


func _set_globals() -> void:
	var rs := RenderingServer
	rs.global_shader_parameter_set("water_level", 0.0)
	rs.global_shader_parameter_set("water_extinction", preset.extinction)
	rs.global_shader_parameter_set("water_veil", preset.veil)
	rs.global_shader_parameter_set("water_kd", preset.kd)
	rs.global_shader_parameter_set("water_ambient", preset.ambient)
	rs.global_shader_parameter_set("water_sky", preset.sky)
	rs.global_shader_parameter_set("sun_dir_water", sun_dir_water())
	rs.global_shader_parameter_set("caustic_strength", preset.caustic_strength)
	rs.global_shader_parameter_set("caustic_scale", preset.caustic_scale)
	rs.global_shader_parameter_set("caustic_blur", preset.caustic_blur)
	rs.global_shader_parameter_set("water_ceiling", preset.ceiling)
	rs.global_shader_parameter_set("water_quality", 1 if high_quality else 0)


func _tile_material(region: Rect2, texture: Texture2D, tint: Color) -> Material:
	var m := ShaderMaterial.new()
	m.shader = TileShader
	m.set_shader_parameter("region", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
	# The preset's tile colour wins over pool.gd's tint: it was picked together with
	# the water colour to match real frames.
	m.set_shader_parameter("tint", preset.get("tile_tint", Vector3(tint.r, tint.g, tint.b)))
	m.set_shader_parameter("has_texture", texture != null)
	if texture != null:
		m.set_shader_parameter("albedo_tex", texture)
	m.set_shader_parameter("grout_cell", preset.grout_cell)
	return m


func _water_material() -> Material:
	var m := ShaderMaterial.new()
	m.shader = SurfaceShader
	return m


static func _exp3(v: Vector3) -> Vector3:
	return Vector3(exp(v.x), exp(v.y), exp(v.z))


## `--name=value` from the user args, or `default`.
static func user_arg(arg_name: String, default: String) -> String:
	var prefix := "--%s=" % arg_name
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	return default


static func is_high_quality() -> bool:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		return false
	return user_arg("quality", "high") != "low"
