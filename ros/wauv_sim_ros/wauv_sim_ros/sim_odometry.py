"""Stands in for the ZED's visual odometry in the portable sim, and drives /clock.

Reads pose v0 from server.py (docs/handoff/PROTOCOLS.md) and publishes what auto_dev's
yolo_detector.publish_pose() publishes on the real sub: nav_msgs/Odometry on
/mavros/odometry/out, frame_id 'odom', child_frame_id 'base_link', the camera's pose
relative to where tracking started, with covariance and twist. MAVROS forwards it to
ArduSub as external navigation.

Pose comes in one of two ways:
  pose_sub:=HOST:PORT   send b"WSUB" there and read the replies (the default inside the
                        ros-portable container, from $WAUV_POSE_SUB)
  pose_port:=9101       listen for pushed packets (server.py --pose-addr 127.0.0.1:9101)

Testing the gate_task's 5 s odometry-loss handoff:
  ros2 param set /sim_odometry dropout true         (or dropout_after:=<sim seconds>)
"""

import math
import os
import socket
import struct
import threading
import time

import rclpy
from builtin_interfaces.msg import Time
from nav_msgs.msg import Odometry
from rcl_interfaces.msg import ParameterDescriptor
from rclpy.node import Node
from rclpy.qos import QoSProfile
from rosgraph_msgs.msg import Clock

from wauv_sim_ros.zed_odometry import ZedOdometry, quat_to_matrix

POSE = struct.Struct('<4sI8d')
POSE_MAGIC = b'WAUV'
SUB_MAGIC = b'WSUB'
SUB_INTERVAL = 1.0      # server.py forgets a subscriber after 5 s of silence


def stamp(t):
    sec = math.floor(t)
    return Time(sec=int(sec), nanosec=int((t - sec) * 1e9))


def seq_newer(a, b):
    d = (a - b) & 0xFFFFFFFF
    return d != 0 and d < 0x80000000


