"""Rigid-body backends for server.py. Each one stands in for the PhysX body of run_sub.py:
it applies the wauv_sim.physics wrench every step and integrates, colliding with the pool.

    SimpleBody   numpy only; semi-implicit Euler and a box clamp against the walls and floor
    MujocoBody   MuJoCo contacts (friction, spin from glancing hits, scenario props)

Frames: world x forward/north, y left/west, z up, z=0 water surface. Body FLU. Quaternions
wxyz, body->world.
"""
import math

import numpy as np

from wauv_sim.physics import (
    CURRENT_WORLD, HULL_BOX, INERTIA, MASS, PHYSICS, SURFACE_Z, quat_wxyz_to_R, thruster_wrench,
)
from wauv_sim.world import POOL_DECK_Z, POOL_FLOOR_Z, POOL_X, POOL_Y

# sensor offsets from the hull origin, body FLU [m]; keep in sync with assets/auv.usda
IMU_OFF = np.array([0.0, 0.0, 0.03])        # lever-arm effects ignored, as in Isaac's IMU use
DEPTH_OFF = np.array([-0.15, 0.0, -0.05])

G_WORLD = np.array([0.0, 0.0, -9.81])
FLU_TO_FRD = np.diag([1.0, -1.0, -1.0])


def quat_mul(a, b):
    "Hamilton product of wxyz quaternions."
    aw, ax, ay, az = a
    bw, bx, by, bz = b
    return np.array([
        aw * bw - ax * bx - ay * by - az * bz,
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
    ])


def yaw_quat(yaw):
    return np.array([math.cos(0.5 * yaw), 0.0, 0.0, math.sin(0.5 * yaw)])


class Body:
    "State shared by the backends, plus the sensors SITL reads."

    name = "base"

    def __init__(self, spawn=(0.0, 0.0, -0.5), yaw=0.0):
        self.pos = np.array(spawn, float)           # world
        self.q = yaw_quat(yaw)                      # wxyz, body->world
        self.v = np.zeros(3)                        # world
        self.w_b = np.zeros(3)                      # body
        self.acc = np.zeros(3)                      # last kinematic accel, world (for the IMU)

    @property
    def R(self):
        return quat_wxyz_to_R(self.q)

    def wrench(self, pwm):
        "Hydrodynamic + thruster wrench, body FLU, as Isaac applies it to PhysX."
        R, z = self.R, float(self.pos[2])
        return PHYSICS(R, R.T @ self.v, self.w_b, R.T @ CURRENT_WORLD, thruster_wrench(pwm, R, z), z)

    def step(self, pwm, dt):
        raise NotImplementedError

    def imu(self):
        """(gyro, accel) FRD, like Isaac IMUSensor with read_gravity=True ("+g up at rest").
        The accel is the kinematic one, contacts included, as a real IMU feels a wall hit."""
        f_b = self.R.T @ (self.acc - G_WORLD)       # specific force, FLU: (0, 0, +9.81) at rest
        return FLU_TO_FRD @ self.w_b, FLU_TO_FRD @ f_b

    def depth_down(self):
        "NED down of the depth sensor = what ArduSub should get as position z."
        return SURFACE_Z + -(self.pos[2] + (self.R @ DEPTH_OFF)[2])


class SimpleBody(Body):
    name = "simple"

    def __init__(self, spawn=(0.0, 0.0, -0.5), yaw=0.0, boxes=()):
        super().__init__(spawn, yaw)
        if boxes:
            print(f"[WAUV] simple backend ignores {len(boxes)} scenario collision boxes; use --backend mujoco")

    def step(self, pwm, dt):
        wrench_b = self.wrench(pwm)
        R = self.R
        a_world = R @ wrench_b[:3] / MASS
        w_dot_b = (wrench_b[3:] - np.cross(self.w_b, INERTIA * self.w_b)) / INERTIA

        v_old = self.v.copy()
        self.v = self.v + a_world * dt
        self.pos = self.pos + self.v * dt
        self.w_b = self.w_b + w_dot_b * dt

        # q <- q (x) exp(0.5 * w_b * dt)
        ang = np.linalg.norm(self.w_b) * dt
        if ang > 1e-12:
            axis = self.w_b / np.linalg.norm(self.w_b)
            dq = np.concatenate([[np.cos(0.5 * ang)], np.sin(0.5 * ang) * axis])
            self.q = quat_mul(self.q, dq)
        self.q /= np.linalg.norm(self.q)

        self._collide()
        self.acc = (self.v - v_old) / dt

    def _collide(self):
        "Keep the hull's world AABB inside the walls and above the floor. No friction, no spin."
        half = 0.5 * np.abs(self.R) @ HULL_BOX      # half extents of the tilted box along world x,y,z
        lo = np.array([-POOL_X, -POOL_Y, POOL_FLOOR_Z]) + half
        hi = np.array([POOL_X, POOL_Y, np.inf])     # no ceiling: fossen handles breaching
        hi[:2] -= half[:2]
        for i in range(3):
            if self.pos[i] < lo[i]:
                self.pos[i] = lo[i]
                self.v[i] = max(self.v[i], 0.0)
            elif self.pos[i] > hi[i]:
                self.pos[i] = hi[i]
                self.v[i] = min(self.v[i], 0.0)


