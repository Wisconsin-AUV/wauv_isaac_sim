extends "res://scripts/prop.gd"
## RoboSub 2026 Task 3, Recon (Bins): the 3D PVC pipeline with four bins and two
## magnetically activated lights.
##
## A 1" schedule 40 PVC pipeline stands off the pool floor on three legs. Each leg is a
## tee on the floor with two 6" feet, a vertical pipe and a tee on top whose run is a
## short cross pipe across the pipeline. The pipeline is two straight halves of three
## 8" pipes and two tees each; the halves are offset sideways by 2 x 4.375" at the middle
## leg (a three-tee step) and slope up, gently from the low end to the middle (4" rise),
## steeply from the middle to the high end (12" rise): the tees rotate on the cross
## pipes. A tee in each half's run sends a 12" arm sideways to a tee with two 4" stubs
## (a little bar) that, with the arm, carries a bin. The pipeline ends in a 12" pipe
## beyond the cross tee at each end; each of those carries a light unit (a tee, a short
## drop pipe and the clear enclosure with the LED ring).
##
## Prop frame (Godot local, metres): the pipeline runs along Z, its LOW end toward +Z
## (the front: a sub approaching a yaw-0 prop meets the low end and its light first,
## and the light faces it); +X is to the right seen from the front.
##
## Origin: on the pool floor, directly under the middle leg (the centre of the middle
## foot tee, dropped to the floor). That is the centre of the layout to within 1.2":
## the pipeline spans 27.8" toward +Z (low end) and 25.4" toward -Z (high end).
##
##   (top view, +Z down the page = toward the front)
##               high end, light faces -Z
##        L-ext ======J==T    (cross pipe at y 26.2")
##                    |  |leg 24"
##       [FIRE]-------+  |                    arms are 12" pipes, bins on the far end
##                    +-------[BLOOD]
##                  Tb==TL==Ta   middle leg 12", tees at y 14.2"
##       [BLOOD]-------+
##                     +-------[FIRE]
##                  T==J========= L-ext       (cross pipe at y 10.2"), leg 8"
##               low end, light faces +Z
##
## Bins (as in Task03_Recon.png / Task03_Pipeline.png top views; Survey & Repair = fire,
## Search & Rescue = blood drop): low half, first from the low end: blood drop on -X,
## then fire on +X; high half, first from the middle: fire on -X, then blood drop on +X.
## Print orientation follows the same views (image top toward -X in the low half; fire
## top toward -Z and blood-drop top toward +Z in the high half).
##
## Variants:
##   ""            lights on: solid red (the light is red when armed, at run start)
##   "lights_off"  lights off (after a team has triggered them / unpowered)
##
## Labels: bin-fire and bin-blood_drop (the whole crate, insert and print), pipeline
## (one box around all the PVC), pipeline_light (each light enclosure).
##
## Sources:
##   Handbook 2026 3.2.4 (hb.txt 1567-1632), figure p. 48-49: 3D PVC pipeline supported
##     off the bottom, four bins on its sides (two per role, image inside), a light and a
##     magnetic detector near each bin; Bin = "CleverMade Collapsible Milk Crate 25L",
##     "Bin with insert"; vinyl print 12 x 12 in.
##   Task03_PipelineBins.pdf (RoboNation, DKN 23 Mar 2026), BOM per task, all 1" sch40:
##     18 tees; 8" x1 (low leg); 8" x6 (pipeline); 6" x6 (feet); 3" x4 (cross pipe leg
##     tee to pipeline tee, two at the middle, one at each end); 12" x4 (bin arms);
##     4" x8 (bin bar stubs); 12" x1 (middle leg); 24" x1 (high leg); 12" x2 (end
##     extensions). Assembly read off its isometric, details A/B and the renders
##     Task03_Recon.png, Task03_Pipeline.png, Task03_Recon_Mag.png.
##   1" sch40 tee (Spears 401-010 data): centre to socket bottom 11/16", centre to end
##     1-3/4", hub OD 1-5/8". Tee-to-tee centres = pipe length + 1.375".
##   CleverMade 25L crate (clevermade.com product page): open 13.12 x 13.12 x 11 in,
##     inside 12 x 12 x 10.68 in. Look (slate blue, black base, diamond lattice, handle
##     and "CleverMade" on two faces, white corrugated insert) from Task03_Recon_actual.png.
##   Official artwork Task3_Fire.svg / Task3_Blood.svg: 254 mm (10") page with a black
##     border; the photo shows it on a larger white sheet, so the print is the 10" art
##     centred on a 12 x 12 in white sheet (assets/props/bins/*.png).
##   Light: github.com/robonation/Underwater-Magnetically-Activated-Light (ESP32-C3,
##     TLV493D magnetometer, 16-LED WS2812 ring; red when armed, green while a magnet is
##     held, flashing after the hold time) and its Component Mounting Plate drawing
##     (108 x 120 mm acrylic plate inside the enclosure).
##
## Derived geometry (inches): foot tee centre 0.8125 up (hub on the floor); leg-top /
## cross-pipe centres 10.19 (low), 14.19 (middle), 26.19 (high); pipeline halves
## 3 x 9.375 = 28.125 long along the slope, so 27.84 (low) and 25.44 (high) horizontally;
## pipeline axes at X = +4.375 (low half) and -4.375 (high half); end extension tee
## 17.75 from the leg axis.
##
## Assumptions: the drawing's bins are 11" placeholder cubes; the real 13.12" crate is
## centred where the placeholder is (9.1" out from the pipeline axis, over the arm, its
## outer wall 2.3" beyond the stub bar) and rests on the bar. Only TWO lights are built,
## one under each end extension, as in Task03_Recon_Mag.png (the handbook text says one
## near each bin; the 2026 CAD shows two). Enclosure 130 x 130 x 85 mm, clear lid
## facing outward along the pipeline (the Mag render's arrows), drop pipe 4", ring
## 55 mm across: all scaled from the render. Insert: 4 mm white coroplast lining the
## walls and floor. No weights or zip ties are modelled.

