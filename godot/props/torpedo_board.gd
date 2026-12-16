extends "res://scripts/prop.gd"
## RoboSub 2026 Task 4, Deploy (Torpedoes): the torpedo board.
##
## A 2 ft x 2 ft corrugated-plastic board with the vinyl print on its front, four round
## openings cut through it, zip-tied inside a square 1/2" PVC frame that stands on the
## pool floor on two legs (1/2" pipe telescoped into 1" pipe). Two horizontal 1/2" struts
## stick forward (+Z, toward the sub) from tees on the legs, under the board.
##
## Origin: centre of the board's FRONT face (the printed surface), print centre. The
## board runs from z = 0 back to z = -BOARD_T; the frame's pipe axes lie in the board's
## mid-plane (z = -BOARD_T/2), the board sitting inside the frame's clear opening.
## The leg bottoms (pool floor) are FLOOR_Y = -0.880 m below the origin, so in a 7 ft
## pool the origin goes at world z = -2.134 + 0.880 = -1.254.
##
## Variants (the two official prints; same frame, same hole sizes, symbols swapped):
##   "ver1" (default)  Task4_ver1: top row fire, small opening, fire truck; large opening
##                     under the fire (left); bottom row ambulance, small opening, blood
##                     drop over a large opening (bottom right).
##   "ver2"            Task4_ver2: blood drop / large opening top left, ambulance top
##                     right; fire truck bottom left, fire / large opening bottom right.
##                     This is the layout on the drawing and handbook figure.
## Openings: large ones under fire and blood drop (handbook: "larger opening (fire,
## blood)"), small ones in the same row as and next to the fire truck / ambulance.
## Labels: torpedo_board (the 24" panel), torpedo_hole-<symbol> for each opening, its box
## the outer edge of the printed red ring (the marked target), board-thick.
##
## Sources:
##   Handbook 2026 3.2.5 (hb.txt 1633-1689) and figure p. 51: vertical board, images on
##     the front, two sizes of opening, 2 ft x 2 ft corrugated plastic backing, vinyl
##     print; far 1 ft (0.3 m) / farther 1.5 ft (0.46 m).
##   Official artwork Task4_ver1.svg / Task4_ver2.svg (RoboNation): page 609.6 mm square
##     = the board. Hole centres and ring radii are taken straight from the SVG (mm from
##     the top-left corner, below). Red rings: large 6.00" outer / 5.00" inner diameter,
##     small 5.00" / 3.99". The cut follows the ring's INNER edge, so the red ring stays
##     on the board around each opening (assumption: the drawing/handbook render shows
##     the rings but doesn't model the cut).
##   Task04_Deploy.pdf (RoboNation, DKN 23 May 2026), BOM per board:
##     4x 1/2" pipe 24.5"   frame sides, top and bottom bars
##     6x 1/2" tee          4 frame corners + 2 leg tees (Detail A)
##     2x 1/2" pipe 1.5"    nipple, bottom corner tee to leg tee
##     2x 1/2" pipe 10"     leg, from the leg tee down into the 1" pipe
##     2x 1" pipe 18"       leg sleeve, standing on the floor
##     2x 1/2" pipe 18"     strut, forward from the leg tee's branch
##   Scaled from the drawing (no dimensions printed; its views are ~43 px/in at 600 dpi,
##   calibrated on the 18" pipes and the 24" board), checked against the handbook render:
##     frame pipe centre-to-centre 25.3" (24.5" + two tee offsets of 0.4"); tee body
##     1.1" OD, 1.27" centre to socket face (Detail A, 1:6); leg tee centre 2.54" under
##     the bottom corner tee (fittings butt, the 1.5" nipple hidden in the sockets); top
##     of the 1" sleeve 1.45" under the leg tee centre (so ~9" of the 10" pipe is inside
##     it); strut end 18.4" in front of the frame plane (Detail A: 0.4" + 18").
##     Corner tees: top ones run along the bar with the outer socket left open and the
##     branch down; bottom ones run vertical with the branch inward; leg tees run
##     vertical with the branch forward (side view puts the strut on the front side,
##     third-angle projection, and the isometric agrees).
##
## Assumptions: board 4 mm coroplast, white back; white sch40 PVC (the CAD is grey);
## the strut ends (0.467 m in front of the print) look like the "farther" 1.5 ft marks,
## nothing marks "far"; no weights, anchors or zip ties drawn, so none modelled.

