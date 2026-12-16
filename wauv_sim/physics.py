import numpy as np

G = 9.81
# BlueROV2 Heavy published values
MASS = 11.5 # [kg]
INERTIA = np.array([0.16, 0.16, 0.16]) # Ixx Iyy Izz [kg m^2]
BUOYANCY = 114.8 # [N]
COB = np.array([0.0, 0.0, 0.02]) #[m]
ADDED_MASS = np.array([5.5, 12.7, 14.57, 0.12, 0.12, 0.12])
LIN_DAMP = np.array([4.03, 6.22, 5.18, 0.07, 0.07, 0.07])
QUAD_DAMP = np.array([18.18, 21.66, 36.99, 1.55, 1.55, 1.55])
CURRENT_WORLD = np.array([0.0, 0.0, 0.0]) # water current, world frame [m/s]
SURFACE_Z = 0.0
HULL_BOX = np.array([0.457, 0.575, 0.254])

# Heave damping from making waves while the hull pierces the surface [N s/m], applied with
# weight 4 s (1 - s) so it vanishes fully submerged or fully out. Without it the waterline
# is a stiff, almost undamped spring (buoyancy and thrust both change over a few cm) and the
# sub bobs at the surface instead of settling. Tuned by eye, not measured.
SURF_HEAVE_DAMP = 250.0

# Fraction of the potential-flow added-mass Coriolis/centripetal terms (C_A) to apply. At 1.0
# the Munk moment, with Z added mass 2.6x the X one, out-pitches the 2 cm metacentric height
# above about 1 m/s and the uncontrolled hull tumbles nose-down; the real open-frame sub does
# not do that in MANUAL. Potential flow overstates it for a bluff frame, so it is scaled down
# until someone measures it. 0.1 gives ~15 deg of pitch at full forward with no stabilization.
ADDED_MASS_COUPLING = 0.1

# thruster positions from the CoM [m], FLU (x fwd, y left, z up), ArduSub motor order
# TODO add in real values (keep updated)
THR_POS = np.array([
    [ 0.156, -0.111, 0.000],  # 1 front right, horizontal
    [ 0.156,  0.111, 0.000],  # 2 front left, horizontal
    [-0.156, -0.111, 0.000],  # 3 back right, horizontal
    [-0.156,  0.111, 0.000],  # 4 back left, horizontal
    [ 0.120, -0.218, 0.085],  # 5 front right, vertical
    [ 0.120,  0.218, 0.085],  # 6 front left, vertical
    [-0.120, -0.218, 0.085],  # 7 back right, vertical
    [-0.120,  0.218, 0.085],  # 8 back left, vertical
])

# Thrust direction for PWM > 1500. This must match the frame ArduSub mixes for, not the
# hardware: it is the (forward, lateral, throttle) factor table of FRAME_CONFIG 2
# (VECTORED_6DOF, AP_Motors6DOF.cpp) rewritten in FLU. ArduSub's lateral is +right and its
# throttle factor is -1 on the verticals, so a positive output pushes the hull DOWN. On the
# real sub, prop handedness and MOT_n_DIRECTION make the hardware agree with this table.
THR_DIR = np.array([
    [-1, -1,  0],  # 1 front right
    [-1,  1,  0],  # 2 front left
    [ 1, -1,  0],  # 3 back right
    [ 1,  1,  0],  # 4 back left
    [ 0,  0, -1],  # 5 front right, vertical
    [ 0,  0, -1],  # 6 front left, vertical
    [ 0,  0, -1],  # 7 back right, vertical
    [ 0,  0, -1],  # 8 back left, vertical
], float)

THR_DIR /= np.linalg.norm(THR_DIR, axis=1, keepdims=True)

# T200 thrust [N] vs command V in [-1, 1] (von Benzon et al. 2022)
THR_POLY = [-140.3, 0, 389.9, 0, -404.1, 0, 176.0, 0, 8.9, 0]
ESC_DEADBAND = 25.0  # [us] either side of 1500 where the Basic ESC (and ArduSub SITL) outputs nothing
# A thruster loses thrust as its duct breaks the surface; it goes from full to none over this
# depth band, centred on the thruster. About one T200 duct diameter.
VENT_BAND = 0.1  # [m]