const IN_TEE_G := 0.6875 * IN     # tee centre to socket bottom (where the pipe stops)
const TEE_HALF := 1.75 * IN       # tee centre to socket face
const TEE_OD := 1.625 * IN
const OD := 1.315 * IN            # 1" sch40 pipe

const FOOT_Y := TEE_OD * 0.5
const SEG := (8.0 + 1.375) * IN   # pipeline tee-to-tee
const CROSS := (3.0 + 1.375) * IN # leg tee to pipeline tee on a cross pipe
const ARM := (12.0 + 1.375) * IN  # pipeline tee to bin bar tee
const EXT := (12.0 + 1.375) * IN  # pipeline end tee to light tee

const CRATE := 13.12 * IN
const CRATE_H := 11.0 * IN
const CRATE_WALL := 0.40 * IN     # leaves 12.3" inside for the insert + 12" print
const CRATE_OFF := 9.1 * IN       # crate centre from the pipeline axis (drawing)
const INSERT_T := 0.004
const PRINT := 12.0 * IN

const BOX := Vector3(0.130, 0.130, 0.085)  # light enclosure W (X) x H x D (Z)
const DROP := 4.0 * IN

const CRATE_BLUE := Color(0.25, 0.37, 0.48)
const CRATE_BLACK := Color(0.09, 0.09, 0.09)
const INSERT_WHITE := Color(0.88, 0.89, 0.88)
const ENCL_GREY := Color(0.80, 0.81, 0.80)

var _pipe_root: Node3D
var _pvc: ShaderMaterial


func _build() -> void:
	_pvc = mat(PVC_WHITE, 0.45)
	_pipe_root = Node3D.new()
	_pipe_root.name = "Pipeline"
	add_child(_pipe_root)

	var y_lo := FOOT_Y + (8.0 + 1.375) * IN
	var y_mid := FOOT_Y + (12.0 + 1.375) * IN
	var y_hi := FOOT_Y + (24.0 + 1.375) * IN
	var half := 3.0 * SEG
	var z_lo := sqrt(half * half - pow(y_mid - y_lo, 2))
	var z_hi := -sqrt(half * half - pow(y_hi - y_mid, 2))

	# Legs: foot tee (run along X, branch up), leg pipe, leg-top tee (run X, branch down).
	for leg in [[z_lo, y_lo], [0.0, y_mid], [z_hi, y_hi]]:
		var z: float = leg[0]
		var top: float = leg[1]
		_tee(Vector3(0, FOOT_Y, z), Vector3.RIGHT, Vector3.UP)
		for s in [-1.0, 1.0]:
			_pipe(Vector3(0, FOOT_Y, z), Vector3(s * (IN_TEE_G + 6.0 * IN), FOOT_Y, z))
		_pipe(Vector3(0, FOOT_Y, z), Vector3(0, top, z))
		_tee(Vector3(0, top, z), Vector3.RIGHT, Vector3.DOWN)

	var a_lo := Vector3(CROSS, y_lo, z_lo)     # low-end pipeline tee
	var a_mid := Vector3(CROSS, y_mid, 0)      # middle, low half
	var b_mid := Vector3(-CROSS, y_mid, 0)     # middle, high half
	var b_hi := Vector3(-CROSS, y_hi, z_hi)    # high-end pipeline tee

	# Cross pipes (3") and the pipeline tees on them; their branch takes the pipeline.
	_pipe(Vector3(0, y_lo, z_lo), a_lo)
	_tee(a_lo, Vector3.RIGHT, (a_mid - a_lo).normalized())
	_pipe(Vector3(-CROSS, y_mid, 0), Vector3(CROSS, y_mid, 0))
	_tee(a_mid, Vector3.RIGHT, (a_lo - a_mid).normalized())
	_tee(b_mid, Vector3.RIGHT, (b_hi - b_mid).normalized())
	_pipe(Vector3(0, y_hi, z_hi), b_hi)
	_tee(b_hi, Vector3.RIGHT, (b_mid - b_hi).normalized())

	# The two pipeline halves, with the bin tees at 1/3 and 2/3.
	_pipe(a_lo, a_mid)
	_pipe(b_mid, b_hi)
	_bin_station(a_lo.lerp(a_mid, 1.0 / 3.0), a_mid - a_lo, -1.0, "blood_drop", 90.0)
	_bin_station(a_lo.lerp(a_mid, 2.0 / 3.0), a_mid - a_lo, 1.0, "fire", 90.0)
	_bin_station(b_mid.lerp(b_hi, 1.0 / 3.0), b_hi - b_mid, -1.0, "fire", 0.0)
	_bin_station(b_mid.lerp(b_hi, 2.0 / 3.0), b_hi - b_mid, 1.0, "blood_drop", 180.0)

	# End extensions and the light units on them.
	_light_unit(a_lo, 1.0, 1.0)
	_light_unit(b_hi, -1.0, -1.0)

	add_label("pipeline", _meshes_aabb(_pipe_root), _pipe_root)


