"""Turns the renderer's exact depth into what a stereo depth camera would give.

Godot's depth is right to the millimetre at every pixel, which no stereo camera's is. DepthCamera
adds what the robot's has, so code that reads depth meets the same trouble in the sim:

  range      nothing nearer than min_range_m (-inf) or farther than max_range_m (+inf)
  noise      error that grows with the square of the range, as a disparity error does, part of it
             per pixel and part in slow blotches that drift from frame to frame
  edges      depth edges that sit a pixel or two off the image's and shimmer, with a band of no
             depth (nan) on the far side of each
  occlusion  what the right eye can't see, left of anything near and at the frame's left edge:
             some of it has no depth and the rest is noisier
  holes      blobs of no depth, a few everywhere and most of the picture past holes_from_m, where
             the water hides what there is to match

Invalid pixels are the camera's: nan for no depth, +inf for too far (and where nothing was drawn),
-inf for too close. Sizes in pixels are the real sensor's, 1920 across, and scale to the stream.

The defaults are measured on the robot's camera in the pool: 0.04-0.08 px of fine disparity noise,
5-10 % of pixels without depth from 2 to 8 m rising to a third at 10 m, and a 3-6 px gap at depth
edges. They are in config/depth_camera.json, which is the place to change them.
"""
import dataclasses
import json
import os

import cv2
import numpy as np

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG = os.path.join(REPO, "config", "depth_camera.json")
SENSOR_WIDTH = 1920
# Bicubic interpolation between grid points lowers a white field's standard deviation to this.
CUBIC_STD = 0.858


@dataclasses.dataclass(frozen=True)
class Settings:
    baseline_m: float = 0.0499
    min_range_m: float = 0.3
    max_range_m: float = 10.0
    # Standard deviation of the depth error at 1 m. It grows with range squared: 0.0015 is
    # 4 cm at 5 m and 15 cm at 10 m.
    noise_m_at_1m: float = 0.0015
    # The share of that which changes from pixel to pixel. The rest is in blotches of
    # noise_blob_px that keep noise_hold of themselves from one frame to the next.
    noise_fine: float = 0.4
    noise_blob_px: float = 60.0
    noise_hold: float = 0.8
    # A depth step is where disparity changes by this ratio between neighbours. Its far side
    # has no depth for edge_gap_px, and the edge wanders up to about edge_jitter_px.
    step_ratio: float = 1.3
    edge_gap_px: float = 4.0
    edge_jitter_px: float = 2.0
    # Of what the right eye can't see, this share has no depth. The rest has occlusion_noise
    # times the noise.
    occlusion_holes: float = 0.5
    occlusion_noise: float = 3.0
    # The share of pixels with no depth at any range, in blobs of hole_px, growing from
    # holes_from_m to everything at holes_full_m. Blobs keep hole_hold from frame to frame.
    holes: float = 0.04
    holes_from_m: float = 8.0
    holes_full_m: float = 12.0
    hole_px: float = 50.0
    hole_hold: float = 0.9
    seed: int = 0

    def __post_init__(self):
        for name in ("noise_fine", "noise_hold", "occlusion_holes", "holes", "hole_hold"):
            if not 0.0 <= getattr(self, name) <= 1.0:
                raise ValueError(f"{name} is a share, 0 to 1, not {getattr(self, name)}")
        if not 0.0 <= self.min_range_m < self.max_range_m:
            raise ValueError("min_range_m must be under max_range_m")


def load_settings(path=CONFIG, overrides=()):
    """Settings from a JSON file of them (missing file: the defaults), then KEY=VALUE overrides."""
    values = {}
    if path and os.path.exists(path):
        with open(path) as fh:
            values = json.load(fh)
    for item in overrides:
        key, _, value = item.partition("=")
        values[key.strip()] = value.strip()
    fields = {f.name: f.type for f in dataclasses.fields(Settings)}
    unknown = sorted(set(values) - set(fields))
    if unknown:
        raise ValueError(f"no depth camera setting called {', '.join(unknown)}; there are: {', '.join(fields)}")
    return Settings(**{k: fields[k](v) for k, v in values.items()})


class Field:
    """Smooth noise over the image, standard normal at every pixel, that keeps `hold` of itself
    from one frame to the next."""

    def __init__(self, rng, cell_px, hold):
        self.rng, self.cell, self.hold, self.grid = rng, max(float(cell_px), 1.0), hold, None

    def __call__(self, width, height):
        shape = (int(np.ceil(height / self.cell)) + 3, int(np.ceil(width / self.cell)) + 3)
        fresh = self.rng.standard_normal(shape, dtype=np.float32)
        if self.grid is None or self.grid.shape != shape:
            self.grid = fresh
        else:
            self.grid = self.hold * self.grid + np.float32(np.sqrt(1.0 - self.hold ** 2)) * fresh
        size = (int(np.ceil(shape[1] * self.cell)), int(np.ceil(shape[0] * self.cell)))
        full = cv2.resize(self.grid, size, interpolation=cv2.INTER_CUBIC)
        # Away from the grid's edge, where there's nothing to interpolate towards.
        y, x = int(self.cell), int(self.cell)
        return full[y:y + height, x:x + width] * np.float32(1.0 / CUBIC_STD)


