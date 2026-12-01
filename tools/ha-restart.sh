#!/bin/bash
# ha-restart.sh [-r rounds] [-l label] [fg|bg|idle|noapp ...] (lab ha-restart): what happens to the
# app's websockets when the lab's Home Assistant stops and starts again, per app state.
#
# Each round starts the app fresh, lets it settle, puts it in the state, stops the lab's Home
# Assistant container (docker stop, as a container restart does), starts it again after a pause,
# leaves the app in its state for a while, then brings it back to the front. It measures:
#   - Home Assistant's stop stage (homeassistant_stop to homeassistant_final_write in its log) and
#     the time from SIGTERM to the container's exit;
#   - per app websocket open at the stop (native, WebView): how soon the app answered the server's
#     close frame and who closed the TCP connection when (a passive packet logger in lab-proxy's
#     network namespace, tools/cdp/wssniff.py: close frames, FIN and RST, never message content);
#   - after the start: when each websocket came back, relative to Home Assistant's RUNNING, and the
#     WebView's relative to the app's return;
#   - the page: whether it reloaded (a mark set before the stop is gone), the frontend connection's
#     own events (disconnected, ready), and whether the app kept its process.
#
# States: fg (app in front), bg (Home key), idle (Home, screen off, battery unplugged, forced deep
# doze), noapp (app force-stopped, the baseline). Default: all four, 3 rounds each. Results:
# $OUT_DIR/ha-restart-<label>-<state>-<round>.json (+ .meta.json, .sniff.log, .ha.log), a line
# per round and a summary per state. Run settings (docs/settings.md): RESTART_SETTLE, RESTART_AWAY,
# RESTART_DOWN, RESTART_WATCH, RESTART_RETURN.
#
# Only the lab's own Home Assistant (lab up, not --own-ha): this stops its container. The app must
# be logged in there, as `lab up` does.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
rounds=3 label=$(date +%Y%m%d-%H%M)
while getopts "r:l:" o; do
  case "$o" in r) rounds=$OPTARG ;; l) label=$OPTARG ;; *) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
done
shift $((OPTIND - 1))
states=("$@")
[ ${#states[@]} -gt 0 ] || states=(fg bg idle noapp)
for s in "${states[@]}"; do
  case "$s" in fg | bg | idle | noapp) ;; *) echo "unknown state: $s (fg, bg, idle, noapp)" >&2; exit 2 ;; esac
