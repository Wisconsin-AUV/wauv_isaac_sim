extends "res://scripts/prop.gd"
## RoboSub 2026 Task 5 (Restore) RESUPPLY TABLE: a 1/2 in schedule-40 PVC table with a
## 24 x 24 in white top, four pick-up items on it (two black round jars, two black square
## boxes, each with a printed lid) and two grey Netany baskets hung from the top rails.
## It stands on the pool floor at the centre of the floating octagon (another prop).
##
## Origin: on the pool floor, under the centre of the table top. Godot +Y up.
## Front (+Z) is the Search & Rescue side: the helmet_cross basket hangs on the +Z top
## rail, the Survey & Repair (warning) basket on the -Z rail. The skids run along Z,
## the top rails along X. This matches the official CAD: the SolidWorks top view (front
## at the bottom of the sheet) has the red-cross basket at the bottom.
##
## Variants (item placement on the top; the handbook does not fix it):
##   ""      (default) item layout of the official CAD, Task05_Restore.pdf sheet 1 top view
##           and Task05_Restore02.png.
##   "photo" layout of RoboNation's photo of the real items (Task05_actual_01/03.png). The
##           photo shows only the loose top, so its orientation on the frame is assumed
##           (photo up = -Z, the warning-basket side).
##
## Sources (scratchpad/box/files/ and the 2026 handbook, section 3.2.6):
## - Task05_Restore.pdf sheet 1 (inches): BOM 1/2" sch-40 pipe 4 x 10.00 (skid ends),
##   8 x 21.50 (skid middles, upper and middle cross bars, top rails), 8 x 12.00 (leg
##   segments), 4 x 2.50 (leg stubs to the top tees), 16 x 1/2" tees. Top 24.00 x 24.00
##   with 2.50 x 2.50 corner chamfers, 2.00 thick in the side view.
##   With a 1/2" tee's centre-to-socket-bottom of ~0.5 in, a 21.50 pipe gives 22.5 in
##   between tee centres (leg spacing; the drawing measures 22.5-22.6), a 12.00 pipe 13 in,
##   a 2.50 stub 3.5 in (stub end + top-tee socket). Skids: 2 x (10 + 0.5) + 22.5 = 43.5 in
##   long (drawing measures 43.4-43.6). Heights from the tees, skids resting on their tees:
##   skid 0.55, middle tee 13.55, upper tee 26.55, top rail 30.05 in (centres).
##   The top sits on the upper cross bars (which run along Z) and the top rails run over
##   its two other edges.
## - Item positions/rotations: measured off the CAD top views (22.5 in tee spacing =
##   scale). Round jars carry nut_bolt and pill, square boxes plug and bandage (CAD and
##   all three photos agree). The real items are matte black all over (photos), not
##   clear as the product listings show.
## - Items, handbook p.53: Loretoy 4 oz jar 2.76 in dia x 1.97 in tall; Satinior bead box
##   3.3 x 3.3 x 1.2 in.
## - Prints (Official images/*.svg page sizes): round lid prints 63.5 mm (2.5 in) dia,
##   square lid prints 76.95 mm (3.03 in), basket-bottom prints 228.6 x 152.4 mm (9 x 6 in).
## - Basket: Netany plastic storage basket (model NX8-8HSL), grey, 10.6 x 7.2 x 3.2 in
##   (basket.jpg, the Amazon listing image RoboNation put in Box). The bottom size
##   (9.6 x 6.4 in) is estimated from the taper in that image; it has to hold the 9 x 6 in
##   print. It hangs centred on the outside of each top rail (CAD), rim level with the
##   rail top; the drawings don't show the fastening (zip ties assumed).
## - The top is white corrugated plastic in the photos; the drawing says 2.00 in thick, so
##   it's built as a 2 in slab (its edge is white).

const S := 11.25 * IN          # half the 22.5 in leg spacing (tee centre to centre)
const TEE_OD := 1.10 * IN      # socket OD of a 1/2" sch-40 tee
const TEE_HALF := 1.30 * IN    # tee centre to socket end
const Y_SKID := 0.55 * IN      # skid centre: the skid rests on its tees (TEE_OD / 2)
const Y_MID := Y_SKID + 13.0 * IN
const Y_UPPER := Y_MID + 13.0 * IN
const Y_RAIL := Y_UPPER + 3.5 * IN
const SKID_HALF := (10.5 + 11.25) * IN
const TOP_SIZE := 24.0 * IN
const TOP_CHAMFER := 2.5 * IN
const TOP_THICK := 2.0 * IN
const Y_TOP_BOTTOM := Y_UPPER + 0.42 * IN   # resting on the upper cross bars
const Y_TOP := Y_TOP_BOTTOM + TOP_THICK