const BOARD := 24.0 * IN          # 609.6 mm, the print page
const BOARD_T := 0.004            # 4 mm corrugated plastic (common coroplast)
const FRAME_CC := 25.3 * IN       # frame pipe centre to centre, both ways
const TEE_OD := 1.1 * IN
const TEE_HALF := 1.27 * IN       # tee centre to socket face
const TEE_PIPE_END := 0.395 * IN  # tee centre to the end of an inserted pipe (0.875" socket)
const LEG_TEE_DROP := 2.54 * IN   # bottom corner tee centre to leg tee centre
const SLEEVE_TOP_DROP := 1.45 * IN  # leg tee centre to top of the 1" sleeve
const SLEEVE_LEN := 18.0 * IN
const STRUT_LEN := 18.0 * IN
const LEG_LEN := 10.0 * IN

const R_LARGE_IN := 63.452 * 0.001   # cut radius (ring inner edge), SVG
const R_LARGE_OUT := 76.200 * 0.001  # ring outer edge
const R_SMALL_IN := 50.636 * 0.001
const R_SMALL_OUT := 63.500 * 0.001

## Opening centres from the official SVGs, mm from the board's top-left corner.
const HOLES := {
	"ver1": [
		["fire", true, Vector2(98.539, 250.738)],
		["blood_drop", true, Vector2(521.336, 520.798)],
		["fire_truck", false, Vector2(313.343, 114.607)],
		["ambulance", false, Vector2(305.212, 495.522)],
	],
	"ver2": [
		["blood_drop", true, Vector2(94.391, 241.274)],
		["fire", true, Vector2(518.673, 520.524)],
		["ambulance", false, Vector2(302.141, 112.778)],
		["fire_truck", false, Vector2(299.172, 504.649)],
	],
}

const SEGMENTS := 64  # around each opening; a multiple of 8 so tile corners are vertices

var floor_y: float:
	get:
		return _leg_tee_y() - SLEEVE_TOP_DROP - SLEEVE_LEN


func _leg_tee_y() -> float:
	return -FRAME_CC * 0.5 - LEG_TEE_DROP


func _build() -> void:
	var v := variant if HOLES.has(variant) else "ver1"
	var holes: Array = []
	for h in HOLES[v]:
		var p: Vector2 = h[2] * 0.001
		holes.append({
			"symbol": h[0],
			"c": Vector2(p.x - BOARD * 0.5, BOARD * 0.5 - p.y),
			"r": R_LARGE_IN if h[1] else R_SMALL_IN,
			"r_out": R_LARGE_OUT if h[1] else R_SMALL_OUT,
		})
	_build_board(holes, "res://assets/props/torpedo_board/task4_%s.png" % v)
	_build_frame()


# --- board -------------------------------------------------------------------------

