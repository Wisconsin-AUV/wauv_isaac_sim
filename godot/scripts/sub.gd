extends Node3D
## The sub (team CAD, godot/assets/sub/sub.glb) + ZED X Mini stereo pair. Pure visual:
## no Godot physics; main.gd sets this node's transform from the latest received pose.
##
## Godot local axes of the sub (body FLU mapped): forward = -Z, left = -X, up = +Y.
## The origin is the CoM (COM_IN_CAD in assets/build_sub.py, an estimate).
## sub.glb comes from assets/convert_sub.py. It is loaded from disk at runtime, so a fresh
## clone works without an editor import. If it is missing or a git-lfs pointer, a box
## with the hull dimensions from assets/auv.usda (0.457 fwd x 0.575 lateral x 0.254 up)
## and a red front marker stands in.

const UnderwaterLit := preload("res://shaders/underwater_lit.gdshader")
const MODEL_PATH := "res://assets/sub/sub.glb"
## Visual layer (1-20) of the sub's own meshes. The ZED sits inside the enclosure behind
## a flat port, so the eye cameras leave this layer out of their cull_mask.
const SUB_LAYER := 20
const HULL_SIZE := Vector3(0.575, 0.254, 0.457)
## ZED mount from auv.usda: body FLU (0.2, 0, 0.05) -> Godot local (0, 0.05, -0.2).
const ZED_MOUNT := Vector3(0.0, 0.05, -0.2)

@export var eye_resolution: Vector2i = Vector2i(640, 360)  ## raise to 1280x720 if you can afford it
@export var eye_fov_deg: float = 80.0                      ## vertical FOV (ZED X Mini 2.2 mm: ~80 V)
@export var stereo_baseline: float = 0.05
@export var eye_near: float = 0.03
@export var eye_far: float = 200.0
@export var hull_color: Color = Color(0.95, 0.75, 0.15)    ## fallback box only
@export var acrylic_color: Color = Color(0.82, 0.92, 1.0, 0.12)

var left_viewport: SubViewport
var right_viewport: SubViewport
var left_camera: Camera3D
var right_camera: Camera3D
var model: Node3D  ## the loaded glb, or the fallback box
var _left_mount: Marker3D
var _right_mount: Marker3D
var _materials := {}


func _ready() -> void:
	model = _load_model()
	if model == null:
		model = _build_box()
	model.name = "Model"
	add_child(model)
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).layers = 1 << (SUB_LAYER - 1)
	_build_stereo()
	sync_cameras()


## sub.glb through GLTFDocument (load("res://...glb") needs an editor import first).
func _load_model() -> Node3D:
	if not FileAccess.file_exists(MODEL_PATH):
		push_warning("[sub] %s missing; using the placeholder box" % MODEL_PATH)
		return null
	var bytes := FileAccess.get_file_as_bytes(MODEL_PATH)
	if bytes.size() < 12 or bytes.slice(0, 4).get_string_from_ascii() != "glTF":
		push_warning("[sub] %s is not a glb (git-lfs pointer? run git lfs pull); using the placeholder box" % MODEL_PATH)
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_buffer(bytes, "", state) != OK:
		push_warning("[sub] can't parse %s; using the placeholder box" % MODEL_PATH)
		return null
	var root := doc.generate_scene(state) as Node3D
	if root == null:
		return null
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var clear := true
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src != null and src.resource_name == "acrylic":
				mi.set_surface_override_material(i, _acrylic_mat())
			else:
				clear = false
				mi.set_surface_override_material(i, _lit_mat(src))
		if clear:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root


## Opaque CAD colour -> the underwater-lit shader, so the sub sits in the pool's light.
func _lit_mat(src: Material) -> Material:
	var color := Color(0.6, 0.6, 0.6)
	var roughness := 0.6
	var metallic := 0.0
	if src is BaseMaterial3D:
		color = (src as BaseMaterial3D).albedo_color
		roughness = (src as BaseMaterial3D).roughness
		metallic = (src as BaseMaterial3D).metallic
	var key := "%s|%.2f|%.2f" % [color.to_html(), roughness, metallic]
	if not _materials.has(key):
		var m := ShaderMaterial.new()
		m.shader = UnderwaterLit
		m.set_shader_parameter("albedo", color)
		m.set_shader_parameter("roughness", roughness)
		m.set_shader_parameter("metallic", metallic)
		_materials[key] = m
	return _materials[key]


## Clear acrylic tube and front end cap: faint blue, see-through, both sides drawn.
func _acrylic_mat() -> Material:
	if not _materials.has("acrylic"):
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = acrylic_color
		m.roughness = 0.05
		m.metallic_specular = 0.6
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_materials["acrylic"] = m
	return _materials["acrylic"]


## Placeholder: a box with the hull dimensions and a red front marker.
func _build_box() -> Node3D:
	var root := Node3D.new()
	var hull_mat := StandardMaterial3D.new()
	hull_mat.albedo_color = hull_color
	hull_mat.roughness = 0.5
	var hull_mesh := BoxMesh.new()
	hull_mesh.size = HULL_SIZE
	var hull := MeshInstance3D.new()
	hull.name = "Hull"
	hull.mesh = hull_mesh
	hull.material_override = hull_mat
	root.add_child(hull)

	# Heading marker: red stripe on top at the front, plus a red nose block below the
	# camera line.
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
	root.add_child(stripe)

	var nose_mesh := PrismMesh.new()
	nose_mesh.size = Vector3(0.2, 0.08, 0.06)
	var nose := MeshInstance3D.new()
	nose.name = "FrontMarkerNose"
	nose.mesh = nose_mesh
	nose.material_override = red
	# Point the prism tip forward (-Z).
	nose.rotation_degrees = Vector3(-90, 0, 0)
	nose.position = Vector3(0, -0.09, -HULL_SIZE.z * 0.5 - 0.04)
	root.add_child(nose)
	return root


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
	cam.cull_mask &= ~(1 << (SUB_LAYER - 1))  # the eyes look out through the port, not at the sub
	cam.current = true
	vp.add_child(cam)
	add_child(vp)
	return vp


## Call after this node's transform changes so the eye cameras follow the sub.
func sync_cameras() -> void:
	if left_camera:
		left_camera.global_transform = _left_mount.global_transform
		right_camera.global_transform = _right_mount.global_transform
