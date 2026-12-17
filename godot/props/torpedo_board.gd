extends "res://scripts/prop.gd"
## RoboSub 2026 Task 4, Deploy (torpedoes): the torpedo board.
##
## 2x2 ft coroplast board with the print on the front and four round openings, inside a
## square 1/2" PVC frame standing on two legs. Two struts stick forward (+Z) under it.
##
## Origin is the centre of the printed front face. The board runs from z = 0 back to
## -BOARD_T, the frame's pipe axes in its mid-plane. The floor is at floor_y (-0.880 m),
## so in a 7 ft pool the origin goes at world z = -1.254.
##
## Variants (same frame and holes, symbols swapped):
##   "ver1" (default)  large openings under fire (top left) and blood drop (bottom right)
##   "ver2"            large openings under blood drop (top left) and fire (bottom right),
##                     the layout on the drawing and handbook figure
## Small openings sit next to the fire truck and ambulance.
## Labels: torpedo_board, and torpedo_hole-<symbol> for each opening out to the red ring.
##
## Hole positions and ring radii are from the official Task4_ver1/ver2 SVGs. The cut
## follows each ring's inner edge so the red ring stays on the board. Frame sizes are
## scaled off RoboNation's Task04_Deploy.pdf, which prints no dimensions. The strut ends
## land near the handbook's 1.5 ft "farther" mark.

const BOARD := 24.0 * IN          # 609.6 mm, the print page
const BOARD_T := 0.004            # 4 mm coroplast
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

	# A square tile around each opening, triangulated as a ring. The rest of the board is
	# rectangles on the grid of tile edges.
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
