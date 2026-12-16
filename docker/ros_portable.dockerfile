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

RUN echo "source /opt/ros/humble/setup.bash" >> /root/.bashrc \
 && echo '[ -f /workspace/install/setup.bash ] && source /workspace/install/setup.bash' >> /root/.bashrc

WORKDIR /workspace
CMD ["bash"]
