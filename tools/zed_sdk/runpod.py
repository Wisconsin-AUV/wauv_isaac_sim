#!/usr/bin/env python3
"""Run tools/zed_sdk/replay.py on a RunPod GPU and download what it writes.

    export RUNPOD_API_KEY=...        # or --api-key-file
    .venv/bin/python tools/zed_sdk/runpod.py ~/Downloads/run_20261120_224007_repaired.svo2 \
        --calib factory=config/zed/SN59343135_factory.conf \
        --calib water=config/zed/SN59343135_water.conf \
        --frames 2200 2600 --every 5 --out zed_sdk_out

Picks the cheapest available GPU from a short list, starts stereolabs/zed at the SDK version
the robot recorded with (5.1.2), copies the SVO2 and calibrations up over SSH, runs the replay,
downloads out/, and terminates the pod. Arguments after the calibrations go to replay.py as is
(--mode, --warmup, --no-self-calib, ...).

The pod can't outlive --max-minutes: its start command exits after that, and the pod is
created to terminate when it exits. The script also terminates it when it finishes, fails or
is interrupted. Each run uses a fresh SSH key that only lives in a temp folder.

Typical cost for the 540 MB recording above: about 15 to 25 minutes, most of it the image
pull, the upload and the SDK optimising the NEURAL model for the GPU; well under $1.
"""
import argparse
import datetime
import json
import os
import shlex
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

API = "https://api.runpod.io/v2"
IMAGE = "stereolabs/zed:5.1.2-runtime-cuda12.8-ubuntu22.04"
MIN_CUDA = (12, 8)  # the image's CUDA needs a driver that does 12.8
# Cheap GPUs the ZED SDK's TensorRT models run on, enough memory for NEURAL at 1080p.
GPUS = ["NVIDIA RTX A4000", "NVIDIA RTX A4500", "NVIDIA RTX 4000 Ada Generation",
        "NVIDIA RTX 2000 Ada Generation", "NVIDIA L4", "NVIDIA RTX A5000",
        "NVIDIA GeForce RTX 3090", "NVIDIA GeForce RTX 4090", "NVIDIA RTX A6000",
        "NVIDIA GeForce RTX 5090", "NVIDIA L40S"]
HERE = os.path.dirname(os.path.abspath(__file__))

# The container's command: an SSH server for the given key, then wait until the job says
# it's done or time runs out. When it exits the pod terminates itself.
POD_CMD = r"""
set -u
export DEBIAN_FRONTEND=noninteractive
end=$(( $(date +%s) + JOB_MAX_SECONDS ))
(apt-get update -qq && apt-get install -y -qq --no-install-recommends openssh-server) > /tmp/apt.log 2>&1 \
  || { cat /tmp/apt.log; exit 1; }
mkdir -p /run/sshd /root/.ssh /work
echo "$PUBLIC_KEY" > /root/.ssh/authorized_keys
chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys
/usr/sbin/sshd -o PermitRootLogin=prohibit-password -o PasswordAuthentication=no || exit 1
echo "sshd up"
while [ ! -e /tmp/job_done ] && [ "$(date +%s)" -lt "$end" ]; do sleep 5; done
echo "exiting"
"""

# Runs over SSH before the replay: the image has the SDK and numpy; make sure of pyzed and
# a cv2 that imports without a display.
POD_SETUP = r"""
set -e
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader
python3 -c "import pyzed.sl" 2>/dev/null || { python3 -m pip install -q requests; python3 /usr/local/zed/get_python_api.py; }
python3 -c "import cv2" 2>/dev/null || {
  python3 -m pip uninstall -y -q opencv-python; python3 -m pip install -q opencv-python-headless; }
python3 -c "import pyzed.sl as sl, cv2; print('ZED SDK', sl.Camera.get_sdk_version(), 'cv2', cv2.__version__)"
"""


