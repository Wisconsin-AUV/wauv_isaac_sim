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