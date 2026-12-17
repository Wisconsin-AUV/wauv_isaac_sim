#!/usr/bin/env python3
"""Replay an SVO2 through the real ZED SDK and save its depth, confidence and rectified pair.

Runs on a Linux NVIDIA machine with the ZED SDK and pyzed (tools/zed_sdk/runpod.py starts
one on RunPod and runs this there). Settings match yolo_detector.py on the robot, the node
that recorded the SVO2 files: NEURAL depth, metres, max 10 m, default runtime parameters
(confidence 95, texture confidence 100, no fill), self-calibration on.

    python3 replay.py REC.svo2 --calib water=SN59343135_water.conf --frames 2200 2600 --out out

Each --calib NAME=FILE.conf is a ZED calibration (.conf). The factory one is what the SDK
uses anyway; any other goes in as an OpenCV file (optional_opencv_calibration_file), the
DISTO rational model when the .conf has one, since that's the model the SDK reads (checked
against the raw focal length the SDK reports). Add ,noselfcalib to run that one with the
SDK's self-calibration off (Stereolabs says to, to use a calibration exactly as given).
A run that fails is reported and the rest still run.

Output, one folder per calibration and depth mode (out/<calib>-<mode>/):

    meta.json             SDK version, GPU, settings, the SDK's raw and rectified calibration,
                          and every saved frame's SVO index and image timestamp (ns)
    depth/NNNNNN.png      16-bit Z depth in mm along the left optical axis, 0 where invalid
                          (krill's depth encoding, at full frame size)
    invalid/NNNNNN.png    8-bit, 0 valid, 1 no match (NaN), 2 too far (+inf), 3 too close (-inf)
    confidence/NNNNNN.png 8-bit SDK confidence, 0-100 (higher is more confident)
    left/, right/         the SDK's rectified eyes (BGR PNG); depth lines up with left

Depth stabilisation uses earlier frames, so the SDK runs from --warmup frames before the
first saved one, like the robot, which had been running for a while.
"""
import argparse
import configparser
import json
import os
import platform
import shutil
import subprocess
import sys
import time

import cv2
import numpy as np
import pyzed.sl as sl

SECTION_BY_SIZE = {(1920, 1080): "FHD", (1920, 1200): "FHD1200", (960, 600): "SVGA",
                   (2208, 1242): "2K", (1280, 720): "HD", (672, 376): "VGA"}


def read_conf(path):
    cp = configparser.ConfigParser()
    cp.optionxform = str
    cp.read(path)
    return cp


def conf_to_opencv_yaml(cp, size, path):
    "The same calibration as an OpenCV file for optional_opencv_calibration_file."
    sec = SECTION_BY_SIZE[size]
    st = cp["STEREO"]

    def mat(name, rows, cols, data):
        vals = ", ".join(f"{v:.12g}" for v in data)
        return f"{name}: !!opencv-matrix\n   rows: {rows}\n   cols: {cols}\n   dt: d\n   data: [ {vals} ]\n"

    out = f"%YAML:1.0\n---\nSize: [ {size[0]}, {size[1]} ]\n"
    for eye in ("LEFT", "RIGHT"):
        s = cp[f"{eye}_CAM_{sec}"]
        k = [float(s["fx"]), 0, float(s["cx"]), 0, float(s["fy"]), float(s["cy"]), 0, 0, 1]
        # The rational DISTO model when the .conf has one (as the SDK reads it), else CAM's 5 terms.
        src = cp[f"{eye}_DISTO"] if f"{eye}_DISTO" in cp else s
        d = [float(src.get(n, 0)) for n in ("k1", "k2", "p1", "p2", "k3", "k4", "k5", "k6")] + [0.0] * 6
        out += mat(f"K_{eye}", 3, 3, k) + mat(f"D_{eye}", 1, 14, d)
    # Rodrigues vector and translation in mm, T[0] = -baseline (Stereolabs' example).
    rvec = [float(st.get(f"RX_{sec}", 0)), float(st.get(f"CV_{sec}", 0)), float(st.get(f"RZ_{sec}", 0))]
    tvec = [-float(st["Baseline"]), float(st.get("TY", 0)), float(st.get("TZ", 0))]
    out += mat("R", 3, 1, rvec) + mat("T", 3, 1, tvec)
    with open(path, "w") as fh:
        fh.write(out)


