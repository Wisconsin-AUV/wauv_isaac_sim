extends Node3D
## WAUV Godot renderer: builds the whole scene in code, places the sub at the newest
## pose received over UDP from wauv_sim/server.py, renders the ZED stereo pair, and
## hands both eyes to the (stubbed) ROS bridge once per frame.
##
## Command-line user args (after `--`):
##   --port=9100              UDP port to listen on
##   --view=zed|chase         initial main-window view
##   --eye-res=1280x720       ZED eye SubViewport resolution (default 640x360)
##   --debug-pose             print received poses + resulting Godot transform
##   --screenshot=/abs.png    render a few frames, save main window (+ _left/_right eye PNGs), quit
##   --quit-after-sec=N       quit after N seconds (for headless smoke tests)

const PoseReceiverScript := preload("res://scripts/pose_receiver.gd")
const PoolScript := preload("res://scripts/pool.gd")
const SubScript := preload("res://scripts/sub.gd")
const RosBridgeStubScript := preload("res://scripts/ros_bridge_stub.gd")

## Spawn pose when no packet has arrived yet: world (0, 0, -0.5) -> Godot (0, -0.5, 0).
const SPAWN_WORLD := Vector3(0.0, 0.0, -0.5)

@export_group("Network")
@export var port: int = 9100
@export var stale_after_sec: float = 1.0

@export_group("Underwater look")
## The whole "underwater shader": background + ambient + exponential fog, all blue-green.
@export var water_background: Color = Color(0.04, 0.2, 0.25)
@export var fog_color: Color = Color(0.1, 0.38, 0.45)
@export_range(0.0, 0.5, 0.001) var fog_density: float = 0.035
@export var ambient_color: Color = Color(0.6, 0.8, 0.85)
@export_range(0.0, 4.0, 0.01) var ambient_energy: float = 0.35
@export_range(0.0, 8.0, 0.01) var sun_energy: float = 0.8

@export_group("Chase camera")
@export var chase_offset: Vector3 = Vector3(0.0, 0.35, 1.6)  ## in the sub's yaw frame: +Y up, +Z behind
@export var chase_smoothing: float = 6.0                     ## higher = snappier
@export var chase_fov_deg: float = 70.0

@export_group("Debug")
@export var debug_pose: bool = false

enum View { ZED_LEFT, CHASE }

var receiver: PoseReceiverScript
var sub: SubScript
var ros_stub: RosBridgeStubScript
var chase_cam: Camera3D
var zed_display: TextureRect
var hud: Label
var view: View = View.ZED_LEFT

var _screenshot_path := ""
var _eye_res := Vector2i.ZERO
var _quit_after_sec := -1.0
var _elapsed := 0.0
var _frames := 0
var _chase_initialized := false
var _chase_yaw_basis := Basis.IDENTITY
var _last_debug_msec := -100000
var _screenshot_taken := false


func _ready() -> void:
	_parse_user_args()
	if DisplayServer.get_name() == "headless":
		Engine.max_fps = 60  # don't spin a core at 100% in headless smoke tests

	_build_environment()

	var pool: Node3D = PoolScript.new()
	pool.name = "Pool"
	add_child(pool)

	sub = SubScript.new()
	if _eye_res.x > 0 and _eye_res.y > 0:
		sub.eye_resolution = _eye_res
	sub.name = "Sub"
	sub.position = PoseReceiverScript.world_to_godot_position(SPAWN_WORLD.x, SPAWN_WORLD.y, SPAWN_WORLD.z)
	add_child(sub)

	chase_cam = Camera3D.new()
	chase_cam.name = "ChaseCamera"
	chase_cam.fov = chase_fov_deg
	chase_cam.near = 0.05
	chase_cam.far = 300.0
	add_child(chase_cam)

	receiver = PoseReceiverScript.new()
	receiver.name = "PoseReceiver"
	receiver.port = port
	add_child(receiver)

	ros_stub = RosBridgeStubScript.new()
	ros_stub.name = "RosBridgeStub"
	add_child(ros_stub)

	_build_hud()
	_update_chase(0.0, true)
	_set_view(view)


func _parse_user_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			port = int(arg.get_slice("=", 1))
		elif arg.begins_with("--eye-res="):
			var wh := arg.get_slice("=", 1).split("x")
			if wh.size() == 2 and wh[0].is_valid_int() and wh[1].is_valid_int():
				_eye_res = Vector2i(int(wh[0]), int(wh[1]))
		elif arg == "--debug-pose":
			debug_pose = true
		elif arg.begins_with("--view="):
			view = View.CHASE if arg.get_slice("=", 1) == "chase" else View.ZED_LEFT
		elif arg.begins_with("--screenshot="):
			_screenshot_path = arg.get_slice("=", 1)
		elif arg.begins_with("--quit-after-sec="):
			_quit_after_sec = float(arg.get_slice("=", 1))


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = water_background
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = ambient_color
	env.ambient_light_energy = ambient_energy
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = fog_color
	env.fog_light_energy = 1.0
	env.fog_density = fog_density
	env.fog_sky_affect = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = sun_energy
	sun.rotation_degrees = Vector3(-55.0, -30.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	zed_display = TextureRect.new()
	zed_display.name = "ZedLeftDisplay"
	zed_display.set_anchors_preset(Control.PRESET_FULL_RECT)
	zed_display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	zed_display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	zed_display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zed_display.texture = sub.left_viewport.get_texture()
	layer.add_child(zed_display)

	hud = Label.new()
	hud.name = "HudLabel"
	hud.position = Vector2(10, 8)
	hud.add_theme_color_override("font_color", Color.WHITE)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 5)
	layer.add_child(hud)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.keycode == KEY_C:
		_set_view(View.CHASE if view == View.ZED_LEFT else View.ZED_LEFT)


