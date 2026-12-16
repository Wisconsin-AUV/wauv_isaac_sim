extends "res://scripts/prop.gd"
## RoboSub 2026 path marker (handbook 3.2.8): an orange bar on two short PVC legs that
## sits after a task and points at the next one (gate -> slalom, slalom -> bins).
##
## What it is, from RoboNation's "Rotated Path" SolidWorks set (PVC_1_Path, rotatePath,
## PVC_1_MC_Flange, PVC_1_T_Thread, PVC_1_ThreadEnd; renders rotatedPath_top.PNG,
## rotatedPath_angle.PNG, the handbook "Figure : Path marker"):
## - Two identical 24 x 6 in plates with full-round ends (6 in wide, 18.00 in between
##   end-circle centres, handbook figure dimension). They overlap at one end, end circle
##   on end circle, and a bolt through the shared centre makes the pivot. An 8-hole
##   circle (4 in bolt circle, 45 deg apart) at each end lets the second plate be bolted
##   at 45 deg steps. Straight: 18 + 18 + 6 = 42 in long overall ("~4 ft").
## - Covered with orange vinyl, #FF5F14 (fill of "PVC Orange.svg" and
##   rotatedPath_covering_24.png, the 4:1 stadium cut sheet for the plates).
## - Each plate stands on one leg 5.1 in in from its outer end-circle centre: a 1 in
##   PVC flange (PVC_1_MC_Flange, ANSI 1 in: 4.25 in OD, 3.12 in bolt circle, the
##   2.2 in square 4-hole pattern on the plate) under the plate, a vertical 1 in pipe,
##   a male threaded adapter (hex) into the branch of a tee, and a 13.4 in long 1 in
##   pipe foot lying across the plate on the floor.
##
## Origin: on the pool floor under the pivot (the shared end-circle centre; the middle
## of the straight marker). The marker points along Godot -Z (world +x at yaw 0), so a
## scenario's yaw_deg is the direction to the next task. The head plate (the one on top
## at the pivot) runs from the pivot toward -Z; the tail plate runs back from the pivot.
##
## Variants (scenario "variant"):
## - "" or "straight": both plates in line, as the handbook figure and text ("the path
##   is a straight segment") describe. Default.
## - "left_45" / "right_45": the rotatedPath render (one plate turned 45 deg at the
##   pivot). The head plate still points along -Z; the tail comes in turned, so the path
##   turns left / right by 45 deg as you follow it.
## - "bend_<deg>": any bend, + = left (counter-clockwise from above).
##
## Measured off the renders (no dimensioned drawing of the legs exists): plate top
## 13.8 in above the foot-pipe axis on both legs (solved from rotatedPath_angle.PNG with
## the 1.315 in pipe as scale), so the plate top is ~14.4 in (0.37 m) off the floor,
## +-0.5 in. Plate thickness 1/4 in is assumed (the render edge is 0.15-0.25 in).
## Foot length 13.4 in from rotatedPath_top.PNG (scale: 6 in plate width). The head plate
## sits one plate thickness higher than the tail (it lies on it at the pivot), so its
## leg is that much longer. Fitting sizes (tee, adapter, flange hub) are typical 1 in
## schedule 40 parts, not measured.

const ORANGE := Color("#ff5f14")
const PLATE_W := 6.0 * IN
const PLATE_C2C := 18.0 * IN       # end-circle centre to end-circle centre
const PLATE_T := 0.25 * IN
const TAIL_BOTTOM := 14.2 * IN     # underside of the tail plate above the floor
const LEG_INSET := 5.1 * IN        # leg axis from the plate's outer end-circle centre
const FOOT_LEN := 13.4 * IN
const BOLT_CIRCLE_R := 2.0 * IN    # end hole pattern: 8 holes on a 4 in circle + centre
const FLANGE_SQ := 1.1 * IN        # half-spacing of the flange's 4 bolt holes (3.12 in BC)
const HOLE_D := 0.28 * IN

var bend_deg := 0.0


func _build() -> void:
	bend_deg = _parse_variant(variant)
	var root := Node3D.new()
	root.name = "Marker"
	add_child(root)

	# Head plate: lies on top at the pivot and points along -Z.
	var head := _plate(root, "Head", -1.0, TAIL_BOTTOM + PLATE_T, true)
	head.rotation.y = 0.0
	# Tail plate: runs back (+Z) from the pivot; turned by -bend so that following
	# tail -> head turns by +bend (left when positive).
	var tail := _plate(root, "Tail", 1.0, TAIL_BOTTOM, false)
	tail.rotation.y = deg_to_rad(-bend_deg)

	add_label("path_marker", _bounds(root), root)