const JAR_D := 2.76 * IN
const JAR_H := 1.97 * IN
const BOX_W := 3.3 * IN
const BOX_H := 1.2 * IN
const ROUND_PRINT_D := 2.5 * IN
const SQUARE_PRINT := 3.03 * IN

const BASKET_TOP := Vector2(10.6 * IN, 7.2 * IN)
const BASKET_BOT := Vector2(9.6 * IN, 6.4 * IN)
const BASKET_H := 3.2 * IN
const BASKET_WALL := 0.08 * IN
const BASKET_RIM := 0.3 * IN
# Inner rim edge 0.15 in clear of the rail's outer surface, so the basket clears the top.
const BASKET_Z := S + 0.42 * IN + 0.15 * IN + 0.5 * 7.2 * IN
const BASKET_Y := Y_RAIL + 0.42 * IN - BASKET_H

const ART := "res://assets/props/resupply_table/"
const BLACK := Color(0.045, 0.045, 0.05)
const BASKET_GREY := Color(0.42, 0.43, 0.44)
const TOP_WHITE := Color(0.93, 0.94, 0.95)

## symbol: [x_in, z_in, item yaw deg, print yaw deg relative to the item]. Yaw is about +Y
## (counter-clockwise seen from above). Square prints stay square to their box.
const LAYOUTS := {
	"": {
		"plug": [-5.9, -7.0, -125.0, 0.0],
		"pill": [3.5, -5.2, -45.0, 0.0],
		"bandage": [4.85, 2.5, 30.0, 0.0],
		"nut_bolt": [-2.9, 5.0, -45.0, 0.0],
	},
	"photo": {
		"bandage": [-3.1, -4.9, 23.0, 0.0],
		"nut_bolt": [3.4, -5.15, 45.0, 0.0],
		"plug": [-2.2, 2.7, -45.0, 0.0],
		"pill": [3.5, 2.3, 125.0, 0.0],
	},
}
const ROUND := ["nut_bolt", "pill"]


func _build() -> void:
	_build_frame()
	_build_top()
	var layout: Dictionary = LAYOUTS.get(variant, LAYOUTS[""])
	if not LAYOUTS.has(variant):
		push_warning("[resupply_table] unknown variant '%s', using the default" % variant)
	for sym in layout:
		var e: Array = layout[sym]
		_build_item(sym, Vector3(e[0] * IN, Y_TOP, e[1] * IN), e[2], e[3])
	_build_basket("basket-helmet_cross", ART + "helmet_cross.png", Vector3(0, BASKET_Y, BASKET_Z))
	_build_basket("basket-warning", ART + "warning.png", Vector3(0, BASKET_Y, -BASKET_Z))


# --- frame -------------------------------------------------------------------------

func _build_frame() -> void:
	var frame := Node3D.new()
	frame.name = "Frame"
	add_child(frame)
	var pvc := mat(PVC_WHITE, 0.55)
	var od: float = PVC_OD["1/2"]
	for sx in [-1.0, 1.0]:
		var x: float = sx * S
		# Skid (along Z) and the cross bar between the same two legs at the upper tees.
		add_pipe(od, Vector3(x, Y_SKID, -SKID_HALF), Vector3(x, Y_SKID, SKID_HALF), pvc, frame)
		add_pipe(od, Vector3(x, Y_UPPER, -S), Vector3(x, Y_UPPER, S), pvc, frame)
	for sz in [-1.0, 1.0]:
		var z: float = sz * S
		# Middle cross bars and top rails run along X.
		add_pipe(od, Vector3(-S, Y_MID, z), Vector3(S, Y_MID, z), pvc, frame)
		add_pipe(od, Vector3(-S, Y_RAIL, z), Vector3(S, Y_RAIL, z), pvc, frame)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var x: float = sx * S
			var z: float = sz * S
			add_pipe(od, Vector3(x, Y_SKID, z), Vector3(x, Y_RAIL, z), pvc, frame)
			# Tees: run axis, then branch direction.
			_tee(Vector3(x, Y_SKID, z), Vector3.BACK, Vector3.UP, pvc, frame)
			_tee(Vector3(x, Y_MID, z), Vector3.UP, Vector3(-sx, 0, 0), pvc, frame)
			_tee(Vector3(x, Y_UPPER, z), Vector3.UP, Vector3(0, 0, -sz), pvc, frame)
			_tee(Vector3(x, Y_RAIL, z), Vector3.RIGHT, Vector3.DOWN, pvc, frame)
	var hx := S + TEE_HALF
	add_label("table", AABB(Vector3(-hx, 0, -SKID_HALF),
		Vector3(2 * hx, Y_RAIL + TEE_OD * 0.5, 2 * SKID_HALF)), frame)


