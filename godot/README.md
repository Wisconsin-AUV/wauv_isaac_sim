# WAUV Godot renderer

A small Godot 4 renderer for the WAUV underwater sim, for machines without an NVIDIA RTX
GPU (where Isaac Sim can't run). Godot only draws the scene. The Python physics server
(`wauv_sim/server.py`) simulates the sub and streams its pose over UDP, and Godot puts the
sub wherever the newest packet says. Godot physics is not used.

Tested with Godot 4.8 (Forward+, Metal, Apple M1 Max). Any Godot 4.4+ should work.
GDScript only.

## Run

```sh
# terminal 1, from the repo root: physics server (streams the pose to udp://127.0.0.1:9100)
python3 -m wauv_sim.server

# terminal 2: the renderer
godot --path godot
```

You can also open `godot/project.godot` in the Godot editor and press F5. If the server
isn't running, the sub stays at its spawn point and the HUD shows `waiting for server on :9100`.

Optional user args go after `--`:

| arg | effect |
| --- | --- |
| `--port=9100` | UDP port to listen on (also the `port` export on `Main`) |
| `--view=chase` | start in the chase view instead of the ZED view |
| `--eye-res=1280x720` | ZED eye resolution (default 640x360) |
| `--debug-pose` | print each received pose and the resulting Godot transform (max 4 per second) |
| `--screenshot=/abs/out.png` | render 30 frames, save the main window plus `out_left.png` / `out_right.png` (the two eyes), then quit |
| `--quit-after-sec=N` | quit after N seconds, for smoke tests |

Example: `godot --path godot -- --view=chase --debug-pose`

On weak GPUs, `godot --path godot --rendering-method gl_compatibility` also works. Nothing
here needs Forward+.

## Controls

- **C**: switch the main window between the left ZED eye and a chase camera that follows
  the sub from behind and above

The HUD shows the current view, the newest `seq`, `sim_time`, packets per second, and
`waiting for server on :9100` when no valid packet has arrived in the last second.

## Pose wire format (fixed contract with `wauv_sim/server.py`)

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

## Scene

Everything is built in code from `scripts/main.gd`. `main.tscn` is just a root node.

- **Pool** (`scripts/pool.gd`): 50 m along world x by 25 m along world y, 2.134 m deep, with
  the deck 0.305 m above the water. The numbers come from `assets/world.usda`, because Godot
  can't load USD. The pool is made of inward-facing quads and a deck ring.
  `assets/Pool_Texture.png` is a copy of the repo texture. It is a UV atlas (two wall strips
  with lane targets plus the floor lane grid), not a repeating tile, so each surface samples
  its own region of the atlas. The PNG is read directly from disk, so a fresh clone works
  before the editor has imported anything. If the PNG is missing or is a git-lfs pointer,
  the pool falls back to a plain light-blue color.
- **Water surface**: a semi-transparent plane at y = 0, visible from both sides.
- **Sub** (`scripts/sub.gd`): a yellow box with the hull dimensions from `assets/auv.usda`
  (0.457 m forward, 0.575 m across, 0.254 m tall), plus a red stripe and nose on the front
  so you can see which way it points.
- **Underwater look**: just a blue-green background, ambient light, and exponential fog
  set on the `WorldEnvironment`. There is no custom shader. You can tweak it through the
  exports on `Main` (`water_background`, `fog_color`, `fog_density`, `ambient_*`,
  `sun_energy`).
- **ZED X Mini stereo**: two `Camera3D`s, each rendering into its own `SubViewport` under
  the sub. They are mounted at body FLU (0.2, 0, 0.05), 0.05 m apart, with an 80° vertical
  FOV. Eye resolution defaults to 640x360. You can raise it to 1280x720 with
  `--eye-res=1280x720` or the `eye_resolution` default in `scripts/sub.gd`. In the ZED view, the main window shows the
  left eye's texture, so the scene isn't rendered a third time.

## Stubbed / not done

- **ROS bridge**: `scripts/ros_bridge_stub.gd` is a stub. `publish_stereo()` is called once
  per frame with both eye viewports and the pose's `sim_time`. It only counts calls and
  prints a line once per second, like
  `[ros_stub] would publish /zed/zed_node/left/image_rect_color + right @ 60.0 Hz, stamp=12.345`.
  It doesn't read back any pixels. The planned design is written at the top of that file:
  async GPU readback goes into a shared-memory ring buffer, and a separate C++ ROS 2 node
  publishes zed_wrapper-compatible topics stamped with sim time. The engine never links
  against ROS.
- The other sensors (IMU, depth) belong to the physics server. Godot renders only the cameras.
- The ZED cameras have no lens distortion or noise. The images are ideal pinhole
  ("rect") images.
