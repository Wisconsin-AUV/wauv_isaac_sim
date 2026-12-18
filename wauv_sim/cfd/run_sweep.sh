#!/bin/bash
# One run per direction at speed U, inside the toolbox: ./run_sweep.sh
# Water always flows toward +x, so the STL is rotated to point the tested
# direction upstream (-x). Results go to results/damping_U<U>.csv
cd "${0%/*}" || exit 1
U=${U:-0.5}
N=${N:-8}
K=$(awk -v U=$U 'BEGIN{printf "%.3g", 1.5*(0.01*U)^2}')
W=$(awk -v K=$K 'BEGIN{printf "%.3g", K/1e-5}')
CSV=results/damping_U$U.csv
mkdir -p runs results
echo "direction,drag_N,d2" > $CSV

run() {   # run <name> [rotation option] [rotation value]
    name=$1
    echo "[$(date +%H:%M)] $name"
    rm -rf runs/$name && cp -r case runs/$name && cd runs/$name || return
    ./Allclean > /dev/null 2>&1
    if [ -n "$2" ]; then
        surfaceTransformPoints "$2" "$3" ../../sub.stl sub_rotated.stl > log.rotate 2>&1
    else
        cp ../../sub.stl sub_rotated.stl
    fi
    sed -i -e "s/^flowVelocity .*/flowVelocity    ($U 0 0);/" \
           -e "s/^turbulentKE .*/turbulentKE     $K;/" \
           -e "s/^turbulentOmega .*/turbulentOmega  $W;/" 0.orig/include/initialConditions
    STL=$PWD/sub_rotated.stl N=$N ./Allrun > log.Allrun 2>&1
    # mean drag over the last 300 iterations
    drag=$(grep -v '^#' postProcessing/forces/0/force.dat | tail -n 300 | awk '{s+=$2; n++} END{printf "%.3f", s/n}')
    echo "$name,$drag,$(awk -v F=$drag -v U=$U 'BEGIN{printf "%.2f", F/U^2}')" >> ../../$CSV
    echo "    drag = $drag N"
    rm -rf processor*
    cd ../..
}

run surge_fwd -rollPitchYaw '(0 0 180)'
run surge_rev
run sway_pos  -rotate '((0 1 0) (-1 0 0))'
run heave_pos -rotate '((0 0 1) (-1 0 0))'
run heave_neg -rotate '((0 0 -1) (-1 0 0))'
cat $CSV
