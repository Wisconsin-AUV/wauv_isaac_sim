extends "res://scripts/prop.gd"
## RoboSub 2026 Task 1, Begin Assessment (the gate).
##
## A floating PVC top bar with two hanging legs, each leg a 1/2" pipe inside a 3"
## square box of corrugated plastic, 24" red + 24" black. Seen from the FRONT the
## right leg is red on top ("Red, Right, Above") and the left leg black on top. A 2"
## red divider hangs from the centre tee and splits the gate into halves; a 12x12 in
## role sign hangs under the bar in each half, printed on the front only. No bottom
## bar: the gate floats just below the surface and is moored to the floor (mooring
## lines aren't modelled, their length depends on the scenario depth).
##
## Origin: the centre of the top bar's axis (centre of the middle tee), so a scenario's
## z is the depth of the top bar's axis. Front (+Z) is the side the sub approaches
## from; the bar runs along X, legs hang along -Y. Right seen from the front is +X.
##
## Variants (which half carries which sign; the handbook says "either side"):
##   "survey_left"  (default, also "") Survey & Repair on the left half seen from the
##                  front (-X), Search & Rescue on the right (+X). Matches the handbook
##                  figure (p. 45).
##   "survey_right" swapped, as on the official drawing's front view.
##
## Sources:
##   Handbook 2026 3.2.2 (hb.txt 1432-1510) and the figure on p. 45: 120 x 60 in
##     nominal, 3" boxes, red/black arrangement, 2" x 24" red divider, 12x12 in vinyl
##     signs, back view shows the signs blank.
##   Task1_Gate2_2026.pdf (RoboNation, DKN; assembly saved 7 Jun 2026), BOM:
##     2x 3/4" sch40 pipe 60"   -> the two top bar halves (Detail B: 1.05" pipe into the
##                                 corner tee)
##     2x Foam_05 48"           -> buoyancy foam on each half, 1.73" OD
##     3x 3/4" tee              -> centre tee (run along the bar, branch down) and one
##                                 corner tee per end (run vertical, branch to the bar)
##     2x 1/2" tee              -> top of each leg, run front-to-back (Detail B), hung
##                                 just below the corner tee
##     2x 1/2" pipe 47"         -> the legs, inside the boxes
##     2x Red 24", 2x Black 24" -> the leg boxes (3" square)
##     1x 3/4" pipe 6"          -> stub from the centre tee down behind the divider
##                                 (Detail A; the back view shows it over the divider)
##     1x Divide 24"            -> divider
##     2x 2026_StartAssessment  -> the signs; 4x 1/2" pipe 12" -> a stiffener along the
##                                 top and bottom of each sign, behind it (Detail C)
##   Part sizes solved from the mass properties stored in the SolidWorks parts (volume
##     and area -> section): divider 2.00 x 24.00 x 0.16 in; foam OD 1.730 in, ID
##     0.840 in; box wall 0.16 in; sign 12 x 12 in x 3.0 mm.
##   Scaled from the drawing's front view (1:24, 25 px/in at 600 dpi, +-0.1 in) and
##     Detail B / A (1:6): leg axes 61.05 in either side of centre (60" pipe plus the
##     tees' centre-to-socket offsets); foam from 6.0 to 54.0 in out from centre; box
##     top 4.4 in below the bar axis; 1/2" leg tee 2.4 in below; divider from 2.2 to
##     26.2 in below; sign top 0.87 in below (touching the foam), sign centres 30.75 in
##     either side (drawn at -30.2/+31.2, averaged); corner tee run 2.75 in tall,
##     1.33 in hub OD.
##   Artwork: Official images/Task1_SurveyRepair.png, Task1_SearchRescue.png (12x12 in).
##     Icon boxes measured in the PNGs (fractions of the print, from its top-left).
##
## Where the drawing and the handbook disagree, the drawing (the 2026 build drawing
## with parts list) wins: it hangs 48" boxes on 47" 1/2" legs 4.4 in below the bar, so
## the gate is about 53.8 in (1.37 m) tall from the tee tops to the box bottoms and
## 123.4 in (3.14 m) across the corner tees; the handbook figure (older 3/4" legs,
## 6 in gap, leg pipe sticking out 6 in below the boxes) gives 60 x 120 in.

