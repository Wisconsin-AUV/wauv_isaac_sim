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
| `--scenario=NAME` | load `scenarios/NAME.json` (props, and the sub's spawn), see [Props and scenarios](#props-and-scenarios) |
| `--env=home\|woollett` | lighting preset, see [Underwater look](#underwater-look) (default `home`) |
| `--quality=high\|low` | render quality (default `high`; always `low` under `gl_compatibility`) |
| `--zed-vfov=DEG` | override the ZED eyes' vertical FOV (default 44.47, the rectified underwater image) |
| `--zed-debug` | print the auto exposure's scene mean and gain every 2 s |

Example: `godot --path godot -- --view=chase --debug-pose`

On weak GPUs, `godot --path godot --rendering-method gl_compatibility` also works. It runs
the `low` quality preset.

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
- **Water surface**: a plane at y = 0 with `shaders/water_surface.gdshader` (see below).
- **Sub** (`scripts/sub.gd`): the team's CAD, `assets/sub/sub.glb` (160k triangles, made
  from `assets/sub.usd` by `assets/convert_sub.py`; the main tube is clear acrylic). Its
  origin is the CoM, which is an estimate (`COM_IN_CAD` in `assets/build_sub.py`). The glb
  is read from disk at runtime, so it works without an editor import; if it's missing or a
  git-lfs pointer (`git lfs pull`), a yellow box with a red front marker stands in. The sub
  is on visual layer 20, which the ZED eye cameras don't render: the real camera looks out
  through a flat port and never sees the sub.
- **Props and scenarios** (`props/`, `scripts/prop.gd`, `scripts/scenario.gd`): see
  [Props and scenarios](#props-and-scenarios).
- **Underwater look** (`scripts/underwater_env.gd`, `shaders/`): see below.
- **ZED X Mini stereo**: two `Camera3D`s, each rendering into its own `SubViewport` under
  the sub. They are mounted at body FLU (0.2, 0, 0.05), 0.05 m apart. `scripts/zed_camera.gd`
  sets their FOV and runs the camera model on them (see below). Eye resolution defaults to 640x360. You can raise it to 1280x720 with
  `--eye-res=1280x720` or the `eye_resolution` default in `scripts/sub.gd`. In the ZED view, the main window shows the
  left eye's processed image, so the scene isn't rendered a third time.

## Props and scenarios

`--scenario=NAME` loads `scenarios/NAME.json` (scenario v0, see `docs/handoff/PROTOCOLS.md`),
places its props and starts the sub at its spawn until the server sends a pose. The same
files drive collisions in `server.py --scenario NAME`.

| scenario | what |
| --- | --- |
| `gate_task` | the gate 8 m ahead of the spawn, top bar 0.3 m down, for auto_dev's `gate_task.py` (dives to 1.5 m, turns until it sees the gate, drives through) |
| `course_a` | the whole 2026 course laid out like course A on the handbook's Woollett map: gate, path, slalom, path, bins, torpedo board, octagon with the resupply table. The map is not to scale, so the positions are approximate |
| `dev/<type>` | one prop (every variant side by side), for looking at it |

The 2026 RoboSub props are built in code at real size from the 2026 Team Handbook and
RoboNation's dimensioned task drawings (RoboSub Data Sharing), with the official print
artwork. Each script's header lists its sources, origin, variants and the assumptions where
a drawing was ambiguous.

| type | task | variants |
| --- | --- | --- |
| `gate` | 1, Begin Assessment | `survey_left` (default), `survey_right`: which half has which sign |
| `slalom` | 2, Avoid Debris | `""` one set, `full` all three sets |
| `bins` | 3, Recon (pipeline, 4 bins, lights) | `""` lights on, `lights_off` |
| `torpedo_board` | 4, Deploy | `ver1`, `ver2` (the two official prints) |
| `octagon` | 5, Restore (floating octagon, hanging images, pinger) | image order: `repeat`, `paired`, `single`, `order_<8 letters>` |
| `resupply_table` | 5, Restore (table, items, baskets) | item layout: `""` from the drawing, `photo` |
| `path_marker` | path | `straight`, `left_45`, `right_45`, `bend_<deg>` |

`scenarios/props.json` is the catalog: each type's scene, origin, collision boxes, class
names and variants. A type that isn't in the catalog falls back to `res://props/<type>.tscn`.

**Prop frame:** Godot local axes with the front facing +Z, which is world -x. So a yaw-0
prop further along +x shows its front to a sub at the origin looking down +x.

**Making a prop:** `extends "res://scripts/prop.gd"` and build it in `_build()` with
`add_pipe()` (schedule 40 outside diameters are in `PVC_OD`; nominal size isn't the
diameter), `add_box()`, `add_print()`, and `mat()` / `tex_mat()` materials, which light it
like the pool (caustics, light fading with depth). Add a `.tscn` that only sets the script.

**Labels** (for synthetic data): every prop registers its labelled parts with
`add_label(class, box)`, using the class names from auto_dev's
`wauv_perception/config/perception.yaml` (`gate`, `role_sign-compass`,
`torpedo_hole-fire`, `bin-blood_drop`, `table_item-pill`, `basket-warning`, ...). Parts
perception has no class for use their own names (`slalom_pipe_red`, `pipeline`,
`path_marker`, `octagon`, `pinger`). `Scenario.get_labels()` returns every one as
`{class, id, prop, transform, size}`: an oriented box in Godot world space, `transform`
being its centre and axes. Every mesh of a labelled part carries meta `wauv_label_id` (the
`id`) for a segmentation pass.

**Look at a prop without the physics server:**
`tools/godot_shot.sh /tmp/out.png "X Y Z YAW [--pitch DEG]" --scenario=dev/gate` writes the
ZED eyes from that sub pose (world frame). `tools/send_pose.py` streams a pose if you'd
rather fly around in the editor.

## Underwater look

Tuned side by side against ZED X Mini frames (SN59343135) from the team's indoor pool.
Get comparable real frames with `tools/zed_reference.py`, which pulls frames out of an SVO2
recording and puts them through the same camera model as the Godot eyes.

One water model is shared by all the shaders through global shader parameters (declared in
`project.godot` under `[shader_globals]`, set per preset by `underwater_env.gd`, the model
in `shaders/water.gdshaderinc`):

- **Water between the camera and the scene** (`water_volume.gdshader`): a full-screen quad
  reads the depth buffer and applies Beer-Lambert per colour channel plus scattered light
  (the "veil") over only the part of each view ray that is under water. Red goes first.
  There's also a slight blur with distance (`haze_blur`). Godot's own fog is off, so nothing
  above the water is fogged.
- **Surface from below** (`water_surface.gdshader`): procedural ripples; Snell's window
  (about 97° wide) shows the ceiling lamps or the sky, refracted; outside it total internal
  reflection mirrors the pool (screen space on `high`, a flat water colour on `low`). From
  above it is a Fresnel reflection of the sky over the water.
- **Pool tiles** (`pool_tile.gdshader`, put on the pool through the material hooks in
  `pool.gd`): sunlight is dimmed per channel along its refracted path down from the surface
  and broken up by animated caustics that soften with depth; diffuse light from above fades
  with depth too. Optional mosaic grout lines in world space.

| global | meaning | `home` | `woollett` |
| --- | --- | --- | --- |
| `water_extinction` | beam attenuation per metre, RGB | 0.75, 0.16, 0.12 | 0.42, 0.06, 0.045 |
| `water_veil` | colour of an infinitely long water path | 0, 0.33, 0.62 | 0, 0.36, 0.55 |
| `water_kd` | attenuation of light coming down, per metre | 0.22, 0.06, 0.03 | 0.36, 0.045, 0.03 |
| `water_ambient` | diffuse light just under the surface | 1, 1, 1 | 0.75, 0.85, 1 |
| `water_sky` | ceiling / sky brightness through Snell's window | 1.6 | 1.4, 2.0, 3.0 |
| `water_ceiling` | ceiling height (0 = open sky) | 8 m | 0 |
| `sun_dir_water` | towards the light, refracted into the water | 78° elevation | 55° elevation |
| `caustic_strength` / `_scale` / `_blur` | share of sunlight in the lines, cells per metre, line spread per metre | 0.3 / 1.6 / 0.16 | 0.55 / 3.0 / 0.02 |

Presets (`--env=`):

- **`home`** (default): indoor pool with overhead lamps, matched to the real frames. Light
  comes from almost straight up, caustics are faint and soft, 5 cm mosaic tiles, a white
  ceiling with lamp panels through Snell's window. The camera keeps the water's cyan cast,
  like the real one.
- **`woollett`**: the outdoor RoboSub pool. Sun at 55°, sharp caustics, blue sky, clearer
  water. Not checked against footage.

The preset's `tile_tint` replaces `pool.gd`'s `tile_tint` on the shader material, because it
was picked together with the water colour.

## ZED camera model

`scripts/zed_camera.gd` turns each eye's raw render into the image the ZED SDK would hand to
perception. Read `zed.left_image` / `zed.right_image` (8-bit sRGB SubViewports), not the raw
eye viewports. `main.gd` passes them to the HUD and to the ROS bridge.

- **FOV**: an ideal pinhole with the FOV of the rectified underwater image: 72.0° x 44.47°
  (f = 1321.4 px at 1920x1080, 880.9 px at 1280x720). The 2.2 mm lens sees about 105° across
  in air, but the flat port narrows it in water. The number comes from the factory
  calibration plus Snell at the port, the same model as krill's camera profile
  (`tools/zed_reference.py` prints it). Use `zed.focal_px()` for intrinsics.
- **No lens distortion** and no rolling shutter: the stream contract says rectified, and the
  ZED X Mini has a global shutter.
- **Sensor pass** (`shaders/zed_sensor.gdshader`), in order:
  - motion smear during the exposure, from the camera's angular velocity;
  - auto exposure: a 1x1 HDR viewport (`zed_meter.gdshader`) keeps a moving average of the
    log mean colour, and the gain is split into exposure time (up to `exposure_max_ms`)
    and then analog gain, so dark scenes get longer smear first and more noise after;
  - white balance gains plus optional grey-world AWB (off: the real camera keeps the cast);
  - vignetting, cos^2 of the angle off axis;
  - shot and read noise, which grow with gain. Real SDK frames are denoised and
    compressed to under 1/255 of pixel noise, so the defaults are low;
  - a slight blur (`softness`), then the sRGB curve. The output viewport quantises to 8 bits.

Settings are exports on the `ZedCamera` node (`ae_target`, `exposure_ref_ms`,
`exposure_max_ms`, `gain_max`, `awb_strength`, `wb_gains`, `vignette_power`,
`shot_noise`, `read_noise`, `manual_gain`).

## Quality presets

| | `high` | `low` |
| --- | --- | --- |
| eye render | linear HDR (`use_hdr_2d`), MSAA 2x | 8-bit, no MSAA |
| exposure | auto exposure | fixed (`manual_gain`) |
| motion smear | yes | no |
| sun shadows | yes | no |
| caustics | two layers | one layer |
| surface | 7 ripple waves, screen-space reflections | 3 waves, flat reflection |
| distance blur | yes | no |

`low` runs on `--rendering-method gl_compatibility` and is forced there.

Measured on an M1 Max with both eyes at 1280x720 (`--eye-res=1280x720 --disable-vsync`,
the sub turning): `high` 233 FPS, `low` 306 FPS, `gl_compatibility` 405 FPS. An M1 has a
quarter of the GPU cores, so `high` should still be well above 30 FPS there.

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
- The ZED images have no lens distortion on purpose: they are rectified, like the SDK's.
