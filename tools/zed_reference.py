#!/usr/bin/env python3
"""Pull frames out of a ZED SVO2 recording and correct them for the flat port underwater,
so real frames and the Godot ZED eyes are the same camera and can be compared pixel for pixel.

    .venv/bin/python tools/zed_reference.py REC.svo2 FACTORY.conf --frames 2400 3000 \
        --out /tmp/ref --size 1280x720

Each output is an ideal pinhole in water: the same model krill's camera profile uses
(api/internal/camera/correction.go), Snell at a flat port on top of the factory lens, nothing
fitted. Don't feed it frames that were already corrected, or a .conf calibrated underwater.
The pinhole's focal length and FOV are printed; godot/scripts/zed_camera.gd uses the same.

SVO2 is MCAP. Camera_SN<serial>/side_by_side holds one H.264 access unit per frame (both
eyes side by side) followed by a 56-byte footer with the frame type; frames decode from the
keyframe before them.
"""
import argparse
import configparser
import math
import os
import struct
import subprocess

import cv2
import numpy as np
from mcap.reader import make_reader

N_WATER = 1.333
FOOTER = 56
KEYFRAME = 3


def read_lens(conf_path, eye, width):
    "Factory lens for one eye at the resolution whose width is `width` (FHD for 1920)."
    section = {1920: "FHD", 960: "SVGA", 2208: "2K", 1280: "HD"}[width]
    cp = configparser.ConfigParser()
    cp.read(conf_path)
    s = cp[f"{eye.upper()}_CAM_{section}"]
    K = np.array([[float(s["fx"]), 0, float(s["cx"])], [0, float(s["fy"]), float(s["cy"])], [0, 0, 1]])
    D = np.array([float(s[k]) for k in ("k1", "k2", "p1", "p2", "k3")])
    return K, D


def water_to_air(x, y, n=N_WATER):
    rw = np.hypot(x, y)
    s = n * np.sin(np.arctan(rw))
    ok = s < 1
    k = np.where(rw > 0, np.tan(np.arcsin(np.clip(s, 0, 0.999999))) / np.maximum(rw, 1e-12), 1.0)
    return x * k, y * k, ok


def project(K, D, x, y):
    "OpenCV's projectPoints for normalized rays, vectorised."
    k1, k2, p1, p2, k3 = D
    r2 = x * x + y * y
    radial = 1 + r2 * (k1 + r2 * (k2 + r2 * k3))
    xd = x * radial + 2 * p1 * x * y + p2 * (r2 + 2 * x * x)
    yd = y * radial + p1 * (r2 + 2 * y * y) + 2 * p2 * x * y
    return K[0, 0] * xd + K[0, 2], K[1, 1] * yd + K[1, 2]


def covering_focal(K, D, w, h):
    "Shortest water focal length whose whole frame the raw frame still covers (krill's rule)."
    xs, ys = np.arange(0, w, 2.0), np.arange(0, h, 2.0)
    border = np.concatenate([np.stack([xs, np.zeros_like(xs)], 1), np.stack([xs, np.full_like(xs, h - 1)], 1),
                             np.stack([np.zeros_like(ys), ys], 1), np.stack([np.full_like(ys, w - 1), ys], 1),
                             [[w - 1, h - 1]]])
    lo, hi = 50.0, 50000.0
    for _ in range(60):
        f = 0.5 * (lo + hi)
        x, y, ok = water_to_air((border[:, 0] - w / 2) / f, (border[:, 1] - h / 2) / f)
        u, v = project(K, D, x, y)
        if ok.all() and (u >= 0).all() and (v >= 0).all() and (u <= w - 1).all() and (v <= h - 1).all():
            hi = f
        else:
            lo = f
    return hi


def snell_maps(K, D, w, h, f):
    u, v = np.meshgrid(np.arange(w, dtype=np.float64), np.arange(h, dtype=np.float64))
    x, y, _ = water_to_air((u - w / 2) / f, (v - h / 2) / f)
    mu, mv = project(K, D, x, y)
    return mu.astype(np.float32), mv.astype(np.float32)


def side_by_side_frames(path):
    "-> list of (frame_type, h264 access unit), in recording order."
    out = []
    with open(path, "rb") as fh:
        for _, ch, msg in make_reader(fh).iter_messages():
            if not ch.topic.endswith("/side_by_side"):
                continue
            d = msg.data
            size = struct.unpack_from("<I", d, 4)[0]
            ftype = struct.unpack_from("<I", d, 8 + size + 36)[0]
            out.append((ftype, d[8:8 + size]))
    return out


def decode(frames, index):
    "Decode one side-by-side frame (RGB, HxWx3) starting from the keyframe before it."
    k = max(i for i in range(index + 1) if frames[i][0] == KEYFRAME)
    stream = b"".join(au for _, au in frames[k:index + 1])
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "h264", "-i", "-", "-f", "rawvideo",
                          "-pix_fmt", "bgr24", "-"], input=stream, capture_output=True, check=True).stdout
    probe = subprocess.run(["ffprobe", "-loglevel", "error", "-f", "h264", "-i", "-", "-show_entries",
                            "stream=width,height", "-of", "csv=p=0"], input=frames[k][1],
                           capture_output=True, check=True).stdout.decode().split(",")
    w, h = int(probe[0]), int(probe[1])
    n = len(raw) // (w * h * 3)
    return np.frombuffer(raw, np.uint8)[(n - 1) * w * h * 3:].reshape(h, w, 3)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("svo2")
    ap.add_argument("conf", help="the factory SN<serial>.conf (air calibration)")
    ap.add_argument("--frames", type=int, nargs="+", default=[2400])
    ap.add_argument("--out", default="zed_ref")
    ap.add_argument("--size", default="1280x720", help="output size; the focal length scales with it")
    ap.add_argument("--focal", type=float, help="water focal length at the recording's resolution (default: covering)")
    ap.add_argument("--right", action="store_true", help="also write the right eye")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    frames = side_by_side_frames(args.svo2)
    first = decode(frames, min(args.frames))
    h, w = first.shape[0], first.shape[1] // 2
    ow, oh = (int(s) for s in args.size.split("x"))

    eyes = ["left", "right"] if args.right else ["left"]
    lenses = {e: read_lens(args.conf, e, w) for e in ("left", "right")}
    f = args.focal or max(covering_focal(*lenses[e], w, h) for e in ("left", "right"))
    maps = {e: snell_maps(*lenses[e], w, h, f) for e in eyes}
    s = ow / w
    print(f"recording {w}x{h} per eye, {len(frames)} frames; water pinhole f = {f:.1f} px at {w}x{h} "
          f"-> {f * s:.1f} px at {ow}x{oh}; HFOV {math.degrees(2 * math.atan(w / 2 / f)):.1f} deg, "
          f"VFOV {math.degrees(2 * math.atan(h / 2 / f)):.1f} deg")

    for idx in args.frames:
        sbs = first if idx == min(args.frames) else decode(frames, idx)
        for e in eyes:
            eye = sbs[:, :w] if e == "left" else sbs[:, w:]
            img = cv2.remap(eye, *maps[e], cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT)
            img = cv2.resize(img, (ow, oh), interpolation=cv2.INTER_AREA)
            path = os.path.join(args.out, f"frame{idx:05d}_{e}.png")
            cv2.imwrite(path, img)
            print("wrote", path)


if __name__ == "__main__":
    main()
