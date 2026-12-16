extends Node3D
## Placeholder sub + ZED X Mini stereo pair. Pure visual: no Godot physics; main.gd
## sets this node's transform from the latest received pose.
##
## Godot local axes of the sub (body FLU mapped): forward = -Z, left = -X, up = +Y.
## Hull dims from assets/auv.usda: 0.457 fwd x 0.575 lateral x 0.254 up (m).

const HULL_SIZE := Vector3(0.575, 0.254, 0.457)
## ZED mount from auv.usda: body FLU (0.2, 0, 0.05) -> Godot local (0, 0.05, -0.2).
const ZED_MOUNT := Vector3(0.0, 0.05, -0.2)

@export var eye_resolution: Vector2i = Vector2i(640, 360)  ## raise to 1280x720 if you can afford it
@export var eye_fov_deg: float = 80.0                      ## vertical FOV (ZED X Mini 2.2 mm: ~80 V)
@export var stereo_baseline: float = 0.05
@export var eye_near: float = 0.03
@export var eye_far: float = 200.0
@export var hull_color: Color = Color(0.95, 0.75, 0.15)

var left_viewport: SubViewport
var right_viewport: SubViewport
var left_camera: Camera3D
var right_camera: Camera3D
var _left_mount: Marker3D
var _right_mount: Marker3D


func _ready() -> void:
	_build_body()
	_build_stereo()
	sync_cameras()


func _build_body() -> void:
	var hull_mat := StandardMaterial3D.new()
	hull_mat.albedo_color = hull_color
	hull_mat.roughness = 0.5
	var hull_mesh := BoxMesh.new()
	hull_mesh.size = HULL_SIZE
	var hull := MeshInstance3D.new()
	hull.name = "Hull"
	hull.mesh = hull_mesh
	hull.material_override = hull_mat
	add_child(hull)

	# Heading marker: red stripe on top at the front, plus a red nose block below the
	# camera line. Both sit outside the ZED's view frustum.
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.9, 0.1, 0.1)
	red.emission_enabled = true
	red.emission = Color(0.5, 0.0, 0.0)
	var stripe_mesh := BoxMesh.new()
	stripe_mesh.size = Vector3(0.35, 0.02, 0.08)
	var stripe := MeshInstance3D.new()
	stripe.name = "FrontMarkerTop"
	stripe.mesh = stripe_mesh
	stripe.material_override = red
	stripe.position = Vector3(0, HULL_SIZE.y * 0.5 + 0.01, -HULL_SIZE.z * 0.5 + 0.05)
	add_child(stripe)

	var nose_mesh := PrismMesh.new()
	nose_mesh.size = Vector3(0.2, 0.08, 0.06)
	var nose := MeshInstance3D.new()
	nose.name = "FrontMarkerNose"
	nose.mesh = nose_mesh
	nose.material_override = red
	# Point the prism tip forward (-Z), below the camera so it stays out of view.
	nose.rotation_degrees = Vector3(-90, 0, 0)
	nose.position = Vector3(0, -0.09, -HULL_SIZE.z * 0.5 - 0.04)
	add_child(nose)


func _build_stereo() -> void:
	var half_b := stereo_baseline * 0.5
	# Left eye is toward body-left = Godot -X.
	_left_mount = _make_mount("ZedLeftMount", ZED_MOUNT + Vector3(-half_b, 0, 0))
	_right_mount = _make_mount("ZedRightMount", ZED_MOUNT + Vector3(half_b, 0, 0))
	left_viewport = _make_eye_viewport("ZedLeftViewport")
	right_viewport = _make_eye_viewport("ZedRightViewport")
	left_camera = left_viewport.get_child(0) as Camera3D
	right_camera = right_viewport.get_child(0) as Camera3D


func _make_mount(node_name: String, pos: Vector3) -> Marker3D:
	var m := Marker3D.new()
	m.name = node_name
	m.position = pos  # identity rotation: looks down -Z = body forward
	add_child(m)
	return m


func _make_eye_viewport(node_name: String) -> SubViewport:
	# The SubViewport shares the main World3D (own_world_3d = false). A Camera3D
	# under a SubViewport doesn't inherit the sub's transform (SubViewport isn't a
	# Node3D), so sync_cameras() copies the mount transforms every frame.
	var vp := SubViewport.new()
	vp.name = node_name
	vp.size = eye_resolution
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_2X
	var cam := Camera3D.new()
	cam.name = "Camera"
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.fov = eye_fov_deg
	cam.near = eye_near
	cam.far = eye_far
	cam.current = true
	vp.add_child(cam)
	add_child(vp)
	return vp


## Call after this node's transform changes so the eye cameras follow the sub.
func sync_cameras() -> void:
	if left_camera:
		left_camera.global_transform = _left_mount.global_transform
		right_camera.global_transform = _right_mount.global_transform
