extends "res://scripts/prop.gd"
## RoboSub 2026 Task 5, Restore: the floating octagon.
##
## 1/2" PVC octagon floating at the surface with 12x12 in prints hanging from each side
## facing in, and the pinger on the floor. The resupply table is its own prop.
##
## Origin is the octagon's centre at the surface, so scenarios put it at world z = 0. The
## floor is 2.134 m below. Flats face +-X and +-Z. Side 0 is the front (+Z), sides count
## counter-clockwise from above (2 is +X, 4 the back, 6 -X).
##
## Variants: letters c (compass), t (hammer_pick), l (life ring), s (SOS), - (none) give
## the image on sides 0..7.
##   "" or "repeat"  "ctlsctls", each image on two opposite sides (default)
##   "paired"        "ccttllss", each image on two adjacent sides
##   "single"        "c-t-l-s-", one of each on every other side
##   "order_<8>"     any arrangement, e.g. "order_lsctlsct"
##
## Sizes are from RoboNation's Task05_Octagon.pdf and Task05_Restore.pdf. The handbook's
## 9 ft is across flats (2.80 m on the pipe centrelines). The image order, how the prints
## hang and the pinger are guesses. The pinger sits on the back-right diagonal to clear
## the table's skids.

const SIDE_PIPE := 45.00 * IN         # BOM "Oct" cut length
const ELL_G := 0.31 * IN              # 45 deg ell centre to socket bottom (typical)
const FIT_OD := 1.10 * IN             # 1/2 in sch-40 socket OD (typical)
const SOCKET := 0.875 * IN            # 1/2 in socket depth (ASTM D2466)
const ELL_HUB := ELL_G + SOCKET       # elbow hub length from the corner along each pipe
const FLOAT_Y := -0.005               # pipe centreline below the surface
const PRINT := 12.0 * IN              # print side
const PRINT_T := 0.0008               # vinyl print thickness (assumed)
const WEIGHT_PIPE := 12.00 * IN
const FLOOR_Y := -2.134
const PINGER_POS := Vector2(0.60, -0.60)   # Godot (x, z) on the floor

const IMAGES := {
	"c": ["compass", "res://assets/props/octagon/compass.png"],
	"t": ["hammer_pick", "res://assets/props/octagon/hammer_pick.png"],
	"l": ["life_ring", "res://assets/props/octagon/life_ring.png"],
	"s": ["sos", "res://assets/props/octagon/sos.png"],
}

var side := SIDE_PIPE + 2.0 * ELL_G
var apothem := side / (2.0 * tan(PI / 8.0))
var corner_r := side / (2.0 * sin(PI / 8.0))


func _build() -> void:
	var order := _parse_variant(variant)
	var frame := Node3D.new()
	frame.name = "Frame"
	add_child(frame)
	_frame(frame)
	add_label("octagon", _bounds(frame), frame)

	for k in 8:
		var key := order[k]
		if IMAGES.has(key):
			_image(k, IMAGES[key][0], IMAGES[key][1])

	var pinger := Node3D.new()
	pinger.name = "Pinger"
	pinger.position = Vector3(PINGER_POS.x, FLOOR_Y, PINGER_POS.y)
	add_child(pinger)
	_pinger(pinger)
	add_label("pinger", _bounds(pinger), pinger)


## Outward unit normal of side k (k = 0 is +Z, counter-clockwise from above).
func _normal(k: int) -> Vector3:
	var a := k * PI / 4.0
	return Vector3(sin(a), 0, cos(a))


## Corner between side k and side k+1 (pipe centreline).
func _corner(k: int) -> Vector3:
	var a := (k + 0.5) * PI / 4.0
	return Vector3(sin(a) * corner_r, FLOAT_Y, cos(a) * corner_r)


