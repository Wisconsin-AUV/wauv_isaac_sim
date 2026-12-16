#!/usr/bin/env python3
"""Fly the sim through ArduSub SITL and check that every axis moves the right way.

Needs server.py and SITL running (./sim.sh, or by hand), and server.py sending pose v0 to
this script's --pose-port as one of its --pose-addr. Talks MAVLink on the second MAVProxy
output (udp 14551) so QGroundControl can keep 14550.

    ./sim.sh --no-godot --pose-addr 127.0.0.1:9199 &
    .venv/bin/python tools/sitl_check.py

Steps: arm in MANUAL, dive to ~1 m, ALT_HOLD for 10 s, then forward, lateral right, yaw
right and up, each with MANUAL_CONTROL like a joystick in QGroundControl. Exit code 0 if all pass.
"""
import argparse
import math
import socket
import struct
import sys
import time

import numpy as np
from pymavlink import mavutil

POSE = struct.Struct("<4sI8d")


class PoseListener:
    def __init__(self, port):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", port))
        self.sock.setblocking(False)
        self.pos, self.q, self.t = None, None, None

    def poll(self):
        while True:
            try:
                data = self.sock.recv(128)
            except BlockingIOError:
                return
            if len(data) == POSE.size:
                magic, _seq, t, *vals = POSE.unpack(data)
                if magic == b"WAUV":
                    self.t, self.pos, self.q = t, np.array(vals[:3]), np.array(vals[3:])

    @property
    def yaw(self):
        w, x, y, z = self.q
        return math.atan2(2 * (w * z + x * y), 1 - 2 * (y * y + z * z))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--mavlink", default="udpin:0.0.0.0:14551")
    ap.add_argument("--pose-port", type=int, default=9199)
    ap.add_argument("-v", "--verbose", action="store_true", help="print the servo outputs during each move")
    args = ap.parse_args()
    verbose = args.verbose

    pose = PoseListener(args.pose_port)
    m = mavutil.mavlink_connection(args.mavlink, source_system=255)
    print("waiting for heartbeat ...")
    m.wait_heartbeat(timeout=60)
    print(f"heartbeat from system {m.target_system}")

    stick = {"x": 0, "y": 0, "z": 500, "r": 0}
    servo = [0] * 8
    last_hb = 0.0

    def pump(seconds):
        "Keep the GCS heartbeat and joystick stream alive (QGC sends both at ~10 Hz)."
        nonlocal last_hb
        end = time.time() + seconds
        while time.time() < end:
            now = time.time()
            if now - last_hb > 0.5:
                m.mav.heartbeat_send(mavutil.mavlink.MAV_TYPE_GCS, mavutil.mavlink.MAV_AUTOPILOT_INVALID, 0, 0, 0)
                last_hb = now
            m.mav.manual_control_send(m.target_system, stick["x"], stick["y"], stick["z"], stick["r"], 0)
            while (msg := m.recv_match(type=["STATUSTEXT", "SERVO_OUTPUT_RAW"], blocking=False)):
                if msg.get_type() == "STATUSTEXT":
                    print(f"  AP: {msg.text}")
                else:
                    servo[:] = [getattr(msg, f"servo{i}_raw") for i in range(1, 9)]
            pose.poll()
            time.sleep(0.05)

    def set_mode(name):
        m.set_mode(m.mode_mapping()[name])
        for _ in range(40):
            pump(0.1)
            hb = m.recv_match(type="HEARTBEAT", blocking=False)
            if hb and hb.get_srcSystem() == m.target_system and mavutil.mode_string_v10(hb) == name:
                return
        raise SystemExit(f"mode {name} not accepted")

    pump(1.0)
    if pose.pos is None:
        raise SystemExit(f"no pose on udp/{args.pose_port}: start server.py with --pose-addr 127.0.0.1:{args.pose_port}")

    set_mode("MANUAL")
    for attempt in range(30):                       # EKF can take a while after a fresh boot
        m.arducopter_arm()
        pump(1.0)
        if m.motors_armed():
            break
    else:
        raise SystemExit("could not arm")
    print("armed")

    results = []

    def check(name, ok, detail):
        results.append(ok)
        print(f"[{'PASS' if ok else 'FAIL'}] {name}: {detail}")

    stick.update(z=300)
    t0 = time.time()
    while pose.pos[2] > -0.7 and time.time() - t0 < 20:
        pump(0.1)
    stick.update(z=500)
    set_mode("ALT_HOLD")                            # stop the dive with the depth controller
    pump(3.0)
    check("dive", -1.6 < pose.pos[2] < -0.6, f"z = {pose.pos[2]:.2f} m")

    z0 = pose.pos[2]
    zs = []
    for _ in range(50):
        pump(0.2)
        zs.append(pose.pos[2])
    drift = max(abs(z - z0) for z in zs)
    check("ALT_HOLD 10 s", drift < 0.05, f"held z = {z0:.2f} m, max deviation {drift * 100:.1f} cm")

    def move(name, **kw):
        p0, yaw0 = pose.pos.copy(), pose.yaw
        stick.update(kw)
        pump(1.5)
        if verbose:
            print(f"  {name}: servo 1-8 = {servo}")
        pump(1.5)
        stick.update(x=0, y=0, z=500, r=0)
        pump(1.0)
        c, s = math.cos(yaw0), math.sin(yaw0)
        d = pose.pos - p0
        body = np.array([c * d[0] + s * d[1], -s * d[0] + c * d[1], d[2]])   # FLU, yaw only
        dyaw = math.degrees((pose.yaw - yaw0 + math.pi) % (2 * math.pi) - math.pi)
        return body, dyaw

    b, dy = move("forward", x=500)
    check("forward", b[0] > 0.5 and abs(b[1]) < 0.3 * b[0], f"body dx={b[0]:+.2f} dy={b[1]:+.2f} dz={b[2]:+.2f} m")
    b, dy = move("lateral right", y=500)
    check("lateral right", b[1] < -0.3 and abs(b[0]) < 0.5 * abs(b[1]),
          f"body dx={b[0]:+.2f} dy={b[1]:+.2f} m (FLU: right is -y)")
    b, dy = move("yaw right", r=500)
    check("yaw right", dy < -20, f"yaw {dy:+.0f} deg (clockwise from above is negative)")
    b, dy = move("up", z=800)
    check("up", b[2] > 0.2, f"dz={b[2]:+.2f} m")

    m.arducopter_disarm()
    pump(0.5)
    print(f"{sum(results)}/{len(results)} passed")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
