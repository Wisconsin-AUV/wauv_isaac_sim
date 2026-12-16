import math

import numpy as np

from wauv_sim_ros.zed_odometry import (ZED_MOUNT, ZedOdometry, matrix_to_quat, quat_to_matrix,
                                       rot_z, rotation_vector, small_rotation)


def yaw_quat(yaw):
    return (math.cos(yaw / 2), 0.0, 0.0, math.sin(yaw / 2))


def test_quat_round_trip():
    rng = np.random.default_rng(1)
    for _ in range(50):
        q = rng.normal(size=4)
        q /= np.linalg.norm(q)
        q = q if q[0] >= 0 else -q
        assert np.allclose(matrix_to_quat(quat_to_matrix(*q)), q, atol=1e-9)


def test_rotation_vector_round_trip():
    v = np.array([0.1, -0.3, 0.2])
    assert np.allclose(rotation_vector(small_rotation(*v)), v)


def test_first_pose_is_origin_even_when_yawed_and_offset():
    odo = ZedOdometry()
    p, q, _, _ = odo.update(0.0, (3.0, -2.0, -1.0), yaw_quat(1.2))
    assert np.allclose(p, 0.0)
    assert np.allclose(q, (1, 0, 0, 0))


def test_forward_motion_is_x_in_the_start_heading():
    # sub starts facing world +y; driving 1 m along world +y is +x for the ZED
    odo = ZedOdometry()
    odo.update(0.0, (0.0, 0.0, -1.0), yaw_quat(math.pi / 2))
    p, _, v, _ = odo.update(1.0, (0.0, 1.0, -1.0), yaw_quat(math.pi / 2), smoothing=0.0)
    assert np.allclose(p, (1.0, 0.0, 0.0), atol=1e-9)
    assert np.allclose(v, (1.0, 0.0, 0.0), atol=1e-9)


def test_turning_in_place_moves_the_camera_around_the_com():
    # the ZED is 0.2 m ahead of the CoM, so a 90 deg left turn swings it forward-left
    odo = ZedOdometry()
    odo.update(0.0, (0.0, 0.0, 0.0), yaw_quat(0.0))
    p, q, _, w = odo.update(1.0, (0.0, 0.0, 0.0), yaw_quat(math.pi / 2), smoothing=0.0)
    mx = ZED_MOUNT[0]
    assert np.allclose(p, (-mx, mx, 0.0), atol=1e-9)
    assert np.allclose(q, yaw_quat(math.pi / 2), atol=1e-9)
    assert np.allclose(w, (0.0, 0.0, math.pi / 2), atol=1e-9)


def test_start_tilt_is_kept():
    # pitched 10 deg nose down at start: the ZED's IMU makes that absolute, not zero
    pitch = math.radians(10)
    q0 = (math.cos(pitch / 2), 0.0, math.sin(pitch / 2), 0.0)
    _, q, _, _ = ZedOdometry().update(0.0, (0, 0, 0), q0)
    assert np.allclose(q, q0, atol=1e-9)


def test_yaw_drift_rotates_heading_and_position():
    odo = ZedOdometry()
    odo.update(0.0, (0.0, 0.0, 0.0), yaw_quat(0.0))
    p, q, _, _ = odo.update(10.0, (5.0, 0.0, 0.0), yaw_quat(0.0), yaw_drift=0.01)
    assert np.allclose(quat_to_matrix(*q), rot_z(0.1), atol=1e-9)
    assert np.allclose(p, rot_z(0.1) @ np.array([5.0, 0.0, 0.0]), atol=1e-9)


def test_reset_takes_a_new_origin():
    odo = ZedOdometry()
    odo.update(0.0, (0.0, 0.0, 0.0), yaw_quat(0.0))
    odo.reset()
    p, _, _, _ = odo.update(0.0, (4.0, 4.0, 0.0), yaw_quat(0.5))
    assert np.allclose(p, 0.0)
