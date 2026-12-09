import numpy as np

FLU_TO_FRD = np.diag([1.0, -1.0, -1.0])


class Imu:
    "Pixhawk IMU for ArduSub SITL JSON (FRD). Noise/redundancy is done by SITL."

    def __init__(self, path="/World/AUV/imu"):
        from isaacsim.sensors.physics import IMUSensor
        self.imu = IMUSensor(prim_path=path, name="pixhawk_imu")

    def initialize(self):
        self.imu.initialize()

    def read(self):
        f = self.imu.get_current_frame(read_gravity=True)
        gyro = FLU_TO_FRD @ np.asarray(f["ang_vel"], float)
        accel = FLU_TO_FRD @ np.asarray(f["lin_acc"], float)
        return gyro, accel


def depth_offset(stage, path="/World/AUV/depth"):
    from pxr import UsdGeom
    return np.array(UsdGeom.Xformable(stage.GetPrimAtPath(path)).GetLocalTransformation().ExtractTranslation())


def depth_down(pos_w, R_wb, offset):
    "NED down of the depth sensor = what ArduSub should get as position z."
    return -(pos_w[2] + (R_wb @ offset)[2])