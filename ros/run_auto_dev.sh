#!/usr/bin/env bash
# Inside the ros-portable container: build wauv_sim_ros and the mounted auto_dev, then run
# auto_dev's sim launch (or whatever command is given). From the host, with ./sim.sh running:
#   AUTO_DEV_DIR=../auto_dev-sim docker compose --profile portable run --rm ros-portable /sim_ws/src/run_auto_dev.sh
#   ... /sim_ws/src/run_auto_dev.sh ros2 launch wauv_controls sim_launch.py sim_depth:=stereo
set -eo pipefail
source /opt/ros/humble/setup.bash

# /sim_ws/src is a read-only mount, so build this one with copies, in the container.
(cd /sim_ws && colcon build --packages-select wauv_sim_ros --event-handlers console_direct- >/dev/null)
source /sim_ws/install/setup.bash

# --symlink-install: edits to auto_dev's Python files apply on the next launch without a rebuild
(cd /workspace && colcon build --symlink-install --event-handlers console_direct- >/dev/null)
source /workspace/install/setup.bash

if [ $# -eq 0 ]; then
    set -- ros2 launch wauv_controls sim_launch.py
fi
exec "$@"
