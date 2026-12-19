# WAUV Godot renderer

A Godot 4 renderer for the WAUV underwater sim.

## Run

```sh
# terminal 1, from the repo root: physics server (streams the pose to udp://127.0.0.1:9100)
python3 -m wauv_sim.server

# terminal 2: the renderer
godot --path godot
```

You can also open `godot/project.godot` in the Godot editor and press F5.

Optional user args go after `--`:

| arg | effect |
| --- | --- |
| `--port=9100` | UDP port to listen on (also the `port` export on `Main`) |
| `--view=chase` | start in the chase view instead of the ZED view |
| `--eye-res=1280x720` | ZED eye resolution (default 640x360) |
| `--debug-pose` | print each received pose and the resulting Godot transform (max 4 per second) |
| `--screenshot=/abs/out.png` | render 30 frames, save the main window plus `out_left.png` / `out_right.png` (the two eyes), then quit |
| `--quit-after-sec=N` | quit after N seconds, for smoke tests |
| `--scenario=NAME` | load `scenarios/NAME.json` (props, and the sub's spawn), see [Props and scenarios](#props-and-scenarios) |
| `--env=home\|woollett` | lighting preset, see [Underwater look](#underwater-look) (default `home`) |
| `--quality=high\|low` | render quality (default `high`; always `low` under `gl_compatibility`) |
| `--zed-camera=PATH` | krill camera.json the ZED eyes take their FOV and baseline from (default `config/zed_camera.json`) |
| `--zed-vfov=DEG` | override the ZED eyes' vertical FOV (default from the camera.json, 44.22) |
| `--zed-debug` | print the auto exposure's scene mean and gain every 2 s |
| `--stream-port=9200` | frame stream TCP port, see [Sensor streaming](#sensor-streaming). `./sim.sh` passes 9201 and serves 9200 itself, with the depth its `--depth` asks for |
| `--no-stream` | don't open the frame stream |


On weak GPUs, `godot --path godot --rendering-method gl_compatibility` also works. It runs
the `low` quality preset.

## Pose wire format (used at `wauv_sim/server.py`)

Each UDP datagram is 72 bytes, little-endian: `struct.pack("<4sI8d", b"WAUV", seq, sim_time, px, py, pz, qw, qx, qy, qz)`.

- On each frame, Godot reads every pending datagram and keeps the one with the highest `seq`
  (uint32, wrap-aware). It drops packets with the wrong size or magic, NaN or Inf values,
  or a zero quaternion.
- A packet with an older `seq` is ignored. If packets keep arriving but none has been newer
  for 0.5 s, or if `seq` drops by more than 1000, the renderer assumes the server restarted
  and resyncs.

## Frame conventions

| | source (server / Isaac) | Godot |
| --- | --- | --- |
| axes | x forward/north, y left/west, z up (Z-up, RH) | x right, y up, -z forward (Y-up, RH) |
| position | `(px, py, pz)` | `Vector3(-py, pz, -px)` |
| rotation | quat `wxyz`, body FLU to world | `Quaternion(-qy, qz, -qx, qw)` (Godot order is x, y, z, w) |
| body axes | forward +x, left +y, up +z | forward -Z, left -X, up +Y (sub local space) |

The water surface is at y = 0. The pool floor is at y = -2.134, and the sub spawns at Godot
`(0, -0.5, 0)`, which is world `(0, 0, -0.5)`.

## Props and scenarios

`--scenario=NAME` loads `scenarios/NAME.json`, places its props and starts the sub at its spawn until 
the server sends a pose. The same files drive collisions in `server.py --scenario NAME`.

| scenario | what |
| --- | --- |
| `gate_task` | the gate 8 m ahead of the spawn, top bar 0.3 m down |
| `course_a` | the whole 2026 course laid out like course A on the handbook's Woollett map. positions are guestimated |
| `dev/<type>` | one prop and every variant of it |

### Props
| type | task | variants |
| --- | --- | --- |
| `gate` | 1, Begin Assessment | `survey_left` (default), `survey_right`: which half has which sign |
| `slalom` | 2, Avoid Debris | `""` one set, `full` all three sets |
| `bins` | 3, Recon (pipeline, 4 bins, lights) | `""` lights on, `lights_off` |
| `torpedo_board` | 4, Deploy | `ver1`, `ver2` (the two official prints) |
| `octagon` | 5, Restore (floating octagon, hanging images, pinger) | image order: `repeat`, `paired`, `single`, `order_<8 letters>` |
| `resupply_table` | 5, Restore (table, items, baskets) | item layout: `""` from the drawing, `photo` |
| `path_marker` | path | `straight`, `left_45`, `right_45`, `bend_<deg>` |


## Underwater look

Tuned side by side against ZED X Mini frames from the Nick testing pool.
You may want to use `tools/zed_reference.py`, which pulls frames out of an SVO2
recording and puts them through the same camera model as the Godot eyes.

### Presets (`--env=`):

- **`home`** (default): basically the nick
- **`woollett`**: the outdoor RoboSub pool, hell


## License

Copyright © 2026 Wisconsin Autonomous Underwater Vehicles, Aarav Agrawal, Camden Rush, Keiji Toriumi, and contributors.

Code released under the [MIT License](./LICENSE.md).