## A tee on the pipeline (run along `run`) with a horizontal 12" arm toward `side` (+-X),
## the bar tee and its 4" stubs, and the crate on top. `print_yaw` turns the print
## about +Y (0: image top toward -Z).
func _bin_station(c: Vector3, run: Vector3, side: float, symbol: String, print_yaw: float) -> void:
	var out := Vector3(side, 0, 0)
	_tee(c, run.normalized(), out)
	var bar := c + out * ARM
	_pipe(c, bar)
	_tee(bar, Vector3.BACK, -out)
	for s in [-1.0, 1.0]:
		_pipe(bar, bar + Vector3(0, 0, s * (IN_TEE_G + 4.0 * IN)))
	var crate_pos := Vector3(c.x + side * CRATE_OFF, c.y + TEE_OD * 0.5, c.z)
	_crate(crate_pos, symbol, print_yaw)


## The crate, its insert and the print. `pos` is the centre of the crate's bottom.
func _crate(pos: Vector3, symbol: String, print_yaw: float) -> void:
	var root := Node3D.new()
	root.name = "Bin_" + symbol
	root.position = pos
	add_child(root)
	var blue := mat(CRATE_BLUE, 0.55)
	var white := mat(INSERT_WHITE, 0.6)
	var h := CRATE * 0.5
	var t := CRATE_WALL
	# Floor (black base) and the four walls, each with its printed outside face. The
	# handle faces look along Z (assumption: the drawing has no handles).
	add_box(Vector3(CRATE, 0.6 * IN, CRATE), Vector3(0, 0.3 * IN, 0), mat(CRATE_BLACK, 0.6), root)
	var faces := [
		[Vector3(0, 0, h - t * 0.5), 0.0, "crate_handle.png"],
		[Vector3(0, 0, -h + t * 0.5), 180.0, "crate_handle.png"],
		[Vector3(h - t * 0.5, 0, 0), 90.0, "crate_side.png"],
		[Vector3(-h + t * 0.5, 0, 0), -90.0, "crate_side.png"],
	]
	for f in faces:
		var w := Node3D.new()
		w.position = f[0] + Vector3(0, CRATE_H * 0.5, 0)
		w.rotation.y = deg_to_rad(f[1])
		root.add_child(w)
		add_box(Vector3(CRATE, CRATE_H, t), Vector3.ZERO, blue, w)
		_quad(Vector2(CRATE, CRATE_H), Vector3(0, 0, t * 0.5 + 0.0005),
				tex_mat("res://assets/props/bins/" + f[2], 0.55), w)
		# Top rim lip, a little proud of the wall.
		add_box(Vector3(CRATE + 0.2 * IN, 0.45 * IN, t + 0.2 * IN),
				Vector3(0, CRATE_H * 0.5 - 0.225 * IN, 0.1 * IN), blue, w)
		# Insert lining this wall.
		add_box(Vector3(CRATE - 2 * t, CRATE_H - 1.0 * IN, INSERT_T),
				Vector3(0, 0.3 * IN, -t * 0.5 - INSERT_T * 0.5), white, w)
	# Insert floor, then the print on it, face up.
	var floor_y := 0.6 * IN
	add_box(Vector3(CRATE - 2 * t, INSERT_T, CRATE - 2 * t), Vector3(0, floor_y + INSERT_T * 0.5, 0), white, root)
	var p := Node3D.new()
	p.position = Vector3(0, floor_y + INSERT_T + 0.001, 0)
	p.rotation_order = EULER_ORDER_YXZ  # yaw * pitch: lay the panel face up, then turn it
	p.rotation = Vector3(-PI * 0.5, deg_to_rad(print_yaw), 0)
	root.add_child(p)
	add_print(Vector2(PRINT, PRINT), Vector3.ZERO, "res://assets/props/bins/%s.png" % symbol, p, "Print", 0.0005)
	add_label("bin-" + symbol, AABB(Vector3(-h - 0.1 * IN, 0, -h - 0.1 * IN),
			Vector3(CRATE + 0.2 * IN, CRATE_H, CRATE + 0.2 * IN)), root)


