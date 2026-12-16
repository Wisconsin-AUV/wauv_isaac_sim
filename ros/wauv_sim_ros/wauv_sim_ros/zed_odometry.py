"""What the ZED's positional tracking would report for a sim body pose. No ROS.

The ZED's tracking frame (RIGHT_HANDED_Z_UP_X_FWD, REFERENCE_FRAME.WORLD) starts at the
camera, with z along gravity from the IMU and x along the camera's heading at the moment
tracking starts. So roll and pitch are absolute but yaw and position are relative to the
start: this module drops the world's yaw at the first pose and keeps its tilt.
"""

import math

import numpy as np

ZED_MOUNT = np.array([0.20, 0.0, 0.05])   # body FLU, assets/auv.usda


def quat_to_matrix(w, x, y, z):
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
        [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
        [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
    ])


def matrix_to_quat(m):
    """(w, x, y, z), w >= 0."""
    t = m[0, 0] + m[1, 1] + m[2, 2]
    if t > 0:
        s = 2.0 * math.sqrt(t + 1.0)
        q = (0.25 * s, (m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s)
    else:
        i = int(np.argmax([m[0, 0], m[1, 1], m[2, 2]]))
        j, k = (i + 1) % 3, (i + 2) % 3
        s = 2.0 * math.sqrt(1.0 + m[i, i] - m[j, j] - m[k, k])
        v = [0.0, 0.0, 0.0]
        v[i] = 0.25 * s
        v[j] = (m[j, i] + m[i, j]) / s
        v[k] = (m[k, i] + m[i, k]) / s
        q = ((m[k, j] - m[j, k]) / s, *v)
    q = np.array(q)
    return q if q[0] >= 0 else -q


def rot_z(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]])


def small_rotation(rx, ry, rz):
    """Rotation by the vector (rx, ry, rz), radians (Rodrigues)."""
    v = np.array([rx, ry, rz])
    a = np.linalg.norm(v)
    if a < 1e-12:
        return np.eye(3)
    k = v / a
    kx = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    return np.eye(3) + math.sin(a) * kx + (1 - math.cos(a)) * kx @ kx


def rotation_vector(m):
    """Inverse of small_rotation."""
    c = max(-1.0, min(1.0, (np.trace(m) - 1.0) / 2.0))
    a = math.acos(c)
    v = np.array([m[2, 1] - m[1, 2], m[0, 2] - m[2, 0], m[1, 0] - m[0, 1]])
    if a < 1e-9:
        return v / 2.0
    return v * (a / (2.0 * math.sin(a)))


class ZedOdometry:
    """Feed it body poses in order; it returns the ZED-style camera pose and twist.

    Error model, all off by default:
      pos_noise   white noise on each position axis, m (1 sigma)
      rot_noise   white noise on each rotation axis, rad
      pos_drift   random walk on position, m per sqrt(s); VSLAM drift grows like this
      yaw_drift   heading drift, rad/s; it also swings the position estimate around the start,
                  the way a VSLAM yaw error does
    """

    def __init__(self, mount=ZED_MOUNT, rng=None):
        self.mount = np.asarray(mount, dtype=float)
        self.rng = rng or np.random.default_rng()
        self.reset()

    def reset(self):
        self.origin = None          # (camera position, yaw-only rotation) at the first pose
        self.prev = None            # (t, true relative position, true relative rotation)
        self.drift = np.zeros(3)
        self.yaw_err = 0.0
        self.lin_vel = np.zeros(3)
        self.ang_vel = np.zeros(3)  # body frame

    def update(self, t, pos, quat_wxyz, pos_noise=0.0, rot_noise=0.0, pos_drift=0.0,
               yaw_drift=0.0, smoothing=0.5):
        """Returns (position, quat_wxyz, lin_vel_world, ang_vel_body); velocities are in
        the tracking frame and the camera frame respectively, both from finite differences."""
        r_world = quat_to_matrix(*quat_wxyz)
        cam = np.asarray(pos, dtype=float) + r_world @ self.mount
        if self.origin is None:
            yaw0 = math.atan2(r_world[1, 0], r_world[0, 0])
            self.origin = (cam, rot_z(yaw0))
        c0, rz0 = self.origin
        p_true = rz0.T @ (cam - c0)
        r_true = rz0.T @ r_world

        if self.prev is not None:
            dt = t - self.prev[0]
            if dt > 1e-6:
                v = (p_true - self.prev[1]) / dt
                w = rotation_vector(self.prev[2].T @ r_true) / dt
                a = smoothing
                self.lin_vel = a * self.lin_vel + (1 - a) * v
                self.ang_vel = a * self.ang_vel + (1 - a) * w
                if pos_drift > 0:
                    self.drift += self.rng.normal(0.0, pos_drift * math.sqrt(dt), 3)
                self.yaw_err += yaw_drift * dt
        self.prev = (t, p_true, r_true)

        r_err = rot_z(self.yaw_err)
        p = r_err @ p_true + self.drift
        r = r_err @ r_true
        if pos_noise > 0:
            p = p + self.rng.normal(0.0, pos_noise, 3)
        if rot_noise > 0:
            r = small_rotation(*self.rng.normal(0.0, rot_noise, 3)) @ r
        return p, matrix_to_quat(r), r_err @ self.lin_vel, self.ang_vel.copy()