## One plate with its leg. `s` = -1 extends toward -Z from the pivot, +1 toward +Z.
func _plate(root: Node3D, node_name: String, s: float, bottom: float, on_top: bool) -> Node3D:
	var n := Node3D.new()
	n.name = node_name
	root.add_child(n)
	var orange := mat(ORANGE, 0.55)
	var yc := bottom + PLATE_T * 0.5
	add_box(Vector3(PLATE_W, PLATE_T, PLATE_C2C), Vector3(0, yc, s * PLATE_C2C * 0.5), orange, n, "Plate")
	_cyl(PLATE_W * 0.5, PLATE_T, Vector3(0, yc, 0), orange, n, 40)
	_cyl(PLATE_W * 0.5, PLATE_T, Vector3(0, yc, s * PLATE_C2C), orange, n, 40)

	# Through-holes, drawn as dark dots on the top. The pivot-end holes are skipped: on the
	# tail they're under the head plate, on the head they only show the tail's orange.
	var top := bottom + PLATE_T + 0.0005
	var dark := mat(Color(0.06, 0.06, 0.06), 0.9)
	var outer := Vector3(0, top, s * PLATE_C2C)
	_cyl(HOLE_D * 0.5, 0.001, outer, dark, n, 8)
	for k in 8:
		var a := k * PI / 4.0
		_cyl(HOLE_D * 0.5, 0.001, outer + Vector3(cos(a), 0, sin(a)) * BOLT_CIRCLE_R, dark, n, 8)
	var leg_z := s * (PLATE_C2C - LEG_INSET)
	for dx in [-FLANGE_SQ, FLANGE_SQ]:
		for dz in [-FLANGE_SQ, FLANGE_SQ]:
			_cyl(HOLE_D * 0.5, 0.001, Vector3(dx, top, leg_z + dz), dark, n, 8)

	_leg(n, leg_z, bottom)
	return n


## Leg under a plate at local z, from the floor up to `plate_bottom`.
func _leg(n: Node3D, z: float, plate_bottom: float) -> void:
	var white := mat(PVC_WHITE, 0.5)
	var od: float = PVC_OD["1"]
	var a := od * 0.5                       # foot-pipe axis height (pipe on the floor)
	var fit_od := 1.70 * IN                 # 1 in sch-40 fitting hub OD (typical)
	# Foot across the plate, and the tee's run on it.
	add_pipe(od, Vector3(-FOOT_LEN * 0.5, a, z), Vector3(FOOT_LEN * 0.5, a, z), white, n, "Foot")
	add_pipe(fit_od, Vector3(-1.7 * IN, a, z), Vector3(1.7 * IN, a, z), white, n, "TeeRun")
	# Tee branch up, threaded male adapter (hex + socket), riser pipe.
	var y := a
	_cyl(fit_od * 0.5, 1.6 * IN, Vector3(0, y + 0.8 * IN, z), white, n, 20)
	y += 1.6 * IN
	var hex := _cyl(1.75 * IN / cos(PI / 6.0) * 0.5, 0.4 * IN, Vector3(0, y + 0.2 * IN, z), white, n, 6)
	hex.rotation.y = PI / 6.0
	y += 0.4 * IN
	_cyl(fit_od * 0.5, 1.1 * IN, Vector3(0, y + 0.55 * IN, z), white, n, 20)
	y += 1.0 * IN
	# Flange under the plate: 4.25 in disc 0.56 in thick, 1.9 in hub below it.
	var disc_t := 0.56 * IN
	var hub_h := 0.65 * IN
	var hub_bottom := plate_bottom - disc_t - hub_h
	add_pipe(od, Vector3(0, y, z), Vector3(0, hub_bottom + 0.01, z), white, n, "Riser")
	_cyl(1.9 * IN * 0.5, hub_h, Vector3(0, hub_bottom + hub_h * 0.5, z), white, n, 24)
	_cyl(4.25 * IN * 0.5, disc_t, Vector3(0, plate_bottom - disc_t * 0.5, z), white, n, 32)


## Vertical cylinder of radius r and height h centred at c.
func _cyl(r: float, h: float, c: Vector3, material: Material, parent: Node3D, segments := 20) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = r
	mesh.bottom_radius = r
	mesh.height = h
	mesh.radial_segments = segments
	mesh.rings = 1
	return _add(mesh, material, Transform3D(Basis.IDENTITY, c), parent, "")


## Bounding box of every mesh under `root`, in this prop's local space.
func _bounds(root: Node3D) -> AABB:
	var inv := global_transform.affine_inverse()
	var box := AABB()
	var first := true
	for m in root.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


static func _parse_variant(v: String) -> float:
	match v:
		"", "straight":
			return 0.0
		"left_45":
			return 45.0
		"right_45":
			return -45.0
	if v.begins_with("bend_") and v.substr(5).is_valid_float():
		return float(v.substr(5))
	push_warning("[path_marker] unknown variant '%s', building straight" % v)
	return 0.0
