#!/usr/bin/env python3
"""WAUV Isaac Sim runtime (minimal).

    docker compose --profile run up sim-run

Opens the pool stage (or a test scene), loads auv.usda, streams the ZED X Mini to the ZED SDK
on port 30000 and runs physics in lockstep with ArduSub SITL (JSON, UDP 9002).
"""
import argparse
import json
import os
import socket
import struct

parser = argparse.ArgumentParser()
parser.add_argument("--stage", default="/assets/world.usda", help="root stage; test scene if missing")
parser.add_argument("--auv", default="/assets/auv.usda")
parser.add_argument("--port", type=int, default=30000)
parser.add_argument("--sitl-port", type=int, default=9002)
args, _ = parser.parse_known_args()

import numpy as np

# ---------------------------------------------------------------- physics
G = 9.81
HULL_PRIM = "/World/AUV"
ZED_PRIM = "/World/AUV/zed/ZED_XM"
SPAWN = (0.0, 0.0, -0.5)  # TODO pool
SURFACE_Z = 0.0  # TODO world z of the pool water surface
PHYSICS_HZ = 240
RENDER_EVERY = 8  # 240 / 8 = 30 fps
# BlueROV2 Heavy published values
MASS = 11.5 # [kg]
INERTIA = np.array([0.16, 0.16, 0.16]) # Ixx Iyy Izz [kg m^2]
BUOYANCY = 114.8 # [N]
COB = np.array([0.0, 0.0, 0.02]) #[m]
ADDED_MASS = np.array([5.5, 12.7, 14.57, 0.12, 0.12, 0.12])
LIN_DAMP = np.array([4.03, 6.22, 5.18, 0.07, 0.07, 0.07])
QUAD_DAMP = np.array([18.18, 21.66, 36.99, 1.55, 1.55, 1.55])
CURRENT_WORLD = np.array([0.0, 0.0, 0.0]) # water current, world frame [m/s]

# thruster positions, in ArduSub's motor order. Positions are from the CoM [m]
# TODO add in real values (keep updated)
THR_POS = np.array([
    [ 0.156, -0.111, 0.0], [ 0.156, 0.111, 0.0], [-0.156, -0.111, 0.0], [-0.156, 0.111, 0.0],
    [ 0.120, -0.218, 0.085], [ 0.120, 0.218, 0.085], [-0.120, -0.218, 0.085], [-0.120, 0.218, 0.085],
])

THR_DIR = np.array([
    [1, 1, 0], [1, -1, 0], [1, -1, 0], [1, 1, 0],
    [0, 0, 1], [0, 0, 1], [0, 0, 1], [0, 0, 1],
], float)

THR_DIR /= np.linalg.norm(THR_DIR, axis=1, keepdims=True)

# T200 thrust [N] vs command V in [-1, 1] (von Benzon et al. 2022)
THR_POLY = [-140.3, 0, 389.9, 0, -404.1, 0, 176.0, 0, 8.9, 0]

pwm = np.full(8, 1500.0)  # latest from SITL

def thruster_wrench(pwm):
    "Take in the pwm for each thruster and output overall wrench [Fx Fy Fz Tx Ty Tz]"

    # convert pwm from Ardusub to v command
    v = np.clip((np.asarray(pwm,float) - 1500.0) / 400.0, -1.0, 1.0)

    # force vector (THR_DIR as a vector) for each thruster
    f = np.polyval(THR_POLY,v)[:, None] * THR_DIR

    # sum forces and torques for overall wrench
    return np.concatenate([f.sum(0), np.cross(THR_POS, f).sum(0)])

def fossen_wrench(R_wb, v_b, w_b, current_b, tau_thr):
    "Fossen model forward time step with pseudo-implicit added mass"

    nu = np.concatenate([v_b - current_b, w_b])
    damping = -(LIN_DAMP + QUAD_DAMP * np.abs(nu)) * nu

    f_weight = R_wb.T @ np.array([0.0, 0.0, -MASS * G])
    f_buoy = R_wb.T @ np.array([0.0, 0.0, BUOYANCY])
    restoring = np.concatenate([f_weight + f_buoy, np.cross(COB, f_buoy)])

    scale = np.concatenate([MASS / (MASS + ADDED_MASS[:3]), INERTIA / (INERTIA + ADDED_MASS[3:])])

    return (damping + restoring + tau_thr) * scale

# ADJUST PHYSICS HERE
PHYSICS = fossen_wrench

# ---------------------------------------------------------------- Isaac setup
from isaacsim import SimulationApp

app = SimulationApp(launch_config={
    "width": 1280, "height": 720,
    "window_width": 1920, "window_height": 1080,
    "headless": True,
    "hide_ui": False,
    "multi_gpu": False,
    },
    experience="/isaac-sim/apps/isaacsim.exp.full.streaming.kit",
)

import carb
import omni.graph.core as og
import omni.kit.app
import omni.usd
import usdrt
from isaacsim.core.experimental.utils.app import enable_extension

ext_mgr = omni.kit.app.get_app().get_extension_manager()
ext_mgr.add_path("/isaac-sim/extsUser/zed-isaac-sim/exts")
for ext in ("omni.kit.livestream.webrtc",
            "sl.sensor.camera",     #zed camera
            "isaacsim.ros2.bridge"):
    enable_extension(ext)
app.update()                                                 # let them start

carb.settings.get_settings().set("/exts/sl.sensor.camera/underwater/enabled", True)

