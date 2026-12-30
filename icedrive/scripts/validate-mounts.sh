#!/bin/bash
# Validate Icedrive FUSE mounts without ever hanging.
# Inside container:  docker exec icedrive validate-mounts.sh
# On host/consumer:  validate-mounts.sh /path/to/mount [more paths...]
# Exit codes: 0 all ok, 1 not mounted, 2 stale/unresponsive, 3 mounted but unreadable (permissions).
set -u
# When run via `docker exec` (root), act as the app user: FUSE mounts without allow_other deny everyone else, root included.
if [ "$(id -u)" = "0" ]; then
  _pid="$(pgrep -x nginx | head -1)"
  [ -n "$_pid" ] && exec setpriv --reuid="$(stat -c %u /proc/$_pid)" --regid="$(stat -c %g /proc/$_pid)" --clear-groups "$0" "$@"
fi
paths=("$@")
[ ${#paths[@]} -eq 0 ] && paths=("/config/Icedrive/Mount" "/config/Icedrive/MountCrypto")
rc=0
for d in "${paths[@]}"; do
  if ! grep -qE " ${d//\//\\/} fuse" /proc/self/mountinfo 2>/dev/null; then
    echo "$d: NOT MOUNTED (or not visible in this mount namespace)"; [ $rc -lt 1 ] && rc=1; continue
  fi
  opts="$(awk -v d="$d" '$5==d {print $6}' /proc/self/mountinfo | head -1)"
  if ! timeout 5 stat "$d" >/dev/null 2>&1; then
    echo "$d: STALE/UNRESPONSIVE (stat timed out or failed). Recovery: scripts/recover.sh"; rc=2; continue
  fi
  if timeout 10 ls -la "$d" >/dev/null 2>&1; then
    echo "$d: OK (opts: $opts) uid=$(id -u)"
  else
    echo "$d: MOUNTED but not readable by uid=$(id -u). The app mounts WITHOUT allow_other; use the same UID or set FUSE_ALLOW_OTHER=true."
    rc=3
  fi
done
exit $rc
