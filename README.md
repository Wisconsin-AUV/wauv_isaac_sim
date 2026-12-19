a 3rd sim...?


# TODOs:
- [x] workspace and dockerfile setup ( for using zed extension + webrtc + isaac sim + ocean sim + any custom physics we write)
- [ ] getting ocean sim to run on top of zed-isaac-sim(light caustics still left i believe)
- [x] physics in isaac sim
- [x] ardusub SITL to communicate with isaac sim script(should be 90% done from stonefish)
- [ ] get the pool/world model and make it into a USD
- [ ] get our custom sub model and give it correct sensor poses and make it into a USD
- [ ] vision port to isaac sim webrtc

# Portable sim (Mac, or any machine without an NVIDIA card)

Python does the physics (`wauv_sim/`, same hydrodynamics as Isaac), real ArduSub SITL flies
it, and Godot only renders. No GPU needed.

## Quick start

Install [Docker Desktop](https://www.docker.com/products/docker-desktop/),
[Godot 4.4+](https://godotengine.org/download) (`brew install godot` on a Mac) and
[QGroundControl](https://qgroundcontrol.com/). Then, from the repo root:

```sh
git submodule update --init godot/addons/sensor_stream extern/godot-sensor-bridge
./sim.sh
```

That sets up `.venv`, builds the ArduSub SITL image the first time (about 10 minutes),
starts the physics server, SITL and Godot, and stops all of them on Ctrl-C.
QGroundControl connects by itself on UDP 14550. Arm, pick ALT_HOLD, and fly with a gamepad
or QGC's on-screen virtual joystick (turn it on in Application Settings). Godot shows
the ZED view; press C for the chase camera.

No QGC? Use the MAVProxy console in the SITL container:

```sh
docker compose exec sitl mavproxy.py --master tcp:127.0.0.1:5763
# MANUAL> mode ALT_HOLD
# ALT_HOLD> arm throttle
# ALT_HOLD> rc 5 1700        # forward (ArduSub RC: 3 throttle, 4 yaw, 5 forward, 6 lateral)
```

| `./sim.sh` option | |
|---|---|
| `--backend mujoco` / `simple` | MuJoCo contacts with friction and spin (default), or the numpy integrator with a wall clamp |
| `--scenario NAME` | `scenarios/NAME.json` (scenario v0): spawn point, and collision with its props under MuJoCo |
| `--spawn X Y Z`, `--yaw DEG` | override the spawn |
| `--sitl docker` / `local` / `none` | SITL in Docker (default), from an ArduPilot build in `$ARDUPILOT_DIR` (default `~/ardupilot`), or none (the sub free-runs with thrusters off) |
| `--viso` | EKF uses external nav (ZED odometry over MAVROS) like the real sub. Without it, SITL uses the compass for yaw and has no XY position, so MANUAL, STABILIZE and ALT_HOLD work but POSHOLD and GUIDED don't |
| `--mavros` | also start MAVROS in the `wauv-mavros` container (topics under `/mavros/`, like auto_dev) |
| `--ros-bridge` | also publish the ZED images, depth and camera_info as `/zed/zed_node/*` topics (container `godot-bridge`) |
| `--depth camera` / `neural` / `exact` | what the depth stream carries: Godot's depth with a stereo camera's faults (default), depth matched from the two rendered eyes by a learned stereo network, or Godot's depth untouched. See [Depth](#depth) |
| `--depth-set KEY=VALUE` | one depth camera setting for this run, e.g. `--depth-set noise_m_at_1m=0.003` |
| `--pose-addr HOST:PORT` | extra pose v0 destinations |
| `--no-godot` | headless |
| `--build` | rebuild the Docker images |
| `-- ARGS` | passed to Godot, e.g. `./sim.sh -- --view=chase` (see `godot/README.md`) |

## What talks to what

```
QGroundControl ◀── udp 14550 ──┐
                               │ MAVProxy
server.py ◀── udp 9002 JSON ──▶ ArduSub SITL (container "sitl") ◀── tcp 5762 ── MAVROS (container "wauv-mavros")
   │                                                              ◀── tcp 5763 ── MAVProxy console
   ├── pose v0 udp 9100 ──▶ Godot ── frame stream v0 tcp 9201 ──▶ depth relay ── tcp 9200 ──▶ SimSource, godot-bridge (ROS 2 /zed/zed_node/*)
   └── pose v0 on request, udp 9102 ◀──▶ anything in a container (send b"WSUB" once a second)
```

`server.py` runs on the host. SITL is in a container on Docker's default bridge network and
reaches the host as `host.docker.internal`. Host networking isn't used because on Docker
Desktop it's a beta toggle. The exception is `godot-bridge`, which uses the Linux VM's host
network and IPC: Fast DDS sends images through shared memory only between containers that
share both. A ROS container that wants the images at full rate has to run the same way
(`docker run --rm -it --network host --ipc host wauv-ros-portable`) or exec into
`godot-bridge`. Port and format details are in `docs/handoff/PROTOCOLS.md`.

## Depth

Godot knows the depth of every pixel exactly, and the robot's stereo camera doesn't. `--depth`
picks what readers of the frame stream get as depth. The images are the same in all three.

| `--depth` | depth is | costs |
|---|---|---|
| `camera` (default) | Godot's depth through a model of the stereo camera (`wauv_sim/depth_camera.py`): right on average, with the camera's range limits, noise, ragged edges and holes | about 5 ms of one CPU core a frame at 640x360, 20 ms at 1280x720 |
| `neural` | worked out from the two rendered eyes by the learned stereo matcher krill uses (`krill_worker.neural_depth`), the way the real camera gets it | most of a good GPU, which the renderer also wants: about 8 frames a second on an M1 Max. Needs `.venv/bin/pip install -r requirements-neural.txt` |
| `exact` | Godot's depth as rendered | nothing |

With `camera` or `neural`, Godot serves its stream on tcp 9201 and `wauv_sim/depth_relay.py`
serves it on 9200 with the depth replaced, so readers connect where they always did. The relay
reads from Godot only while something is reading from it. `neural` doesn't use Godot's depth, so
it also works with the compatibility renderer, which has none.

Pixels without depth are marked the way the camera marks them: `nan` for no depth, `+inf` for
too far (and where nothing was drawn), `-inf` for too close. `exact` only ever has `+inf`.

The camera model's settings are in `config/depth_camera.json`. `--depth-set KEY=VALUE` changes
one for a run. Sizes in pixels are the real sensor's, 1920 across, and scale to the stream.

| setting | default | |
|---|---|---|
| `min_range_m`, `max_range_m` | 0.3, 10 | nearer is `-inf`, farther is `+inf` |
| `noise_m_at_1m` | 0.0015 | standard deviation of the depth error at 1 m. It grows with range squared, as a disparity error does: 4 cm at 5 m, 15 cm at 10 m |
| `noise_fine`, `noise_blob_px`, `noise_hold` | 0.4, 60, 0.8 | the share of the noise that changes from pixel to pixel; the rest is in blotches this size that keep this much of themselves from frame to frame |
| `edge_gap_px` | 4 | width of the band with no depth on the far side of each depth step |
| `edge_jitter_px` | 2 | how far depth edges wander from the image's, changing every few frames |
| `step_ratio` | 1.3 | a depth step is where disparity changes by this ratio |
| `occlusion_holes`, `occlusion_noise` | 0.5, 3 | of what the right eye can't see (left of anything near, and the frame's left edge), the share with no depth, and how many times noisier the rest is |
| `holes` | 0.04 | share of pixels with no depth at any range, in blobs |
| `holes_from_m`, `holes_full_m` | 8, 12 | past the first the holes grow, to everything at the second: far water hides what there is to match |
| `hole_px`, `hole_hold` | 50, 0.9 | size of the blobs, and how much of themselves they keep from frame to frame |
| `baseline_m` | 0.0499 | distance between the eyes |
| `seed` | 0 | the same seed and frames give the same depth |

Setting `noise_m_at_1m`, `edge_gap_px`, `edge_jitter_px`, `occlusion_holes` and `holes` to 0 and
`holes_from_m` past `max_range_m` leaves only the range limits.

## auto_dev against the sim

auto_dev's own perception, `vehicle_manager` and `gate_task` fly the sub in SITL, with
`ros/wauv_sim_ros` standing in for the ZED's odometry ([ros/README.md](ros/README.md)):

```sh
./sim.sh --viso --scenario gate_task
docker compose --profile portable run --rm ros-portable /sim_ws/src/run_auto_dev.sh
```

## Running the pieces by hand

These are the commands `./sim.sh` runs, for when you want each piece in its own terminal:

```sh
.venv/bin/python -m wauv_sim.server --backend mujoco       # physics; add --pose-addr for more receivers
docker compose --profile portable up sitl                 # ArduSub 4.7.3 SITL + MAVProxy (always name the service)
godot --path godot -- --stream-port=9201                  # renderer, streams the ZED on tcp 9201
.venv/bin/python -m wauv_sim.depth_relay --depth camera   # 9201 -> 9200 with the camera's depth (skip both for exact)
docker compose --profile portable up godot-bridge         # frame stream -> ROS 2 /zed/zed_node/* topics
docker compose --profile portable run --rm ros-portable   # ROS 2 Humble + MAVROS shell, auto_dev at /workspace
#   ros2 run mavros mavros_node --ros-args -p fcu_url:=tcp://sitl:5762 -p system_id:=255
```

With `SITL_EXTRA_PARAMS=` (empty) the SITL container loads only `config/wauv_sitl.parm`,
which is the VIO setup. auto_dev is mounted from `../auto_dev`; set `AUTO_DEV_DIR` to
mount a different checkout.

SITL without Docker, from an ArduPilot checkout (`./waf configure --board sitl && ./waf sub`):

```sh
sim_vehicle.py -v ArduSub -f vectored_6dof --model JSON:127.0.0.1 -l 33.810313,-118.393867,0,0 \
    --add-param-file=config/wauv_sitl.parm --add-param-file=config/wauv_sitl_standalone.parm
```

The home altitude **must be 0**. ArduSub's simulated baro converts altitude into water
depth against sea-level pressure, so SITL's default home (584 m) reads as 584 m above the
water and depth hold breaks. `config/wauv_sitl.parm` sets the EKF origin to the same place
(`AHRS_ORIGIN_*`), so change both together.

## Checking it

```sh
.venv/bin/python -m pytest tests                                   # physics, collisions, protocol; no SITL needed
./sim.sh --no-godot --pose-addr 127.0.0.1:9199 &                   # then, once SITL is up:
.venv/bin/python tools/sitl_check.py                               # arms, dives, ALT_HOLD, flies every axis through SITL
```

## Real ZED SDK depth without the Jetson

`tools/zed_sdk/runpod.py` rents a GPU on RunPod, replays an SVO2 through ZED SDK 5.1.2 with the
robot's settings (NEURAL), downloads depth, confidence and the rectified pair, and terminates
the pod.

```sh
export RUNPOD_API_KEY=...
.venv/bin/python tools/zed_sdk/runpod.py ~/Downloads/run_20261120_224007_repaired.svo2 \
    --calib factory=config/zed/SN59343135_factory.conf --calib water=config/zed/SN59343135_water.conf \
    --frames 2200 2600 --every 5                                   # about 20 min, under $1
```

## Notes

- **Clock:** pose and SITL are stamped with `sim_time`, which starts at 0 when `server.py`
  starts and only moves forward, through SITL connects, disconnects and restarts. It stops
  while server.py waits for a silent SITL (up to 1 s), then free-runs in real time.
  Restarting server.py starts it again from 0.
- **Thrusters:** `THR_DIR` in `wauv_sim/physics.py` follows ArduSub's VECTORED_6DOF mixer
  (`FRAME_CONFIG 2`, BlueROV2 Heavy). A positive PWM on a vertical thruster pushes the hull
  down. `tools/sitl_check.py` confirms every axis against real SITL.
- **Docker Desktop and UDP:** a published UDP port stops forwarding if the host sends to it
  before anything in the container is listening. That's why containers ask for pose
  (`WSUB` to `host.docker.internal:9102`) instead of the host pushing it to them.