class DepthCamera:
    """camera(depth, fx) -> depth. Keeps the noise's state, so use one per camera and call it on
    every frame in order."""

    def __init__(self, settings=None):
        self.s = s = settings or Settings()
        self.rng = np.random.default_rng(s.seed)
        self._fields, self._grid = None, None

    def _setup(self, width):
        s, scale = self.s, width / SENSOR_WIDTH
        self._scale = scale
        self._fields = {
            "blotch": Field(self.rng, s.noise_blob_px * scale, s.noise_hold),
            "hole": Field(self.rng, s.hole_px * scale, s.hole_hold),
            # The edge moves in stretches a few gaps long, and anew every few frames.
            "dx": Field(self.rng, 6 * max(s.edge_gap_px, 1.0) * scale, 0.5),
            "dy": Field(self.rng, 6 * max(s.edge_gap_px, 1.0) * scale, 0.5),
        }

    def __call__(self, depth, fx):
        """depth: metres along the optical axis, HxW, +inf (or anything not finite and positive)
        where nothing was drawn. fx: the image's focal length in its own pixels."""
        s = self.s
        z = np.asarray(depth, np.float32)
        h, w = z.shape
        if self._fields is None or self._grid is None or self._grid[0].shape != (h, w):
            self._setup(w)
            self._grid = np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32))
        scale, f = self._scale, self._fields
        drawn = np.isfinite(z) & (z > 0)
        inverse = np.zeros((h, w), np.float32)
        np.divide(1.0, z, out=inverse, where=drawn)

        # Edges off the image's: sample the depth a little to the side.
        jitter = np.float32(0.5 * s.edge_jitter_px * scale)
        if jitter > 0:
            inverse = cv2.remap(inverse, self._grid[0] + jitter * f["dx"](w, h),
                                self._grid[1] + jitter * f["dy"](w, h),
                                cv2.INTER_NEAREST, borderMode=cv2.BORDER_REPLICATE)
            drawn = inverse > 0

        fb = np.float32(fx * s.baseline_m)
        disparity = fb * inverse

        # The right eye sees a left pixel at column x - disparity. It can't where that's off its
        # image, or where something further right in the row lands at or before the same column.
        landing = self._grid[0] - disparity
        behind = np.minimum.accumulate(landing[:, ::-1], axis=1)[:, ::-1]
        hidden = landing < 0
        hidden[:, :-1] |= behind[:, 1:] <= landing[:, :-1]

        # The far side of each depth step, edge_gap_px wide.
        edge = np.zeros((h, w), bool)
        if s.edge_gap_px > 0:
            gap = max(int(round(s.edge_gap_px * scale)), 1)
            box = np.ones((2 * gap + 1, 2 * gap + 1), np.uint8)
            near, far = cv2.dilate(disparity, box), cv2.erode(disparity, box)
            step = (near > s.step_ratio * far) & (near - far > 2.0 * scale)
            edge = step & (disparity - far < near - disparity)

        noise = np.float32(1.0 - s.noise_fine) * f["blotch"](w, h)
        if s.noise_fine > 0:
            noise = noise + np.float32(s.noise_fine) * self.rng.standard_normal((h, w), dtype=np.float32)
        # Unit variance again after mixing the two.
        noise *= np.float32(s.noise_m_at_1m / np.hypot(s.noise_fine, 1.0 - s.noise_fine))
        noise[hidden] *= np.float32(s.occlusion_noise)
        # An error in inverse depth is one in disparity: in metres it grows with range squared.
        noisy = inverse + noise

        # The hole field is normal; this makes it even over 0..1, so a share is a threshold.
        even = 1.0 / (1.0 + np.exp(np.float32(-1.702) * f["hole"](w, h)))
        with np.errstate(divide="ignore"):
            true = np.where(drawn, 1.0 / np.maximum(inverse, 1e-9), np.inf)
        far_share = np.clip((true - s.holes_from_m) / max(s.holes_full_m - s.holes_from_m, 1e-6), 0.0, 1.0)
        share = s.holes + (1.0 - s.holes) * far_share
        share[hidden] = np.maximum(share[hidden], s.occlusion_holes)
        hole = even < share

        out = np.full((h, w), np.inf, np.float32)
        ok = drawn & (noisy > 1.0 / s.max_range_m)
        np.divide(1.0, noisy, out=out, where=ok)
        out[ok & (hole | edge)] = np.nan
        out[drawn & (true < s.min_range_m)] = -np.inf
        return out
