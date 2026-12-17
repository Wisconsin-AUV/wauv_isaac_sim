extends "res://scripts/prop.gd"
## RoboSub 2026 Task 2, Avoid Debris (slalom).
##
## One set is a 1/2" PVC bar on the floor with three capped 1" floats tethered above it:
## white left, red middle, white right. The course is three sets joined by a 1/2" spine.
##
## Origin is on the floor under the red pipe (for "full", the middle set's red pipe).
## Front (+Z) faces the sub, the bar runs along X, floats stand along +Y.
##
## Variants:
##   ""      one set. Place three to make the course, which keeps collision per set.
##   "full"  all three sets plus the spine, at SET_OFFSETS (each set shifted sideways so
##           the gaps don't line up)
##
## Sizes are from RoboNation's Task02_Debris_Full.pdf and the 2026 handbook (3.2.3). Set 3's
## shift and the float heights are scaled off the drawing. Fitting sizes are typical sch40,
## not from the drawing. Tethers are 4 mm cord.

const BAR_OD: float = PVC_OD["1/2"]
const FLOAT_OD: float = PVC_OD["1"]

const SET_PITCH := 78.85 * IN  # bar to bar along the course
const SET_OFFSETS := [  # Godot prop coords of each set's red pipe foot, variant "full"
	Vector3(1.000, 0.0, SET_PITCH),
	Vector3(0.0, 0.0, 0.0),
	Vector3(0.595, 0.0, -SET_PITCH),
]

const TEE_OD := 1.13 * IN
const TEE_RUN := 2.44 * IN
const TEE_G := 0.35 * IN  # tee centre to socket bottom
const COUPLER_LEN := 1.69 * IN
const CAP_OD := 1.60 * IN
const CAP_LEN := 1.45 * IN
const CAP_PROUD := 0.5 * IN  # cap end beyond the pipe end

const BAR_PIPE := 60.0 * IN
const HALF_SPAN := BAR_PIPE + 2.0 * TEE_G  # red pipe to white pipe, centre to centre
const BAR_Y := TEE_OD * 0.5  # bar centreline above the floor

const FLOAT_PIPE := 36.0 * IN
const FLOAT_LEN := FLOAT_PIPE + 2.0 * CAP_PROUD  # cap end to cap end
const GAP_WHITE := 0.30  # bar centreline to bottom of float
const GAP_RED := 0.35

const CORD_D := 0.004

const RED := Color(0.78, 0.07, 0.05)
const CORD := Color(0.85, 0.85, 0.80)


func _build() -> void:
	if variant == "full":
		for i in SET_OFFSETS.size():
			_build_set(SET_OFFSETS[i], "Set%d" % (i + 1))
		# Spines: from each later set's centre tee forward (+Z) to the bar before it.
		for i in range(1, SET_OFFSETS.size()):
			var o: Vector3 = SET_OFFSETS[i]
			var z_end: float = SET_OFFSETS[i - 1].z - BAR_OD * 0.5
			_build_spine(Vector3(o.x, BAR_Y, o.z + TEE_G), Vector3(o.x, BAR_Y, z_end), "Spine%d" % i)
	else:
		_build_set(Vector3.ZERO, "Set")


func _build_set(foot: Vector3, node_name: String) -> void:
	var root := Node3D.new()
	root.name = node_name
	root.position = foot
	add_child(root)
	var white := mat(PVC_WHITE, 0.5)
	# Bar: two 60" pipes between the end tees and the centre tee.
	for s in [-1.0, 1.0]:
		add_pipe(BAR_OD, Vector3(s * TEE_G, BAR_Y, 0), Vector3(s * (HALF_SPAN - TEE_G), BAR_Y, 0),
			white, root, "Bar%s" % ("L" if s < 0 else "R"))
	# Centre tee, branch toward +Z (the spine from this set to the one before it).
	_add_tee(root, Vector3(0, BAR_Y, 0), Vector3(0, 0, 1), white, "TeeC")
	# End tees, branch up (Detail B).
	for s in [-1.0, 1.0]:
		_add_tee(root, Vector3(s * HALF_SPAN, BAR_Y, 0), Vector3.UP, white,
			"Tee%s" % ("L" if s < 0 else "R"))
	# Floats: white left, red middle, white right.
	_add_float(root, -HALF_SPAN, GAP_WHITE, PVC_WHITE, "slalom_pipe_white", "PipeWhiteL")
	_add_float(root, 0.0, GAP_RED, RED, "slalom_pipe_red", "PipeRed")
	_add_float(root, HALF_SPAN, GAP_WHITE, PVC_WHITE, "slalom_pipe_white", "PipeWhiteR")


## A 1/2" tee centred at `c` with its run along X and its branch along `branch`.
func _add_tee(parent: Node3D, c: Vector3, branch: Vector3, m: Material, node_name: String) -> void:
	add_pipe(TEE_OD, c - Vector3(TEE_RUN * 0.5, 0, 0), c + Vector3(TEE_RUN * 0.5, 0, 0),
		m, parent, node_name)
	add_pipe(TEE_OD, c, c + branch * (TEE_RUN * 0.5), m, parent, node_name + "Branch")


## One sealed 1" float, tethered from the bar's tee at x to `gap` above the bar.
func _add_float(parent: Node3D, x: float, gap: float, color: Color, cls: String,
		node_name: String) -> void:
	var bottom := BAR_Y + gap
	var node := Node3D.new()
	node.name = node_name
	node.position = Vector3(x, bottom + FLOAT_LEN * 0.5, 0)
	parent.add_child(node)
	var m := mat(color, 0.45)
	var h := FLOAT_LEN * 0.5
	add_pipe(FLOAT_OD, Vector3(0, -h + CAP_PROUD, 0), Vector3(0, h - CAP_PROUD, 0), m, node, "Pipe")
	add_pipe(CAP_OD, Vector3(0, -h, 0), Vector3(0, -h + CAP_LEN, 0), m, node, "CapBottom")
	add_pipe(CAP_OD, Vector3(0, h - CAP_LEN, 0), Vector3(0, h, 0), m, node, "CapTop")
	var size := Vector3(CAP_OD, FLOAT_LEN, CAP_OD)
	add_label(cls, AABB(-size * 0.5, size), node)
	# Mooring cord from the top of the tee to the bottom cap (not labelled).
	var cord := add_pipe(CORD_D, Vector3(x, BAR_Y + TEE_OD * 0.5, 0), Vector3(x, bottom, 0),
		mat(CORD, 0.9), parent, node_name + "Cord")
	(cord.mesh as CylinderMesh).radial_segments = 6


## A spine: 39" pipe, coupler, 39" pipe, from a (tee socket) to b (the bar it butts on).
func _build_spine(a: Vector3, b: Vector3, node_name: String) -> void:
	var root := Node3D.new()
	root.name = node_name
	add_child(root)
	var white := mat(PVC_WHITE, 0.5)
	var mid := (a + b) * 0.5
	var dir := (b - a).normalized()
	add_pipe(BAR_OD, a, b, white, root, "Pipe")
	add_pipe(TEE_OD, mid - dir * (COUPLER_LEN * 0.5), mid + dir * (COUPLER_LEN * 0.5), white,
		root, "Coupler")
