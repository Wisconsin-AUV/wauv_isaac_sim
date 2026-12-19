"""Sits between Godot's frame stream and whatever reads it, and swaps the depth stream for
what the robot's stereo camera would give. ./sim.sh starts it (--depth); on its own:

    .venv/bin/python -m wauv_sim.depth_relay --source 127.0.0.1:9201 --port 9200 --depth camera

  camera   Godot's exact depth through wauv_sim.depth_camera: range limits, noise, ragged edges,
           holes. A few milliseconds a frame on the CPU. Settings are in config/depth_camera.json
           and --set KEY=VALUE.
  neural   depth worked out from the two rendered eyes by krill's learned stereo matcher
           (krill_worker.neural_depth), as the robot's camera does it. Needs torch, timm and
           transformers (requirements-neural.txt) and most of a good GPU: about 8 frames a
           second on an M1 Max, with the renderer competing for it.

It speaks frame stream v0 on both sides (extern/godot-sensor-bridge/docs/PROTOCOL.md): the colour
streams go through untouched, with the same seq and sim_time, and readers only ever get whole
sets, the newest one. It connects to Godot only while something is connected to it, so Godot
still reads nothing back when nobody is looking.
"""
import argparse
import os
import signal
import socket
import sys
import threading
import time

import cv2
import numpy as np

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# Both are submodules, read in place: neither has to be installed for the sim to run.
sys.path[:0] = [os.path.join(REPO, "extern", "godot-sensor-bridge", "python", "src"),
                os.path.join(REPO, "extern", "krill-monorepo", "worker", "src")]

from godot_bridge_client import BridgeClient, PixelFormat, StreamId, encode_header  # noqa: E402

from wauv_sim import depth_camera  # noqa: E402

COLOUR = (StreamId.LEFT_RGB, StreamId.RIGHT_RGB)


def say(line):
    print(line, flush=True)


class Camera:
    "Godot's depth through the stereo camera model."
    name = "camera model"
    streams = (*COLOUR, StreamId.LEFT_DEPTH)

    def __init__(self, settings):
        self.camera = depth_camera.DepthCamera(settings)

    def __call__(self, frames):
        depth = frames[StreamId.LEFT_DEPTH]
        return self.camera(depth.data, depth.intrinsics.fx)


class Neural:
    "Depth matched from the two eyes. Godot's own depth isn't read."
    name = "neural stereo"
    streams = COLOUR

    def __init__(self, settings, device=None):
        try:
            from krill_worker import depth_refine, neural_depth
            self.refine = depth_refine.refine
            self.matcher = neural_depth.NeuralMatcher(device)
        except ImportError as e:
            raise SystemExit(f"--depth neural needs torch, timm and transformers ({e}): "
                             ".venv/bin/pip install -r requirements-neural.txt") from e
        self.s = settings
        say(f"neural depth on {self.matcher.device}: {self.matcher.model_id}")

    def __call__(self, frames):
        s = self.s
        left, right = (np.ascontiguousarray(frames[i].data[:, :, ::-1]) for i in COLOUR)
        h, w = left.shape[:2]
        disparity, edge = self.refine(*self.matcher(left, right))
        scale = w / disparity.shape[1]
        if disparity.shape != (h, w):
            # Nearest, so a depth step stays a step.
            disparity = cv2.resize(disparity, (w, h), interpolation=cv2.INTER_NEAREST)
            edge = cv2.resize(edge.astype(np.uint8), (w, h), interpolation=cv2.INTER_NEAREST) > 0
        disparity = disparity * np.float32(scale)
        fb = frames[StreamId.LEFT_RGB].intrinsics.fx * s.baseline_m
        out = np.full((h, w), np.inf, np.float32)
        ok = disparity > fb / s.max_range_m
        np.divide(fb, disparity, out=out, where=ok)
        # The step's far side, and matches that fall off the right eye's left edge.
        out[ok & (edge | (disparity > np.arange(w, dtype=np.float32) + 0.5))] = np.nan
        out[disparity > fb / s.min_range_m] = -np.inf
        return out


class Reader:
    "One connected reader. Holds at most one set that hasn't started sending: the newest."

    def __init__(self, sock):
        self.sock, self.alive = sock, True
        self._cond = threading.Condition()
        self._waiting = None
        threading.Thread(target=self._run, daemon=True).start()
        threading.Thread(target=self._drain, daemon=True).start()

    def offer(self, messages):
        with self._cond:
            self._waiting = messages
            self._cond.notify()

    def close(self):
        self.alive = False
        with self._cond:
            self._cond.notify()
        try:
            self.sock.shutdown(socket.SHUT_RDWR)        # wakes a send blocked on a full buffer
        except OSError:
            pass
        self.sock.close()

    def _run(self):
        try:
            while self.alive:
                with self._cond:
                    while self._waiting is None and self.alive:
                        self._cond.wait()
                    messages, self._waiting = self._waiting, None
                for m in messages or ():
                    self.sock.sendall(m)
        except OSError:
            pass
        self.alive = False

    def _drain(self):
        "Readers send nothing in v0. This notices when one goes away while nothing is being sent."
        try:
            while self.alive and self.sock.recv(4096):
                pass
        except OSError:
            pass
        self.alive = False
        with self._cond:
            self._cond.notify()


