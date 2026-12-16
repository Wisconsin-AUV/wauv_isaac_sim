# ROS 2 side of the portable sim

`wauv_sim_ros` is a small rclpy package that runs in the `ros-portable` container next to
auto_dev. The container mounts this directory at `/sim_ws/src`.

| Node | What |
|---|---|
| `sim_odometry` | Stands in for the ZED's VSLAM. Reads pose v0 from server.py and publishes `/mavros/odometry/out` the way auto_dev's `yolo_detector.publish_pose()` does: the camera's pose (body pose plus the ZED mount, 0.20, 0, 0.05) relative to where tracking started, z up, x along the starting heading, `frame_id odom`, `child_frame_id base_link`, with covariance and twist. Also publishes `/clock` from `sim_time`. |

## Running auto_dev's gate task against the sim

auto_dev's `sim_launch.py` (in `wauv_controls`) starts MAVROS on SITL, `perception` reading
Godot's frames (`SimSource`), `sim_odometry`, `vehicle_manager` and `gate_task`, all on sim time.

```sh
./sim.sh --viso --scenario gate_task                     # on the host. --viso: the EKF uses the odometry
docker compose --profile portable run --rm ros-portable /sim_ws/src/run_auto_dev.sh
```

`run_auto_dev.sh` builds this package and the mounted auto_dev, then runs
`ros2 launch wauv_controls sim_launch.py`. Give it a command to run something else:

```sh
docker compose --profile portable run --rm ros-portable /sim_ws/src/run_auto_dev.sh \
    ros2 launch wauv_controls sim_launch.py sim_depth:=stereo odom_dropout_after:=40
```

- **Which auto_dev:** compose mounts `../auto_dev`. Set `AUTO_DEV_DIR` to use another checkout
  (`AUTO_DEV_DIR=../auto_dev-sim docker compose ...`). It needs `sim_launch.py`, which is on
  auto_dev's `feat/sim` branch until that merges. colcon writes `build/`, `install/` and `log/`
  into that checkout.
- **Weights:** `sim_launch.py` loads `models/gate_bins_v1.pt`, the model `yolo_detector` flies
  with. It's gitignored in auto_dev, so copy it into `src/wauv_perception/models/` of the
  checkout you mount, or pass `yolo_weights:=/workspace/path/to.pt`.
- **Don't add `--mavros`** to `./sim.sh` at the same time: the launch runs its own MAVROS, and
  SITL's serial port takes only one.
- **Debug view:** perception streams the annotated image to `host.docker.internal:5000`, so
  WAUV-tools' `streamer.py` on the Mac shows it.
- **Speed:** YOLO runs on the CPU in Docker, about 3 fps on an M1 Max. gate_task copes because it
  only needs a detection every second.

### Launch arguments worth knowing

| Argument | Default | |
|---|---|---|
| `sim_depth` | `render` | `stereo`: depth from the two eyes with OpenCV SGBM, so it fails on blank walls and the surface like the ZED's does |
| `odom_dropout_after` | `-1` | sim seconds until odometry stops, to test gate_task's 5 s hand-back. At runtime: `ros2 param set /sim_odometry dropout true` |
| `odom_pos_noise`, `odom_yaw_drift` | `0` | m (1 sigma) and rad/s. `sim_odometry` also has `rot_noise` and `pos_drift` (m/√s) |
| `gate_class` | `gate_sos` | the class `perception` republishes as `vision/gate_raw` for gate_task |
| `yolo_conf`, `yolo_imgsz` | `0.5`, `640` | |
| `gate_task` | `true` | `false` to bring up everything except the task |

`sim_odometry`'s `twist_frame` parameter is `body` by default, which is what MAVROS expects
(it rotates the twist from `child_frame_id` into body FRD for ArduSub). The ZED SDK documents
`Pose.twist` as "in the reference frame", and `yolo_detector` requests WORLD, so on the real
sub the twist may be world-frame. `twist_frame:=world` reproduces that.

## Without the launch file

```sh
ros2 run wauv_sim_ros sim_odometry                                  # pulls pose from $WAUV_POSE_SUB
ros2 run wauv_sim_ros sim_odometry --ros-args -p pose_sub:='' -p pose_port:=9101   # pushed (Linux host network)
```

Tests (no ROS needed): `cd ros/wauv_sim_ros && PYTHONPATH=. python -m pytest test`.
