# ROS 2 Humble + MAVROS for the portable sim. No CUDA or ZED SDK, so it builds on Apple
# Silicon. auto_dev's perception reads the sim's frame stream instead of pyzed.
FROM ros:humble-ros-base

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ros-humble-mavros ros-humble-mavros-extras ros-humble-vision-msgs \
        python3-pip python3-numpy python3-opencv python3-colcon-common-extensions \
    && rm -rf /var/lib/apt/lists/* \
    && /opt/ros/humble/lib/mavros/install_geographiclib_datasets.sh

# Frame stream client for auto_dev's SimSource. --no-deps keeps pip away from apt's numpy.
COPY extern/godot-sensor-bridge/python /opt/godot-sensor-bridge/python
RUN pip3 install --no-deps --no-cache-dir /opt/godot-sensor-bridge/python

# yolo on CPU (~1 GB). Pins: Humble's apt packages need numpy 1.x and opencv-python 4.12+
# pulls numpy 2. torch's setuptools breaks colcon, so it gets removed again.
# Skip with: docker compose build --build-arg WITH_YOLO=0 ros-portable
ARG WITH_YOLO=1
RUN if [ "$WITH_YOLO" = 1 ]; then \
        pip3 install --no-cache-dir torch torchvision --index-url https://download.pytorch.org/whl/cpu \
     && pip3 install --no-cache-dir ultralytics "numpy<2" "opencv-python<4.12" \
     && pip3 uninstall -y setuptools; \
    fi

# ros/ is mounted at /sim_ws/src and built by ros/run_auto_dev.sh.
RUN echo "source /opt/ros/humble/setup.bash" >> /root/.bashrc \
 && echo '[ -f /sim_ws/install/setup.bash ] && source /sim_ws/install/setup.bash' >> /root/.bashrc \
 && echo '[ -f /workspace/install/setup.bash ] && source /workspace/install/setup.bash' >> /root/.bashrc

WORKDIR /workspace
CMD ["bash"]
