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

import numpy as np
from isaacsim import SimulationApp

from wauv_sim.physics import CURRENT_WORLD, PHYSICS, SURFACE_Z, quat_wxyz_to_R, thruster_wrench

parser = argparse.ArgumentParser()
parser.add_argument("--stage", default="/assets/world.usda", help="root stage; test scene if missing")
parser.add_argument("--auv", default="/assets/auv.usda")
parser.add_argument("--port", type=int, default=30000)
parser.add_argument("--sitl-port", type=int, default=9002)
args, _ = parser.parse_known_args()

app = SimulationApp(launch_config={
    "width": 1280, "height": 720,
    "window_width": 1920, "window_height": 1080,
    "headless": True,
    "hide_ui": False,
    "multi_gpu": False,
    },
    experience="/isaac-sim/apps/isaacsim.exp.full.streaming.kit",
)

# Isaac modules only exist once SimulationApp is running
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

from isaacsim.core.api import World
from isaacsim.core.experimental.objects import DomeLight, GroundPlane
from isaacsim.core.experimental.prims import XformPrim
from isaacsim.core.experimental.utils.stage import add_reference_to_stage
from isaacsim.core.prims import RigidPrim
from isaacsim.core.utils.stage import is_stage_loading, open_stage
from sl.sensor.camera.utils import select_lens_variant
from wauv_sim.sensors import Imu, depth_offset, depth_down

carb.settings.get_settings().set("/exts/sl.sensor.camera/underwater/enabled", True)

# ---------------------------------------------------------------- config
HULL_PRIM = "/World/AUV"
ZED_PRIM = "/World/AUV/zed/ZED_XM"
SPAWN = (0.0, 0.0, -0.5)  # pool center, 0.5 m deep
PHYSICS_HZ = 240
RENDER_EVERY = 8  # 240 / 8 = 30 fps

pwm = np.full(8, 1500.0)  # latest from SITL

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

def on_physics_step(dt):
    """Runs before every PhysX step. PhysX clears applied forces after each step."""
    pos, quat = hull.get_world_poses()
    R = quat_wxyz_to_R(np.asarray(quat[0], float))
    v_b = R.T @ np.asarray(hull.get_linear_velocities()[0], float)
    w_b = R.T @ np.asarray(hull.get_angular_velocities()[0], float)

    z = float(np.asarray(pos)[0, 2])
    wrench_b = PHYSICS(R, v_b, w_b, R.T @ CURRENT_WORLD, thruster_wrench(pwm, R, z), z)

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
world.play()
print(f"[WAUV] running: ZED on port {args.port}, waiting for SITL on {args.sitl_port}")

t, step, sitl = 0.0, 0, None
try:
    while app.is_running():
        if not world.is_playing():                           # paused/stopped from the GUI: don't touch physics
            app.update()
            continue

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
        world.step(render=False)                             # exactly one physics step
        if step % RENDER_EVERY == 0:
            world.render()                                   # render without stepping physics
        t += 1.0 / PHYSICS_HZ

        if addr:
            sock.sendto(("\n" + json.dumps(sitl_state(t), separators=(",", ":")) + "\n").encode(), addr)
finally:
    app.close()