extends Node
## ZED X Mini camera model on top of the eye SubViewports from sub.gd.
##
## Each eye renders into a raw SubViewport, then shaders/zed_sensor.gdshader makes the
## 8-bit image the SDK would give perception (auto exposure, white balance, vignetting,
## noise, motion smear). Read `left_image` / `right_image`, not the raw eyes.
##
## The eyes are ideal pinholes with the FOV of the rectified underwater image, read from
## krill's camera.json (config/zed_camera.json, made by tools/zed_reference.py from krill's
## own correction), so krill and the sim change together when the camera is recalibrated.
## The flat port narrows the lens from ~105 deg in air to about 71.7 x 44.2 deg in water.
## No distortion, it's rectified. The baseline comes from the same file (main.gd sets it).
##
## User args: --zed-camera=PATH (another camera.json), --zed-vfov=DEG (vertical FOV
## override), --zed-debug (prints exposure).

const SensorShader := preload("res://shaders/zed_sensor.gdshader")
const MeterShader := preload("res://shaders/zed_meter.gdshader")

## krill's camera.json, relative to the project folder.
const PROFILE_PATH := "../config/zed_camera.json"
## Used when there's no camera.json (an exported build): krill's factory + Snell profile.
const FALLBACK_PROFILE := {"vfov_deg": 44.22, "baseline_m": 0.04988, "source": "built-in"}

@export var vfov_deg: float = FALLBACK_PROFILE.vfov_deg
@export var ae_target := 0.24
@export var ae_time_constant := 0.25       ## seconds
@export var exposure_ref_ms := 4.0         ## exposure that needs no gain
@export var exposure_max_ms := 12.0
@export var gain_max := 12.0
@export var awb_strength := 0.0            ## the real camera keeps the water cast
@export var wb_gains := Vector3(1.0, 1.0, 0.93)
@export var vignette_power := 2.0
## Real SDK frames have under 1/255 of noise after denoising, these give about that at gain 1.
@export var shot_noise := 0.006
@export var read_noise := 0.002
## Gain used when there is no auto exposure (low quality).
@export var manual_gain := 0.55

var left_image: SubViewport
var right_image: SubViewport

var _sub: Node
var _high := true
var _meter: SubViewport
var _meter_mat: ShaderMaterial
var _sensor_mats: Array[ShaderMaterial] = []
var _frame := 0
var _prev_basis := Basis.IDENTITY
var _omega := Vector3.ZERO
var _debug := false
var _debug_next := 0


func _init(sub: Node, env: Node) -> void:
	_sub = sub
	name = "ZedCamera"
	_high = env.high_quality
	var profile := read_profile()
	vfov_deg = profile.vfov_deg
	print("[zed] %s: vfov %.2f deg, baseline %.2f mm" % [profile.source, vfov_deg, profile.baseline_m * 1000.0])
	var override := float(env.user_arg("zed-vfov", "0"))
	if override > 0.0:
		vfov_deg = override
	_debug = "--zed-debug" in OS.get_cmdline_user_args()
	var cam_env: Environment = env.camera_environment()
	if not _high:
		cam_env.tonemap_exposure = manual_gain
	for cam in [sub.left_camera, sub.right_camera]:
		cam.fov = vfov_deg
		cam.environment = cam_env


func _ready() -> void:
	var raw_l: SubViewport = _sub.left_viewport
	var raw_r: SubViewport = _sub.right_viewport
	left_image = _make_output("ZedLeftImage", raw_l)
	right_image = _make_output("ZedRightImage", raw_r)
	if _high:
		_meter = SubViewport.new()
		_meter.name = "ZedMeter"
		_meter.size = Vector2i(1, 1)
		_meter.use_hdr_2d = true
		_meter.transparent_bg = true
		_meter.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		_meter.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_meter_mat = ShaderMaterial.new()
		_meter_mat.shader = MeterShader
		_meter_mat.set_shader_parameter("raw", raw_l.get_texture())
		var rect := ColorRect.new()
		rect.size = Vector2(1, 1)
		rect.material = _meter_mat
		_meter.add_child(rect)
		# Under the left output so it draws between the raw eye and the sensor pass.
		left_image.add_child(_meter)
		for m in _sensor_mats:
			m.set_shader_parameter("meter", _meter.get_texture())
	_prev_basis = _sub.left_camera.global_transform.basis


