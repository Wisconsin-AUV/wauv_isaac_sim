#!/usr/bin/env python3
"Build the auv.usda, rerun as the CAD updates"

from pxr import Gf, Sdf, Usd, UsdGeom, UsdPhysics

CAD_FILE = "sim_sub.usd"
OUT_FILE = "auv.usda"

# mechanical plz fill in
MASS = ? # [kg]
INERTIA = (Ixx, Iyy, Izz) # [kg m^2]
COM_CAD = (x, y, z)

# assume box shape for collision checking
HULL_BOX = (?, ?, ?) # [m]

# define the position and direction of thrusters
# R in 3x2, position in m, direction as unit vector
# follow ArduSub 6DOF frame thruster numbering
THRUSTERS = [
    ((x, y, z), (1, 1, 0)), # front right
    ((x, y, z), (1, -1, 0)), # front left
    ((x, y, z), (1, -1, 0)), # back right
    ((x, y, z), (1, 1, 0)), # back left
    ((x, y, z), (0, 0, 1)), # front right vertical
    ((x, y, z), (0, 0, 1)), # front left vertical
    ((x, y, z), (0, 0, 1)), # back right vertical
    ((x, y, z), (0, 0, 1)), # back left vertical
]

# sensor positions
ZED_POS, ZED_RPY = (x, y, z), (a, b, c) # m, deg
C270_POS, C270_RPY = (x, y, z), (a, b, c) # m, deg
IMU_POS = (x, y, z) # m
DEPTH_POS = (x, y, z) # m

# Logitech C270 params
C270_horiz_APRETURE =
C270_FOCAL = 


# ---------------------------------------------------------------- helpers

def add_mount(stage, path, pos, rot=Gf.Quatd(1)):
    """Empty mount point on the hull: a position and a rotation (default: none), no geometry."""
    mount = UsdGeom.Xform.Define(stage, path)
    mount.AddTranslateOp().Set(Gf.Vec3d(*pos))
    mount.AddOrientOp(UsdGeom.XformOp.PrecisionDouble).Set(rot)
    return mount


def rpy_to_quat(roll, pitch, yaw):
    """Degrees -> quaternion. Roll about x first, then pitch about y, then yaw about z."""
    r = Gf.Rotation(Gf.Vec3d(1, 0, 0), roll) * Gf.Rotation(Gf.Vec3d(0, 1, 0), pitch) \
        * Gf.Rotation(Gf.Vec3d(0, 0, 1), yaw)                # a * b = a first, then b
    return r.GetQuat()


# A USD camera looks down its -z with +y up. This turns it to look along +x with +z up.
CAMERA_TO_FLU = Gf.Matrix3d(0, -1, 0,       # rows = camera x, y, z axes in the mount frame
                            0, 0, 1,
                            -1, 0, 0).ExtractRotation().GetQuat()


# ---------------------------------------------------------------- build

stage = Usd.Stage.CreateNew(OUT_FILE)
UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.z)
UsdGeom.SetStageMetersPerUnit(stage, 1.0)

# Root = the rigid body. Its origin IS the CoM, so the physics code needs no offsets.
root = UsdGeom.Xform.Define(stage, "/AUV").GetPrim()
stage.SetDefaultPrim(root)
UsdPhysics.RigidBodyAPI.Apply(root)
mass = UsdPhysics.MassAPI.Apply(root)
mass.CreateMassAttr(MASS)
mass.CreateDiagonalInertiaAttr(Gf.Vec3f(*INERTIA))
mass.CreateCenterOfMassAttr(Gf.Vec3f(0, 0, 0))

# The physics function owns gravity and damping. (Written by name, so usd-core works too.)
root.AddAppliedSchema("PhysxRigidBodyAPI")
root.CreateAttribute("physxRigidBody:disableGravity", Sdf.ValueTypeNames.Bool).Set(True)
root.CreateAttribute("physxRigidBody:linearDamping", Sdf.ValueTypeNames.Float).Set(0.0)
root.CreateAttribute("physxRigidBody:angularDamping", Sdf.ValueTypeNames.Float).Set(0.0)

