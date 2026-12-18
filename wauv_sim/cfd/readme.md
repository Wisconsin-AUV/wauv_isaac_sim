# CFD damping

OpenFOAM tow-tank runs that give the drag for the Fossen damping terms. Needs OpenFOAM v2606 from openfoam.com.

- One case: `cd case && ./Allrun`
- All directions: `./run_sweep.sh` (or `U=2.0 ./run_sweep.sh`) writes `results/damping_U<U>.csv`
- `d2 = drag / U²` is the quadratic damping coefficient (N·s²/m²)

## Fossen model: every term and how we get it

M·ν̇ + C(ν)·ν + D(ν)·ν + g(η) = τ

We treat the sub as roughly symmetric, so added mass and damping get one value per direction, with no cross terms. Forward and back get separate damping values, and so do up and down.

| Term | How to measure it |
|---|---|
| Mass | Weigh the assembled sub with a scale in real life. |
| Center of gravity | CAD mass properties with real part masses. Validate in real life by balancing the sub. |
| Inertia (I_xx, I_yy, I_zz) | CAD mass properties, make sure masses are accurate to real life. |
| Buoyancy | CAD displaced volume, or weight in air minus weight underwater. |
| Center of buoyancy | CAD: the center of the displaced volume (I don't know how to do this, seems like a great mechanical project). |
| Added mass (6 values) | Capytaine on sub.stl. |
| Coriolis terms | Calculated from the mass, inertia and added mass. Nothing to measure. |
| Quadratic damping: surge, sway, heave | OpenFOAM CFD sweep, d2 = drag / U². |
| Linear damping: surge, sway | Experimental pool test. Drive straight, cut thrust, then fit how it slows with d2 fixed from CFD. |
| Linear damping: heave | Experimental pool test. Balance buoyancy then add small known weights and measure the sinking speed, then fit weight = d1·w + d2·w². |
| Yaw damping | Experimental pool test. Spin the sub, cut thrust, then fit how it slows. |
| Roll and pitch damping | Experimental pool test. Tilt the sub, let go, then fit how fast the rocking dies out (non-critical). |
| Thruster forces | Positions and directions from CAD. Thrust curves from the data sheet. |