func _build_board(holes: Array, print_path: String) -> void:
	var white := mat(Color(0.93, 0.93, 0.92), 0.6)
	var front := _Surf.new()
	var back := _Surf.new()
	var w := BOARD * 0.5
	var zf := 0.0
	var zb := -BOARD_T

	# Square tile around each opening, triangulated as a ring; the rest of the board is
	# cut into rectangles on the grid of all tile edges.
	var xs := [-w, w]
	var ys := [-w, w]
	var tiles: Array[Rect2] = []
	for h in holes:
		var hs: float = h.r + 0.008
		var t := Rect2(h.c - Vector2(hs, hs), Vector2(hs, hs) * 2.0)
		tiles.append(t)
		xs.append_array([t.position.x, t.end.x])
		ys.append_array([t.position.y, t.end.y])
		for k in SEGMENTS:
			var a0 := TAU * k / SEGMENTS
			var a1 := TAU * (k + 1) / SEGMENTS
			var p0: Vector2 = h.c + Vector2(cos(a0), sin(a0)) * h.r
			var p1: Vector2 = h.c + Vector2(cos(a1), sin(a1)) * h.r
			var q0: Vector2 = h.c + _to_square(a0) * hs
			var q1: Vector2 = h.c + _to_square(a1) * hs
			for s in [[front, zf, Vector3.BACK], [back, zb, Vector3.FORWARD]]:
				s[0].quad(_v(p0, s[1]), _v(p1, s[1]), _v(q1, s[1]), _v(q0, s[1]), s[2])
	xs.sort()
	ys.sort()
	for i in xs.size() - 1:
		for j in ys.size() - 1:
			var cell := Rect2(Vector2(xs[i], ys[j]), Vector2(xs[i + 1] - xs[i], ys[j + 1] - ys[j]))
			if cell.size.x < 1e-6 or cell.size.y < 1e-6:
				continue
			var mid := cell.get_center()
			var inside := false
			for t in tiles:
				if t.has_point(mid):
					inside = true
			if inside:
				continue
			var a := cell.position
			var b := Vector2(cell.end.x, cell.position.y)
			var c := cell.end
			var d := Vector2(cell.position.x, cell.end.y)
			front.quad(_v(a, zf), _v(b, zf), _v(c, zf), _v(d, zf), Vector3.BACK)
			back.quad(_v(a, zb), _v(b, zb), _v(c, zb), _v(d, zb), Vector3.FORWARD)
	# Outer edges.
	var corners := [Vector2(-w, -w), Vector2(w, -w), Vector2(w, w), Vector2(-w, w)]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i + 1) % 4]
		var m := (a + b) / (2.0 * w)  # unit outward normal of this edge
		var n := Vector3(m.x, m.y, 0)
		back.quad(_v(a, zf), _v(b, zf), _v(b, zb), _v(a, zb), n)

	var mesh := ArrayMesh.new()
	front.commit(mesh, true)
	mesh.surface_set_material(0, tex_mat(print_path, 0.55))
	back.commit(mesh, false)
	mesh.surface_set_material(1, white)
	var board := MeshInstance3D.new()
	board.name = "Board"
	board.mesh = mesh
	add_child(board)
	add_label("torpedo_board", AABB(Vector3(-w, -w, zb), Vector3(BOARD, BOARD, BOARD_T)),
		null, [board])

	# Cut faces of each opening, one mesh per opening so its label tags it.
	for h in holes:
		var s := _Surf.new()
		for k in SEGMENTS:
			var a0 := TAU * k / SEGMENTS
			var a1 := TAU * (k + 1) / SEGMENTS
			var p0: Vector2 = h.c + Vector2(cos(a0), sin(a0)) * h.r
			var p1: Vector2 = h.c + Vector2(cos(a1), sin(a1)) * h.r
			var am := (a0 + a1) * 0.5
			s.quad(_v(p0, zf), _v(p1, zf), _v(p1, zb), _v(p0, zb), -Vector3(cos(am), sin(am), 0))
		var wm := ArrayMesh.new()
		s.commit(wm, false)
		wm.surface_set_material(0, white)
		var wall := MeshInstance3D.new()
		wall.name = "Hole_%s" % h.symbol
		wall.mesh = wm
		add_child(wall)
		var ro: float = h.r_out
		add_label("torpedo_hole-%s" % h.symbol,
			AABB(Vector3(h.c.x - ro, h.c.y - ro, zb), Vector3(ro * 2, ro * 2, BOARD_T)), wall)


## Point on the unit square (half-size 1) along angle a from the centre.
static func _to_square(a: float) -> Vector2:
	var d := Vector2(cos(a), sin(a))
	return d / maxf(absf(d.x), absf(d.y))