## Vertical FOV and baseline of the rectified water pinhole in krill's camera.json.
## The principal point is taken as centred: the frame stream only carries centred pinholes,
## and krill's sits 7 px left of centre at 1920x1080.
static func read_profile() -> Dictionary:
	var path := ProjectSettings.globalize_path("res://").path_join(PROFILE_PATH).simplify_path()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--zed-camera="):
			path = arg.get_slice("=", 1)
	if not FileAccess.file_exists(path):
		push_warning("[zed] no camera.json at %s, using the built-in profile" % path)
		return FALLBACK_PROFILE
	var cam = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (cam is Dictionary and cam.has("left") and cam.has("height") and cam.has("baseline_m")):
		push_warning("[zed] %s isn't a krill camera.json, using the built-in profile" % path)
		return FALLBACK_PROFILE
	var fy: float = cam.left.fy
	var h: float = cam.height
	return {
		"vfov_deg": rad_to_deg(2.0 * atan(h * 0.5 / fy)),
		"baseline_m": float(cam.baseline_m),
		"source": path.get_file(),
	}


## Horizontal and vertical focal length in pixels of an output image.
func focal_px() -> float:
	return left_image.size.y * 0.5 / tan(deg_to_rad(vfov_deg) * 0.5)


func _make_output(node_name: String, raw: SubViewport) -> SubViewport:
	raw.use_hdr_2d = _high
	raw.msaa_3d = Viewport.MSAA_2X if _high else Viewport.MSAA_DISABLED
	var out := SubViewport.new()
	out.name = node_name
	out.size = raw.size
	out.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var mat := ShaderMaterial.new()
	mat.shader = SensorShader
	mat.set_shader_parameter("raw", raw.get_texture())
	mat.set_shader_parameter("raw_is_srgb", not _high)
	mat.set_shader_parameter("auto_exposure", _high)
	mat.set_shader_parameter("manual_gain", 1.0)
	mat.set_shader_parameter("smear_taps", 8 if _high else 0)
	_sensor_mats.append(mat)
	var rect := ColorRect.new()
	rect.size = Vector2(raw.size)
	rect.material = mat
	out.add_child(rect)
	add_child(out)
	# A SubViewport draws before its parent, so nesting the raw eye under its output
	# makes the sensor pass see this frame instead of the last one.
	raw.reparent(out)
	return out


func _process(delta: float) -> void:
	_frame += 1
	var cam: Camera3D = _sub.left_camera
	var b := cam.global_transform.basis.orthonormalized()
	if delta > 0.0:
		# Angular velocity in the camera frame, smoothed since poses come at 30 Hz and
		# frames can come faster, which makes the smear flicker.
		var dq := Quaternion(_prev_basis.orthonormalized()).inverse() * Quaternion(b)
		var w := dq.get_axis() * dq.get_angle() / delta if dq.get_angle() > 1e-6 else Vector3.ZERO
		_omega = _omega.lerp(w, 1.0 - exp(-delta / 0.05))
	_prev_basis = b

	var size := Vector2(left_image.size)
	var f := focal_px()
	# Yaw smears sideways, pitch up and down. Sign doesn't matter, the smear is centred.
	var smear := Vector2(_omega.y * f / size.x, _omega.x * f / size.y) * 0.001
	var tan_half := Vector2(size.x * 0.5 / f, size.y * 0.5 / f)
	for m in _sensor_mats:
		m.set_shader_parameter("frame", float(_frame % 65536))
		m.set_shader_parameter("smear_uv_per_ms", smear if _high else Vector2.ZERO)
		m.set_shader_parameter("tan_half_fov", tan_half)
		m.set_shader_parameter("ae_target", ae_target)
		m.set_shader_parameter("exposure_ref_ms", exposure_ref_ms)
		m.set_shader_parameter("exposure_max_ms", exposure_max_ms)
		m.set_shader_parameter("gain_max", gain_max)
		m.set_shader_parameter("awb_strength", awb_strength if _high else 0.0)
		m.set_shader_parameter("wb_gains", wb_gains)
		m.set_shader_parameter("vignette_power", vignette_power)
		m.set_shader_parameter("shot_noise", shot_noise)
		m.set_shader_parameter("read_noise", read_noise)
	if _meter_mat:
		var response := 1.0 if _frame < 4 else 1.0 - exp(-delta / ae_time_constant)
		_meter_mat.set_shader_parameter("response", response)
		if _debug and _frame > 20 and Time.get_ticks_msec() > _debug_next:
			_debug_next = Time.get_ticks_msec() + 2000
			var c := _meter.get_texture().get_image().get_pixel(0, 0)
			var mean := Vector3(exp(c.r), exp(c.g), exp(c.b))
			var lum := mean.dot(Vector3(0.2126, 0.7152, 0.0722))
			print("[zed] scene log-mean rgb %s  lum %.4f  total gain %.2f" % [mean, lum, ae_target / lum])
