#!/usr/bin/env python3
"""Pull frames out of a ZED SVO2 recording, corrected exactly as krill corrects them, so they
match the Godot ZED eyes pixel for pixel.

    .venv/bin/python tools/zed_reference.py REC.svo2 FACTORY.conf --frames 2400 3000 \
        --out /tmp/ref --size 1280x720 --right

This runs krill's own import code (extern/krill-monorepo/api/cmd/zedframes, built with Go on
first use): the factory lens plus Snell at a flat port, rectified, an ideal pinhole in water.
Don't feed it already corrected frames or an underwater .conf. Writes OUT/frameNNNNN_left.png
(and _right), OUT/camera.json, and prints the focal length and FOV.

--camera-json PATH also copies camera.json there. config/zed_camera.json, which zed_camera.gd
reads, is made this way:

    .venv/bin/python tools/zed_reference.py REC.svo2 SN59343135.conf --camera-json config/zed_camera.json

Needs Go and ffmpeg.
"""
import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile

import cv2

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KRILL_API = os.path.join(ROOT, "extern", "krill-monorepo", "api")
BIN = os.path.join(ROOT, ".cache", "zedframes")


def zedframes():
    "Path to a zedframes binary built from the pinned krill submodule."
    if not os.path.isdir(KRILL_API):
        sys.exit("extern/krill-monorepo is missing: git submodule update --init extern/krill-monorepo")
    head = subprocess.run(["git", "-C", KRILL_API, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    stamp = BIN + ".rev"
    if not (os.path.exists(BIN) and os.path.exists(stamp) and open(stamp).read() == head):
        if not shutil.which("go"):
            sys.exit("zedframes needs Go: https://go.dev/dl/")
        print(f"building zedframes from krill {head[:7]}", flush=True)
        os.makedirs(os.path.dirname(BIN), exist_ok=True)
        subprocess.run(["go", "build", "-o", BIN, "./cmd/zedframes"], cwd=KRILL_API, check=True)
        with open(stamp, "w") as fh:
            fh.write(head)
    return BIN


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("svo2")
    ap.add_argument("conf", help="the factory SN<serial>.conf (air calibration)")
    ap.add_argument("--frames", type=int, nargs="+", default=[2400])
    ap.add_argument("--out", default="zed_ref")
    ap.add_argument("--size", help="resize the output, e.g. 1280x720 (default: the recording's size)")
    ap.add_argument("--focal", type=float, help="water focal length at the recording's resolution (default: covering)")
    ap.add_argument("--right", action="store_true", help="also write the right eye")
    ap.add_argument("--camera-json", help="also copy krill's camera.json here")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        cmd = [zedframes(), "-conf", args.conf, "-out", tmp]
        if args.focal:
            cmd += ["-water-focal-length", str(args.focal)]
        subprocess.run(cmd + [args.svo2, *map(str, args.frames)], check=True, stdout=subprocess.DEVNULL)
        with open(os.path.join(tmp, "camera.json")) as fh:
            cam = json.load(fh)
        shutil.copy(os.path.join(tmp, "camera.json"), os.path.join(args.out, "camera.json"))
        if args.camera_json:
            shutil.copy(os.path.join(tmp, "camera.json"), args.camera_json)
            print("wrote", args.camera_json)

        w, h = cam["width"], cam["height"]
        ow, oh = (int(s) for s in args.size.split("x")) if args.size else (w, h)
        f = cam["left"]["fy"]
        print(f"recording {w}x{h} per eye; rectified water pinhole f = {f:.1f} px at {w}x{h} "
              f"-> {f * ow / w:.1f} px at {ow}x{oh}; HFOV {math.degrees(2 * math.atan(w / 2 / f)):.1f} deg, "
              f"VFOV {math.degrees(2 * math.atan(h / 2 / f)):.1f} deg, baseline {cam['baseline_m'] * 1000:.2f} mm")
        for idx in args.frames:
            for eye in ["left", "right"] if args.right else ["left"]:
                img = cv2.imread(os.path.join(tmp, eye, f"{idx:06d}.jpg"))
                if (ow, oh) != (w, h):
                    img = cv2.resize(img, (ow, oh), interpolation=cv2.INTER_AREA)
                path = os.path.join(args.out, f"frame{idx:05d}_{eye}.png")
                cv2.imwrite(path, img)
                print("wrote", path)


if __name__ == "__main__":
    main()