func _tee(c: Vector3, run: Vector3, branch: Vector3, m: Material, parent: Node3D) -> void:
	add_pipe(TEE_OD, c - run * TEE_HALF, c + run * TEE_HALF, m, parent)
	add_pipe(TEE_OD, c, c + branch * TEE_HALF, m, parent)


# --- table top -----------------------------------------------------------------------

func _build_top() -> void:
	var h := TOP_SIZE * 0.5
	var c := h - TOP_CHAMFER
	var pts := PackedVector2Array([
		Vector2(-c, -h), Vector2(c, -h), Vector2(h, -c), Vector2(h, c),
		Vector2(c, h), Vector2(-c, h), Vector2(-h, c), Vector2(-h, -c)])
	var mi := MeshInstance3D.new()
	mi.name = "Top"
	mi.mesh = _prism(pts, Y_TOP_BOTTOM, Y_TOP)
	mi.material_override = mat(TOP_WHITE, 0.6)
	$Frame.add_child(mi)
	# Re-register the table label so the top's mesh carries its id too.
	mi.set_meta("wauv_label_id", _labels[_labels.size() - 1].id)


## Convex polygon (x, z points, any order around) extruded from y0 to y1.
func _prism(pts: PackedVector2Array, y0: float, y1: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := pts.size()
	for i in range(1, n - 1):
		_tri(st, Vector3(pts[0].x, y1, pts[0].y), Vector3(pts[i].x, y1, pts[i].y),
			Vector3(pts[i + 1].x, y1, pts[i + 1].y), Vector3.UP)
		_tri(st, Vector3(pts[0].x, y0, pts[0].y), Vector3(pts[i].x, y0, pts[i].y),
			Vector3(pts[i + 1].x, y0, pts[i + 1].y), Vector3.DOWN)
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		var out := Vector3(b.y - a.y, 0, -(b.x - a.x)).normalized()
		if out.dot(Vector3(a.x + b.x, 0, a.y + b.y)) < 0:
			out = -out
		_quad(st, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, y1, b.y),
			Vector3(a.x, y1, a.y), out)
	return st.commit()


## One triangle facing `n` (Godot front faces wind clockwise seen from the front).
func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3,
		uv := PackedVector2Array()) -> void:
	var order := [0, 1, 2]
	if (b - a).cross(c - a).dot(n) > 0:
		order = [0, 2, 1]
	var p := [a, b, c]
	for k in order:
		st.set_normal(n)
		if uv.size() == 3:
			st.set_uv(uv[k])
		st.add_vertex(p[k])


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	_tri(st, a, b, c, n)
	_tri(st, a, c, d, n)


# --- items ---------------------------------------------------------------------------

