extends Node
## Receives the sub pose from the Python physics server (wauv_sim/server.py).
##
## Wire format (fixed contract), one UDP datagram per pose, 72 bytes, little-endian:
##   offset  0: 4 bytes  magic "WAUV"
##   offset  4: uint32   seq
##   offset  8: float64  sim_time [s]
##   offset 16: float64  px, py, pz        world position [m]
##   offset 40: float64  qw, qx, qy, qz    body->world rotation
## World frame: x forward/north, y left/west, z up (right-handed, Z-up, surface at z=0).
## Body frame: FLU (x forward, y left, z up).
##
## Each frame all pending datagrams are drained; only the newest (by seq) is kept.

signal pose_received(seq: int, sim_time: float)

const PACKET_SIZE := 72
const MAGIC := "WAUV"
## A seq this far *behind* the last accepted one is treated as a server restart.
const RESTART_BACKJUMP := 1000
## If packets keep arriving but none was newer for this long, assume the server
## restarted with a small seq and resync to it.
const RESYNC_AFTER_MSEC := 500

@export var port: int = 9100
@export var bind_address: String = "127.0.0.1"

var has_pose := false
var seq: int = 0
var sim_time: float = 0.0
## Pose already converted to Godot convention (Y-up, -Z forward, X right).
var godot_position := Vector3.ZERO
var godot_rotation := Quaternion.IDENTITY
## Raw source-frame values of the newest packet (for debugging / HUD).
var world_position := Vector3.ZERO
var world_quat_wxyz := Vector4(1, 0, 0, 0)

var last_rx_msec: int = -1          ## Time.get_ticks_msec() of last valid packet
var packets_per_sec: float = 0.0    ## valid packets/s, updated once per second
var malformed_count: int = 0
var _last_accept_msec: int = -1

var _udp := PacketPeerUDP.new()
var _buf := StreamPeerBuffer.new()
var _magic_bytes := MAGIC.to_ascii_buffer()
var _rate_count := 0
var _rate_t0_msec := 0


func _ready() -> void:
	_buf.big_endian = false
	var err := _udp.bind(port, bind_address)
	if err != OK:
		push_error("[pose] could not bind UDP %s:%d (error %d)" % [bind_address, port, err])
	else:
		print("[pose] listening for WAUV pose packets on udp://%s:%d" % [bind_address, port])
	_rate_t0_msec = Time.get_ticks_msec()


func _exit_tree() -> void:
	_udp.close()


## Drain the socket. Returns true if a newer pose was accepted this call.
func poll() -> bool:
	var best_seq := -1
	var best: PackedFloat64Array
	while _udp.get_available_packet_count() > 0:
		var pkt := _udp.get_packet()
		var vals := _decode(pkt)
		if vals.is_empty():
			malformed_count += 1
			continue
		_rate_count += 1
		last_rx_msec = Time.get_ticks_msec()
		var s := int(vals[0])
		if best_seq < 0 or seq_newer(s, best_seq):
			best_seq = s
			best = vals

	var now := Time.get_ticks_msec()
	var win_ms := now - _rate_t0_msec
	if win_ms >= 1000:
		packets_per_sec = _rate_count * 1000.0 / float(win_ms)
		_rate_count = 0
		_rate_t0_msec = now
	elif packets_per_sec == 0.0 and win_ms >= 250:
		packets_per_sec = _rate_count * 1000.0 / float(win_ms)  # provisional, first second only

	if best_seq < 0:
		return false
	if has_pose and not seq_newer(best_seq, seq) \
			and _seq_behind(best_seq, seq) < RESTART_BACKJUMP \
			and now - _last_accept_msec < RESYNC_AFTER_MSEC:
		return false  # stale / duplicate
	_last_accept_msec = now
	_apply(best)
	return true


## Wrap-aware "a is newer than b" for uint32 sequence numbers.
static func seq_newer(a: int, b: int) -> bool:
	var d := (a - b) & 0xFFFFFFFF
	return d != 0 and d < 0x80000000


static func _seq_behind(a: int, b: int) -> int:
	return (b - a) & 0xFFFFFFFF


## Returns [seq, sim_time, px, py, pz, qw, qx, qy, qz] or [] if malformed.
func _decode(pkt: PackedByteArray) -> PackedFloat64Array:
	if pkt.size() != PACKET_SIZE or pkt.slice(0, 4) != _magic_bytes:
		return PackedFloat64Array()
	_buf.data_array = pkt
	_buf.seek(4)
	var out := PackedFloat64Array()
	out.resize(9)
	out[0] = float(_buf.get_u32())
	for i in range(1, 9):
		var v := _buf.get_double()
		if is_nan(v) or is_inf(v):
			return PackedFloat64Array()
		out[i] = v
	var qn := Vector4(out[5], out[6], out[7], out[8]).length()
	if qn < 1e-6:
		return PackedFloat64Array()
	return out


func _apply(v: PackedFloat64Array) -> void:
	has_pose = true
	seq = int(v[0])
	sim_time = v[1]
	world_position = Vector3(v[2], v[3], v[4])
	world_quat_wxyz = Vector4(v[5], v[6], v[7], v[8])
	godot_position = world_to_godot_position(v[2], v[3], v[4])
	godot_rotation = world_to_godot_quat(v[5], v[6], v[7], v[8])
	pose_received.emit(seq, sim_time)


## World (x fwd, y left, z up) -> Godot (x right, y up, -z fwd).
static func world_to_godot_position(px: float, py: float, pz: float) -> Vector3:
	return Vector3(-py, pz, -px)


## Same proper rotation applied to the quaternion's vector part.
## Input wxyz (body FLU -> world); output Godot Quaternion(x, y, z, w).
static func world_to_godot_quat(qw: float, qx: float, qy: float, qz: float) -> Quaternion:
	return Quaternion(-qy, qz, -qx, qw).normalized()