const BAR_OD: float = PVC_OD["3/4"]
const LEG_OD: float = PVC_OD["1/2"]
const FOAM_OD := 1.73 * IN
const FOAM_LEN := 48.0 * IN
const FOAM_INNER := 6.0 * IN           # foam starts this far out from the centre
const LEG_X := 61.05 * IN              # leg axes, either side of centre
const BOX_W := 3.0 * IN
const BOX_SEG := 24.0 * IN             # each colour
const BOX_TOP := -4.4 * IN
const TEE34_OD := 1.33 * IN            # 3/4" sch40 tee hub
const TEE34_HALF := 1.375 * IN         # centre to end of a 3/4" tee
const TEE12_OD := 1.10 * IN            # 1/2" sch40 tee hub
const TEE12_HALF := 1.15 * IN
const LEG_TEE_Y := -2.4 * IN
const DIV_W := 2.0 * IN
const DIV_T := 0.16 * IN
const DIV_TOP := -2.2 * IN
const DIV_LEN := 24.0 * IN
const STUB_TOP := -0.55 * IN           # 6" stub, top seated in the tee's branch socket
const SIGN := 12.0 * IN
const SIGN_T := 0.003
const SIGN_TOP := -0.87 * IN
const SIGN_X := 30.75 * IN

const RED := Color(0.78, 0.06, 0.07)   # red corrugated plastic (sRGB)
const BLACK := Color(0.035, 0.035, 0.04)
const FOAM := Color(0.32, 0.33, 0.35)  # grey polyethylene pipe foam
const CORD := Color(0.2, 0.2, 0.2)

const ART := "res://assets/props/gate/"
## Icon boxes on each print as [u0, v0, u1, v1], fractions from the print's top-left.
const ICONS := {
	"survey_repair": {
		"role_sign-compass": [0.0443, 0.0391, 0.5356, 0.5304],
		"role_sign-hammer_pick": [0.4566, 0.4705, 0.9479, 0.9470],
	},
	"search_rescue": {
		"role_sign-life_ring": [0.4748, 0.0373, 0.9635, 0.5634],
		"role_sign-sos": [0.0382, 0.4722, 0.5295, 0.9635],
	},
}


func _build() -> void:
	var survey_x := -SIGN_X
	match variant:
		"", "survey_left":
			pass
		"survey_right":
			survey_x = SIGN_X
		_:
			push_warning("[gate] unknown variant '%s', using survey_left" % variant)

	var frame := Node3D.new()
	frame.name = "Frame"
	add_child(frame)
	var pvc := mat(PVC_WHITE, 0.55)
	var red := mat(RED, 0.65)
	var black := mat(BLACK, 0.6)

	# Top bar: one 3/4" pipe per half, centre tee to corner tee, with foam on it.
	for s in [-1.0, 1.0]:
		add_pipe(BAR_OD, Vector3.ZERO, Vector3(s * LEG_X, 0, 0), pvc, frame, "Bar")
		add_pipe(FOAM_OD, Vector3(s * FOAM_INNER, 0, 0), Vector3(s * (FOAM_INNER + FOAM_LEN), 0, 0),
			mat(FOAM, 0.9), frame, "Foam")
		# Corner tee: run vertical on the leg axis, branch toward the centre.
		var cx: float = s * LEG_X
		add_pipe(TEE34_OD, Vector3(cx, -TEE34_HALF, 0), Vector3(cx, TEE34_HALF, 0), pvc, frame, "CornerTee")
		add_pipe(TEE34_OD, Vector3(cx, 0, 0), Vector3(cx - s * TEE34_HALF, 0, 0), pvc, frame, "CornerTeeBranch")
		_build_leg(cx, s > 0, frame, pvc, red, black)

	# Centre tee: run along the bar, branch down; the 6" stub hangs behind the divider.
	add_pipe(TEE34_OD, Vector3(-TEE34_HALF, 0, 0), Vector3(TEE34_HALF, 0, 0), pvc, frame, "CentreTee")
	add_pipe(TEE34_OD, Vector3.ZERO, Vector3(0, -TEE34_HALF, 0), pvc, frame, "CentreTeeBranch")
	add_pipe(BAR_OD, Vector3(0, STUB_TOP, 0), Vector3(0, STUB_TOP - 6.0 * IN, 0), pvc, frame, "Stub")
	add_box(Vector3(DIV_W, DIV_LEN, DIV_T), Vector3(0, DIV_TOP - DIV_LEN * 0.5, BAR_OD * 0.5 + DIV_T * 0.5),
		red, frame, "Divider")

	var gate_top := TEE34_HALF
	var gate_bottom := BOX_TOP - 2.0 * BOX_SEG
	var half_w := LEG_X + TEE34_OD * 0.5
	add_label("gate", AABB(Vector3(-half_w, gate_bottom, -BOX_W * 0.5),
		Vector3(2.0 * half_w, gate_top - gate_bottom, BOX_W)), frame)

	_build_sign("survey_repair", survey_x)
	_build_sign("search_rescue", -survey_x)