## 12" extension from the pipeline end tee `j` toward `side` (+-X), the light tee with
## its drop pipe, and the enclosure beside the drop pipe, lid facing `facing` (+-Z).
func _light_unit(j: Vector3, side: float, facing: float) -> void:
	var t := j + Vector3(side * EXT, 0, 0)
	_pipe(j, t)
	_tee(t, Vector3.RIGHT, Vector3.DOWN)
	var drop_end := t + Vector3(0, -(IN_TEE_G + DROP), 0)
	_pipe(t, drop_end)

	var root := Node3D.new()
	root.name = "Light"
	root.position = Vector3(t.x - side * (OD * 0.5 + BOX.x * 0.5 + 0.003),
			t.y - TEE_OD * 0.5 - 0.004 - BOX.y * 0.5, t.z + facing * 0.55 * IN)
	if facing < 0:
		root.rotation.y = PI
	add_child(root)
	# Grey body with a clear lid on +Z (local); the ring sits behind the lid, so the
	# lid is drawn as a pale panel and the ring just in front of it.
	add_box(BOX - Vector3(0, 0, 0.012), Vector3(0, 0, -0.006), mat(ENCL_GREY, 0.5), root)
	var on := variant != "lights_off"
	var lid := mat(Color(0.70, 0.74, 0.76), 0.15)
	if on:
		lid = _emissive(Color(0.70, 0.62, 0.62), Color(0.35, 0.02, 0.01), 0.15)
	add_box(Vector3(BOX.x, BOX.y, 0.012), Vector3(0, 0, BOX.z * 0.5 - 0.006), lid, root)
	add_box(Vector3(0.108, 0.120, 0.003), Vector3(0, 0, BOX.z * 0.5 - 0.02), mat(Color(0.12, 0.25, 0.15), 0.5), root)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.020
	ring.outer_radius = 0.0275
	ring.rings = 32
	ring.ring_segments = 8
	var ring_mat := mat(Color(0.85, 0.85, 0.82), 0.4)
	if on:
		ring_mat = _emissive(Color(1.0, 0.2, 0.15), Color(6.0, 0.25, 0.12), 0.3)
	var mi := _add(ring, ring_mat, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, 0, BOX.z * 0.5 + 0.002)), root, "LedRing")
	mi.scale = Vector3(1, 0.4, 1)
	add_label("pipeline_light", AABB(-BOX * 0.5, BOX), root)


## A 1" sch40 tee: run along `run` (both sockets), branch toward `branch`.
func _tee(c: Vector3, run: Vector3, branch: Vector3) -> void:
	add_pipe(TEE_OD, c - run * TEE_HALF, c + run * TEE_HALF, _pvc, _pipe_root)
	add_pipe(TEE_OD, c, c + branch * TEE_HALF, _pvc, _pipe_root)


func _pipe(a: Vector3, b: Vector3) -> void:
	add_pipe(OD, a, b, _pvc, _pipe_root)


func _quad(size: Vector2, center: Vector3, material: Material, parent: Node3D) -> void:
	var q := QuadMesh.new()
	q.size = size
	_add(q, material, Transform3D(Basis.IDENTITY, center), parent, "Face")


func _emissive(albedo: Color, emission: Color, roughness: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = UnderwaterLit
	m.set_shader_parameter("albedo", albedo)
	m.set_shader_parameter("roughness", roughness)
	m.set_shader_parameter("emission", emission)
	return m


## AABB, in this prop's space, of every mesh under `node`.
func _meshes_aabb(node: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for m in node.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var xf := mi.transform
		var p := mi.get_parent()
		while p != self and p is Node3D:
			xf = (p as Node3D).transform * xf
			p = p.get_parent()
		var b := xf * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box