def smoothstep(x):
    x = np.clip(x, 0.0, 1.0)
    return x * x * (3.0 - 2.0 * x)


def thruster_wrench(pwm, R_wb=None, z=None):
    """Take in the pwm for each thruster and output overall wrench [Fx Fy Fz Tx Ty Tz], body FLU.
    With the hull attitude R_wb and CoM height z, thrusters near or above the surface ventilate."""

    pwm = np.asarray(pwm, float)
    v = np.clip((pwm - 1500.0) / 400.0, -1.0, 1.0)
    v[np.abs(pwm - 1500.0) <= ESC_DEADBAND] = 0.0
    v[(pwm < 1000.0) | (pwm > 2000.0)] = 0.0   # no valid pulse (ArduSub sends 0 before its outputs start): ESC stops

    f = np.polyval(THR_POLY, v)[:, None] * THR_DIR

    if R_wb is not None:
        depth = SURFACE_Z - (z + THR_POS @ R_wb[2])   # R_wb[2] . p = world z offset of each thruster
        f *= smoothstep(depth / VENT_BAND + 0.5)[:, None]

    return np.concatenate([f.sum(0), np.cross(THR_POS, f).sum(0)])


def submerged(R_wb, z):
    "Fraction of the hull box below the flat water surface at SURFACE_Z"
    h = 0.5 * np.abs(R_wb[2]) @ HULL_BOX  # half-height of the tilted box in world z
    return float(np.clip((SURFACE_Z - (z - h)) / (2 * h), 0.0, 1.0))


def fossen_wrench(R_wb, v_b, w_b, current_b, tau_thr, z):
    """Fossen model as an equivalent wrench on a rigid body of MASS / INERTIA, body FLU.

    The caller integrates that rigid body (PhysX in Isaac, server.py's integrator or MuJoCo
    here) with gravity off, and the integrator already adds the rigid-body Coriolis terms
    w x (M v) and w x (I w). Fossen wants (M_RB + M_A) nu_dot = tau - C_RB nu, so every
    non-inertial term, gravity and buoyancy included, is divided by M_RB + M_A, and the
    integrator's own C_RB nu is swapped for the scaled one. Added mass and drag only count
    the submerged fraction of the hull."""

    s = submerged(R_wb, z)
    vr = v_b - current_b

    nu = np.concatenate([vr, w_b])
    damping = -s * (LIN_DAMP + QUAD_DAMP * np.abs(nu)) * nu
    vz_world = R_wb[2] @ vr
    damping[:3] += R_wb[2] * (-SURF_HEAVE_DAMP * 4.0 * s * (1.0 - s) * vz_world)   # R_wb.T @ (0, 0, f)

    f_weight = R_wb.T @ np.array([0.0, 0.0, -MASS * G])
    f_buoy = R_wb.T @ np.array([0.0, 0.0, s * BUOYANCY])
    restoring = np.concatenate([f_weight + f_buoy, np.cross(COB, f_buoy)])

    # -C_A(nu_r) nu_r for diagonal added mass (Fossen 2011, eq. 6.43). The yaw part is the Munk
    # moment, which turns a hull that is moving sideways and forward at once.
    added = s * ADDED_MASS
    p_lin, p_ang = added[:3] * vr, added[3:] * w_b
    coriolis_a = -ADDED_MASS_COUPLING * np.concatenate(
        [np.cross(w_b, p_lin), np.cross(vr, p_lin) + np.cross(w_b, p_ang)])

    rigid = np.concatenate([MASS * np.cross(w_b, v_b), np.cross(w_b, INERTIA * w_b)])
    scale = np.concatenate([MASS / (MASS + added[:3]), INERTIA / (INERTIA + added[3:])])

    return scale * (damping + restoring + tau_thr + coriolis_a - rigid) + rigid


# ADJUST PHYSICS HERE
PHYSICS = fossen_wrench


def quat_wxyz_to_R(q):
    w, x, y, z = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
        [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
        [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
    ])
