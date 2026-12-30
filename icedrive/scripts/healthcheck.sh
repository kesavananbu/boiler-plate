#!/bin/bash
# Docker HEALTHCHECK. Healthy = GUI served AND auth enforced AND Icedrive process alive.
# Cloud login/mount state is reported but does NOT fail the check (a not-yet-logged-in app is normal).
# Never blocks on a mount: all filesystem probes use timeouts.
set -u
# When run via `docker exec` (root), act as the app user: FUSE mounts without allow_other deny everyone else, root included.
if [ "$(id -u)" = "0" ]; then
  _pid="$(pgrep -x nginx | head -1)"
  [ -n "$_pid" ] && exec setpriv --reuid="$(stat -c %u /proc/$_pid)" --regid="$(stat -c %g /proc/$_pid)" --clear-groups "$0" "$@"
fi
fail=0
say() { echo "$1"; }

# 1. GUI reachable and authentication enforced (anonymous request MUST get 401).
code="$(curl -ks -o /dev/null -m 5 -w '%{http_code}' https://127.0.0.1:8443/ || echo 000)"
if [ "$code" = "401" ]; then say "gui=up auth=enforced"; else say "gui=FAIL http=$code (expected 401)"; fail=1; fi

# 2. Core processes
chk() { pgrep -f "$2" >/dev/null && say "$1=running" || { say "$1=FAIL"; fail=1; }; }
chk xserver Xtigervnc; chk websockify "websockify 127.0.0.1:6081"; chk nginx "nginx: master"
chk desktop xfce4-session; chk icedrive_app "^/usr/bin/Icedrive"

# 3. Informational: mounts (does not affect exit code)
for m in Mount MountCrypto; do
  d="$HOME/Icedrive/$m"
  if grep -q " $d fuse" /proc/self/mountinfo 2>/dev/null; then
    if timeout 5 stat "$d" >/dev/null 2>&1; then say "$m=mounted"; else say "$m=STALE"; fi
  else say "$m=not-mounted"; fi
done
exit $fail
