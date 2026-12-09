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

# thrust direction for +PWM (normalized below)
THR_DIR = np.array([
    [1,  1, 0],  # 1 front right
    [1, -1, 0],  # 2 front left
    [1, -1, 0],  # 3 back right
    [1,  1, 0],  # 4 back left
    [0,  0, 1],  # 5 front right, vertical
    [0,  0, 1],  # 6 front left, vertical
    [0,  0, 1],  # 7 back right, vertical
    [0,  0, 1],  # 8 back left, vertical
], float)

THR_DIR /= np.linalg.norm(THR_DIR, axis=1, keepdims=True)

# T200 thrust [N] vs command V in [-1, 1] (von Benzon et al. 2022)
THR_POLY = [-140.3, 0, 389.9, 0, -404.1, 0, 176.0, 0, 8.9, 0]


def thruster_wrench(pwm):
    "Take in the pwm for each thruster and output overall wrench [Fx Fy Fz Tx Ty Tz]"

    # convert pwm from Ardusub to v command
    v = np.clip((np.asarray(pwm,float) - 1500.0) / 400.0, -1.0, 1.0)

    # force vector (THR_DIR as a vector) for each thruster
    f = np.polyval(THR_POLY,v)[:, None] * THR_DIR

    # sum forces and torques for overall wrench
    return np.concatenate([f.sum(0), np.cross(THR_POS, f).sum(0)])


def submerged(R_wb, z):
    "Fraction of the hull box below the flat water surface at SURFACE_Z"
    h = 0.5 * np.abs(R_wb[2]) @ HULL_BOX  # half-height of the tilted box in world z
    return float(np.clip((SURFACE_Z - (z - h)) / (2 * h), 0.0, 1.0))


def fossen_wrench(R_wb, v_b, w_b, current_b, tau_thr, z):
    "Fossen model forward time step with pseudo-implicit added mass, scaled by how much is underwater"

    s = submerged(R_wb, z)

    nu = np.concatenate([v_b - current_b, w_b])
    damping = -s * (LIN_DAMP + QUAD_DAMP * np.abs(nu)) * nu

    f_weight = R_wb.T @ np.array([0.0, 0.0, -MASS * G])
    f_buoy = R_wb.T @ np.array([0.0, 0.0, s * BUOYANCY])
    restoring = np.concatenate([f_weight + f_buoy, np.cross(COB, f_buoy)])

    added = s * ADDED_MASS
    scale = np.concatenate([MASS / (MASS + added[:3]), INERTIA / (INERTIA + added[3:])])

    return (damping + restoring + s * tau_thr) * scale


# ADJUST PHYSICS HERE
PHYSICS = fossen_wrench


def quat_wxyz_to_R(q):
    w, x, y, z = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
        [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
        [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
    ])