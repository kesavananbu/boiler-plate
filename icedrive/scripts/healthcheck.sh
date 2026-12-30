#!/bin/bash
# Docker HEALTHCHECK. Healthy = HTTPS GUI served AND web login enforced AND core processes alive.
# Cloud login/mount state is reported but does NOT fail the check (a not-yet-logged-in app is normal).
# Never blocks on a mount: all filesystem probes use timeouts.
set -u
# Run as the app user (FUSE mounts without allow_other deny everyone else, root included).
if [ "$(id -u)" = "0" ]; then
  _pid="$(pgrep -x nginx | head -1)"
  [ -n "$_pid" ] && exec setpriv --reuid="$(stat -c %u /proc/$_pid)" --regid="$(stat -c %g /proc/$_pid)" --clear-groups "$0" "$@"
fi
fail=0
say() { echo "$1"; }

# 1. GUI reachable and authentication enforced: an anonymous request MUST be redirected to the login page.
out="$(curl -ks -o /dev/null -m 5 -w '%{http_code} %{redirect_url}' https://127.0.0.1:5800/ || echo '000 ')"
case "$out" in
  "302 "*/login/*) say "gui=up auth=enforced" ;;
  *) say "gui=FAIL ($out; expected redirect to /login/)"; fail=1 ;;
esac

# 2. Core processes
chk() { pgrep -x "$2" >/dev/null && say "$1=running" || { say "$1=FAIL"; fail=1; }; }
chk xserver Xvnc; chk nginx nginx; chk wm openbox; chk icedrive_app Icedrive

# 3. Informational: mounts (does not affect exit code)
for m in Mount MountCrypto; do
  d="/config/Icedrive/$m"
  if grep -q " $d fuse" /proc/self/mountinfo 2>/dev/null; then
    if timeout 5 stat "$d" >/dev/null 2>&1; then say "$m=mounted"; else say "$m=STALE"; fi
  else say "$m=not-mounted"; fi
done
exit $fail
