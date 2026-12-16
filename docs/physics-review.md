# `wauv_sim/physics.py`: review notes for the team

`physics.py` is shared by Isaac (`run_sub.py`, applied to a PhysX body) and the portable sim
(`server.py`, applied to a numpy or MuJoCo body). Changes there affect both. This file lists
what the model does now, what was checked against ArduSub SITL, and the numbers that still
need real data.

## What it does

- **Thrusters:** the T200 polynomial from von Benzon et al. 2022 maps PWM to thrust. There
  is a ±25 µs deadband around 1500 and no thrust for a missing pulse (outside 1000–2000).
  Each thruster loses thrust as its duct comes out of the water, over `VENT_BAND` = 0.1 m.
- **Directions:** `THR_DIR` is ArduSub's VECTORED_6DOF mixer (`FRAME_CONFIG 2`) written in
  FLU, so a positive PWM pushes a vertical thruster's thrust **down**. `tests/test_sim.py`
  checks every axis against the mixer table, and `tools/sitl_check.py` checks them against
  real ArduSub 4.7.3. With ArduSub flying, ALT_HOLD holds depth to about 3 cm.
- **Hydrodynamics (Fossen):** linear plus quadratic damping on the velocity relative to the
  water, weight, buoyancy at the COB, diagonal added mass, and the added-mass Coriolis
  terms at a reduced strength (see below). Drag, buoyancy and added mass all scale with the
  submerged fraction of the hull box.
- **Equivalent wrench:** the integrator moves a rigid body of `MASS`/`INERTIA` with gravity
  off. Fossen's equation `(M_RB + M_A) ν̇ = τ − C_RB ν − …` is turned into the wrench that
  gives that body exactly Fossen's acceleration. Gravity and buoyancy are divided by
  `M_RB + M_A` too. That's intended: in Fossen they act through the same total mass as
  every other term. Leaving them unscaled would make the sub sink and rise faster than it
  can push the water around it.
- **Surface:** extra heave damping at the waterline (`SURF_HEAVE_DAMP`, weight
  `4 s (1 − s)`). It stands in for wave-making. Without it, the waterline acts as a stiff,
  barely damped spring and the sub bobs. With full up-thrust the sub settles at the surface
  (`test_full_up_thrust_settles_at_the_surface`).

## Numbers that are guesses or need checking

| Constant | Now | Why it's in doubt | Who can answer |
|---|---|---|---|
| `MASS`, `INERTIA`, `BUOYANCY`, `COB` | BlueROV2 Heavy published values | Our sub isn't a stock Heavy | Mechanical: CAD mass properties, or a weigh plus float test |
| `THR_POS` | Placeholder Heavy layout | Marked TODO | Mechanical: CAD |
| `HULL_BOX` | 0.457 × 0.575 × 0.254 m | Collision and submergence box | CAD bounding box |
| `THR_POLY` | 30.4 N at full, the same forward and reverse | A real T200 is asymmetric (reverse is about 80% of forward), and thrust depends on battery voltage. Which voltage was this fit at? | Whoever owns the power system; compare with Blue Robotics' T200 data at our pack voltage |
| `LIN_DAMP`, `QUAD_DAMP` | von Benzon Heavy values | The sim's top speeds come out at 2.1 m/s forward, 1.9 lateral and 1.7 down. Blue Robotics quotes about 1.5 m/s forward for the BlueROV2, so either drag is too low or thrust too high | A pool test: full forward, time over a known distance |
| `ADDED_MASS_COUPLING` | 0.1 | At 1.0 the Munk moment (Z added mass is 2.6 × X) beats the 2 cm metacentric height above about 1 m/s, and the uncontrolled hull tumbles nose-down. The real open-frame sub doesn't do that in MANUAL. Potential flow overstates it for a bluff frame | A pool test: full forward in MANUAL, watch the pitch |
| `SURF_HEAVE_DAMP` | 250 N·s/m | Tuned by eye so the surface stops bobbing | Video of the sub surfacing |
| MuJoCo `FRICTION` (`wauv_sim/body.py`) | 0.4 | Hull against pool tile and gate pipe | Guess; low priority |

## Not modelled

- Lever-arm effects on the IMU (centripetal and tangential acceleration at `IMU_OFF`).
- Waves, current (`CURRENT_WORLD` is there but zero), and a thruster's lag behind its command.
- The buoyancy centre moving as the hull breaks the surface.
- Thruster–thruster and thruster–hull interaction.
