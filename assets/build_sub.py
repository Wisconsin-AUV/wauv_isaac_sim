#!/usr/bin/env python3
"Builds auv.usda. FLU frame, origin = CoM, meters. Rerun when CAD changes."
import os
from pxr import Gf, Sdf, Usd, UsdGeom, UsdPhysics

HERE = os.path.dirname(os.path.abspath(__file__))
CAD_FILE = "sub.usd"
ZED_USD = "../extern/zed-isaac-sim/exts/sl.sensor.camera/data/usd/ZED_XM.usdc"

# TODO mechanical
MASS = 11.5
INERTIA = (0.16, 0.16, 0.16)
# ESTIMATE, not measured. Uniform-density volume centroid of every visible solid in
# sub.usd (`convert_sub.py --estimate-com`), raw CAD units. x = 0 by symmetry. The CAD has
# no battery in the battery tube: a 1-1.5 kg pack there would move the real CoM about
# 1-2 cm aft (+y CAD) and 1-1.5 cm down. Replace with a measured CoM (hang test).
COM_IN_CAD = (0.0, -0.0205, 0.036)
CAD_SCALE = 1.0  # sub.usd is metres (metersPerUnit 1; a T200 is 0.113 m long in it)
# sub.usd is Z up with forward = -Y (the ZED X Mini's front plate and the flat acrylic
# end cap face -Y) and left = +X, so +90 deg about z turns it into FLU.
CAD_ROT_Z = 90.0  # deg
HULL_BOX = (0.457, 0.575, 0.254)
HULL_CENTER = (0.0, 0.0, 0.0)
ZED_POS, ZED_RPY = (0.20, 0.0, 0.05), (0.0, 0.0, 0.0)  # deg
IMU_POS = (0.0, 0.0, 0.03)  # pixhawk
DEPTH_POS = (-0.15, 0.0, -0.05)  # bar30 port


def rpy_quat(r, p, y):
    return (Gf.Rotation((1, 0, 0), r) * Gf.Rotation((0, 1, 0), p) * Gf.Rotation((0, 0, 1), y)).GetQuat()


def xform(path, pos, rot=Gf.Quatd(1)):
    x = UsdGeom.Xform.Define(stage, path)
    x.AddTranslateOp().Set(Gf.Vec3d(*pos))
    x.AddOrientOp(UsdGeom.XformOp.PrecisionDouble).Set(Gf.Quatd(rot))
    return x.GetPrim()


stage = Usd.Stage.CreateNew(os.path.join(HERE, "auv.usda"))
UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.z)
UsdGeom.SetStageMetersPerUnit(stage, 1.0)

# rigid body, gravity/damping handled by run_sub.py
auv = UsdGeom.Xform.Define(stage, "/AUV").GetPrim()
stage.SetDefaultPrim(auv)
UsdPhysics.RigidBodyAPI.Apply(auv)
m = UsdPhysics.MassAPI.Apply(auv)
m.CreateMassAttr(MASS)
m.CreateDiagonalInertiaAttr(Gf.Vec3f(*INERTIA))
m.CreateCenterOfMassAttr(Gf.Vec3f(0))
auv.AddAppliedSchema("PhysxRigidBodyAPI")
auv.CreateAttribute("physxRigidBody:disableGravity", Sdf.ValueTypeNames.Bool).Set(True)
auv.CreateAttribute("physxRigidBody:linearDamping", Sdf.ValueTypeNames.Float).Set(0.0)
auv.CreateAttribute("physxRigidBody:angularDamping", Sdf.ValueTypeNames.Float).Set(0.0)

# visual
vis = UsdGeom.Xform.Define(stage, "/AUV/visual")
vis.AddRotateZOp().Set(CAD_ROT_Z)  # ops apply last-first: p_body = Rz (s (p_cad - com))
vis.AddScaleOp().Set(Gf.Vec3f(CAD_SCALE))
vis.AddTranslateOp().Set(-Gf.Vec3d(*COM_IN_CAD))
if os.path.isfile(os.path.join(HERE, CAD_FILE)):
    stage.DefinePrim("/AUV/visual/cad").GetReferences().AddReference(CAD_FILE)

# collision box
box = UsdGeom.Cube.Define(stage, "/AUV/collision")
box.CreateSizeAttr(1.0)
box.AddTranslateOp().Set(Gf.Vec3d(*HULL_CENTER))
box.AddScaleOp().Set(Gf.Vec3f(*HULL_BOX))
box.CreatePurposeAttr(UsdGeom.Tokens.guide)
UsdPhysics.CollisionAPI.Apply(box.GetPrim())

# zed x mini
xform("/AUV/zed", ZED_POS, rpy_quat(*ZED_RPY))
stage.DefinePrim("/AUV/zed/ZED_XM").GetReferences().AddReference(ZED_USD)

# pixhawk imu -> ardusub sitl
imu = xform("/AUV/imu", IMU_POS)
imu.SetTypeName("IsaacImuSensor")
imu.CreateAttribute("enabled", Sdf.ValueTypeNames.Bool).Set(True)
imu.CreateAttribute("sensorPeriod", Sdf.ValueTypeNames.Float).Set(-1.0)

# bar30 pose, run_sub.py sends its depth to ardusub
xform("/AUV/depth", DEPTH_POS)

stage.GetRootLayer().Save()
print("wrote auv.usda")
