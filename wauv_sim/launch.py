"""Start the whole portable sim and stop all of it on Ctrl-C. Normally run through ./sim.sh.

    ./sim.sh                          server.py + ArduSub SITL (Docker) + Godot
    ./sim.sh --backend mujoco --scenario gate_task
    ./sim.sh --sitl local             use an ArduPilot checkout instead of Docker ($ARDUPILOT_DIR)
    ./sim.sh --mavros                 also run MAVROS in the ros-portable container (wauv-mavros)
    ./sim.sh --ros-bridge             also publish the ZED images as ROS 2 topics (godot-bridge)
    ./sim.sh --depth neural           depth matched from the two rendered eyes, as the robot's camera
                                      does it (needs a good GPU); --depth exact is Godot's own, untouched
    ./sim.sh --no-godot               headless
    ./sim.sh -- --view=chase          everything after -- goes to Godot (see godot/README.md)

Then connect QGroundControl (it listens on udp 14550 by default), arm, and fly. MAVProxy:
docker compose exec sitl mavproxy.py --master tcp:127.0.0.1:5763
"""
import argparse
import os
import platform
import shutil
import signal
import subprocess
import sys
import threading
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COMPOSE = ["docker", "compose", "--profile", "portable"]
MAVROS_CONTAINER = "wauv-mavros"
SITL_HOME = "33.810313,-118.393867,0,0"     # keep in step with docker/sitl_entrypoint.sh

COLORS = {"server": "36", "sitl": "33", "godot": "35", "mavros": "32", "bridge": "34", "depth": "96", "sim": "1"}
STREAM_PORT = 9200      # where the frame stream's readers connect
GODOT_PORT = 9201       # where Godot serves it when the depth relay is in between
_print_lock = threading.Lock()


def say(tag, line):
    color = COLORS.get(tag, "0") if sys.stdout.isatty() else None
    prefix = f"\033[{color}m[{tag:6s}]\033[0m " if color else f"[{tag:6s}] "
    with _print_lock:
        print(prefix + line, flush=True)