func _build_item(sym: String, pos: Vector3, yaw_deg: float, print_yaw_deg: float) -> void:
	var item := Node3D.new()
	item.name = "Item_" + sym
	item.position = pos
	item.rotation.y = deg_to_rad(yaw_deg)
	add_child(item)
	var black := mat(BLACK, 0.45)
	var black_lid := mat(BLACK.lightened(0.04), 0.4)
	var art := ART + sym + ".png"
	var size: Vector3
	if sym in ROUND:
		# Screw-lid jar: body a hair narrower than the lid, lid about 0.75 in tall.
		_cyl(JAR_D * 0.5 - 0.03 * IN, JAR_H - 0.75 * IN, Vector3(0, (JAR_H - 0.75 * IN) * 0.5, 0), black, item)
		_cyl(JAR_D * 0.5, 0.75 * IN, Vector3(0, JAR_H - 0.375 * IN, 0), black_lid, item)
		var disc := MeshInstance3D.new()
		disc.name = "Print"
		disc.mesh = _disc(ROUND_PRINT_D * 0.5, 48)
		disc.material_override = tex_mat(art, 0.5)
		disc.position = Vector3(0, JAR_H + 0.0006, 0)
		disc.rotation.y = deg_to_rad(print_yaw_deg)
		item.add_child(disc)
		size = Vector3(JAR_D, JAR_H, JAR_D)
	else:
		# Hinged box: base and a lid that overhangs it slightly (photos).
		add_box(Vector3(BOX_W - 0.06 * IN, BOX_H - 0.4 * IN, BOX_W - 0.06 * IN),
			Vector3(0, (BOX_H - 0.4 * IN) * 0.5, 0), black, item)
		add_box(Vector3(BOX_W, 0.4 * IN, BOX_W), Vector3(0, BOX_H - 0.2 * IN, 0), black_lid, item)
		var pm := PlaneMesh.new()
		pm.size = Vector2(SQUARE_PRINT, SQUARE_PRINT)
		var face := MeshInstance3D.new()
		face.name = "Print"
		face.mesh = pm
		face.material_override = tex_mat(art, 0.5)
		face.position = Vector3(0, BOX_H + 0.0006, 0)
		face.rotation.y = deg_to_rad(snappedf(print_yaw_deg, 90.0))
		item.add_child(face)
		size = Vector3(BOX_W, BOX_H, BOX_W)
	add_label("table_item-" + sym, AABB(Vector3(-size.x * 0.5, 0, -size.z * 0.5), size), item)


func _cyl(r: float, h: float, center: Vector3, m: Material, parent: Node3D) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = 40
	cm.rings = 1
	return _add(cm, m, Transform3D(Basis.IDENTITY, center), parent, "")