# Contact parameters. Tile on a plastic/aluminium frame is slippery; 0.4 is a guess.
FRICTION = 0.4
WALL_T = 0.5            # wall slab thickness, outside the pool
WALL_TOP = POOL_DECK_Z + 1.0


def _mjcf(dt, spawn, q, boxes):
    hx, hy, hz = 0.5 * HULL_BOX
    wall_hz = 0.5 * (WALL_TOP - POOL_FLOOR_Z)
    wall_cz = 0.5 * (WALL_TOP + POOL_FLOOR_Z)
    walls = [
        ("wall_xp", (POOL_X + WALL_T / 2, 0, wall_cz), (WALL_T / 2, POOL_Y + WALL_T, wall_hz)),
        ("wall_xn", (-POOL_X - WALL_T / 2, 0, wall_cz), (WALL_T / 2, POOL_Y + WALL_T, wall_hz)),
        ("wall_yp", (0, POOL_Y + WALL_T / 2, wall_cz), (POOL_X, WALL_T / 2, wall_hz)),
        ("wall_yn", (0, -POOL_Y - WALL_T / 2, wall_cz), (POOL_X, WALL_T / 2, wall_hz)),
    ]
    geoms = [f'<geom name="{n}" type="box" pos="{p[0]} {p[1]} {p[2]}" size="{s[0]} {s[1]} {s[2]}"/>'
             for n, p, s in walls]
    for b in boxes:
        c, s, qz = b.center, 0.5 * b.size, yaw_quat(b.yaw)
        geoms.append(f'<geom name="{b.name}" type="box" pos="{c[0]} {c[1]} {c[2]}" '
                     f'size="{s[0]} {s[1]} {s[2]}" quat="{qz[0]} {qz[1]} {qz[2]} {qz[3]}"/>')
    i = INERTIA
    # gravity and fluid off: physics.py's wrench carries weight, buoyancy and all hydrodynamics
    return f"""
<mujoco model="wauv_pool">
  <option timestep="{dt}" gravity="0 0 0" density="0" viscosity="0" integrator="implicitfast"/>
  <default><geom friction="{FRICTION} 0.005 0.0001" condim="3"/></default>
  <worldbody>
    <geom name="floor" type="plane" pos="0 0 {POOL_FLOOR_Z}" size="{POOL_X} {POOL_Y} 0.1"/>
    {chr(10).join(geoms)}
    <body name="sub" pos="{spawn[0]} {spawn[1]} {spawn[2]}" quat="{q[0]} {q[1]} {q[2]} {q[3]}">
      <freejoint/>
      <inertial pos="0 0 0" mass="{MASS}" diaginertia="{i[0]} {i[1]} {i[2]}"/>
      <geom name="hull" type="box" size="{hx} {hy} {hz}"/>
    </body>
  </worldbody>
</mujoco>"""


class MujocoBody(Body):
    name = "mujoco"

    def __init__(self, spawn=(0.0, 0.0, -0.5), yaw=0.0, boxes=(), dt=1.0 / 240.0):
        super().__init__(spawn, yaw)
        try:
            import mujoco
        except ImportError as e:
            raise SystemExit("[WAUV] --backend mujoco needs `pip install mujoco`") from e
        self._mj = mujoco
        self.model = mujoco.MjModel.from_xml_string(_mjcf(dt, self.pos, self.q, boxes))
        self.data = mujoco.MjData(self.model)
        self._dt = dt
        self._bid = self.model.body("sub").id
        mujoco.mj_forward(self.model, self.data)
        self._pull()

    def _pull(self):
        d = self.data
        self.pos = d.qpos[0:3].copy()
        self.q = d.qpos[3:7].copy()
        self.v = d.qvel[0:3].copy()                 # free joint: linear velocity in world
        self.w_b = d.qvel[3:6].copy()               # free joint: angular velocity in body

    def step(self, pwm, dt):
        if abs(dt - self._dt) > 1e-12:
            self.model.opt.timestep = self._dt = dt
        wrench_b = self.wrench(pwm)
        R = self.R
        self.data.xfrc_applied[self._bid, :3] = R @ wrench_b[:3]
        self.data.xfrc_applied[self._bid, 3:] = R @ wrench_b[3:]
        v_old = self.v
        self._mj.mj_step(self.model, self.data)
        self._pull()
        self.acc = (self.v - v_old) / dt


BACKENDS = {"simple": SimpleBody, "mujoco": MujocoBody}


def make_body(backend, spawn, yaw=0.0, boxes=(), dt=1.0 / 240.0):
    if backend == "mujoco":
        return MujocoBody(spawn, yaw, boxes, dt)
    return SimpleBody(spawn, yaw, boxes)