class Relay:
    def __init__(self, source, process, host="0.0.0.0", port=9200):
        self.source, self.process = source, process
        self._listener = socket.create_server((host, port))
        self.port = self._listener.getsockname()[1]
        self._readers, self._lock = [], threading.Lock()
        self._stop = threading.Event()
        self._client = None
        self.sets = 0
        self._threads = [threading.Thread(target=self._accept, daemon=True),
                         threading.Thread(target=self._run, daemon=True)]

    def start(self):
        for t in self._threads:
            t.start()
        return self

    def close(self):
        self._stop.set()
        try:
            self._listener.shutdown(socket.SHUT_RDWR)   # Linux: close() alone leaves accept() blocked
        except OSError:
            pass
        self._listener.close()
        for r in self._alive():
            r.close()
        self._threads[1].join(timeout=3.0)

    def __enter__(self):
        return self.start()

    def __exit__(self, *exc):
        self.close()

    def _alive(self):
        with self._lock:
            self._readers = [r for r in self._readers if r.alive]
            return list(self._readers)

    def _accept(self):
        while not self._stop.is_set():
            try:
                sock, _ = self._listener.accept()
            except OSError:
                return
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            with self._lock:
                self._readers.append(Reader(sock))

    def _run(self):
        streams, warned, spent, since, started = self.process.streams, False, [], time.monotonic(), 0.0
        while not self._stop.is_set():
            readers = self._alive()
            if not readers:
                if self._client:
                    self._client.close()
                    self._client = None
                self._stop.wait(0.05)
                continue
            if self._client is None:
                self._client = BridgeClient(*self.source, streams=streams).start()
                started = time.monotonic()
            frames = self._client.get(timeout=0.5)
            if frames is None:
                got = self._client.frames_received
                if (StreamId.LEFT_DEPTH in streams and got.get(StreamId.LEFT_RGB, 0) > 5
                        and StreamId.LEFT_DEPTH not in got and time.monotonic() - started > 2.0):
                    say("Godot isn't streaming depth (the compatibility renderer has none): passing the "
                        "images on without it. --depth neural works from the images alone")
                    streams = COLOUR
                    self._client.close()
                    self._client = None
                elif not warned and not self._client.connected and time.monotonic() - started > 5.0:
                    warned = True
                    say(f"no frame stream at {self.source[0]}:{self.source[1]} yet ({self._client.last_error})")
                continue
            t0 = time.perf_counter()
            depth = self.process(frames.frames) if streams == self.process.streams else None
            spent.append(time.perf_counter() - t0)
            messages = []
            for sid in COLOUR:
                f = frames[sid]
                messages += [self._header(f, sid, PixelFormat.RGB8), f.data.data]
            if depth is not None:
                messages += [self._header(frames[StreamId.LEFT_RGB], StreamId.LEFT_DEPTH, PixelFormat.DEPTH_F32),
                             np.ascontiguousarray(depth, "<f4").data]
            for r in readers:
                r.offer(messages)
            self.sets += 1
            if self.sets == 1 or time.monotonic() - since > 60.0:
                f = frames[StreamId.LEFT_RGB].header
                rate = "" if self.sets == 1 else f", {len(spent) / (time.monotonic() - since):.1f} sets a second"
                say(f"{f.width}x{f.height} {self.process.name if depth is not None else 'no depth'}: "
                    f"{1000 * float(np.median(spent)):.1f} ms a frame{rate}")
                spent, since = [], time.monotonic()
        if self._client:
            self._client.close()

    @staticmethod
    def _header(frame, stream_id, fmt):
        h = frame.header
        return encode_header(stream_id, h.seq, h.sim_time, h.width, h.height, fmt, h.intrinsics)


def address(text):
    host, _, port = text.rpartition(":")
    return host or "127.0.0.1", int(port)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0], epilog=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", type=address, default=("127.0.0.1", 9201), metavar="HOST:PORT",
                    help="Godot's frame stream")
    ap.add_argument("--host", default="0.0.0.0", help="where readers connect (containers need 0.0.0.0)")
    ap.add_argument("--port", type=int, default=9200)
    ap.add_argument("--depth", choices=["camera", "neural"], default="camera")
    ap.add_argument("--config", default=depth_camera.CONFIG, help="depth camera settings, JSON")
    ap.add_argument("--set", action="append", default=[], metavar="KEY=VALUE", help="one depth camera setting")
    ap.add_argument("--device", help="torch device for --depth neural (default cuda, else mps, else cpu)")
    args = ap.parse_args(argv)
    try:
        settings = depth_camera.load_settings(args.config, args.set)
    except (ValueError, TypeError) as e:
        raise SystemExit(f"depth camera settings: {e}") from e
    process = Camera(settings) if args.depth == "camera" else Neural(settings, args.device)
    with Relay(args.source, process, args.host, args.port) as relay:
        say(f"{process.name} depth: Godot at {args.source[0]}:{args.source[1]} -> :{relay.port}")
        stop = threading.Event()
        for sig in (signal.SIGINT, signal.SIGTERM):
            signal.signal(sig, lambda *_: stop.set())
        stop.wait()


if __name__ == "__main__":
    main()
