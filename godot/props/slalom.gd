extends "res://scripts/prop.gd"
## RoboSub 2026 Task 2, Avoid Debris (slalom).
##
## One "set" is a 1/2" PVC bar lying across the course on the pool floor with three
## sealed 1" PVC pipes (3 ft, capped at both ends, so they float) tethered above it:
## WHITE at the left end, RED in the middle, WHITE at the right end. The sub threads
## each set between the red pipe and one of the whites, on the same side it took at the
## gate. The course has three sets, joined into one floor frame by a 1/2" spine.
##
## Origin: on the pool floor directly under the red pipe of the set (variant "full":
## under the red pipe of the MIDDLE set). Front (+Z) is the side the sub comes from;
## the bar runs along X, the pipes stand along +Y.
##
## Variants:
##   ""      one set (bar, three fittings, three pipes, tethers). Place three of these
##           to make the course (offsets below), which keeps collision per set.
##   "full"  the whole drawn assembly: three sets plus the spine that ties them.
##           Sets in Godot prop coords (x right, z toward the approaching sub):
##             set 1 (first reached)  x = +1.000 m, z = +2.003 m
##             set 2                  x =  0,       z =  0
##             set 3 (last)           x = +0.595 m, z = -2.003 m
##           i.e. in the world-style frame (x forward, y left): (-2.003, -1.000),
##           (0, 0), (+2.003, -0.595). Each next set is shifted sideways so the gap
##           doesn't line up behind the previous one.
##
## Sources:
##   Handbook 2026 3.2.3 + task-elements table: 1" PVC, white/red, 3 ft (0.9 m) tall,
##     white-red-white left to right, three sets, moored to the floor at different
##     heights, floating vertically. Top view (handbook p. 47) shows the sideways
##     stagger in the same sense as the drawing.
##   Task02_Debris_Full.pdf (RoboNation, DKN 23 May 2026), BOM per course:
##     6x 1/2" sch40 pipe 60"  -> two per bar, joined by the centre tee
##     9x 1/2" tee             -> centre tee (branch toward +Z, spine) and two end
##                                tees (branch up, Detail B) per bar
##     9x 1" sch40 pipe 36"    -> the floats; 18x 1" cap, two per float
##     4x 1/2" pipe 39" + 2x 1/2" coupler -> two spines of 39"+coupler+39" (Detail C)
##   Dimensioned on the drawing: set pitch 78.85" (2002.9 mm) along the course,
##     60" (1524 mm) bar half, 1000 mm sideways shift of set 1 against set 2.
##   Scaled from the drawing (no dimension given): set 3 shifted 23.4" (595 mm) right of
##     set 2 (plan view, 3.84 px/in, about +-5 mm); float heights from the isometric
##     (6.2 px/in vertical): cap bottom 0.30 m above the bar for the whites, 0.35 m for
##     the red. The handbook says the moorings vary; these are the drawn ones.
##     The 78.85" pitch checks out against the BOM: tee socket (0.35") + 39" + coupler
##     + 39" + half the 1/2" bar = 78.85".
##   Fitting sizes are typical ASTM D2466 sch40 socket fittings (approximate, not on the
##     drawing): 1/2" tee and coupler body 1.13" OD, tee run 2.44" with 0.35" centre to
##     socket bottom, coupler 1.69" long; 1" cap 1.60" OD, 1.45" long, 0.5" proud of the
##     pipe end.
##
## Assumptions: the frame rests on the floor (tee bodies touching it); the floats are
## tied to the bar's tees with light cord (not drawn on the drawing; 4 mm here); the
## red floats are red over their full length including the caps (painted), as drawn.

const BAR_OD: float = PVC_OD["1/2"]
const FLOAT_OD: float = PVC_OD["1"]

const SET_PITCH := 78.85 * IN  # bar to bar along the course (drawing, 2002.9 mm)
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
const GAP_WHITE := 0.30  # bar centreline to bottom of float (scaled from drawing)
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
