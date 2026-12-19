"""The depth stream's stereo camera model and the relay that applies it. No Godot needed."""
import json
import time

import numpy as np
import pytest

from wauv_sim import depth_relay
from wauv_sim.depth_camera import CONFIG, DepthCamera, Settings, load_settings

from godot_bridge_client import BridgeClient, StreamId  # noqa: I001  (depth_relay puts the submodule on the path)
from godot_bridge_client.fake_server import FakeServer

W, H = 640, 360
FX = 443.0
# Only the fault a test is about.
CLEAN = dict(noise_m_at_1m=0.0, edge_gap_px=0.0, edge_jitter_px=0.0, occlusion_holes=0.0, holes=0.0,
             holes_from_m=100.0, holes_full_m=200.0)


def wall(z, box=None, box_z=None):
    depth = np.full((H, W), z, np.float32)
    if box:
        depth[box] = box_z
    return depth


def test_the_config_file_is_the_defaults():
    with open(CONFIG) as fh:
        assert set(json.load(fh)) == {f for f in Settings.__dataclass_fields__}
    assert load_settings() == Settings()


def test_settings_overrides_and_mistakes():
    assert load_settings(overrides=["max_range_m=6", "seed=3"]) == Settings(max_range_m=6.0, seed=3)
    with pytest.raises(ValueError, match="no depth camera setting called max_range"):
        load_settings(overrides=["max_range=6"])
    with pytest.raises(ValueError, match="holes is a share"):
        load_settings(overrides=["holes=7"])


def test_with_every_fault_off_only_the_range_limits_are_left():
    depth = wall(4.0)
    depth[:100] = np.inf                # nothing drawn
    depth[100:150] = 12.0               # past max_range_m
    depth[300:] = 0.2                   # nearer than min_range_m
    out = DepthCamera(Settings(**CLEAN))(depth, FX)
    assert np.isposinf(out[:150]).all()
    assert np.isneginf(out[300:]).all()
    # What's left of the wall, apart from the strip the right eye can't see, which is only noisier.
    np.testing.assert_allclose(out[150:300], 4.0, rtol=1e-5)


def test_noise_grows_with_range_squared():
    s = Settings(**{**CLEAN, "noise_m_at_1m": 0.002, "max_range_m": 30.0})
    for z in (2.0, 4.0, 8.0):
        cam = DepthCamera(s)
        out = np.stack([cam(wall(z), FX) for _ in range(8)])[:, :, 40:]
        assert np.isfinite(out).all()
        assert abs(out.mean() - z) < 0.01 * z
        assert out.std() == pytest.approx(0.002 * z * z, rel=0.15)


def test_the_same_seed_gives_the_same_depth_and_frames_differ():
    depth = wall(5.0, (slice(100, 250), slice(300, 400)), 1.5)
    a, b, c = DepthCamera(Settings(seed=1)), DepthCamera(Settings(seed=1)), DepthCamera(Settings(seed=2))
    first = a(depth, FX)
    np.testing.assert_array_equal(first, b(depth, FX))
    assert not np.array_equal(first, c(depth, FX), equal_nan=True)
    assert not np.array_equal(first, a(depth, FX), equal_nan=True)


def test_the_gap_is_on_the_far_side_of_a_step():
    box = (slice(100, 250), slice(300, 400))
    out = DepthCamera(Settings(**{**CLEAN, "edge_gap_px": 6.0}))(wall(5.0, box, 1.5), FX)
    gap = np.isnan(out)
    # 6 px of the sensor's 1920 is 2 here: a ring that wide around the box, none of it on the box.
    assert not gap[box].any()
    assert gap[98:100, 300:400].all() and gap[250:252, 300:400].all() and gap[100:250, 400:402].all()
    assert not gap[:95].any() and not gap[256:].any() and not gap[:, 406:].any()
    np.testing.assert_allclose(out[box], 1.5, rtol=1e-5)


