#!/usr/bin/env python3
"""WAUV standalone physics + ArduSub SITL server (no Isaac Sim).

    python3 -m wauv_sim.server [--backend simple|mujoco] [--scenario NAME]
                               [--pose-addr HOST:PORT ...] [--sitl-port 9002]
                               [--spawn X Y Z] [--yaw DEG] [--hz 240] [--render-every 8]

Stands in for run_sub.py's PhysX body (backends in wauv_sim/body.py) and talks to ArduSub
SITL over the JSON backend with the same lockstep:
  * no SITL yet, or 1 s of silence from it: free-run in real time
  * otherwise: wait for a servo packet, step physics once, reply

sim_time starts at 0 with this process and only moves forward, across SITL restarts.
Restarting server.py resets it to 0; ArduSub logs "Detected physics reset" and carries on.

Pose v0 (docs/handoff/PROTOCOLS.md) goes to every --pose-addr every --render-every steps:

    struct.pack("<4sI8d", b"WAUV", seq, sim_time, px, py, pz, qw, qx, qy, qz)   # 72 bytes
"""
import argparse
import json
import math
import signal
import socket
import struct
import time

import numpy as np

from wauv_sim.body import BACKENDS, make_body
from wauv_sim.world import load_scenario

POSE_FMT = "<4sI8d"
POSE_MAGIC = b"WAUV"
assert struct.calcsize(POSE_FMT) == 72

# ArduPilot JSON backend servo packets. Desktop SITL sends 32 channels, smaller or older
# builds send 16.
SERVO_FORMATS = {
    18458: struct.Struct("<HHI16H"),     # 40 bytes
    29569: struct.Struct("<HHI32H"),     # 72 bytes
}
DEFAULT_POSE_ADDR = "127.0.0.1:9100"
SUB_MAGIC = b"WSUB"
SUB_TTL = 5.0                       # [s] a subscriber that stops renewing is dropped after this


class PoseSubscribers:
    """Pull side of pose v0: a client sends b"WSUB" to --pose-sub-port once a second and gets
    every pose packet back on that socket. For containers on Docker Desktop, where published
    UDP ports are unreliable but replies to outbound packets get through."""

    def __init__(self, port):
        self.sock = None
        self.clients = {}                           # addr -> wall time of last WSUB
        if port:
            self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            self.sock.bind(("", port))
            self.sock.setblocking(False)

    def poll(self, now):
        if self.sock is None:
            return
        while True:
            try:
                data, addr = self.sock.recvfrom(64)
            except (BlockingIOError, OSError):
                break
            if data[:4] == SUB_MAGIC:
                if addr not in self.clients:
                    print(f"[WAUV] pose subscriber {addr[0]}:{addr[1]}", flush=True)
                self.clients[addr] = now
        for addr, seen in list(self.clients.items()):
            if now - seen > SUB_TTL:
                print(f"[WAUV] pose subscriber {addr[0]}:{addr[1]} timed out", flush=True)
                del self.clients[addr]

    def send(self, pkt):
        for addr in self.clients:
            try:
                self.sock.sendto(pkt, addr)
            except OSError:
                pass

    def close(self):
        if self.sock is not None:
            self.sock.close()


def parse_servo(data):
    "-> (frame_rate, frame_count, pwm[8]) or None"
    if len(data) < 2:
        return None
    fmt = SERVO_FORMATS.get(struct.unpack_from("<H", data)[0])
    if fmt is None or len(data) != fmt.size:
        return None
    _, rate, count, *servo = fmt.unpack(data)
    return rate, count, np.array(servo[:8], float)


def sitl_state(body, t):
    "Same JSON as run_sub.py sitl_state(). world x north, y west, z up -> NED = (x, -y, -z)."
    gyro, accel = body.imu()
    p, q, v = body.pos, body.q, body.v
    return {
        "timestamp": t,
        "imu": {"gyro": gyro.tolist(), "accel_body": accel.tolist()},
        "position": [float(p[0]), float(-p[1]), float(body.depth_down())],
        "quaternion": [float(q[0]), float(q[1]), float(-q[2]), float(-q[3])],
        "velocity": [float(v[0]), float(-v[1]), float(-v[2])],
    }


def pack_pose(seq, t, body):
    return struct.pack(POSE_FMT, POSE_MAGIC, seq & 0xFFFFFFFF, t, *body.pos.tolist(), *body.q.tolist())