## One hanging leg: 1/2" tee (run front-to-back) tied under the corner tee, the 1/2"
## pipe down into the box, then the two 24" box segments. Right leg (+X): red on top.
func _build_leg(x: float, right: bool, frame: Node3D, pvc: Material, red: Material,
		black: Material) -> void:
	add_pipe(TEE12_OD, Vector3(x, LEG_TEE_Y, -TEE12_HALF), Vector3(x, LEG_TEE_Y, TEE12_HALF), pvc, frame, "LegTee")
	add_pipe(TEE12_OD, Vector3(x, LEG_TEE_Y, 0), Vector3(x, LEG_TEE_Y - TEE12_HALF, 0), pvc, frame, "LegTeeBranch")
	# The drawing leaves a gap between the two tees; a tie closes it in the real build.
	add_pipe(0.005, Vector3(x, -TEE34_HALF + 0.005, 0), Vector3(x, LEG_TEE_Y + TEE12_OD * 0.5 - 0.002, 0),
		mat(CORD, 0.9), frame, "Tie")
	add_pipe(LEG_OD, Vector3(x, LEG_TEE_Y - TEE12_HALF + 0.01, 0), Vector3(x, BOX_TOP - 0.01, 0), pvc, frame, "LegPipe")
	var upper := red if right else black
	var lower := black if right else red
	add_box(Vector3(BOX_W, BOX_SEG, BOX_W), Vector3(x, BOX_TOP - BOX_SEG * 0.5, 0), upper, frame, "BoxUpper")
	add_box(Vector3(BOX_W, BOX_SEG, BOX_W), Vector3(x, BOX_TOP - BOX_SEG * 1.5, 0), lower, frame, "BoxLower")


## A 12x12 in sign hanging under the bar at x, front printed, back plain white, with a
## 12" 1/2" stiffener behind its top and bottom edges. One label per printed icon.
func _build_sign(art: String, x: float) -> void:
	var c := Vector3(x, SIGN_TOP - SIGN * 0.5, 0)
	add_print(Vector2(SIGN, SIGN), c, ART + art + ".png", self, "Sign_" + art, SIGN_T,
		mat(Color(0.93, 0.93, 0.92), 0.6))
	var pvc := mat(PVC_WHITE, 0.55)
	var pz := -SIGN_T * 0.5 - LEG_OD * 0.5
	for py in [SIGN_TOP - LEG_OD * 0.5, SIGN_TOP - SIGN + 0.3 * IN]:
		add_pipe(LEG_OD, Vector3(x - SIGN * 0.5, py, pz), Vector3(x + SIGN * 0.5, py, pz), pvc, self, "SignPipe")
	# Label anchor without meshes, so the icon labels don't tag the whole print.
	var anchor := Node3D.new()
	anchor.name = "Labels_" + art
	anchor.position = c + Vector3(0, 0, SIGN_T * 0.5)
	add_child(anchor)
	var icons: Dictionary = ICONS[art]
	for cls in icons:
		var b: Array = icons[cls]
		var x0: float = (b[0] - 0.5) * SIGN
		var x1: float = (b[2] - 0.5) * SIGN
		var y0: float = (0.5 - b[3]) * SIGN
		var y1: float = (0.5 - b[1]) * SIGN
		add_label(cls, AABB(Vector3(x0, y0, -0.002), Vector3(x1 - x0, y1 - y0, 0.004)), anchor)
