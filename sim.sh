#!/usr/bin/env bash
# Portable sim in one command: physics server + ArduSub SITL + Godot. ./sim.sh --help
set -euo pipefail
cd "$(dirname "$0")"

# keep a private venv in step with requirements.txt
if [ ! -x .venv/bin/python ] || ! cmp -s requirements.txt .venv/requirements.stamp; then
    echo "[sim   ] setting up .venv (numpy, mujoco, pymavlink) ..."
    [ -x .venv/bin/python ] || python3 -m venv .venv
    .venv/bin/pip install -q --disable-pip-version-check -r requirements.txt
    cp requirements.txt .venv/requirements.stamp
fi
exec .venv/bin/python -m wauv_sim.launch "$@"