## Flat disc facing +Y; the texture's square maps onto the disc's bounding square, image
## top toward -Z (same as PlaneMesh), so a round print with a transparent surround fits.
func _disc(r: float, seg: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := Vector3.ZERO
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var p0 := Vector3(cos(a0) * r, 0, sin(a0) * r)
		var p1 := Vector3(cos(a1) * r, 0, sin(a1) * r)
		var uv := PackedVector2Array([Vector2(0.5, 0.5),
			Vector2(0.5 + p0.x / (2 * r), 0.5 + p0.z / (2 * r)),
			Vector2(0.5 + p1.x / (2 * r), 0.5 + p1.z / (2 * r))])
		_tri(st, c, p0, p1, Vector3.UP, uv)
	return st.commit()


# --- baskets -------------------------------------------------------------------------

## A Netany basket with its bottom centre at `pos`, long side along X, open top, the
## 9 x 6 in print on the inside of the bottom (image top toward -Z, as in the CAD top view).
func _build_basket(cls: String, art: String, pos: Vector3) -> void:
	var b := Node3D.new()
	b.name = "Basket_" + cls.trim_prefix("basket-")
	b.position = pos
	add_child(b)
	var grey := mat(BASKET_GREY, 0.6)
	var tx := BASKET_TOP.x * 0.5
	var tz := BASKET_TOP.y * 0.5
	var bx := BASKET_BOT.x * 0.5
	var bz := BASKET_BOT.y * 0.5
	var h := BASKET_H
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var long_holes := _hole_grid(20, 5, Rect2())
	var short_holes := _hole_grid(13, 5, Rect2(0.28, 0.6, 0.44, 0.28))
	short_holes.append(Rect2(0.3, 0.62, 0.4, 0.24))   # handle slot (~2.6 x 0.75 in)
	for s in [-1.0, 1.0]:
		_perf_wall(st, Vector3(-bx, 0, s * bz), Vector3(bx, 0, s * bz),
			Vector3(-tx, h, s * tz), Vector3(tx, h, s * tz), long_holes)
		_perf_wall(st, Vector3(s * bx, 0, -bz), Vector3(s * bx, 0, bz),
			Vector3(s * tx, h, -tz), Vector3(s * tx, h, tz), short_holes)
	var walls := MeshInstance3D.new()
	walls.name = "Walls"
	walls.mesh = st.commit()
	walls.material_override = grey
	b.add_child(walls)
	# Bottom panel and rolled rim (a flat lip around the top).
	add_box(Vector3(BASKET_BOT.x, 0.1 * IN, BASKET_BOT.y), Vector3(0, 0.05 * IN, 0), grey, b, "Bottom")
	var r := BASKET_RIM
	var rt := 0.12 * IN
	var ry := h - rt * 0.5
	add_box(Vector3(BASKET_TOP.x + r, rt, r), Vector3(0, ry, tz), grey, b)
	add_box(Vector3(BASKET_TOP.x + r, rt, r), Vector3(0, ry, -tz), grey, b)
	add_box(Vector3(r, rt, BASKET_TOP.y - r), Vector3(tx, ry, 0), grey, b)
	add_box(Vector3(r, rt, BASKET_TOP.y - r), Vector3(-tx, ry, 0), grey, b)
	var pm := PlaneMesh.new()
	pm.size = Vector2(9.0 * IN, 6.0 * IN)
	var face := MeshInstance3D.new()
	face.name = "Print"
	face.mesh = pm
	face.material_override = tex_mat(art, 0.5)
	face.position = Vector3(0, 0.1 * IN + 0.0006, 0)
	b.add_child(face)
	add_label(cls, AABB(Vector3(-tx - r * 0.5, 0, -tz - r * 0.5),
		Vector3(BASKET_TOP.x + r, h, BASKET_TOP.y + r)), b)


## cols x rows square-ish holes (in the wall's u, v in [0, 1]) over the band where the real
## basket is perforated, skipping any that touch `keep_out`.
func _hole_grid(cols: int, rows: int, keep_out: Rect2) -> Array[Rect2]:
	var out: Array[Rect2] = []
	var u0 := 0.05
	var u1 := 0.95
	var v0 := 0.22
	var v1 := 0.86
	var pu := (u1 - u0) / cols
	var pv := (v1 - v0) / rows
	for i in cols:
		for j in rows:
			var r := Rect2(u0 + (i + 0.25) * pu, v0 + (j + 0.22) * pv, pu * 0.5, pv * 0.56)
			if keep_out.size != Vector2.ZERO and keep_out.intersects(r):
				continue
			out.append(r)
	return out


## A planar trapezoid wall (bottom edge b0-b1, top edge t0-t1) with rectangular holes in
## (u along the edges, v up) coordinates, both faces, BASKET_WALL thick. Splits the wall
## into a grid at the hole edges and emits every cell that isn't a hole.
func _perf_wall(st: SurfaceTool, b0: Vector3, b1: Vector3, t0: Vector3, t1: Vector3,
		holes: Array[Rect2]) -> void:
	var us := [0.0, 1.0]
	var vs := [0.0, 1.0]
	for r in holes:
		us.append_array([r.position.x, r.end.x])
		vs.append_array([r.position.y, r.end.y])
	us.sort()
	vs.sort()
	var n := (b1 - b0).cross(t0 - b0).normalized()
	if n.dot((b0 + b1) * 0.5 * Vector3(1, 0, 1)) < 0:
		n = -n
	var off := n * BASKET_WALL * 0.5
	for i in us.size() - 1:
		var ua: float = us[i]
		var ub: float = us[i + 1]
		if ub - ua < 1e-5:
			continue
		for j in vs.size() - 1:
			var va: float = vs[j]
			var vb: float = vs[j + 1]
			if vb - va < 1e-5:
				continue
			var mid := Vector2((ua + ub) * 0.5, (va + vb) * 0.5)
			var is_hole := false
			for r in holes:
				if r.has_point(mid):
					is_hole = true
					break
			if is_hole:
				continue
			var p00 := _bilerp(b0, b1, t0, t1, ua, va)
			var p10 := _bilerp(b0, b1, t0, t1, ub, va)
			var p11 := _bilerp(b0, b1, t0, t1, ub, vb)
			var p01 := _bilerp(b0, b1, t0, t1, ua, vb)
			_quad(st, p00 + off, p10 + off, p11 + off, p01 + off, n)
			_quad(st, p00 - off, p10 - off, p11 - off, p01 - off, -n)


func _bilerp(b0: Vector3, b1: Vector3, t0: Vector3, t1: Vector3, u: float, v: float) -> Vector3:
	return b0.lerp(b1, u).lerp(t0.lerp(t1, u), v)
