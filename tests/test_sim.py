"""Portable sim checks that need no SITL, Docker or Godot:  .venv/bin/python -m pytest tests

The end-to-end check against real ArduSub is tools/sitl_check.py."""
import json
import math
import os
import socket
import struct
import subprocess
import sys
import time

import numpy as np
import pytest

from wauv_sim import physics
from wauv_sim.body import make_body
from wauv_sim.server import PoseSubscribers, parse_servo
from wauv_sim.world import POOL_FLOOR_Z, POOL_X, load_scenario

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DT = 1 / 240

# ArduSub VECTORED_6DOF mixer (AP_Motors6DOF.cpp): roll, pitch, yaw, throttle, forward, lateral.
# Commands are in ArduSub's sense: +roll right side down, +pitch nose up, +yaw clockwise from
# above, +throttle up, +lateral right.
MIXER = np.array([
    [0, 0, 1, 0, -1, 1], [0, 0, -1, 0, -1, -1], [0, 0, -1, 0, 1, 1], [0, 0, 1, 0, 1, -1],
    [1, -1, 0, -1, 0, 0], [-1, -1, 0, -1, 0, 0], [1, 1, 0, -1, 0, 0], [-1, 1, 0, -1, 0, 0],
], float)


def pwm_for(cmd, k=0.5):
    out = MIXER @ np.array(cmd, float)
    return 1500 + 400 * k * out / max(1.0, np.abs(out).max())


try:
    import mujoco  # noqa: F401
    BACKENDS = ["simple", "mujoco"]
except ImportError:
    BACKENDS = ["simple"]


# ---------------------------------------------------------------- thrusters

@pytest.mark.parametrize("axis, cmd, idx, sign", [
    ("forward", (0, 0, 0, 0, 1, 0), 0, +1),      # FLU wrench index, expected sign
    ("lateral right", (0, 0, 0, 0, 0, 1), 1, -1),
    ("up", (0, 0, 0, 1, 0, 0), 2, +1),
    ("roll right", (1, 0, 0, 0, 0, 0), 3, +1),   # FLU +x roll lowers the right side
    ("pitch up", (0, 1, 0, 0, 0, 0), 4, -1),     # FLU +y pitch lowers the nose
    ("yaw right", (0, 0, 1, 0, 0, 0), 5, -1),
])
def test_ardusub_mixer_moves_the_right_way(axis, cmd, idx, sign):
    w = physics.thruster_wrench(pwm_for(cmd))
    assert np.sign(w[idx]) == sign, f"{axis}: wrench {np.round(w, 2)}"
    others = np.delete(np.abs(w), idx)
    assert others.max() < 0.2 * abs(w[idx]), f"{axis} leaks into other axes: {np.round(w, 2)}"


def test_no_pulse_and_deadband_mean_no_thrust():
    assert not physics.thruster_wrench(np.zeros(8)).any()
    assert not physics.thruster_wrench(np.full(8, 1500 + physics.ESC_DEADBAND)).any()


def test_thrusters_out_of_water_do_nothing():
    R = np.eye(3)
    full = physics.thruster_wrench(np.full(8, 1900.0), R, -1.0)
    dry = physics.thruster_wrench(np.full(8, 1900.0), R, 1.0)
    assert np.abs(full).max() > 10 and not dry.any()


# ---------------------------------------------------------------- free body

@pytest.mark.parametrize("backend", BACKENDS)
def test_floats_at_the_surface(backend):
    b = make_body(backend, (0, 0, -1.0))
    for _ in range(240 * 20):
        b.step(np.full(8, 1500.0), DT)
    assert b.pos[2] == pytest.approx(-0.123, abs=0.01)
    assert abs(b.v[2]) < 0.01


def test_full_up_thrust_settles_at_the_surface():
    pwm = pwm_for((0, 0, 0, 1, 0, 0), k=1.0)
    b = make_body("simple", (0, 0, -1.0))
    zs = []
    for i in range(240 * 30):
        b.step(pwm, DT)
        if i > 240 * 15:
            zs.append(b.depth_down())
    assert max(zs) - min(zs) < 0.01, "sub bobs at the surface"


def test_imu_reads_plus_g_up_at_rest():
    b = make_body("simple", (0, 0, -0.123))
    for _ in range(240 * 5):
        b.step(np.full(8, 1500.0), DT)
    gyro, accel = b.imu()
    assert accel == pytest.approx([0, 0, -9.81], abs=0.05)     # FRD: specific force points up
    assert np.abs(gyro).max() < 1e-3


# ---------------------------------------------------------------- collisions

@pytest.mark.parametrize("backend", BACKENDS)
def test_wall_stops_the_sub(backend):
    b = make_body(backend, (22.0, 0, -1.0))
    for _ in range(240 * 6):
        b.step(pwm_for((0, 0, 0, 0, 1, 0), k=1.0), DT)
    assert b.pos[0] == pytest.approx(POOL_X - physics.HULL_BOX[0] / 2, abs=0.01)