class RunPod:
    def __init__(self, key):
        self.key = key

    def call(self, method, path, body=None):
        req = urllib.request.Request(API + path, method=method,
                                     data=None if body is None else json.dumps(body).encode(),
                                     headers={"Authorization": f"Bearer {self.key}",
                                              "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as e:
            raise RuntimeError(f"{method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:800]}")


def cuda_ok(v):
    try:
        return tuple(int(p) for p in v.split(".")[:2]) >= MIN_CUDA
    except ValueError:
        return False


def candidates(rp, cloud, wanted):
    """-> [(price, gpu id, allowed CUDA versions)], cheapest first, available ones only."""
    try:
        data = rp.call("GET", f"/catalog/gpus?include=AVAILABILITY&product=POD&cloud={cloud}")
    except RuntimeError as e:
        if "HTTP 403" not in str(e):
            raise
        # A key without catalog:read: try the list in order (roughly cheapest first); creating a
        # pod fails fast where there's no capacity, and the pod says what it costs.
        print("  (key can't read the GPU catalog; trying GPUs in list order)")
        return [(0.0, g, ["12.8", "12.9", "13.0"]) for g in wanted]
    out = []
    for g in data.get("gpus", []):
        if g["id"] not in wanted or g.get("availability") == "NONE":
            continue
        price = (g.get("price") or {}).get(cloud.lower())
        if not price:
            continue
        cudas = [c["version"] for c in g.get("cudaVersions", []) if c.get("available") and cuda_ok(c["version"])]
        if "cudaVersions" in g and not cudas:
            continue
        out.append((price, g["id"], cudas or ["12.8", "12.9", "13.0"]))
    return sorted(out)


def create_pod(rp, args, gpu, cudas, public_key):
    stop_at = (datetime.datetime.now(datetime.timezone.utc)
               + datetime.timedelta(minutes=args.max_minutes + 10)).strftime("%Y-%m-%dT%H:%M:%SZ")
    body = {
        "name": "wauv-zed-sdk-replay",
        "image": IMAGE,
        # minCudaVersion, not allowedCudaVersions: the exact-match list finds no hosts.
        "gpu": {"id": gpu, "count": 1, "minCudaVersion": "%d.%d" % MIN_CUDA},
        "cloud": args.cloud,
        "disk": args.disk_gb,
        "ports": ["22/tcp"],
        "env": {"PUBLIC_KEY": public_key, "JOB_MAX_SECONDS": str(args.max_minutes * 60)},
        "entrypoint": ["bash", "-c"],
        "cmd": [POD_CMD],
        "restarts": {"policy": "NEVER", "terminateOnExit": True},
        "stopAt": stop_at,
    }
    return rp.call("POST", "/pods", body)


def wait_for_ssh(rp, pod_id, timeout):
    t0 = time.time()
    last = None
    while time.time() - t0 < timeout:
        pod = rp.call("GET", f"/pods/{pod_id}")
        status = pod.get("status")
        if status != last:
            print(f"  pod {status} ({time.time() - t0:.0f} s)", flush=True)
            last = status
        if status in ("EXITED", "ERROR", "TERMINATED"):
            raise RuntimeError(f"pod went {status} before SSH came up")
        direct = (pod.get("ssh") or {}).get("direct")
        if direct and direct.get("host") and direct.get("port"):
            return pod, direct["host"], int(direct["port"])
        for p in (pod.get("runtime") or {}).get("ports") or []:
            if p.get("private") == 22 and p.get("public") and p.get("ip"):
                return pod, p["ip"], int(p["public"])
        time.sleep(5)
    raise RuntimeError(f"no public SSH port after {timeout} s (try --cloud COMMUNITY/SECURE or another GPU)")


class Ssh:
    def __init__(self, key_path, host, port):
        self.host, self.port = host, port
        self.opts = ["-i", key_path, "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
                     "-o", "LogLevel=ERROR", "-o", "ServerAliveInterval=15", "-o", "ConnectTimeout=10"]

    def run(self, cmd, check=True, retries=3, **kw):
        "Run cmd on the pod. ssh exits 255 when the connection fails, so those are retried."
        for attempt in range(retries + 1):
            r = subprocess.run(["ssh", *self.opts, "-p", str(self.port), f"root@{self.host}", cmd], **kw)
            if r.returncode != 255 or attempt == retries:
                break
            print(f"  (ssh connection failed, retrying in 10 s)", flush=True)
            time.sleep(10)
        if check and r.returncode:
            raise subprocess.CalledProcessError(r.returncode, cmd)
        return r

    def put(self, files, dest, retries=3):
        for attempt in range(retries + 1):
            r = subprocess.run(["scp", *self.opts, "-P", str(self.port), *files, f"root@{self.host}:{dest}"])
            if r.returncode == 0:
                return
            if attempt < retries:
                print("  (upload failed, retrying in 10 s)", flush=True)
                time.sleep(10)
        raise RuntimeError("upload failed")

    def get_tree(self, remote, local):
        os.makedirs(local, exist_ok=True)
        ssh = subprocess.Popen(["ssh", *self.opts, "-p", str(self.port), f"root@{self.host}",
                                f"tar -C {shlex.quote(remote)} -cf - ."], stdout=subprocess.PIPE)
        subprocess.run(["tar", "-xf", "-", "-C", local], stdin=ssh.stdout, check=True)
        if ssh.wait() != 0:
            raise RuntimeError("download failed")


def recording_index(svo_path, out_dir):
    """Add each saved frame's index in the recording's MCAP (what krill's zedframes counts)
    by matching the SDK's image timestamps to the side_by_side messages' log times."""
    try:
        from mcap.reader import make_reader
    except ImportError:
        print("  (mcap not installed, not matching frames to the recording)")
        return
    with open(svo_path, "rb") as fh:
        times = [m.log_time for _, ch, m in make_reader(fh).iter_messages() if ch.topic.endswith("/side_by_side")]
    by_time = {t: i for i, t in enumerate(times)}
    for run in sorted(os.listdir(out_dir)):
        meta_path = os.path.join(out_dir, run, "meta.json")
        if not os.path.exists(meta_path):
            continue
        with open(meta_path) as fh:
            meta = json.load(fh)
        offsets = set()
        for f in meta["frames"]:
            f["recording_frame"] = by_time.get(f["timestamp_ns"])
            if f["recording_frame"] is not None:
                offsets.add(f["recording_frame"] - f["index"])
        missing = sum(f["recording_frame"] is None for f in meta["frames"])
        with open(meta_path, "w") as fh:
            json.dump(meta, fh, indent=1)
        print(f"  {run}: recording frame - SDK frame = {sorted(offsets) or '?'}"
              + (f", {missing} frames with no matching timestamp" if missing else ""))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0],
                                 epilog="Unknown arguments are passed to replay.py.")
    ap.add_argument("svo")
    ap.add_argument("--calib", action="append", required=True, metavar="NAME=FILE.conf[,noselfcalib]")
    ap.add_argument("--frames", type=int, nargs=2, metavar=("FIRST", "LAST"))
    ap.add_argument("--every", type=int, default=5, help="save every Nth frame (default 5)")
    ap.add_argument("--out", default="zed_sdk_out.noindex", help="ends in .noindex so Spotlight skips it")
    ap.add_argument("--gpu", help="RunPod GPU id, e.g. 'NVIDIA RTX A4000' (default: cheapest available)")
    ap.add_argument("--cloud", default="SECURE", choices=["SECURE", "COMMUNITY"])
    ap.add_argument("--max-minutes", type=int, default=60, help="the pod terminates itself after this")
    ap.add_argument("--disk-gb", type=int, default=40)
    ap.add_argument("--api-key-file", help="file holding the RunPod API key (default: $RUNPOD_API_KEY)")
    ap.add_argument("--keep", action="store_true", help="leave the pod up (it still ends at --max-minutes)")
    ap.add_argument("--dry-run", action="store_true", help="pick a GPU and print the plan, start nothing")
    args, replay_args = ap.parse_known_args()

    key = (open(os.path.expanduser(args.api_key_file)).read().strip() if args.api_key_file
           else os.environ.get("RUNPOD_API_KEY", ""))
    if not key:
        sys.exit("set RUNPOD_API_KEY or pass --api-key-file")
    svo = os.path.expanduser(args.svo)
    calibs = []
    for c in args.calib:
        name, _, path = c.partition("=")
        path, _, flag = path.partition(",")
        path = os.path.expanduser(path)
        if not name or not os.path.isfile(path):
            sys.exit(f"--calib {c}: want NAME=FILE.conf[,noselfcalib] with an existing file")
        calibs.append((name, path, flag))
    if not os.path.isfile(svo):
        sys.exit(f"no such file: {svo}")

    rp = RunPod(key)
    options = candidates(rp, args.cloud, [args.gpu] if args.gpu else GPUS)
    if not options:
        sys.exit(f"no GPU from the list is available on {args.cloud} with CUDA >= 12.8; try --cloud COMMUNITY")
    print("GPUs available, cheapest first:")
    for price, gpu, cudas in options[:5]:
        print(f"  {'$%.2f/h' % price if price else '?'}  {gpu}  (CUDA {', '.join(cudas)})")
    mb = os.path.getsize(svo) / 1e6
    print(f"upload {mb:.0f} MB, pod ends itself after {args.max_minutes} min"
          + (f" (at most ${options[0][0] * args.max_minutes / 60:.2f} on the cheapest)" if options[0][0] else ""))
    if args.dry_run:
        return

    remote_args = ["--every", str(args.every), "--out", "/work/out"]
    if args.frames:
        remote_args += ["--frames", *map(str, args.frames)]
    remote_args += [a for name, _, flag in calibs
                    for a in ("--calib", f"{name}=/work/{name}.conf" + (f",{flag}" if flag else ""))]
    remote_args += replay_args

    tmp = tempfile.mkdtemp(prefix="zed_runpod_")
    key_path = os.path.join(tmp, "id_ed25519")
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "zed-replay", "-f", key_path], check=True)
    public_key = open(key_path + ".pub").read().strip()

    pod_id, cost, t_start = None, None, time.time()
    try:
        for price, gpu, cudas in options:
            try:
                pod = create_pod(rp, args, gpu, cudas, public_key)
            except RuntimeError as e:
                print(f"  {gpu}: {e}")
                continue
            pod_id, cost = pod["id"], pod.get("cost") or price
            print(f"pod {pod_id}: {gpu}, ${cost}/h, {args.cloud}")
            break
        if not pod_id:
            sys.exit("could not start a pod on any GPU")

        print("waiting for the image and SSH (a few minutes for the 2.3 GB image)")
        _, host, port = wait_for_ssh(rp, pod_id, 15 * 60)
        ssh = Ssh(key_path, host, port)
        for _ in range(60):  # sshd starts after apt-get installs it
            if ssh.run("true", check=False, retries=0, capture_output=True).returncode == 0:
                break
            time.sleep(5)
        else:
            raise RuntimeError("SSH never answered")
        print(f"ssh -i {key_path} -p {port} root@{host}   (until the pod ends)")

        print("setting up pyzed / cv2")
        ssh.run(POD_SETUP)
        print("uploading")
        local_calibs = []
        for name, path, _ in calibs:
            staged = os.path.join(tmp, f"{name}.conf")
            with open(path) as src, open(staged, "w") as dst:
                dst.write(src.read())
            local_calibs.append(staged)
        ssh.put([os.path.join(HERE, "replay.py"), *local_calibs], "/work/")
        ssh.put([svo], "/work/")

        print("replaying " + " ".join(remote_args))
        replay = ssh.run("cd /work && python3 -u replay.py "
                         + " ".join(shlex.quote(a) for a in [os.path.basename(svo), *remote_args]), check=False, retries=0)

        # whatever finished is worth having, even if a run failed
        out = os.path.join(os.path.expanduser(args.out), os.path.splitext(os.path.basename(svo))[0])
        print(f"downloading to {out}")
        ssh.run("mkdir -p /work/out", check=False)
        ssh.get_tree("/work/out", out)
        recording_index(svo, out)
        if replay.returncode:
            print(f"!! the replay exited {replay.returncode}; see FAILED above. Kept what finished.")
        if not args.keep:
            ssh.run("touch /tmp/job_done", check=False)
        print(f"done: {out}")
    finally:
        if pod_id and not args.keep:
            try:
                rp.call("DELETE", f"/pods/{pod_id}")
                print(f"pod {pod_id} terminated")
            except RuntimeError as e:
                if "404" not in str(e):
                    print(f"!! could not terminate pod {pod_id}: {e}\n!! it ends itself within "
                          f"{args.max_minutes} min; or terminate it at https://console.runpod.io/pods")
        if pod_id and cost:
            mins = (time.time() - t_start) / 60
            print(f"about {mins:.0f} min at ${cost}/h = ${cost * mins / 60:.2f}")


if __name__ == "__main__":
    main()
