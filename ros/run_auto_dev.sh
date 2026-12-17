#!/usr/bin/env bash
# Inside ros-portable: build wauv_sim_ros and auto_dev, then run auto_dev's sim launch (or the
# given command). From the host, with ./sim.sh running:
#   AUTO_DEV_DIR=../auto_dev-sim docker compose --profile portable run --rm ros-portable /sim_ws/src/run_auto_dev.sh
#   ... /sim_ws/src/run_auto_dev.sh ros2 launch wauv_controls sim_launch.py sim_depth:=stereo
set -eo pipefail
source /opt/ros/humble/setup.bash

# /sim_ws/src is read-only, so no --symlink-install here.
(cd /sim_ws && colcon build --packages-select wauv_sim_ros --event-handlers console_direct- >/dev/null)
source /sim_ws/install/setup.bash

# --symlink-install: auto_dev Python edits apply on the next launch
(cd /workspace && colcon build --symlink-install --event-handlers console_direct- >/dev/null)
source /workspace/install/setup.bash

if [ $# -eq 0 ]; then
    set -- ros2 launch wauv_controls sim_launch.py
fi
exec "$@"
