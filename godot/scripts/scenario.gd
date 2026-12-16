extends Node3D
## Loads a scenario (scenario v0 in docs/handoff/PROTOCOLS.md) and places its props.
##
## scenarios/<name>.json lists props by type, world position (x forward, y left, z up,
## metres) and yaw; scenarios/props.json says which Godot scene each type is. A type
## missing from the catalog falls back to res://props/<type>.tscn, so a new prop can
## be tried before it is catalogued.
##
## User arg: --scenario=NAME (a file in scenarios/, or a path to a .json).

const PoseReceiverScript := preload("res://scripts/pose_receiver.gd")

var scenario_name := ""
var spawn_world := Vector3(0, 0, -0.5)
var spawn_yaw_deg := 0.0
var has_spawn := false
var props: Array[Node3D] = []


func _init(name_or_path: String) -> void:
	name = "Scenario"
	scenario_name = name_or_path


func _ready() -> void:
	var path := _resolve(scenario_name)
	var scen = _read_json(path)
	if typeof(scen) != TYPE_DICTIONARY:
		push_error("[scenario] can't read %s" % path)
		return
	if int(scen.get("version", 0)) != 0:
		push_error("[scenario] %s: version %s not supported (want 0)" % [path, scen.get("version")])
		return
	var catalog_path := path.get_base_dir().path_join("props.json")
	if not FileAccess.file_exists(catalog_path):
		catalog_path = scenarios_dir().path_join("props.json")
	var catalog = _read_json(catalog_path)
	if typeof(catalog) == TYPE_DICTIONARY:
		catalog = catalog.get("props", catalog)
	else:
		catalog = {}
	if scen.has("spawn"):
		var s: Dictionary = scen.spawn
		var p: Array = s.get("pos", [0, 0, -0.5])
		spawn_world = Vector3(p[0], p[1], p[2])
		spawn_yaw_deg = float(s.get("yaw_deg", 0.0))
		has_spawn = true
	for i in scen.get("props", []).size():
		var p: Dictionary = scen.props[i]
		var type := str(p.get("type", ""))
		var entry: Dictionary = catalog.get(type, {})
		var scene_path := str(entry.get("scene", "res://props/%s.tscn" % type))
		if not ResourceLoader.exists(scene_path):
			push_error("[scenario] no scene for prop type %s (%s)" % [type, scene_path])
			continue
		var prop: Node3D = (load(scene_path) as PackedScene).instantiate()
		prop.name = "%s_%d" % [type, i]
		if "variant" in prop:
			prop.variant = str(p.get("variant", ""))
		if "prop_type" in prop:
			prop.prop_type = type
		var pos: Array = p.get("pos", [0, 0, 0])
		prop.position = PoseReceiverScript.world_to_godot_position(pos[0], pos[1], pos[2])
		# Yaw about world +z is yaw about Godot +Y (both counter-clockwise from above).
		prop.rotation.y = deg_to_rad(float(p.get("yaw_deg", 0.0)))
		add_child(prop)
		props.append(prop)
	print("[scenario] %s: %d props" % [path, props.size()])


## Every labelled part of every prop (see prop.gd get_labels()).
func get_labels() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in props:
		if p.has_method("get_labels"):
			out.append_array(p.get_labels())
	return out


## World-frame spawn as a Godot position and yaw (radians about +Y).
func spawn_godot_position() -> Vector3:
	return PoseReceiverScript.world_to_godot_position(spawn_world.x, spawn_world.y, spawn_world.z)


static func scenarios_dir() -> String:
	return ProjectSettings.globalize_path("res://").path_join("../scenarios").simplify_path()


static func _resolve(name_or_path: String) -> String:
	if name_or_path.ends_with(".json"):
		return name_or_path if name_or_path.is_absolute_path() else scenarios_dir().path_join(name_or_path)
	return scenarios_dir().path_join(name_or_path + ".json")


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))