class Child:
    "A subprocess in its own session, so the terminal's Ctrl-C reaches only the launcher."

    def __init__(self, tag, cmd, stop=None, **kw):
        self.tag, self.cmd, self._stop = tag, cmd, stop
        say("sim", f"{tag}: {' '.join(cmd)}")
        kw.setdefault("cwd", REPO)
        self.proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     stdin=subprocess.DEVNULL, text=True, bufsize=1,
                                     start_new_session=True, **kw)
        threading.Thread(target=self._pump, daemon=True).start()

    def _pump(self):
        for line in self.proc.stdout:
            say(self.tag, line.rstrip())

    def alive(self):
        return self.proc.poll() is None

    def stop(self, timeout=8.0):
        if not self.alive():
            return
        if self._stop:
            subprocess.run(self._stop, cwd=REPO, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            os.killpg(self.proc.pid, signal.SIGTERM)
        try:
            self.proc.wait(timeout)
        except subprocess.TimeoutExpired:
            say("sim", f"{self.tag} did not stop in {timeout:g} s, killing it")
            os.killpg(self.proc.pid, signal.SIGKILL)
            self.proc.wait()


def docker_ready():
    if shutil.which("docker") is None:
        raise SystemExit("docker not found: install Docker Desktop, or use --sitl local / --sitl none")
    if subprocess.run(["docker", "info"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        return
    if platform.system() == "Darwin":
        say("sim", "starting Docker Desktop ...")
        subprocess.run(["open", "-a", "Docker"])
        for _ in range(90):
            time.sleep(1)
            if subprocess.run(["docker", "info"], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL).returncode == 0:
                return
    raise SystemExit("the Docker daemon is not running")


def image_exists(name):
    return subprocess.run(["docker", "image", "inspect", name], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode == 0


def find_godot():
    for cand in (os.environ.get("GODOT"), shutil.which("godot"), shutil.which("godot4"),
                 "/Applications/Godot.app/Contents/MacOS/Godot"):
        if cand and os.path.exists(cand):
            return cand
    return None


def local_sitl_cmd(args):
    """ArduSub SITL from an ArduPilot checkout, no MAVProxy. QGC on udp 14550, tcp 5762/5763
    for MAVROS and a MAVProxy console, same as Docker."""
    root = os.path.expanduser(os.environ.get("ARDUPILOT_DIR", "~/ardupilot"))
    binary = shutil.which("ardusub") or os.path.join(root, "build/sitl/bin/ardusub")
    if not os.path.exists(binary):
        raise SystemExit(f"no ardusub binary: build it in {root} (./waf configure --board sitl && ./waf sub), "
                         "set ARDUPILOT_DIR, or use --sitl docker")
    if shutil.which("ardusub"):
        root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(binary)))))
    params = [os.path.join(root, "Tools/autotest/default_params/sub-6dof.parm"),
              os.path.join(REPO, "config/wauv_sitl.parm")]
    if not args.viso:
        params.append(os.path.join(REPO, "config/wauv_sitl_standalone.parm"))
    workdir = os.path.join(REPO, ".sitl")
    os.makedirs(workdir, exist_ok=True)
    return [binary, "--model", "JSON:127.0.0.1", "--home", SITL_HOME, "--defaults", ",".join(params),
            "-I0", "--wipe", "--serial0", "udpclient:127.0.0.1:14550"], workdir


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    godot_args = []
    if "--" in argv:
        i = argv.index("--")
        argv, godot_args = argv[:i], argv[i + 1:]

    ap = argparse.ArgumentParser(prog="sim.sh", description=__doc__.split("\n")[0], epilog=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sitl", choices=["docker", "local", "none"], default="docker")
    ap.add_argument("--viso", action="store_true",
                    help="EKF uses external nav (ZED odometry via MAVROS) like the real sub; needs the "
                         "sim odometry node publishing /mavros/odometry/out. Default: compass + depth only")
    ap.add_argument("--mavros", action="store_true", help="run MAVROS in the ros-portable container")
    ap.add_argument("--ros-bridge", action="store_true",
                    help="publish Godot's frame stream as /zed/zed_node/* topics (godot-bridge container)")
    ap.add_argument("--no-godot", action="store_true")
    ap.add_argument("--depth", choices=["camera", "neural", "exact"], default="camera",
                    help="the depth stream. camera: Godot's depth with a stereo camera's range limits, noise, "
                         "ragged edges and holes (config/depth_camera.json). neural: matched from the two eyes "
                         "by a learned stereo network, like the real camera; needs requirements-neural.txt "
                         "and a good GPU. exact: Godot's depth as rendered. Default: camera")
    ap.add_argument("--depth-set", action="append", default=[], metavar="KEY=VALUE",
                    help="one depth camera setting for this run, e.g. noise_m_at_1m=0.003 (see wauv_sim/depth_camera.py)")
    ap.add_argument("--backend", choices=["simple", "mujoco"], default="mujoco")
    ap.add_argument("--scenario")
    ap.add_argument("--spawn", nargs=3, metavar=("X", "Y", "Z"))
    ap.add_argument("--yaw")
    ap.add_argument("--pose-addr", action="append", default=[], metavar="HOST:PORT",
                    help="extra pose v0 destinations (Godot's :9100 is always on)")
    ap.add_argument("--build", action="store_true", help="rebuild the Docker images first")
    args = ap.parse_args(argv)

    if args.backend == "mujoco":
        try:
            import mujoco  # noqa: F401
        except ImportError:
            say("sim", "mujoco not installed, falling back to --backend simple (pip install mujoco)")
            args.backend = "simple"

    # Containers subscribe for pose (WSUB to host.docker.internal:9102) instead of getting it
    # pushed: Docker Desktop drops a published UDP port the host sends to before anything in
    # the container listens on it.
    pose_addrs = ["127.0.0.1:9100"] + args.pose_addr

    server_cmd = [sys.executable, "-u", "-m", "wauv_sim.server", "--backend", args.backend]
    for a in pose_addrs:
        server_cmd += ["--pose-addr", a]
    if args.scenario:
        server_cmd += ["--scenario", args.scenario]
        # Godot needs it too, or the props the sub hits are invisible
        if not any(a.startswith("--scenario") for a in godot_args):
            godot_args = [f"--scenario={args.scenario}", *godot_args]
    if args.spawn:
        server_cmd += ["--spawn", *args.spawn]
    if args.yaw:
        server_cmd += ["--yaw", args.yaw]

    children = []
    stopping = threading.Event()

    def shutdown(*_):
        if stopping.is_set():                   # second Ctrl-C: no more waiting
            for c in children:
                if c.alive():
                    os.killpg(c.proc.pid, signal.SIGKILL)
            os._exit(130)
        stopping.set()

    signal.signal(signal.SIGINT, shutdown)
    signal.signal(signal.SIGTERM, shutdown)

    if args.sitl == "docker" or args.mavros or args.ros_bridge:
        docker_ready()

    if args.ros_bridge:
        if args.build or not image_exists("wauv-godot-bridge"):
            if not os.path.exists(os.path.join(REPO, "extern", "godot-sensor-bridge", "ros")):
                raise SystemExit("extern/godot-sensor-bridge is empty: git submodule update --init")
            subprocess.run(COMPOSE + ["build", "godot-bridge"], cwd=REPO)
        # It reconnects on its own, so it can start before Godot is listening.
        children.append(Child("bridge", COMPOSE + ["up", "--no-build", "--no-log-prefix", "godot-bridge"],
                              stop=COMPOSE + ["stop", "-t", "5", "godot-bridge"]))

    if args.mavros:
        if args.build or not image_exists("wauv-ros-portable"):
            subprocess.run(COMPOSE + ["build", "ros-portable"], cwd=REPO)
        host = "sitl" if args.sitl == "docker" else "host.docker.internal"
        subprocess.run(["docker", "rm", "-f", MAVROS_CONTAINER], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        children.append(Child("mavros", COMPOSE + [
            "run", "--rm", "-T", "--name", MAVROS_CONTAINER, "ros-portable", "bash", "-c",
            # SITL opens 5762 only once physics connects and MAVROS gives up on a refused
            # connect, so wait. Same invocation as auto_dev's gate_launch.py (topics under /mavros/).
            f"until (echo > /dev/tcp/{host}/5762) 2>/dev/null; do sleep 1; done; "
            "source /opt/ros/humble/setup.bash && exec ros2 run mavros mavros_node --ros-args "
            f"-p fcu_url:=tcp://{host}:5762 -p system_id:=255 -p tgt_system:=1 -p tgt_component:=1"],
            stop=["docker", "stop", "-t", "5", MAVROS_CONTAINER]))

    env = dict(os.environ, PYTHONPATH=REPO + os.pathsep + os.environ.get("PYTHONPATH", ""))
    server = Child("server", server_cmd, env=env)
    children.append(server)

    if args.sitl == "docker" and not stopping.is_set():
        if args.build or not image_exists("wauv-sitl"):
            say("sim", "building the SITL image (ArduSub from source, ~10 min the first time) ...")
            if subprocess.run(COMPOSE + ["build", "sitl"], cwd=REPO).returncode != 0:
                stopping.set()
        sitl_env = dict(os.environ, SITL_EXTRA_PARAMS="" if args.viso else "/config/wauv_sitl_standalone.parm")
        if not stopping.is_set():
            children.append(Child("sitl", COMPOSE + ["up", "--no-build", "--no-log-prefix", "sitl"],
                                  stop=COMPOSE + ["stop", "-t", "5", "sitl"], env=sitl_env))
    elif args.sitl == "local":
        cmd, workdir = local_sitl_cmd(args)
        children.append(Child("sitl", cmd, cwd=workdir))

    godot = None
    if not args.no_godot and not stopping.is_set():
        exe = find_godot()
        if exe is None:
            say("sim", "Godot not found (set GODOT=/path/to/godot); running without the renderer")
        else:
            if args.depth != "exact" and "--no-stream" not in godot_args:
                # Readers still connect to :9200. Godot moves out of the way and the relay
                # serves its stream there with the depth replaced.
                port = next((a.split("=", 1)[1] for a in godot_args if a.startswith("--stream-port=")), None)
                if port is None:
                    port = str(GODOT_PORT)
                    godot_args = [*godot_args, f"--stream-port={port}"]
                relay_cmd = [sys.executable, "-u", "-m", "wauv_sim.depth_relay", "--depth", args.depth,
                             "--source", f"127.0.0.1:{port}", "--port", str(STREAM_PORT)]
                for item in args.depth_set:
                    relay_cmd += ["--set", item]
                children.append(Child("depth", relay_cmd, env=env))
            # Turn off App Nap, which throttles Godot while its window is hidden. Cocoa reads
            # this pair from argv, Godot ignores it.
            nap = ["-NSAppSleepDisabled", "YES"] if platform.system() == "Darwin" else []
            godot = Child("godot", [exe, *nap, "--path", os.path.join(REPO, "godot"), "--", *godot_args])
            children.append(godot)

    if not stopping.is_set():
        say("sim", "running. QGroundControl: udp 14550. Ctrl-C stops everything.")
    reported = set()
    while not stopping.is_set():
        if not server.alive():
            say("sim", f"server.py exited ({server.proc.returncode}); shutting down")
            break
        for c in children:
            if c is not server and not c.alive() and c.tag not in reported:
                reported.add(c.tag)
                note = ("the sim keeps running" if c is godot
                        else f"nothing serves the frame stream on :{STREAM_PORT}" if c.tag == "depth"
                        else "server.py falls back to free-run")
                say("sim", f"{c.tag} exited ({c.proc.returncode}); {note}")
        time.sleep(0.2)

    say("sim", "stopping ...")
    for c in reversed(children):                # renderer and SITL before the physics they talk to
        c.stop()
    say("sim", "all stopped")


if __name__ == "__main__":
    main()
