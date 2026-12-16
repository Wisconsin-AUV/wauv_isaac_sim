#!/usr/bin/env python3
"""Stream a fixed (or slowly yawing) sub pose to the Godot renderer, without the physics
server. For looking at props and taking screenshots from a chosen viewpoint.

    .venv/bin/python tools/send_pose.py X Y Z YAW_DEG [--pitch DEG] [--seconds 20] \
        [--yaw-rate DEG_S] [--port 9100]

World frame (x forward, y left, z up, metres). Positive pitch is nose down.
"""
import argparse
import math
import socket
import struct
import time


def qmul(a, b):
    w1, x1, y1, z1 = a
    w2, x2, y2, z2 = b
    return (w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2, w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
            w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2, w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for k in ("x", "y", "z", "yaw"):
        ap.add_argument(k, type=float)
    ap.add_argument("--pitch", type=float, default=0.0)
    ap.add_argument("--seconds", type=float, default=20.0)
    ap.add_argument("--yaw-rate", type=float, default=0.0)
    ap.add_argument("--port", type=int, default=9100)
    a = ap.parse_args()
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    t0, seq = time.time(), 0
    while (t := time.time() - t0) < a.seconds:
        ps = math.radians(a.yaw + a.yaw_rate * t) / 2
        th = math.radians(a.pitch) / 2
        q = qmul((math.cos(ps), 0, 0, math.sin(ps)), (math.cos(th), 0, math.sin(th), 0))
        s.sendto(struct.pack("<4sI8d", b"WAUV", seq, t, a.x, a.y, a.z, *q), ("127.0.0.1", a.port))
        seq += 1
        time.sleep(1 / 30)


if __name__ == "__main__":
    main()