func _set_view(v: View) -> void:
	view = v
	if view == View.CHASE:
		zed_display.visible = false
		chase_cam.make_current()
	else:
		# Main window just displays the left eye's SubViewport texture; with no
		# current camera the main viewport doesn't render the 3D scene a second time.
		zed_display.visible = true
		chase_cam.clear_current(false)


func _process(delta: float) -> void:
	_elapsed += delta
	_frames += 1

	if receiver.poll():
		sub.global_position = receiver.godot_position
		sub.quaternion = receiver.godot_rotation
		if debug_pose:
			_debug_print_pose()
	sub.sync_cameras()
	_update_chase(delta, false)
	_update_hud()

	# Once per rendered frame, stamped with the pose's sim time.
	ros_stub.publish_stereo(sub.left_viewport, sub.right_viewport, receiver.sim_time)

	if _screenshot_path != "" and not _screenshot_taken and _frames >= 30:
		_screenshot_taken = true
		_take_screenshot()
	if _quit_after_sec > 0.0 and _elapsed >= _quit_after_sec:
		print("[main] quit-after-sec reached (%.1f s, %d frames)" % [_elapsed, _frames])
		get_tree().quit()


func _update_chase(delta: float, snap: bool) -> void:
	# Follow the sub's yaw only (no roll/pitch) so the chase view stays level.
	var fwd: Vector3 = -sub.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 1e-4:
		fwd = fwd.normalized()
		_chase_yaw_basis = Basis.looking_at(fwd, Vector3.UP)
	var target: Vector3 = sub.global_position
	var desired := target + _chase_yaw_basis * chase_offset
	if snap or not _chase_initialized:
		chase_cam.global_position = desired
		_chase_initialized = true
	else:
		var a := 1.0 - exp(-chase_smoothing * delta)
		chase_cam.global_position = chase_cam.global_position.lerp(desired, a)
	if not chase_cam.global_position.is_equal_approx(target):
		chase_cam.look_at(target + Vector3(0, 0.1, 0), Vector3.UP)


func _update_hud() -> void:
	var view_name := "ZED X Mini left (%dx%d)" % [sub.left_viewport.size.x, sub.left_viewport.size.y] \
		if view == View.ZED_LEFT else "chase"
	var lines := PackedStringArray()
	lines.append("view: %s   [C] toggle" % view_name)
	var stale: bool = receiver.last_rx_msec < 0 \
		or (Time.get_ticks_msec() - receiver.last_rx_msec) > int(stale_after_sec * 1000.0)
	if stale:
		lines.append("waiting for server on :%d" % port)
	if receiver.has_pose:
		lines.append("seq %d   sim_time %.3f s   %.1f pkt/s" % [receiver.seq, receiver.sim_time, receiver.packets_per_sec])
	else:
		lines.append("no pose yet (sub at spawn)")
	hud.text = "\n".join(lines)


func _debug_print_pose() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_debug_msec < 250:
		return
	_last_debug_msec = now
	var b: Basis = sub.global_transform.basis
	var q: Vector4 = receiver.world_quat_wxyz
	print("[pose] seq=%d t=%.3f rate=%.1fpkt/s world_pos=%s quat_wxyz=(%.4f, %.4f, %.4f, %.4f) -> godot_pos=%s fwd(-Z)=%s left(-X)=%s up(+Y)=%s" % [
		receiver.seq, receiver.sim_time, receiver.packets_per_sec, _v3(receiver.world_position), q.x, q.y, q.z, q.w,
		_v3(sub.global_position), _v3(-b.z), _v3(-b.x), _v3(b.y)])


static func _v3(v: Vector3) -> String:
	return "(%.3f, %.3f, %.3f)" % [v.x, v.y, v.z]


func _take_screenshot() -> void:
	if DisplayServer.get_name() == "headless":
		push_warning("[main] --screenshot ignored: headless display server has no renderer")
		get_tree().quit()
		return
	await RenderingServer.frame_post_draw
	var base := _screenshot_path.get_basename()
	var err := get_viewport().get_texture().get_image().save_png(_screenshot_path)
	sub.left_viewport.get_texture().get_image().save_png(base + "_left.png")
	sub.right_viewport.get_texture().get_image().save_png(base + "_right.png")
	print("[main] screenshot saved: %s (err=%d) + _left/_right eye images" % [_screenshot_path, err])
	get_tree().quit()
