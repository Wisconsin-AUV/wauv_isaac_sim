extends Node
## Streams the ZED images and left depth as frame stream v0 (TCP :9200,
## docs/handoff/PROTOCOLS.md) through the addons/sensor_stream addon. Read by auto_dev's
## SimSource and the godot-bridge ROS 2 node (`./sim.sh --ros-bridge`).
##
##   0  left RGB    zed.left_image, the sensor-processed image
##   1  right RGB   zed.right_image
##   2  left depth  from the raw left eye, same size, so it lines up with the left image
##
## Frames carry the seq/sim_time of their pose and each seq is captured once, so the
## stream runs at the pose rate (30 Hz). Nothing is read back with no client connected.
##
## User args: --stream-port=9200, --no-stream.

## Submodule, loaded at runtime so a clone without it still renders.
const SERVER_SCRIPT := "res://addons/sensor_stream/sensor_stream_server.gd"

const LEFT_RGB := 0
const RIGHT_RGB := 1
const LEFT_DEPTH := 2

var server: Node

var _sub: Node
var _zed: Node


func _init(sub: Node, zed: Node) -> void:
	name = "SensorBridge"
	_sub = sub
	_zed = zed


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--no-stream" in args:
		return
	if not ResourceLoader.exists(SERVER_SCRIPT):
		push_warning("[bridge] %s missing, not streaming: git submodule update --init" % SERVER_SCRIPT)
		return
	server = load(SERVER_SCRIPT).new()
	for arg in args:
		if arg.begins_with("--stream-port="):
			server.port = int(arg.get_slice("=", 1))
	add_child(server)
	# The processed images have no camera, so the eye cameras give the intrinsics and
	# say when this frame has rendered.
	server.add_color_stream(LEFT_RGB, _zed.left_image, _sub.left_camera)
	server.add_color_stream(RIGHT_RGB, _zed.right_image, _sub.right_camera)
	if RenderingServer.get_rendering_device() != null:  # no depth on gl_compatibility
		server.add_depth_stream(LEFT_DEPTH, _sub.left_viewport, _sub.left_camera)


## Once per frame, after the cameras are at this frame's pose.
func capture(seq: int, sim_time: float) -> void:
	if server:
		server.capture(seq, sim_time)


func status_line() -> String:
	if server == null:
		return "stream off"
	var n: int = server.get_client_count()
	return "stream :%d   %d client%s" % [server.port, n, "" if n == 1 else "s"]
