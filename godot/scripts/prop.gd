extends Node3D
## Base for RoboSub props (godot/props/*.gd). A prop builds itself from primitives in
## _build(), at real size, in metres.
##
## Prop frame. Godot local axes, same as the rest of the renderer: +Y up, and the
## prop's front (the side a sub approaches from in a scenario at yaw 0) faces +Z.
## In world terms (scenarios, props.json, server.py: x forward, y left, z up), the
## front faces world -x, so a sub at the origin looking down +x sees the front of a
## yaw-0 prop placed further along +x. Each prop's origin is documented in its script
## and in scenarios/props.json ("origin").
##
## Labels for synthetic data (06): call add_label() for every part perception has a
## class for. get_labels() gives each one as an oriented box in Godot world space,
## and every mesh of a labelled part carries meta "wauv_label_id" for a segmentation
## pass.
##
## Extend with `extends "res://scripts/prop.gd"`. Class names (class_name) are avoided
## on purpose: the global class cache only exists after the editor has scanned the
## project, and a fresh clone is run straight from the command line.

const UnderwaterLit := preload("res://shaders/underwater_lit.gdshader")

const IN := 0.0254
const FT := 0.3048
## Outside diameters of schedule 40 PVC pipe by nominal size (inches), in metres.
## Nominal size is not the diameter: 1/2" pipe is 0.840" across.
const PVC_OD := {
	"1/2": 0.840 * IN,
	"3/4": 1.050 * IN,
	"1": 1.315 * IN,
	"1-1/4": 1.660 * IN,
	"1-1/2": 1.900 * IN,
	"2": 2.375 * IN,
}
const PVC_WHITE := Color(0.92, 0.92, 0.9)

## Which version of the prop to build (e.g. the gate's sign sides). Set before the
## prop enters the tree; scenario.gd sets it from the scenario's "variant".
var variant := ""
var prop_type := ""

static var _next_label_id := 1
var _labels: Array[Dictionary] = []
var _materials := {}


func _ready() -> void:
	_build()


## Override: build the prop's meshes and labels.
func _build() -> void:
	pass


## Every labelled part as {class, id, prop, transform, size}: `transform` is the box's
## centre and axes in Godot world space, `size` its full extent along those axes.
func get_labels() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l in _labels:
		var node: Node3D = l.node
		var box: AABB = l.box
		var t: Transform3D = node.global_transform * Transform3D(Basis.IDENTITY, box.get_center())
		out.append({"class": l["class"], "id": l.id, "prop": prop_type, "transform": t, "size": box.size})
	return out


## Register a labelled part. `box` is in `node`'s local space (default: the prop).
## Meshes under `node` (or listed in `meshes`) get the label id as meta.
func add_label(cls: String, box: AABB, node: Node3D = null, meshes: Array = []) -> int:
	var id := _next_label_id
	_next_label_id += 1
	var n: Node3D = node if node != null else self
	_labels.append({"class": cls, "id": id, "node": n, "box": box})
	var tagged: Array = meshes.duplicate()
	if node != null:
		tagged.append_array(node.find_children("*", "MeshInstance3D", true, false))
		if node is MeshInstance3D:
			tagged.append(node)
	for m in tagged:
		(m as Node).set_meta("wauv_label_id", id)
	return id


## Underwater-lit material of one colour; cached per colour/roughness/metallic.
func mat(color: Color, roughness := 0.7, metallic := 0.0) -> ShaderMaterial:
	var key := "%s|%.3f|%.3f" % [color.to_html(), roughness, metallic]
	if _materials.has(key):
		return _materials[key]
	var m := ShaderMaterial.new()
	m.shader = UnderwaterLit
	m.set_shader_parameter("albedo", color)
	m.set_shader_parameter("roughness", roughness)
	m.set_shader_parameter("metallic", metallic)
	_materials[key] = m
	return m


## Underwater-lit material with a texture (a printed image). `path` is res://.
func tex_mat(path: String, roughness := 0.5, tint := Color.WHITE) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = UnderwaterLit
	m.set_shader_parameter("albedo", tint)
	m.set_shader_parameter("roughness", roughness)
	var t := load_texture(path)
	if t != null:
		m.set_shader_parameter("albedo_tex", t)
		m.set_shader_parameter("has_texture", true)
	return m


## A box of `size` centred at `center` (prop-local Godot coords).
func add_box(size: Vector3, center: Vector3, material: Material, parent: Node3D = null,
		node_name := "") -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _add(mesh, material, Transform3D(Basis.IDENTITY, center), parent, node_name)


## A cylinder (pipe) of outside diameter `od` from point a to point b.
func add_pipe(od: float, a: Vector3, b: Vector3, material: Material, parent: Node3D = null,
		node_name := "") -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = od * 0.5
	mesh.bottom_radius = od * 0.5
	mesh.height = a.distance_to(b)
	mesh.radial_segments = 20
	mesh.rings = 1
	var y := (b - a).normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var basis := Basis(x, y, x.cross(y))
	return _add(mesh, material, Transform3D(basis, (a + b) * 0.5), parent, node_name)


## A flat printed panel of `size` (width, height) facing +Z at `center`, showing the
## image at `path`, optionally with a back face of `back` material.
func add_print(size: Vector2, center: Vector3, path: String, parent: Node3D = null,
		node_name := "", thickness := 0.003, back: Material = null) -> MeshInstance3D:
	var root := add_box(Vector3(size.x, size.y, thickness), center,
		back if back != null else mat(Color(0.95, 0.95, 0.95), 0.6), parent, node_name)
	var quad := QuadMesh.new()
	quad.size = size
	var face := MeshInstance3D.new()
	face.name = "Print"
	face.mesh = quad
	face.material_override = tex_mat(path)
	face.position = Vector3(0, 0, thickness * 0.5 + 0.0005)
	root.add_child(face)
	return root


func _add(mesh: Mesh, material: Material, xf: Transform3D, parent: Node3D, node_name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	if node_name != "":
		mi.name = node_name
	mi.mesh = mesh
	mi.material_override = material
	mi.transform = xf
	(parent if parent != null else self).add_child(mi)
	return mi


## Loads a PNG/JPG from disk so a fresh clone works before the editor has imported
## anything; falls back to the imported resource.
static func load_texture(path: String) -> Texture2D:
	if FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		var img := Image.new()
		var ok := ERR_FILE_UNRECOGNIZED
		if path.to_lower().ends_with(".png"):
			ok = img.load_png_from_buffer(bytes)
		elif path.to_lower().ends_with(".jpg") or path.to_lower().ends_with(".jpeg"):
			ok = img.load_jpg_from_buffer(bytes)
		if ok == OK:
			img.generate_mipmaps()
			return ImageTexture.create_from_image(img)
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	push_warning("[prop] can't load %s (missing or a git-lfs pointer?)" % path)
	return null
