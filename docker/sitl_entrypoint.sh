#!/usr/bin/env bash
# ArduSub SITL with the JSON physics backend, plus MAVProxy fanning MAVLink out to the host.
#
#   PHYSICS_HOST  where wauv_sim/server.py listens on udp/9002   (default host.docker.internal)
#   GCS_HOST      where QGroundControl listens on udp/14550       (default host.docker.internal)
#   SITL_PARAMS   comma-separated param files, applied in order   (default: 6DOF frame + config/wauv_sitl.parm)
#   SITL_EXTRA_PARAMS  appended to SITL_PARAMS, e.g. /config/wauv_sitl_standalone.parm
#   SITL_SPEEDUP  ArduSub --speedup                               (default 1)
#   SITL_HOME     lat,lon,alt,heading. Altitude MUST stay 0: ArduSub's simulated baro turns
#                 altitude into water depth against sea-level pressure, so SITL's default
#                 home (CMAC, 584 m) reads as 584 m above the surface and depth hold breaks.
#                 The default is the start location ArduSub's own autotest uses.
#   SITL_WIPE=1   start from the param files only, ignoring eeprom.bin from a previous run
#
# Ports, all inside the container: tcp/5760 is MAVProxy's master link; tcp/5762 and tcp/5763
# are free SITL serial ports (MAVROS: fcu_url tcp://<container>:5762).
set -euo pipefail

PHYSICS_HOST=${PHYSICS_HOST:-host.docker.internal}
GCS_HOST=${GCS_HOST:-host.docker.internal}
SITL_PARAMS=${SITL_PARAMS:-/opt/ardupilot/Tools/autotest/default_params/sub-6dof.parm,/config/wauv_sitl.parm}
[ -n "${SITL_EXTRA_PARAMS:-}" ] && SITL_PARAMS="$SITL_PARAMS,$SITL_EXTRA_PARAMS"
SITL_SPEEDUP=${SITL_SPEEDUP:-1}
SITL_HOME=${SITL_HOME:-33.810313,-118.393867,0,0}

# The JSON backend hands its target to inet_addr(), so a hostname would silently become 0.0.0.0.
resolve() { getent ahostsv4 "$1" | awk 'NR==1 {print $1}'; }
PHYSICS_IP=$(resolve "$PHYSICS_HOST")
GCS_IP=$(resolve "$GCS_HOST")
if [ -z "$PHYSICS_IP" ] || [ -z "$GCS_IP" ]; then
    echo "[sitl] cannot resolve PHYSICS_HOST=$PHYSICS_HOST or GCS_HOST=$GCS_HOST" >&2
    exit 1
fi

cd /sitl
WIPE=()
[ "${SITL_WIPE:-0}" = "1" ] && WIPE=(--wipe)

echo "[sitl] physics -> $PHYSICS_HOST ($PHYSICS_IP):9002, MAVLink -> $GCS_HOST ($GCS_IP):14550"
echo "[sitl] params: $SITL_PARAMS"

ardusub --model "JSON:$PHYSICS_IP" --speedup "$SITL_SPEEDUP" --defaults "$SITL_PARAMS" \
        --home "$SITL_HOME" --sim-address "$PHYSICS_IP" -I0 "${WIPE[@]}" &
SITL_PID=$!

# Both run in the background so a TERM from `docker stop` is handled at once: bash holds
# traps until a foreground child exits.
for _ in $(seq 1 100); do
    ss -ltn | grep -q ':5760 ' && break
    sleep 0.1
done
# MAVProxy only fans the link out; for a console use
#   docker compose exec sitl mavproxy.py --master tcp:127.0.0.1:5763
mavproxy.py --master tcp:127.0.0.1:5760 --out "udp:$GCS_IP:14550" --out "udp:$GCS_IP:14551" \
            --state-basedir /tmp --non-interactive &
MAV_PID=$!

# MAVProxy can take longer than docker's stop timeout to quit on TERM and holds nothing
# worth saving here, so it gets KILL
stop() { kill -TERM $SITL_PID 2>/dev/null; kill -KILL $MAV_PID 2>/dev/null; }
trap stop INT TERM
wait -n $SITL_PID $MAV_PID || true
stop || true
wait