class SimOdometry(Node):

    def __init__(self):
        super().__init__('sim_odometry')
        self.declare_parameter('pose_sub', os.environ.get('WAUV_POSE_SUB', ''))
        self.declare_parameter('pose_port', 9101)
        self.declare_parameter('topic', '/mavros/odometry/out')
        self.declare_parameter('publish_clock', True)
        # Launch arguments arrive as YAML, so `odom_dropout_after:=45` is an integer; these
        # take either and are read through num().
        number = ParameterDescriptor(dynamic_typing=True)
        self.declare_parameter('pos_noise', 0.0, number)      # m
        self.declare_parameter('rot_noise', 0.0, number)      # rad
        self.declare_parameter('pos_drift', 0.0, number)      # m / sqrt(s)
        self.declare_parameter('yaw_drift', 0.0, number)      # rad / s
        self.declare_parameter('dropout', False)
        self.declare_parameter('dropout_after', -1.0, number)  # sim seconds; < 0 never
        # The ZED SDK's Pose.twist is documented as "in the reference frame" (WORLD here),
        # while MAVROS reads Odometry twist as in child_frame_id and rotates it into body
        # FRD for ArduSub. 'body' is what MAVROS expects; 'world' copies the SDK as
        # yolo_detector passes it through, to see what the EKF does with that.
        self.declare_parameter('twist_frame', 'body')

        self.odom_pub = self.create_publisher(Odometry, self.get_parameter('topic').value, 10)
        self.clock_pub = self.create_publisher(Clock, '/clock', QoSProfile(depth=1))
        self.zed = ZedOdometry()
        self.last_seq = None
        self.dropped = False
        self.count = 0

        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.settimeout(0.2)
        sub = self.get_parameter('pose_sub').value
        if sub:
            host, _, port = sub.rpartition(':')
            self.sub_addr = (socket.gethostbyname(host), int(port))
            self.sock.bind(('0.0.0.0', 0))
            self.get_logger().info(f'Subscribing to pose v0 at {sub}')
        else:
            self.sub_addr = None
            port = self.get_parameter('pose_port').value
            self.sock.bind(('0.0.0.0', port))
            self.get_logger().info(f'Listening for pose v0 on udp/{port}')

        self.running = True
        self.thread = threading.Thread(target=self.receive, daemon=True)
        self.thread.start()

    def receive(self):
        last_sub = 0.0
        while self.running:
            now = time.monotonic()
            if self.sub_addr and now - last_sub > SUB_INTERVAL:
                try:
                    self.sock.sendto(SUB_MAGIC, self.sub_addr)
                except OSError as e:
                    self.get_logger().warn(f'WSUB: {e}', throttle_duration_sec=5.0)
                last_sub = now
            try:
                data = self.sock.recv(256)
            except socket.timeout:
                continue
            except OSError:
                if self.running:
                    time.sleep(0.2)
                continue
            if len(data) != POSE.size:
                continue
            magic, seq, t, px, py, pz, qw, qx, qy, qz = POSE.unpack(data)
            if magic != POSE_MAGIC:
                continue
            if self.last_seq is not None and not seq_newer(seq, self.last_seq):
                if ((self.last_seq - seq) & 0xFFFFFFFF) < 1000:
                    continue   # reordered or duplicate
                # server.py restarted: its clock starts at 0 again, so ROS time jumps back
                # and nodes on use_sim_time should be restarted too
                self.get_logger().warn('pose seq jumped back: server.py restarted, '
                                       'odometry restarts from the new pose')
                self.zed.reset()
            self.last_seq = seq
            self.on_pose(t, (px, py, pz), (qw, qx, qy, qz))

    def num(self, name):
        return float(self.get_parameter(name).value)

    def on_pose(self, t, pos, quat):
        p = self.get_parameter
        num = self.num
        if p('publish_clock').value:
            self.clock_pub.publish(Clock(clock=stamp(t)))

        # Keep integrating through a dropout so the pose comes back where the sub really is,
        # as VSLAM relocalising would, rather than where it was when the dropout began.
        position, q, lin_world, ang_body = self.zed.update(
            t, pos, quat, num('pos_noise'), num('rot_noise'),
            num('pos_drift'), num('yaw_drift'))

        after = num('dropout_after')
        dropped = p('dropout').value or (after >= 0 and t >= after)
        if dropped != self.dropped:
            self.get_logger().warn('odometry dropout: not publishing' if dropped
                                   else 'odometry back')
            self.dropped = dropped
        if dropped:
            return

        msg = Odometry()
        msg.header.stamp = stamp(t)
        msg.header.frame_id = 'odom'
        msg.child_frame_id = 'base_link'
        pp = msg.pose.pose
        pp.position.x, pp.position.y, pp.position.z = (float(v) for v in position)
        pp.orientation.w, pp.orientation.x, pp.orientation.y, pp.orientation.z = (
            float(v) for v in q)

        if p('twist_frame').value == 'world':
            lin = lin_world
            ang = quat_to_matrix(*q) @ ang_body
        else:
            lin = quat_to_matrix(*q).T @ lin_world
            ang = ang_body
        tw = msg.twist.twist
        tw.linear.x, tw.linear.y, tw.linear.z = (float(v) for v in lin)
        tw.angular.x, tw.angular.y, tw.angular.z = (float(v) for v in ang)

        # The ZED reports covariances of a few mm and a few mrad when tracking is good.
        # Floors keep the EKF from treating noise-free sim odometry as infinitely certain.
        pos_var = max(num('pos_noise'), 0.005) ** 2
        rot_var = max(num('rot_noise'), 0.002) ** 2
        msg.pose.covariance = diagonal([pos_var] * 3 + [rot_var] * 3)
        msg.twist.covariance = diagonal([max(pos_var * 4, 0.01 ** 2)] * 3 + [rot_var * 4] * 3)
        self.odom_pub.publish(msg)

        self.count += 1
        if self.count == 1:
            self.get_logger().info(f'first pose at sim_time {t:.2f}, publishing odometry')

    def close(self):
        self.running = False
        self.thread.join(timeout=1.0)
        self.sock.close()


def diagonal(values):
    n = len(values)
    out = [0.0] * (n * n)
    for i, v in enumerate(values):
        out[i * n + i] = float(v)
    return out


def main(args=None):
    rclpy.init(args=args)
    node = SimOdometry()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.close()
        node.destroy_node()
        if rclpy.ok():
            rclpy.shutdown()


if __name__ == '__main__':
    main()