func _frame(frame: Node3D) -> void:
	var white := mat(PVC_WHITE, 0.5)
	var od: float = PVC_OD["1/2"]
	for k in 8:
		var a := _corner(k - 1)
		var b := _corner(k)
		add_pipe(od, a, b, white, frame, "Side%d" % k)
	# 45 deg elbows: a hub along each pipe and a ball on the outside of the bend.
	var hub := ELL_HUB
	for k in 8:
		var c := _corner(k)
		var d_prev := (_corner(k - 1) - c).normalized()
		var d_next := (_corner(k + 1) - c).normalized()
		add_pipe(FIT_OD, c, c + d_prev * hub, white, frame, "Ell%da" % k)
		add_pipe(FIT_OD, c, c + d_next * hub, white, frame, "Ell%db" % k)
		var ball := SphereMesh.new()
		ball.radius = FIT_OD * 0.5
		ball.height = FIT_OD
		ball.radial_segments = 16
		ball.rings = 8
		_add(ball, white, Transform3D(Basis.IDENTITY, c), frame, "Ell%dc" % k)


## The print hanging on side k, facing the centre, with its weight bar.
func _image(k: int, symbol: String, tex: String) -> void:
	var n := Node3D.new()
	n.name = "Image%d_%s" % [k, symbol]
	add_child(n)
	# +Z of the node points inward; the node sits on the inner face of the pipe.
	n.rotation.y = k * PI / 4.0 + PI
	var od: float = PVC_OD["1/2"]
	var r_in := apothem - od * 0.5 - PRINT_T * 0.5 - 0.0005
	n.position = _normal(k) * r_in
	var yc := FLOAT_Y - PRINT * 0.5
	var back := mat(Color(0.93, 0.93, 0.92), 0.6)
	var print_mesh := add_print(Vector2(PRINT, PRINT), Vector3(0, yc, 0), tex, n, "Print",
		PRINT_T, back)
	add_label("role_sign-" + symbol,
		AABB(Vector3(-PRINT * 0.5, -PRINT * 0.5, -PRINT_T * 0.5 - 0.001),
			Vector3(PRINT, PRINT, PRINT_T + 0.002)), print_mesh)
	# Weight bar: two 12 in pipes clamping the bottom edge.
	var wy := FLOAT_Y - PRINT + od * 0.5
	var white := mat(PVC_WHITE, 0.5)
	for s in [-1.0, 1.0]:
		var z: float = s * (PRINT_T * 0.5 + od * 0.5)
		add_pipe(od, Vector3(-WEIGHT_PIPE * 0.5, wy, z), Vector3(WEIGHT_PIPE * 0.5, wy, z),
			white, n, "Weight")


## Generic pinger on a weighted base; origin on the floor.
func _pinger(p: Node3D) -> void:
	var base := mat(Color(0.35, 0.35, 0.36), 0.85)
	var body := mat(Color(0.06, 0.06, 0.07), 0.45)
	var steel := mat(Color(0.6, 0.6, 0.62), 0.35, 0.8)
	var plate := Vector3(8.0 * IN, 1.0 * IN, 8.0 * IN)
	add_box(plate, Vector3(0, plate.y * 0.5, 0), base, p, "Base")
	var y := plate.y
	add_pipe(2.5 * IN, Vector3(0, y, 0), Vector3(0, y + 6.0 * IN, 0), body, p, "Housing")
	y += 6.0 * IN
	# Transducer cap and a cable gland on the side.
	add_pipe(2.2 * IN, Vector3(0, y, 0), Vector3(0, y + 1.0 * IN, 0), mat(Color(0.12, 0.12, 0.14), 0.6), p, "Transducer")
	add_pipe(0.5 * IN, Vector3(1.25 * IN, plate.y + 1.5 * IN, 0), Vector3(1.9 * IN, plate.y + 1.5 * IN, 0), steel, p, "Gland")


## Bounding box of every mesh under `root`, in `root`'s local space.
func _bounds(root: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for m in root.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var xf := Transform3D.IDENTITY
		var node: Node = mi
		while node != root and node != null:
			xf = (node as Node3D).transform * xf
			node = node.get_parent()
		var b: AABB = xf * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


static func _parse_variant(v: String) -> String:
	match v:
		"", "repeat":
			return "ctlsctls"
		"paired":
			return "ccttllss"
		"single":
			return "c-t-l-s-"
	if v.begins_with("order_") and v.length() == 14:
		return v.substr(6).to_lower()
	push_warning("[octagon] unknown variant '%s', building 'repeat'" % v)
	return "ctlsctls"