# Visual: the CAD, moved so its CoM lands on our origin. Scale/rotate here, never on /AUV.
visual = UsdGeom.Xform.Define(stage, "/AUV/visual")
visual.AddRotateZOp().Set(CAD_ROTATE_Z)
visual.AddScaleOp().Set(Gf.Vec3f(CAD_SCALE))
visual.AddTranslateOp().Set(-Gf.Vec3d(*COM_IN_CAD))
cad = stage.DefinePrim("/AUV/visual/cad")                 # own prim, so the CAD keeps its transform
cad.GetReferences().AddReference(CAD_FILE)

# Collision: one invisible box. Simple shapes are fast and PhysX needs convex on moving bodies.
box = UsdGeom.Cube.Define(stage, "/AUV/collision")
box.CreateSizeAttr(1.0)
box.AddScaleOp().Set(Gf.Vec3f(*HULL_BOX))
box.CreatePurposeAttr(UsdGeom.Tokens.guide)                 # hidden in renders
UsdPhysics.CollisionAPI.Apply(box.GetPrim())

# Thrusters: frames only. Local +x = thrust direction. run_sub.py reads THR_POS/THR_DIR from these.
UsdGeom.Scope.Define(stage, "/AUV/thrusters")
for i, (pos, direction) in enumerate(THRUSTERS, start=1):
    rot = Gf.Rotation(Gf.Vec3d(1, 0, 0), Gf.Vec3d(*direction).GetNormalized())   # turns +x onto direction
    add_mount(stage, f"/AUV/thrusters/T{i}", pos, rot.GetQuat())

# Sensors.
UsdGeom.Scope.Define(stage, "/AUV/sensors")
add_mount(stage, "/AUV/sensors/zed", ZED_POS, rpy_to_quat(*ZED_RPY))   # run_sub.py puts the ZED here
add_mount(stage, "/AUV/sensors/imu", IMU_POS, rpy_to_quat(*IMU_RPY))
add_mount(stage, "/AUV/sensors/depth", DEPTH_POS, rpy_to_quat(*DEPTH_RPY))

add_mount(stage, "/AUV/sensors/c270", C270_POS, rpy_to_quat(*C270_RPY))
cam = UsdGeom.Camera.Define(stage, "/AUV/sensors/c270/camera")
cam.AddOrientOp(UsdGeom.XformOp.PrecisionDouble).Set(CAMERA_TO_FLU)
cam.CreateFocalLengthAttr(C270_FOCAL)
cam.CreateHorizontalApertureAttr(C270_H_APERTURE)
cam.CreateVerticalApertureAttr(C270_H_APERTURE * 720 / 1280)
cam.CreateClippingRangeAttr(Gf.Vec2f(0.01, 50.0))

stage.GetRootLayer().Save()
print("wrote", OUT_FILE)

does the imu and depth sensor need rotation though?

No, you’re right, they don’t need one, so I took both out again. The output is unchanged.

Depth sensor: pressure has no direction. Only its height matters, so only its position does.
Pixhawk IMU: ArduSub’s SITL JSON interface wants accel and gyro in the vehicle body frame, not the chip’s frame, so the sim never needs the board’s rotation. On the real sub, ArduSub’s AHRS_ORIENTATION parameter handles a rotated Pixhawk. The IMU’s position does still matter, because an IMU off the CoM feels extra acceleration when the sub spins.
ZED IMU: it’s inside the ZED, so it follows the camera mount’s rotation automatically.
Now only the two cameras carry _RPY. Their lines are the same as before, and the IMU and depth lines are just:

IMU_POS = (0.0, 0.0, 0.03)                  # Pixhawk. Board rotation is AHRS_ORIENTATION in ArduSub
DEPTH_POS = (-0.20, 0.0, 0.0)               # pressure sensor port. Pressure has no direction
...
add_mount(stage, "/AUV/sensors/imu", IMU_POS)
add_mount(stage, "/AUV/sensors/depth", DEPTH_POS)