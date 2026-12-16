extends Node
## ROS bridge STUB: pretends to publish the ZED X Mini stereo images to ROS 2.
##
## ---------------------------------------------------------------------------
## Intended real implementation (not built yet):
##
##   1. Async GPU readback. Each rendered frame, request the left/right
##      SubViewport color textures with RenderingDevice.texture_get_data_async()
##      (Forward+/Mobile) so the main thread never stalls on the GPU. Never use
##      Viewport.get_texture().get_image() per frame: it is a synchronous
##      GPU->CPU copy and will tank the frame rate.
##   2. Shared memory ring buffer. The readback callback copies the raw RGBA8
##      bytes plus a small header (seq, sim_time stamp, width, height, stride,
##      encoding, eye) into a POSIX shared-memory ring buffer (e.g.
##      /dev/shm/wauv_zed, N slots, single writer, lock-free seq counters).
##      The engine never links against ROS.
##   3. Separate C++ ROS 2 node (rclcpp) maps the same shm segment, waits for
##      new slots, and publishes zed_wrapper-compatible topics, stamped with the
##      *sim time* from the header (and publishes /clock or relies on the
##      physics server's /clock with use_sim_time:=true):
##        /zed/zed_node/left/image_rect_color   (sensor_msgs/Image, bgra8)
##        /zed/zed_node/right/image_rect_color  (sensor_msgs/Image, bgra8)
##        /zed/zed_node/left/camera_info, /zed/zed_node/right/camera_info
##      frame_ids: zed_left_camera_optical_frame / zed_right_camera_optical_frame,
##      intrinsics derived from the Godot camera FOV + resolution, 0.05 m baseline.
##
## This stub only counts calls and prints once per second. It does NOT read
## back any pixels.
## ---------------------------------------------------------------------------

const LEFT_TOPIC := "/zed/zed_node/left/image_rect_color"
const RIGHT_TOPIC := "/zed/zed_node/right/image_rect_color"

@export var enabled: bool = true
@export var print_interval_sec: float = 1.0

var publish_count: int = 0      ## total calls
var last_stamp: float = 0.0
var rate_hz: float = 0.0

var _window_count := 0
var _window_t0_msec := -1


## Called once per rendered frame with both eye viewports and the pose's sim_time.
func publish_stereo(left_vp: SubViewport, right_vp: SubViewport, stamp: float) -> void:
	if not enabled or left_vp == null or right_vp == null:
		return
	publish_count += 1
	_window_count += 1
	last_stamp = stamp
	var now := Time.get_ticks_msec()
	if _window_t0_msec < 0:
		_window_t0_msec = now
		return
	var dt := (now - _window_t0_msec) / 1000.0
	if dt > 3.0 * print_interval_sec:
		# Long stall (startup shader compile, window drag): restart the window.
		_window_count = 0
		_window_t0_msec = now
	elif dt >= print_interval_sec:
		rate_hz = _window_count / dt
		print("[ros_stub] would publish %s + right @ %.1f Hz, stamp=%.3f (%dx%d)" % [
			LEFT_TOPIC, rate_hz, stamp, left_vp.size.x, left_vp.size.y])
		_window_count = 0
		_window_t0_msec = now
