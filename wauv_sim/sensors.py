import numpy as np
from isaacsim.sensors.experimental.physics import IMUSensor

FLU_TO_FRD = np.diag([1.0, -1.0, -1.0])


class Imu:
    "Pixhawk IMU (Isaac IMU prim from build_sub.py), FRD for ArduSub SITL JSON. Noise is done by SITL."

    def __init__(self, path="/World/AUV/imu"):
        self.imu = IMUSensor(path)

    def read(self):
        d = self.imu.get_data(read_gravity=True)  # specific force: +g up at rest
        return FLU_TO_FRD @ d["angular_velocity"], FLU_TO_FRD @ d["linear_acceleration"]


def depth_offset(stage, path="/World/AUV/depth"):
    from pxr import UsdGeom
    return np.array(UsdGeom.Xformable(stage.GetPrimAtPath(path)).GetLocalTransformation().ExtractTranslation())


def depth_down(pos_w, R_wb, offset):
    "NED down of the depth sensor = what ArduSub should get as position z."
    return -(pos_w[2] + (R_wb @ offset)[2])