from isaacsim.core.api import World
from isaacsim.core.experimental.objects import DomeLight, GroundPlane
from isaacsim.core.experimental.prims import XformPrim
from isaacsim.core.experimental.utils.stage import add_reference_to_stage
from isaacsim.core.prims import RigidPrim
from isaacsim.core.utils.stage import is_stage_loading, open_stage
from sl.sensor.camera.utils import select_lens_variant
from wauv_sim.sensors import Imu, depth_offset, depth_down

# ---------------------------------------------------------------- scene
if os.path.isfile(args.stage):
    open_stage(args.stage)
    while is_stage_loading():
        app.update()
else:
    carb.log_warn(f"[WAUV] {args.stage} not found: building a test scene")
    DomeLight("/World/DomeLight").set_intensities(500)
    GroundPlane("/World/Ground", sizes=50.0)

stage = omni.usd.get_context().get_stage()

# sub: rigid body, collision box, ZED X Mini, pixhawk imu, depth sensor (built by assets/build_sub.py)
if not stage.GetPrimAtPath(HULL_PRIM).IsValid():
    add_reference_to_stage(args.auv, HULL_PRIM)
XformPrim(HULL_PRIM, positions=SPAWN, reset_xform_op_properties=True)
select_lens_variant(stage, ZED_PRIM, "ZED_XM")

if stage.GetPrimAtPath("/World/ZEDGraph"):
    stage.RemovePrim("/World/ZEDGraph")

og.Controller.edit(
    {"graph_path": "/World/ZEDGraph", "evaluator_name": "execution"},
    {
        og.Controller.Keys.CREATE_NODES: [
            ("tick", "omni.graph.action.OnPlaybackTick"),
            ("zed", "sl.sensor.camera.ZED_Camera"),          # "ZED Camera Helper" in the UI
        ],
        og.Controller.Keys.CONNECT: [("tick.outputs:tick", "zed.inputs:execIn")],
        og.Controller.Keys.SET_VALUES: [
            ("zed.inputs:cameraPrim", [usdrt.Sdf.Path(ZED_PRIM)]),
            ("zed.inputs:streamingPort", args.port),
        ],
    },
)

# ---------------------------------------------------------------- vehicle
world = World(stage_units_in_meters=1.0, physics_dt=1.0 / PHYSICS_HZ, rendering_dt=RENDER_EVERY / PHYSICS_HZ)

hull = RigidPrim(HULL_PRIM, name="wauv_hull_view")
world.scene.add(hull)
imu = Imu(HULL_PRIM + "/imu")
DEPTH_OFF = depth_offset(stage, HULL_PRIM + "/depth")

def quat_wxyz_to_R(q):
    w, x, y, z = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
        [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
        [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
    ])

def on_physics_step(dt):
    """Runs before every PhysX step. PhysX clears applied forces after each step."""
    pos, quat = hull.get_world_poses()
    R = quat_wxyz_to_R(np.asarray(quat[0], float))
    v_b = R.T @ np.asarray(hull.get_linear_velocities()[0], float)
    w_b = R.T @ np.asarray(hull.get_angular_velocities()[0], float)

    wrench_b = PHYSICS(R, v_b, w_b, R.T @ CURRENT_WORLD, thruster_wrench(pwm))

    hull.apply_forces_and_torques_at_pos(
        forces=(R @ wrench_b[:3])[None], torques=(R @ wrench_b[3:])[None],
        positions=np.asarray(pos, float), is_global=True)

world.add_physics_callback("wauv_hydro", callback_fn=on_physics_step)

# ---------------------------------------------------------------- ardusub sitl (JSON)
# world frame: x north, y west, z up  ->  NED = (x, -y, -z)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind(("", args.sitl_port))

def sitl_state(t):
    pos, quat = hull.get_world_poses()
    pos, q = np.asarray(pos[0], float), np.asarray(quat[0], float)
    vel = np.asarray(hull.get_linear_velocities()[0], float)
    gyro, accel = imu.read()
    down = SURFACE_Z + depth_down(pos, quat_wxyz_to_R(q), DEPTH_OFF)
    return {
        "timestamp": t,
        "imu": {"gyro": gyro.tolist(), "accel_body": accel.tolist()},
        "position": [pos[0], -pos[1], down],
        "quaternion": [q[0], q[1], -q[2], -q[3]],
        "velocity": [vel[0], -vel[1], -vel[2]],
    }

# ---------------------------------------------------------------- start
world.reset()
imu.initialize()
world.play()
print(f"[WAUV] running: ZED on port {args.port}, waiting for SITL on {args.sitl_port}")

t, step, sitl = 0.0, 0, None
try:
    while app.is_running():
        sock.settimeout(0.01 if sitl is None else 1.0)       # lockstep once SITL is connected
        try:
            data, addr = sock.recvfrom(100)
        except socket.timeout:
            data, addr = None, None                          # no SITL: keep stepping
        sitl = addr

        if data and len(data) == 40:
            magic, rate, count, *servo = struct.unpack("HHI16H", data)
            if magic == 18458:
                pwm = np.array(servo[:8], float)

        step += 1
        world.step(render=step % RENDER_EVERY == 0)
        t += 1.0 / PHYSICS_HZ

        if addr:
            sock.sendto(("\n" + json.dumps(sitl_state(t), separators=(",", ":")) + "\n").encode(), addr)
finally:
    app.close()