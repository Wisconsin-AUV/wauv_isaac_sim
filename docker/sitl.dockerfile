# ArduSub SITL + MAVProxy only. No CUDA, no ROS, builds natively on arm64 (Apple Silicon)
# and amd64. This is what the portable sim uses; docker/ros.dockerfile carries the same
# SITL for the NVIDIA / Isaac path.
FROM ubuntu:22.04

ARG ARDUPILOT_REF=Sub-4.7.3
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8

RUN apt-get update && apt-get install -y --no-install-recommends \
        git ca-certificates build-essential g++ python3 python3-pip python3-dev \
        python3-numpy python3-lxml procps iproute2 \
    && rm -rf /var/lib/apt/lists/*

RUN pip3 install --no-cache-dir empy==3.3.4 pexpect future pymavlink MAVProxy

RUN git clone --depth 1 --branch ${ARDUPILOT_REF} --recurse-submodules --shallow-submodules \
        https://github.com/ArduPilot/ardupilot.git /opt/ardupilot \
    && cd /opt/ardupilot && ./waf configure --board sitl && ./waf sub \
    && rm -rf build/sitl/modules build/sitl/libraries build/sitl/ArduSub

ENV PATH=/opt/ardupilot/Tools/autotest:/opt/ardupilot/build/sitl/bin:$PATH
WORKDIR /sitl
COPY docker/sitl_entrypoint.sh /usr/local/bin/sitl_entrypoint.sh
ENTRYPOINT ["/usr/local/bin/sitl_entrypoint.sh"]