def parse_addr(s):
    host, _, port = s.rpartition(":")
    return (host or "127.0.0.1", int(port))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--sitl-port", type=int, default=9002)
    ap.add_argument("--pose-addr", "--render-addr", dest="pose_addr", action="append", metavar="HOST:PORT",
                    help=f"pose v0 destination, repeatable (default {DEFAULT_POSE_ADDR}); "
                         "e.g. Godot on :9100 and the sim odometry node on :9101")
    ap.add_argument("--pose-sub-port", type=int, default=9102,
                    help="clients that send b'WSUB' here get pose v0 back (0 disables); see PoseSubscribers")
    ap.add_argument("--backend", choices=sorted(BACKENDS), default="simple",
                    help="rigid body + collisions: simple (numpy, wall clamp) or mujoco (contacts, friction, props)")
    ap.add_argument("--scenario", help="scenario v0 name or path; sets the spawn and, with mujoco, prop collisions")
    ap.add_argument("--spawn", type=float, nargs=3, metavar=("X", "Y", "Z"),
                    help="world position [m] (default: the scenario's spawn, else 0 0 -0.5)")
    ap.add_argument("--yaw", type=float, help="spawn yaw [deg], counter-clockwise from +x seen from above")
    ap.add_argument("--hz", type=float, default=240.0, help="physics rate; match SIM_RATE_HZ in the SITL params")
    ap.add_argument("--render-every", type=int, default=8, help="physics steps per pose packet")
    args = ap.parse_args(argv)

    dt = 1.0 / args.hz
    pose_addrs = [parse_addr(a) for a in (args.pose_addr or [DEFAULT_POSE_ADDR])]

    scen = load_scenario(args.scenario) if args.scenario else None
    spawn = args.spawn if args.spawn is not None else (
        scen.spawn_pos if scen is not None and scen.spawn_pos is not None else (0.0, 0.0, -0.5))
    yaw = math.radians(args.yaw) if args.yaw is not None else (scen.spawn_yaw if scen else 0.0)
    body = make_body(args.backend, spawn, yaw, scen.boxes if scen else (), dt)
    pwm = np.full(8, 1500.0)                        # latest from SITL

    sitl_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sitl_sock.bind(("", args.sitl_port))
    pose_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    pose_sock.setblocking(False)
    subs = PoseSubscribers(args.pose_sub_port)

    signal.signal(signal.SIGTERM, _sigterm)        # the launcher stops us with SIGTERM

    dests = ", ".join(f"{h}:{p}" for h, p in pose_addrs)
    print(f"[WAUV] {body.name} backend @ {args.hz:g} Hz: SITL JSON on udp/{args.sitl_port}, "
          f"poses -> {dests} every {args.render_every} steps"
          + (f" (+ WSUB subscribers on udp/{args.pose_sub_port})" if args.pose_sub_port else "")
          + (f", scenario {args.scenario} ({len(scen.boxes)} boxes)" if scen else ""), flush=True)

    t, step, seq = 0.0, 0, 0
    sitl = None                                     # SITL address once connected (lockstep)
    last_frame = None
    warned_rate = False
    next_wall = time.perf_counter()
    stat_wall, stat_t = time.perf_counter(), 0.0
    try:
        while True:
            # ---- wait for the next step: real time (free-run) or a servo packet (lockstep)
            data, addr = None, None
            if sitl is None:
                now = time.perf_counter()
                if next_wall - now > 0:
                    time.sleep(next_wall - now)
                elif now - next_wall > 0.25:        # fell far behind (e.g. suspended): don't catch up
                    next_wall = now
                next_wall += dt
                sitl_sock.setblocking(False)
                try:
                    data, addr = sitl_sock.recvfrom(256)
                except (BlockingIOError, OSError):
                    pass
            else:
                sitl_sock.settimeout(1.0)
                try:
                    data, addr = sitl_sock.recvfrom(256)
                except socket.timeout:
                    print("[WAUV] SITL silent for 1 s: back to free-run", flush=True)
                    sitl, last_frame = None, None
                    next_wall = time.perf_counter()
                    continue
                except OSError:
                    continue

            servo = parse_servo(data) if data else None
            if servo is None:
                if sitl is None:
                    if addr is not None:
                        print(f"[WAUV] ignoring {len(data)}-byte packet from {addr[0]}:{addr[1]}", flush=True)
                    addr = None                     # junk is not a SITL connect: keep free-running
                else:
                    continue                        # in lockstep, junk must not advance the clock
            else:
                rate, frame, pwm_new = servo
                if sitl is None:
                    print(f"[WAUV] SITL connected from {addr[0]}:{addr[1]}: lockstep", flush=True)
                elif last_frame is not None and frame < last_frame:
                    print("[WAUV] SITL restarted (frame count went back); sim_time keeps running", flush=True)
                sitl = addr
                # SITL adapts its rate to our timestamps, so only a mismatch that outlasts
                # the first few seconds means the configs disagree
                if not warned_rate and step > 5 * args.hz and rate and abs(rate - args.hz) > 0.5:
                    print(f"[WAUV] SITL runs at {rate} Hz but physics at {args.hz:g} Hz; set SIM_RATE_HZ "
                          f"or --hz so they match", flush=True)
                    warned_rate = True
                if frame == last_frame:
                    # SITL re-sends a frame when it heard nothing back; answer it without stepping
                    _reply(sitl_sock, body, t, addr)
                    continue
                last_frame = frame
                pwm = pwm_new

            # ---- exactly one physics step
            body.step(pwm, dt)
            step += 1
            t += dt

            if step % args.render_every == 0:
                pkt = pack_pose(seq, t, body)
                for dest in pose_addrs:
                    try:
                        pose_sock.sendto(pkt, dest)
                    except OSError:                 # receiver not running / buffer full: drop
                        pass
                subs.poll(time.monotonic())
                subs.send(pkt)
                seq = (seq + 1) & 0xFFFFFFFF

            if addr is not None:
                _reply(sitl_sock, body, t, addr)

            # ---- status ~1 Hz
            now = time.perf_counter()
            if now - stat_wall >= 1.0:
                rtf = (t - stat_t) / (now - stat_wall)
                mode = "lockstep" if sitl else "free-run"
                print(f"[WAUV] t={t:8.2f}s  rtf={rtf:5.2f}  {mode:8s}  depth={body.depth_down():6.3f} m  "
                      f"pos=({body.pos[0]:.2f},{body.pos[1]:.2f},{body.pos[2]:.2f})", flush=True)
                stat_wall, stat_t = now, t
    except KeyboardInterrupt:
        print("\n[WAUV] stopped", flush=True)
    finally:
        sitl_sock.close()
        pose_sock.close()
        subs.close()


def _sigterm(*_):
    raise KeyboardInterrupt


def _reply(sock, body, t, addr):
    msg = "\n" + json.dumps(sitl_state(body, t), separators=(",", ":")) + "\n"
    try:
        sock.sendto(msg.encode(), addr)
    except OSError:
        pass


if __name__ == "__main__":
    main()
