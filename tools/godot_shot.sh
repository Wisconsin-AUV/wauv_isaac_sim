#!/bin/bash
# Render one ZED-eye screenshot from a chosen pose, without the physics server.
#   tools/godot_shot.sh OUT.png "X Y Z YAW [--pitch DEG]" [godot user args...]
# e.g. tools/godot_shot.sh /tmp/gate.png "2 0 -1 0" --scenario=gate_task --port=9111
# Writes OUT.png (main window) plus OUT_left.png / OUT_right.png (the processed eyes).
# Pass --port=N to run several at once.
set -e
here="$(cd "$(dirname "$0")/.." && pwd)"
out=$1; pose=$2; shift 2
port=9100
for a in "$@"; do [[ $a == --port=* ]] && port=${a#--port=}; done
"$here/.venv/bin/python" "$here/tools/send_pose.py" $pose --seconds 30 --port "$port" &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
timeout 90 godot --path "$here/godot" -- --eye-res=1280x720 --screenshot="$out" "$@" 2>&1 \
  | grep -vE "^(Godot Engine|Metal|\[pose\] listening|$)" || true