static func _v(p: Vector2, z: float) -> Vector3:
	return Vector3(p.x, p.y, z)


## Triangle soup with flat normals; winding fixed per triangle so it faces `n`.
class _Surf:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()

	func tri(a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
		# Godot treats clockwise (seen from the front) as the front face.
		if (b - a).cross(c - a).dot(n) > 0.0:
			var t := b
			b = c
			c = t
		verts.append_array([a, b, c])
		norms.append_array([n, n, n])

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
		tri(a, b, c, n)
		tri(a, c, d, n)

	func commit(mesh: ArrayMesh, print_uv: bool) -> void:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_NORMAL] = norms
		if print_uv:
			# UV (0,0) at the print's top-left corner.
			var uv := PackedVector2Array()
			var w := 24.0 * 0.0254
			for v in verts:
				uv.append(Vector2(v.x / w + 0.5, 0.5 - v.y / w))
			arr[Mesh.ARRAY_TEX_UV] = uv
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)


# --- frame -------------------------------------------------------------------------

func _build_frame() -> void:
	var pvc := mat(PVC_WHITE, 0.55)
	var fit := mat(Color(0.95, 0.95, 0.93), 0.5)
	var dark := mat(Color(0.08, 0.08, 0.08), 0.9)
	var od: float = PVC_OD["1/2"]
	var z := -BOARD_T * 0.5
	var h := FRAME_CC * 0.5
	var leg_y := _leg_tee_y()
	var sleeve_top := leg_y - SLEEVE_TOP_DROP
	for sx in [-1.0, 1.0]:
		var x: float = sx * h
		# Side pipe, top and bottom corner tees.
		add_pipe(od, Vector3(x, -h, z), Vector3(x, h, z), pvc)
		# Top tee: run along X, outer socket open, branch down.
		add_pipe(TEE_OD, Vector3(x - TEE_HALF, h, z), Vector3(x + TEE_HALF, h, z), fit)
		add_pipe(TEE_OD, Vector3(x, h, z), Vector3(x, h - TEE_HALF, z), fit)
		add_pipe(od * 0.97, Vector3(x + sx * (TEE_HALF - 0.002), h, z),
			Vector3(x + sx * (TEE_HALF + 0.0005), h, z), dark)
		# Bottom corner tee: run vertical, branch inward.
		add_pipe(TEE_OD, Vector3(x, -h - TEE_HALF, z), Vector3(x, -h + TEE_HALF, z), fit)
		add_pipe(TEE_OD, Vector3(x, -h, z), Vector3(x - sx * TEE_HALF, -h, z), fit)
		# Nipple (hidden in the sockets) and the leg tee: run vertical, branch forward.
		add_pipe(od, Vector3(x, -h, z), Vector3(x, leg_y, z), pvc)
		add_pipe(TEE_OD, Vector3(x, leg_y - TEE_HALF, z), Vector3(x, leg_y + TEE_HALF, z), fit)
		add_pipe(TEE_OD, Vector3(x, leg_y, z), Vector3(x, leg_y, z + TEE_HALF), fit)
		# Strut, forward (+Z).
		add_pipe(od, Vector3(x, leg_y, z + TEE_PIPE_END),
			Vector3(x, leg_y, z + TEE_PIPE_END + STRUT_LEN), pvc)
		# 10" leg into the 1" sleeve, which stands on the floor.
		add_pipe(od, Vector3(x, leg_y, z), Vector3(x, leg_y - TEE_PIPE_END - LEG_LEN, z), pvc)
		add_pipe(PVC_OD["1"], Vector3(x, sleeve_top, z), Vector3(x, sleeve_top - SLEEVE_LEN, z), pvc)
	# Top and bottom bars.
	add_pipe(od, Vector3(-h, h, z), Vector3(h, h, z), pvc)
	add_pipe(od, Vector3(-h, -h, z), Vector3(h, -h, z), pvc)
