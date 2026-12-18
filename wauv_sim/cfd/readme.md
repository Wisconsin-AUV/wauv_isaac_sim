# CFD damping

OpenFOAM tow-tank runs that give the drag for the Fossen damping terms. Needs OpenFOAM v2606 from openfoam.com.

- One case: `cd case && ./Allrun`
- All directions: `./run_sweep.sh` writes `results/damping_U0.5.csv`
- `d2 = drag / U²` is the quadratic damping coefficient (N·s²/m²)
