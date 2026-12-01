#!/bin/bash
# snapshot.sh save|drop|status: the lab's quickboot snapshot ("golden" start point) of the AVD.
# With EMULATOR_SNAPSHOT=on, setup/start-emulator.sh loads it instead of a cold boot, but only
# when it was saved with the same emulator, system image, AVD configuration and GPU, feature,
# decoder and audio settings (a fingerprint saved next to it). Runs where the emulator runs (in the
# container on the Docker route: `lab snapshot ...` calls it there).
#
# A snapshot is a reset point: it holds the disk as well as the memory, so whatever changes after
# it was saved (another app build, a new login) is gone at the next start that loads it. The lab's
# app install and login drop it for that reason; save again afterwards.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
dir=$(snapshot_dir)

# Saved only on a settled guest: right after a cold boot the guest is busy for minutes, and a
# snapshot saved then starts busy again at every load. Measured (2 s samples of the guest's
# /proc/stat): a 3-core AVD settled (20 s under 10 %) 128-175 s after a cold `lab up` started, and
# a snapshot saved busy loaded to 7 % with peaks of 70 % against 1-3 % for one saved settled
# (01-12-2026, morning); a 2-core AVD under host load was still 71 % busy 150-240 s in and settled
# about 210 s into lab up's wait, after a 180 s limit had given up (01-12-2026). Waits up to 300 s.
stat_line() { "$ADB" shell head -1 /proc/stat </dev/null 2>/dev/null | tr -d '\r'; }
settle() {
  local prev cur busy calm=0 waited=0
  prev=$(stat_line)
  while [ "$waited" -lt 300 ]; do
    sleep 2; waited=$((waited + 2))
    cur=$(stat_line)
    # busy % over the 2 s: everything but idle and iowait (fields 5 and 6 of the cpu line)
    busy=$(awk -v a="$prev" -v b="$cur" 'BEGIN { split(a, x, " "); split(b, y, " ");
      for (i = 2; i <= 9; i++) t += y[i] - x[i]; idle = y[5] - x[5] + y[6] - x[6];
      print (t > 0 ? int(100 * (t - idle) / t) : 100) }')
    prev=$cur
    if [ "$busy" -lt 10 ]; then calm=$((calm + 1)); else calm=0; fi
    [ "$calm" -lt 10 ] || { echo "the guest settled (waited $waited s)"; return 0; }
  done
  return 1
}

case "${1:-status}" in
  save)
    [ "$("$ADB" shell getprop sys.boot_completed </dev/null 2>/dev/null | tr -d '\r')" = 1 ] ||
      { echo "the emulator is not booted" >&2; exit 1; }
    # Disk guard: a snapshot takes about 3.6 GB (3 GB of guest RAM; measured 01-12-2026). Refused
    # under 8 GB free (counting the snapshot it replaces), so at least about 4 GB stay free after it.
    free_gb=$(( ($(df -Pk "$(dirname "$(dirname "$dir")")" | awk 'NR == 2 {print $4}') +
      $(du -sk "$dir" 2>/dev/null | cut -f1 || echo 0)) / 1048576 ))
    [ "$free_gb" -ge 8 ] ||
      { echo "not saving a snapshot: only $free_gb GB free for it (needs 8: about 3.6 for the snapshot, the rest stays free)" >&2; exit 1; }
    echo "waiting for the guest to settle before saving (up to 300 s)..."
    settle || { echo "not saving a snapshot: the guest did not settle (20 s under 10 % busy) in 300 s" >&2; exit 1; }
    rm -rf "$dir" "$dir.fingerprint"
    "$ADB" emu avd snapshot save "$SNAPSHOT_NAME" </dev/null | tr -d '\r' | grep -v '^OK$' >&2 || true
    [ -d "$dir" ] || { echo "the emulator saved no snapshot $SNAPSHOT_NAME (see its log)" >&2; exit 1; }
    snapshot_fingerprint > "$dir.fingerprint"
    echo "snapshot $SNAPSHOT_NAME saved ($(du -sh "$dir" | cut -f1))"
    ;;
  drop)
    rm -rf "$dir" "$dir.fingerprint"
    echo "snapshot $SNAPSHOT_NAME dropped"
    ;;
  status)
    if snapshot_usable; then echo "snapshot $SNAPSHOT_NAME: usable"
    elif [ -d "$dir" ]; then echo "snapshot $SNAPSHOT_NAME: saved under other settings (not loaded; save again)"
    else echo "snapshot $SNAPSHOT_NAME: none"; fi
    ;;
  *) echo "usage: snapshot.sh save|drop|status" >&2; exit 2 ;;
esac
