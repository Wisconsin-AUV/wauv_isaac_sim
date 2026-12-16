extends Node
## ZED X Mini camera model on top of the eye SubViewports from sub.gd.
##
## Each eye renders linear HDR (high) into its raw SubViewport, then a sensor pass
## (shaders/zed_sensor.gdshader) makes the 8-bit image the SDK would hand to
## perception: auto exposure, white balance, vignetting, noise, motion smear. The
## processed images are `left_image` / `right_image`; read those, not the raw eyes.
##
## The eyes are ideal pinholes with the FOV of the rectified underwater image. The
## camera sits behind a flat port, and refraction at the port narrows the 2.2 mm
## lens from about 105 deg across in air to 72.0 x 44.5 deg in water once the SDK
## rectifies it (water pinhole f = 1321.4 px at 1920x1080, 880.9 px at 1280x720;
## see tools/zed_reference.py). No lens distortion: the stream contract says rectified.
##
## User args: --zed-vfov=DEG (vertical FOV override), --zed-debug (prints exposure).

const SensorShader := preload("res://shaders/zed_sensor.gdshader")
const MeterShader := preload("res://shaders/zed_meter.gdshader")

## Vertical FOV of the rectified underwater image, from the factory calibration of
## SN59343135 and a flat port in water.
const WATER_VFOV_DEG := 44.47

@export var vfov_deg := WATER_VFOV_DEG
@export var ae_target := 0.24
@export var ae_time_constant := 0.25       ## seconds
@export var exposure_ref_ms := 4.0         ## exposure that needs no gain
@export var exposure_max_ms := 12.0
@export var gain_max := 12.0
@export var awb_strength := 0.0            ## the real camera keeps the water cast
@export var wb_gains := Vector3(1.0, 1.0, 0.93)
@export var vignette_power := 2.0
## Pixel noise of real SDK frames is under 1/255 after the camera's denoising; these
## give about that at gain 1.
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
		# Nested under the left output so it is drawn after the raw eye and before
		# the sensor pass reads it.
		left_image.add_child(_meter)
		for m in _sensor_mats:
			m.set_shader_parameter("meter", _meter.get_texture())
	_prev_basis = _sub.left_camera.global_transform.basis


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
	# A SubViewport is drawn before the viewport it sits in, so moving the raw eye
	# under its output makes the sensor pass see this frame's render, not the last.
	raw.reparent(out)
	return out


func _process(delta: float) -> void:
	_frame += 1
	var cam: Camera3D = _sub.left_camera
	var b := cam.global_transform.basis.orthonormalized()
	if delta > 0.0:
		# Angular velocity in the camera frame. Poses arrive at 30 Hz and frames may
		# come faster, so smooth it to avoid smear flicking on and off.
		var dq := Quaternion(_prev_basis.orthonormalized()).inverse() * Quaternion(b)
		var w := dq.get_axis() * dq.get_angle() / delta if dq.get_angle() > 1e-6 else Vector3.ZERO
		_omega = _omega.lerp(w, 1.0 - exp(-delta / 0.05))
	_prev_basis = b

	var size := Vector2(left_image.size)
	var f := focal_px()
	# Yaw moves the image sideways, pitch up and down; the direction of the smear
	# doesn't matter since it is centred on the pixel.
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