done
[[ "$rounds" =~ ^[1-9][0-9]?$ ]] || { echo "-r: 1-99 rounds" >&2; exit 2; }
[[ "$label" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "-l: letters, digits, _ and - only" >&2; exit 2; }
SETTLE=${RESTART_SETTLE:-30} AWAY=${RESTART_AWAY:-60} DOWN=${RESTART_DOWN:-5}
WATCH=${RESTART_WATCH:-60} RETURN=${RESTART_RETURN:-30}

HA_LOCAL="http://127.0.0.1:$LAB_HA_PORT"
SNIFF=lab-wssniff
[ "$(docker inspect -f '{{.State.Running}}' lab-ha 2>/dev/null)" = true ] &&
  [ "$(docker port lab-proxy 8123/tcp 2>/dev/null | head -1)" = "127.0.0.1:$LAB_HA_PORT" ] ||
  { echo "the lab's own Home Assistant does not run on $HA_LOCAL (lab up; not with --own-ha)" >&2; exit 1; }
[ -r "$LAB_HA_DATA/token" ] || { echo "no token in $LAB_HA_DATA" >&2; exit 1; }
[ -n "${ANDROID_SERIAL:-}" ] && [ "$(avd_of "$ANDROID_SERIAL")" = "$AVD_NAME" ] ||
  { echo "no running emulator with this lab's AVD ($AVD_NAME): lab up" >&2; exit 1; }
if docker inspect "$SNIFF" >/dev/null 2>&1; then
  echo "a container $SNIFF exists: another ha-restart run? (docker rm -f $SNIFF when it is a leftover)" >&2; exit 1
fi

now() { python3 -c 'import time; print("%.3f" % time.time())'; }
sh_() { "$ADB" shell "$@" </dev/null; }
# The Python side, with the stack's token mounted read-only (never printed) and HA pinned to the stack.
ha_py() {
  docker run --rm -i --cpu-shares 256 --network host -u "$(id -u):$(id -g)" -e HA_URL="$HA_LOCAL" -e CDP_PORT \
    -e LAB_META_FILE -v "$LAB_HA_DATA/token:/token:ro" -v "$LAB_ROOT:/lab:ro" -v "$OUT_DIR:/out" \
    ha-companion-lab-py python -I -u /lab/tools/cdp/ha_restart.py "$@"
}
ha_up() {
  if [ "$(docker inspect -f '{{.State.Running}}' lab-ha)" != true ]; then
    docker start lab-ha >/dev/null
    # A restarted container has a new network namespace: load the stack's outbound rules again.
    "$LAB_ROOT/stack/stack.sh" lockdown >/dev/null
  fi
  ha_py running 300
}
device_normal() {
  sh_ dumpsys deviceidle unforce >/dev/null || true
  sh_ dumpsys battery reset >/dev/null || true
  sh_ input keyevent 224 || true
  sh_ wm dismiss-keyguard || true
}
sniff_start() {
  docker rm -f "$SNIFF" >/dev/null 2>&1 || true  # a failed round's
  # Root with only NET_RAW (AF_PACKET), read-only, in lab-proxy's network namespace; ends by itself.
  docker run -d --name "$SNIFF" --network container:lab-proxy --cap-drop ALL --cap-add NET_RAW --read-only \
    -u 0 --cpu-shares 256 -v "$LAB_ROOT/tools/cdp/wssniff.py:/app/wssniff.py:ro" --entrypoint timeout \
    ha-companion-lab-py 1800 python -I -u /app/wssniff.py 172.31.240.3 8123 >/dev/null
  for _ in $(seq 20); do docker logs "$SNIFF" 2>&1 | grep -q 'sniffer up' && return 0; sleep 0.5; done
  echo "the packet logger did not start" >&2; return 1
}
cleanup() {
  docker rm -f "$SNIFF" >/dev/null 2>&1 || true
  device_normal >/dev/null 2>&1 || true
  if [ "$(docker inspect -f '{{.State.Running}}' lab-ha 2>/dev/null)" != true ]; then
    echo "starting the lab's Home Assistant again" >&2
    ha_up >/dev/null || true
  fi
  ha_py level info >/dev/null 2>&1 || true
}
trap cleanup EXIT

# One round: ha-restart-<label>-<state>-<n>.
one() {
  local state=$1 name=$2 t_round pid_before pid_after t0 t1 fin started t_start t_running t_return=null fatal doze t_state=null
  rm -f "$OUT_DIR/$name".*
  write_meta "$name"
  ha_up >/dev/null
  device_normal
  sh_ logcat -c || true  # Android refuses a clear now and then
  t_round=$(now)
  sniff_start
  if [ "$state" = noapp ]; then
    sh_ am force-stop "$PKG"
    sleep 5
  else
    fresh_app || { echo "$name: the app did not start" >&2; return 1; }
    sleep "$SETTLE"
    if ! docker logs "$SNIFF" 2>&1 | grep -q UPGRADE; then
      # Kept for a look: the packet log and the screen.
      docker logs "$SNIFF" >"$OUT_DIR/$name.sniff.log" 2>&1
      "$ADB" exec-out screencap -p >"$OUT_DIR/$name.png" || true
      echo "$name: no app websocket to the lab's Home Assistant (is the app logged in there? $name.png)" >&2
      return 1
    fi
    ha_py page-mark "$name" >/dev/null || echo "$name: could not mark the page" >&2
    t_state=$(now)
    case "$state" in
      fg) sleep 5 ;;
      bg) leave_app home; sleep "$AWAY" ;;
      idle)
        leave_app home; sleep 5
        sh_ dumpsys battery unplug >/dev/null
        sh_ input keyevent 223   # screen off (sleep)
        sleep 2
        sh_ dumpsys deviceidle force-idle >/dev/null
        sleep "$AWAY" ;;
    esac
  fi
  # The app came back by itself within 7 s of a force-stop once (01-12-2026, the first round after
  # lab up, with its native websocket): stop it again right before the stop.
  [ "$state" != noapp ] || sh_ am force-stop "$PKG"
  pid_before=$(app_pid || true)  # none for noapp
  doze=$(sh_ dumpsys deviceidle get deep | tr -d '\r')
  ha_py level debug
  started=$(docker inspect -f '{{.State.StartedAt}}' lab-ha)
  t0=$(now)
  docker stop -t 60 lab-ha >/dev/null
  t1=$(now)
  fin=$(docker inspect -f '{{.State.FinishedAt}}' lab-ha)
  # Only the stop's events and any warning or error (homeassistant.core logs every event at debug).
  docker logs --since "$started" lab-ha 2>&1 |
    grep -E 'Bus:Handling <Event homeassistant_(stop|final_write|close)|WARNING|ERROR' >"$OUT_DIR/$name.ha.log" || true
  sleep "$DOWN"
  t_start=$(now)
  t_running=$(ha_up)
  sleep "$WATCH"
  if [ "$state" != fg ]; then
    device_normal
    t_return=$(now)
    launch_app
    sleep "$RETURN"
  fi
  pid_after=$(app_pid || true)
  if [ "$state" != noapp ] && forward_devtools >/dev/null 2>&1; then
    ha_py page-check "$name" >/dev/null || echo "$name: could not read the page" >&2
  fi
  fatal=$(sh_ logcat -d | grep -cE 'FATAL EXCEPTION|Fatal signal' || true)
  docker logs "$SNIFF" >"$OUT_DIR/$name.sniff.log" 2>&1
  docker rm -f "$SNIFF" >/dev/null
  cat >"$OUT_DIR/$name.times.json" <<EOF
{"state": "$state", "t_round": $t_round, "t_state": $t_state, "t0": $t0, "t1": $t1, "finished": "$fin", "t_start": $t_start,
 "t_running": $t_running, "t_return": $t_return, "pid_before": "$pid_before", "pid_after": "$pid_after",
 "fatal": ${fatal:-0}, "doze_at_stop": "$doze", "away_s": $AWAY, "down_s": $DOWN, "watch_s": $WATCH, "return_s": $RETURN}
EOF
  ha_py report "$name"
}

names=()
echo "ha-restart $label: states ${states[*]}, $rounds round(s) each (about $(( (SETTLE + AWAY + DOWN + WATCH + RETURN + 90) / 60 )) min a round)"
for s in "${states[@]}"; do
  for i in $(seq "$rounds"); do
    n="ha-restart-$label-$s-$i"
    # In a subshell with -e of its own (a function called in an && list would ignore -e).
    set +e
    (set -eE; trap 'echo "$n: stopped at line $LINENO: $BASH_COMMAND" >&2' ERR; one "$s" "$n")
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then names+=("$n"); else echo "$n: failed" >&2; fi
  done
done
[ ${#names[@]} -gt 0 ] || exit 1
echo "summary ($OUT_DIR):"
ha_py summary "${names[@]}" | sed 's/^/  /'