def cam_dict(c):
    return {"fx": c.fx, "fy": c.fy, "cx": c.cx, "cy": c.cy, "disto": [float(v) for v in c.disto],
            "hfov_deg": c.h_fov, "vfov_deg": c.v_fov}


def calib_dict(cal):
    t = cal.stereo_transform
    return {"left": cam_dict(cal.left_cam), "right": cam_dict(cal.right_cam),
            "translation_m": [float(v) for v in t.get_translation().get()],
            "rotation_vector": [float(v) for v in t.get_rotation_vector()]}


def gpu_name():
    try:
        return subprocess.run(["nvidia-smi", "--query-gpu=name,driver_version", "--format=csv,noheader"],
                              capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def init_params(args, mode, self_calib=True):
    init = sl.InitParameters()
    init.set_from_svo_file(args.svo)
    init.svo_real_time_mode = False
    init.depth_mode = getattr(sl.DEPTH_MODE, mode)
    # yolo_detector.py on the robot
    init.coordinate_units = sl.UNIT.METER
    init.coordinate_system = sl.COORDINATE_SYSTEM.RIGHT_HANDED_Z_UP_X_FWD
    init.depth_maximum_distance = args.max_depth
    init.camera_disable_self_calib = not self_calib
    init.sdk_verbose = 1
    return init


def open_with(args, mode, conf_path, work, self_calib):
    """Open the SVO with this calibration. -> (camera, how it was loaded, open warning or None).

    First as the robot does, with the SDK's own calibration for the serial: that's the factory
    one, and if the .conf is the factory one that's all it takes. Otherwise the .conf goes in
    as an OpenCV file. (A private settings folder with SN<serial>.conf is ignored for SVOs.)
    The SDK answers a calibration far from the factory one with POTENTIAL_CALIBRATION_ISSUE,
    a warning: the camera is open and uses it."""
    cp = read_conf(conf_path)
    yaml_path = os.path.join(work, "calibration.yml")
    os.makedirs(work, exist_ok=True)
    attempts = [("sdk_default", lambda i: None),
                ("opencv_file", lambda i: setattr(i, "optional_opencv_calibration_file", yaml_path))]
    for how, apply in attempts:
        zed = sl.Camera()
        init = init_params(args, mode, self_calib)
        apply(init)
        err = zed.open(init)
        warning = None
        if err != sl.ERROR_CODE.SUCCESS:
            if not zed.is_opened():
                raise RuntimeError(f"open ({how}): {err}")
            warning = str(err)
            print(f"  open ({how}) warns: {err}", flush=True)
        cc = zed.get_camera_information().camera_configuration
        size = (cc.resolution.width, cc.resolution.height)
        want = float(cp[f"LEFT_CAM_{SECTION_BY_SIZE[size]}"]["fx"])
        raw = cc.calibration_parameters_raw
        got = raw.left_cam.fx
        if abs(got - want) / want < 0.005:
            d = [round(float(v), 4) for v in raw.left_cam.disto[:8]]
            t = [round(float(v), 4) for v in raw.stereo_transform.get_translation().get()]
            r = [round(float(v), 6) for v in raw.stereo_transform.get_rotation_vector()]
            print(f"  calibration loaded through {how}: raw left fx {got:.2f} (conf {want:.2f}), "
                  f"distortion k1 k2 p1 p2 k3 k4 k5 k6 = {d}, right eye t {t} r {r}", flush=True)
            return zed, how, warning
        print(f"  {how}: raw left fx {got:.2f}, the conf says {want:.2f}; trying the next way", flush=True)
        zed.close()
        conf_to_opencv_yaml(cp, size, yaml_path)
    raise RuntimeError(f"the SDK would not load {conf_path}")


def write_png(path, img):
    if not cv2.imwrite(path, img):
        raise OSError(f"could not write {path}")


def run(args, name, conf_path, mode, self_calib):
    out = os.path.join(args.out, f"{name}-{mode}")
    for sub in ("depth", "invalid", "confidence", "left", "right"):
        os.makedirs(os.path.join(out, sub), exist_ok=True)
    print(f"[{name}-{mode}] opening {args.svo}", flush=True)
    t_open = time.time()
    zed, how, warning = open_with(args, mode, conf_path, os.path.join(out, ".work"), self_calib)
    t_open = time.time() - t_open
    info = zed.get_camera_information()
    cc = info.camera_configuration
    rt = sl.RuntimeParameters()
    n_frames = zed.get_svo_number_of_frames()
    first, last = args.frames
    last = min(last, n_frames - 1)
    # Positions count from wherever the SDK starts this file (0 for a whole recording).
    base = zed.get_svo_position()
    zed.set_svo_position(base + max(0, first - args.warmup))
    print(f"  svo position at open {base}, after seeking {zed.get_svo_position()}", flush=True)

    meta = {
        "svo": os.path.basename(args.svo), "calibration": name, "calibration_conf": open(conf_path).read(),
        "calibration_loaded_through": how, "open_warning": warning, "depth_mode": mode,
        "sdk_version": sl.Camera.get_sdk_version(), "gpu": gpu_name(), "host": platform.node(),
        "serial": info.serial_number, "width": cc.resolution.width, "height": cc.resolution.height,
        "svo_frames": n_frames, "self_calibration": self_calib,
        "init": {"depth_mode": mode, "coordinate_units": "METER",
                 "coordinate_system": "RIGHT_HANDED_Z_UP_X_FWD", "depth_maximum_distance": args.max_depth,
                 "depth_minimum_distance": init_params(args, mode).depth_minimum_distance,
                 "depth_stabilization": init_params(args, mode).depth_stabilization,
                 "camera_disable_self_calib": not self_calib},
        "runtime": {"confidence_threshold": rt.confidence_threshold,
                    "texture_confidence_threshold": rt.texture_confidence_threshold,
                    "enable_fill_mode": rt.enable_fill_mode},
        "calibration_raw": calib_dict(cc.calibration_parameters_raw),
        "calibration_rectified": calib_dict(cc.calibration_parameters),
        "baseline_m": abs(cc.calibration_parameters.get_camera_baseline()),
        "warmup": args.warmup, "every": args.every, "open_seconds": round(t_open, 1),
        "depth_encoding": "uint16 mm Z along the left optical axis, 0 invalid",
        "frames": [],
    }
    print(f"[{name}-{mode}] SDK {meta['sdk_version']} on {meta['gpu']}, {n_frames} frames, "
          f"rectified fx {meta['calibration_rectified']['left']['fx']:.1f} baseline {meta['baseline_m']:.5f} m, "
          f"open {t_open:.0f} s", flush=True)

    depth, conf, left, right = sl.Mat(), sl.Mat(), sl.Mat(), sl.Mat()
    t0, grabbed, errors = time.time(), 0, 0
    while True:
        idx = zed.get_svo_position() - base
        if idx > last:
            if grabbed == 0:
                print(f"  stopping before any grab: position {idx} is past {last}", flush=True)
            break
        err = zed.grab(rt)
        if grabbed < 2:
            print(f"  grab at position {idx}: {err}", flush=True)
        if err == sl.ERROR_CODE.END_OF_SVOFILE_REACHED:
            print(f"  end of the SVO at position {idx}", flush=True)
            break
        if err != sl.ERROR_CODE.SUCCESS:
            errors += 1
            print(f"  frame {idx}: grab {err}", flush=True)
            if errors > 20:
                raise RuntimeError("too many grab errors")
            continue
        grabbed += 1
        if idx < first or (idx - first) % args.every:
            continue
        zed.retrieve_measure(depth, sl.MEASURE.DEPTH)
        zed.retrieve_measure(conf, sl.MEASURE.CONFIDENCE)
        zed.retrieve_image(left, sl.VIEW.LEFT)
        zed.retrieve_image(right, sl.VIEW.RIGHT)
        d = depth.get_data()
        invalid = np.zeros(d.shape, np.uint8)
        invalid[np.isnan(d)] = 1
        invalid[np.isposinf(d)] = 2
        invalid[np.isneginf(d)] = 3
        mm = np.zeros(d.shape, np.uint16)
        ok = invalid == 0
        mm[ok] = np.clip(np.rint(d[ok] * 1000.0), 1, 65535).astype(np.uint16)
        c = np.nan_to_num(conf.get_data(), nan=0.0)
        tag = f"{idx:06d}.png"
        write_png(os.path.join(out, "depth", tag), mm)
        write_png(os.path.join(out, "invalid", tag), invalid)
        write_png(os.path.join(out, "confidence", tag), np.clip(np.rint(c), 0, 255).astype(np.uint8))
        write_png(os.path.join(out, "left", tag), left.get_data()[:, :, :3])
        write_png(os.path.join(out, "right", tag), right.get_data()[:, :, :3])
        ts = zed.get_timestamp(sl.TIME_REFERENCE.IMAGE).get_nanoseconds()
        meta["frames"].append({"index": idx, "timestamp_ns": ts, "valid_share": round(float(ok.mean()), 4)})
        if len(meta["frames"]) % 10 == 1:
            print(f"  frame {idx}: {ok.mean() * 100:.1f}% valid, median "
                  f"{np.median(d[ok]) if ok.any() else float('nan'):.2f} m", flush=True)
    elapsed = time.time() - t0
    meta["grab_fps"] = round(grabbed / elapsed, 2) if elapsed > 0 else None
    meta["grab_errors"] = errors
    zed.close()
    shutil.rmtree(os.path.join(out, ".work"), ignore_errors=True)
    with open(os.path.join(out, "meta.json"), "w") as fh:
        json.dump(meta, fh, indent=1)
    print(f"[{name}-{mode}] saved {len(meta['frames'])} frames, {grabbed} grabbed at "
          f"{meta['grab_fps']} fps", flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("svo")
    ap.add_argument("--calib", action="append", required=True, metavar="NAME=FILE.conf[,noselfcalib]")
    ap.add_argument("--mode", action="append", metavar="MODE",
                    help="DEPTH_MODE, repeatable (default NEURAL, what the robot runs)")
    ap.add_argument("--frames", type=int, nargs=2, default=[0, 10 ** 9], metavar=("FIRST", "LAST"))
    ap.add_argument("--every", type=int, default=1, help="save every Nth frame (all are grabbed)")
    ap.add_argument("--warmup", type=int, default=30, help="frames grabbed before FIRST")
    ap.add_argument("--max-depth", type=float, default=10.0)
    ap.add_argument("--no-self-calib", action="store_true", help="the robot leaves self-calibration on")
    ap.add_argument("--out", default="out")
    args = ap.parse_args()

    failed = []
    for spec in args.calib:
        name, _, path = spec.partition("=")
        path, _, flag = path.partition(",")
        if not name or not path or flag not in ("", "noselfcalib"):
            sys.exit(f"--calib {spec}: want NAME=FILE.conf or NAME=FILE.conf,noselfcalib")
        for mode in args.mode or ["NEURAL"]:
            try:
                run(args, name, path, mode, self_calib=not (args.no_self_calib or flag))
            except Exception as e:  # keep going: the other runs are still worth having
                print(f"[{name}-{mode}] FAILED: {e!r}", flush=True)
                failed.append(f"{name}-{mode}")
    if failed:
        sys.exit(f"failed: {', '.join(failed)}")

if __name__ == "__main__":
    main()
