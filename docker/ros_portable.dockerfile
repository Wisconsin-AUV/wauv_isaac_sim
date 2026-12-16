# ROS 2 Humble + MAVROS for the portable sim: no CUDA, no ZED SDK, so it builds on Apple
# Silicon. auto_dev's perception runs against the sim's frame stream here, not pyzed.
# The NVIDIA path keeps docker/ros.dockerfile.
FROM ros:humble-ros-base

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ros-humble-mavros ros-humble-mavros-extras ros-humble-vision-msgs \
        python3-pip python3-numpy python3-opencv python3-colcon-common-extensions \
    && rm -rf /var/lib/apt/lists/* \
    && /opt/ros/humble/lib/mavros/install_geographiclib_datasets.sh

# auto_dev's SimSource reads Godot's frame stream through this client. The submodule is
# the one copy of it; --no-deps keeps pip away from apt's numpy.
COPY extern/godot-sensor-bridge/python /opt/godot-sensor-bridge/python
RUN pip3 install --no-deps --no-cache-dir /opt/godot-sensor-bridge/python

# perception_node's yolo backend on CPU (about 1 GB). Humble's apt Python packages are built
# against numpy 1.x, and opencv-python 4.12+ pulls numpy 2, hence the pins. torch drags in a
# setuptools too new for Jammy's packaging module, which breaks colcon, so it goes again.
# Skip it with: docker compose build --build-arg WITH_YOLO=0 ros-portable
ARG WITH_YOLO=1
RUN if [ "$WITH_YOLO" = 1 ]; then \
        pip3 install --no-cache-dir torch torchvision --index-url https://download.pytorch.org/whl/cpu \
     && pip3 install --no-cache-dir ultralytics "numpy<2" "opencv-python<4.12" \
     && pip3 uninstall -y setuptools; \
    fi

# ros/ (wauv_sim_ros: sim odometry + /clock) is mounted at /sim_ws/src; ros/run_auto_dev.sh
# builds it next to auto_dev.
RUN echo "source /opt/ros/humble/setup.bash" >> /root/.bashrc \
 && echo '[ -f /sim_ws/install/setup.bash ] && source /sim_ws/install/setup.bash' >> /root/.bashrc \
 && echo '[ -f /workspace/install/setup.bash ] && source /workspace/install/setup.bash' >> /root/.bashrc

WORKDIR /workspace
CMD ["bash"]