def test_what_the_right_eye_cannot_see_loses_depth():
    box = (slice(100, 250), slice(300, 400))
    s = Settings(**{**CLEAN, "occlusion_holes": 1.0})
    out = DepthCamera(s)(wall(5.0, box, 1.5), FX)
    # The box's disparity is 14.7 px and the wall's 4.4: ten columns of wall left of the box
    # are behind it for the right eye, and so are the first four of the frame.
    assert np.isnan(out[100:250, 291:300]).all()
    assert np.isfinite(out[100:250, 300:]).all() and np.isfinite(out[100:250, 5:289]).all()
    assert np.isnan(out[:, :4]).all()
    assert np.isfinite(out[:95, 5:]).all()


def test_holes_grow_with_range():
    s = Settings(**{**CLEAN, "holes": 0.05, "holes_from_m": 6.0, "holes_full_m": 10.0, "max_range_m": 20.0})
    share = {}
    for z in (3.0, 8.0, 11.0):
        cam = DepthCamera(s)
        share[z] = np.mean([np.isnan(cam(wall(z), FX)[:, 40:]).mean() for _ in range(6)])
    assert 0.01 < share[3.0] < 0.12
    assert 0.3 < share[8.0] < 0.75
    assert share[11.0] == 1.0


def test_the_defaults_leave_most_of_a_near_scene_and_are_quick():
    depth = wall(5.0, (slice(100, 250), slice(300, 400)), 1.5)
    cam = DepthCamera()
    cam(depth, FX)
    t0 = time.perf_counter()
    out = [cam(depth, FX) for _ in range(10)][-1]
    assert (time.perf_counter() - t0) / 10 < 0.03
    assert out.dtype == np.float32 and out.shape == (H, W)
    assert np.isfinite(out).mean() > 0.9
    ok = np.isfinite(out)
    assert np.median(np.abs(out - depth)[ok]) < 0.05


# ---------------------------------------------------------------- relay

def read(client, seconds):
    sets, t0 = [], time.monotonic()
    while time.monotonic() - t0 < seconds:
        fs = client.get(timeout=1.0)
        if fs is not None:
            sets.append(fs)
    return sets


def test_relay_passes_the_images_on_and_replaces_the_depth():
    process = depth_relay.Camera(Settings(**{**CLEAN, "noise_m_at_1m": 0.002}))
    with FakeServer(port=0, width=W, height=H, rate_hz=30, plane_depth_m=4.0) as source, \
            depth_relay.Relay(("127.0.0.1", source.port), process, "127.0.0.1", 0) as relay:
        time.sleep(0.3)
        assert source.client_count == 0             # nobody reading: Godot isn't asked for frames
        with BridgeClient("127.0.0.1", relay.port) as client:
            sets = read(client, 1.5)
            assert source.client_count == 1
        assert len(sets) > 20
        fs = sets[-1]
        # The fake server writes each frame's seq into its first pixels.
        assert int(np.frombuffer(fs.left[0, :4, 0].tobytes(), np.uint32)[0]) == fs.seq
        assert fs.k == pytest.approx(source.k.as_tuple())
        assert fs[StreamId.LEFT_DEPTH].header.sim_time == fs[StreamId.LEFT_RGB].header.sim_time
        depth = fs.depth[:, 40:]
        assert depth.shape == (H, W - 40) and np.isfinite(depth).all()
        assert abs(float(depth.mean()) - 4.0) < 0.02 and 0.01 < float(depth.std()) < 0.06
        time.sleep(0.6)
        assert source.client_count == 0


def test_relay_passes_images_on_when_godot_has_no_depth():
    class NoDepth(FakeServer):
        def make_set(self, seq, sim_time):
            return super().make_set(seq, sim_time)[:4]

    with NoDepth(port=0, width=W, height=H, rate_hz=30) as source, \
            depth_relay.Relay(("127.0.0.1", source.port), depth_relay.Camera(Settings()), "127.0.0.1", 0) as relay, \
            BridgeClient("127.0.0.1", relay.port, streams=(StreamId.LEFT_RGB, StreamId.RIGHT_RGB)) as client:
        sets = read(client, 4.0)
        assert len(sets) > 10 and StreamId.LEFT_DEPTH not in sets[-1]