@pytest.mark.skipif("mujoco" not in BACKENDS, reason="mujoco not installed")
def test_glancing_hit_turns_the_hull():
    b = make_body("mujoco", (22.0, 0, -1.0), yaw=math.radians(30))
    for _ in range(240 * 6):
        b.step(pwm_for((0, 0, 0, 0, 1, 0), k=1.0), DT)
    R = b.R
    yaw = math.degrees(math.atan2(R[1, 0], R[0, 0]))
    assert abs(yaw) < 5, f"hull should square up against the wall, yaw {yaw:.1f}"


@pytest.mark.skipif("mujoco" not in BACKENDS, reason="mujoco not installed")
def test_floor_holds_the_sub_up():
    b = make_body("mujoco", (0, 0, -1.8))
    for _ in range(240 * 3):
        b.step(pwm_for((0, 0, 0, -1, 0, 0)), DT)
    assert b.pos[2] == pytest.approx(POOL_FLOOR_Z + physics.HULL_BOX[2] / 2, abs=0.01)


@pytest.fixture
def gate_scenario(tmp_path):
    (tmp_path / "props.json").write_text(json.dumps({"gate": {"collision": [
        {"center": [0, -1.5, 0], "size": [0.1, 0.1, 1.5]},
        {"center": [0, 1.5, 0], "size": [0.1, 0.1, 1.5]},
        {"center": [0, 0, 0.75], "size": [0.1, 3.1, 0.1]},
    ]}}))
    path = tmp_path / "gate.json"
    path.write_text(json.dumps({"version": 0, "spawn": {"pos": [4, 0, -1], "yaw_deg": 0},
                                "props": [{"type": "gate", "pos": [8, 0, -1], "yaw_deg": 0}]}))
    return str(path)


def test_scenario_boxes_land_in_the_world_frame(gate_scenario):
    sc = load_scenario(gate_scenario)
    assert sc.spawn_pos.tolist() == [4, 0, -1]
    assert [b.center.tolist() for b in sc.boxes] == [[8, -1.5, -1], [8, 1.5, -1], [8, 0, -0.25]]


@pytest.mark.skipif("mujoco" not in BACKENDS, reason="mujoco not installed")
@pytest.mark.parametrize("y0, blocked", [(0.0, False), (1.3, True)])
def test_props_collide(gate_scenario, y0, blocked):
    sc = load_scenario(gate_scenario)
    b = make_body("mujoco", (4, y0, -1.0), boxes=sc.boxes)
    for _ in range(240 * 8):
        b.step(pwm_for((0, 0, 0, 0, 1, 0), k=0.6), DT)
    assert (b.pos[0] < 9) == blocked, f"ended at x={b.pos[0]:.2f}"


# ---------------------------------------------------------------- server protocol

def test_parse_servo_16_and_32_channel():
    p16 = struct.pack("<HHI16H", 18458, 240, 7, *range(1100, 1116))
    p32 = struct.pack("<HHI32H", 29569, 240, 8, *range(1200, 1232))
    assert parse_servo(p16)[1:2] == (7,) and parse_servo(p16)[2].tolist() == list(range(1100, 1108))
    assert parse_servo(p32)[1:2] == (8,) and parse_servo(p32)[2].tolist() == list(range(1200, 1208))
    assert parse_servo(p16[:-2]) is None and parse_servo(b"junk") is None


def free_udp_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def test_pose_subscription():
    port = free_udp_port()
    subs = PoseSubscribers(port)
    client = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    client.settimeout(1.0)
    try:
        client.sendto(b"WSUB", ("127.0.0.1", port))
        time.sleep(0.05)
        subs.poll(time.monotonic())
        subs.send(b"pose")
        assert client.recv(16) == b"pose"
        subs.poll(time.monotonic() + 10)            # no renewal: dropped
        assert not subs.clients
    finally:
        subs.close()
        client.close()


def test_sim_time_survives_sitl_reconnect_and_restart():
    """Fake SITL: lockstep, then 1.5 s of silence (server free-runs), then a restarted SITL
    whose frame count starts over. Timestamps must only move forward, by one step per frame."""
    sitl_port = free_udp_port()
    proc = subprocess.Popen([sys.executable, "-m", "wauv_sim.server", "--sitl-port", str(sitl_port),
                             "--pose-sub-port", "0", "--pose-addr", f"127.0.0.1:{free_udp_port()}"],
                            cwd=REPO, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(2.0)

    def frame(count):
        sock.sendto(struct.pack("<HHI32H", 29569, 240, count, *([1500] * 32)), ("127.0.0.1", sitl_port))
        return json.loads(sock.recv(4096))["timestamp"]

    try:
        time.sleep(1.0)                             # let it bind
        first = [frame(i) for i in range(1, 50)]
        assert np.allclose(np.diff(first), DT)
        assert frame(49) == first[-1]               # repeated frame: answered, not stepped
        time.sleep(1.5)
        second = [frame(i) for i in range(1, 50)]   # SITL restarted: count starts over
        # sim time stands still for the 1 s lockstep timeout, then free-runs for the rest
        assert second[0] == pytest.approx(first[-1] + 0.5, abs=0.2)
        assert np.allclose(np.diff(second), DT)
    finally:
        proc.terminate()
        out = proc.communicate(timeout=5)[0]
        sock.close()
    assert out.count("SITL connected") == 2 and "stopped" in out
