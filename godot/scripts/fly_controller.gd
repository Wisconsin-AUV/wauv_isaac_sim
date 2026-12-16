extends Node
## --fly: drive the sub around with the keyboard and mouse instead of the physics
## server, to look at a scene. Network poses are ignored while it's on.
##
##   W/S forward/back   A/D left/right   Space/E up   Ctrl/Q down
##   mouse or arrow keys turn and pitch (click to grab the mouse, Esc to let go)
##   Shift faster       R level out

@export var speed := 0.8            ## m/s, about what the sub does
@export var fast_multiplier := 4.0
@export var turn_rate := 1.2        ## rad/s for the arrow keys
@export var mouse_sensitivity := 0.003

var _sub: Node3D
var _yaw := 0.0
var _pitch := 0.0


func _init(sub: Node3D) -> void:
	name = "FlyController"
	_sub = sub


func _ready() -> void:
	_yaw = _sub.rotation.y
	_pitch = _sub.rotation.x


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventKey and event.pressed and event.keycode == KEY_R:
		_pitch = 0.0
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_yaw -= event.relative.x * mouse_sensitivity
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, -1.4, 1.4)


func step(delta: float) -> void:
	_yaw += (float(Input.is_key_pressed(KEY_LEFT)) - float(Input.is_key_pressed(KEY_RIGHT))) * turn_rate * delta
	_pitch = clampf(_pitch + (float(Input.is_key_pressed(KEY_UP)) - float(Input.is_key_pressed(KEY_DOWN)))
		* turn_rate * delta, -1.4, 1.4)
	_sub.rotation = Vector3(_pitch, _yaw, 0.0)
	# Move in the sub's heading but keep up/down vertical, like a sub holding depth.
	var heading := Basis(Vector3.UP, _yaw)
	var v := Vector3(
		float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
		float(Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_E))
			- float(Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_Q)),
		float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W)))
	var s := speed * (fast_multiplier if Input.is_key_pressed(KEY_SHIFT) else 1.0)
	var p := _sub.position + heading * v * s * delta
	# Stay in the pool: 50 x 25 m, floor at -2.134, a little under the surface.
	p.x = clampf(p.x, -12.2, 12.2)
	p.z = clampf(p.z, -24.7, 24.7)
	p.y = clampf(p.y, -1.95, -0.1)
	_sub.position = p
