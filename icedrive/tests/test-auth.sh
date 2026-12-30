#!/bin/bash
# Security acceptance test (Test E). Run on the Docker host. Needs the container running.
# Usage: ICEDRIVE_WEB_USERNAME=admin ICEDRIVE_WEB_PASSWORD='<password>' ./test-auth.sh [port]
set -u
PORT="${1:-${GUI_PORT:-6443}}"; C="${CONTAINER:-icedrive}"
U="${ICEDRIVE_WEB_USERNAME:-admin}"; BASE="https://127.0.0.1:$PORT"
pass=0; fail=0
ok()  { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }
code() { curl -ks -o /dev/null -m 8 -w '%{http_code}' "$@" || echo 000; }

[ "$(code "$BASE/")" = "401" ]                         && ok "anonymous / -> 401"            || bad "anonymous / not rejected"
[ "$(code "$BASE/vnc.html")" = "401" ]                 && ok "anonymous /vnc.html -> 401"    || bad "anonymous /vnc.html not rejected"
[ "$(code -H 'Connection: Upgrade' -H 'Upgrade: websocket' "$BASE/websockify")" = "401" ] \
                                                       && ok "anonymous websocket -> 401"    || bad "anonymous websocket not rejected"
[ "$(code -u "$U:wrong-password" "$BASE/")" = "401" ]  && ok "wrong password -> 401"         || bad "wrong password accepted"
if [ -n "${ICEDRIVE_WEB_PASSWORD:-}" ]; then
  [ "$(code -u "$U:$ICEDRIVE_WEB_PASSWORD" "$BASE/vnc.html")" = "200" ] && ok "valid credentials -> 200"  || bad "valid credentials rejected"
fi
[ "$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:$PORT/" || echo 000)" != "200" ] \
                                                       && ok "plain HTTP not served"         || bad "plain HTTP served"

pub="$(docker port "$C" 2>/dev/null)"
echo "published: $pub"
echo "$pub" | grep -vq '127\.0\.0\.1' && bad "a port is published on a non-loopback address" || ok "all published ports are loopback-only"
echo "$pub" | grep -Eq '5901|6081' && bad "VNC/websockify published" || ok "VNC (5901) and websockify (6081) not published"
[ "$(docker inspect -f '{{.HostConfig.Privileged}}' "$C")" = "false" ] && ok "not privileged" || bad "privileged!"
echo "caps added: $(docker inspect -f '{{.HostConfig.CapAdd}}' "$C")  dropped: $(docker inspect -f '{{.HostConfig.CapDrop}}' "$C")"
[ "$(docker exec "$C" id -u)" != "0" ] && ok "runs as non-root" || bad "runs as root"
docker logs "$C" 2>&1 | grep -qiE "password[:=]" && bad "credential-looking text in logs" || ok "no credential-looking text in logs"
docker exec "$C" sh -c 'stat -c "%a %n" /config/auth/* /config/tls/server.key' | awk '{ if ($1!="600") {print "FAIL  perms " $0; f=1} } END{exit f}' \
  && ok "secret files are 0600" || bad "secret file permissions too open"
echo "---- $pass passed, $fail failed"; exit $((fail>0))
