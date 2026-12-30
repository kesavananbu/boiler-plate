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
loc()  { curl -ks -o /dev/null -m 8 -w '%{redirect_url}' "$@" || true; }
# The base image's web login redirects every unauthenticated request to /login/ (302) and serves nothing else.
anon_blocked() { [ "$(code "$@")" = "302" ] && loc "$@" | grep -q '/login/'; }

anon_blocked "$BASE/"                                    && ok "anonymous / -> login redirect"          || bad "anonymous / not redirected to login"
anon_blocked "$BASE/vnc.html"                            && ok "anonymous /vnc.html -> login redirect"  || bad "anonymous /vnc.html not blocked"
anon_blocked -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "$BASE/websockify" \
                                                         && ok "anonymous websocket -> login redirect"  || bad "anonymous websocket not blocked"
# Real login flow with a cookie jar (the base image's login sets cookies first, then POSTs /login/login).
# The password goes through a 0600 temp file, never the command line.
login_status() {  # $1 = password ; prints the status of GET / after trying to log in
  local jar body; jar="$(mktemp)"; body="$(mktemp)"; chmod 600 "$jar" "$body"
  curl -ks -o /dev/null -m 8 -c "$jar" -b "$jar" "$BASE/" || true
  printf 'username=%s&password=%s' "$U" "$(printf %s "$1" | sed -e 's/%/%25/g' -e 's/&/%26/g' -e 's/+/%2B/g' -e 's/ /%20/g')" > "$body"
  curl -ks -o /dev/null -m 8 -c "$jar" -b "$jar" --data "@$body" "$BASE/login/login" || true
  curl -ks -o /dev/null -m 8 -b "$jar" -w "%{http_code}" "$BASE/" || echo 000
  rm -f "$jar" "$body"
}
[ "$(login_status 'definitely-wrong-pass-123')" != "200" ] && ok "wrong password -> still no access" || bad "wrong password granted access"
if [ -n "${ICEDRIVE_WEB_PASSWORD:-}" ]; then
  [ "$(login_status "$ICEDRIVE_WEB_PASSWORD")" = "200" ] && ok "valid credentials -> access to /" || bad "valid credentials rejected"
fi
[ "$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:$PORT/" || echo 000)" != "200" ] \
                                                         && ok "plain HTTP not served"                  || bad "plain HTTP served"

pub="$(docker port "$C" 2>/dev/null)"
echo "published: $pub"
echo "$pub" | grep -vq '127\.0\.0\.1' && bad "a port is published on a non-loopback address" || ok "all published ports are loopback-only"
echo "$pub" | grep -Eq '5900' && bad "VNC published" || ok "VNC (5900) not published"
[ "$(docker inspect -f '{{.HostConfig.Privileged}}' "$C")" = "false" ] && ok "not privileged" || bad "privileged!"
echo "caps added: $(docker inspect -f '{{.HostConfig.CapAdd}}' "$C")  dropped: $(docker inspect -f '{{.HostConfig.CapDrop}}' "$C")"
# Container starts as root only to map ids, then drops. Verify the REAL service processes.
uids="$(docker exec "$C" sh -c 'for n in Icedrive nginx Xvnc openbox; do for p in $(pgrep -x $n); do stat -c %u /proc/$p; done; done' | sort -u | tr '\n' ' ')"
echo "service process uids: $uids"
{ [ -n "$uids" ] && ! echo "$uids" | grep -qw 0; } && ok "all service processes run as non-root" || bad "a service process runs as root"
cb="$(docker exec "$C" sh -c 'p=$(pgrep -x Icedrive | head -1); grep CapBnd /proc/$p/status' | awk '{print $2}')"
cap="$(docker exec "$C" sh -c 'p=$(pgrep -x Icedrive | head -1); grep CapEff /proc/$p/status' | awk '{print $2}')"
[ "$cap" = "0000000000000000" ] && ok "app has no effective capabilities (CapBnd=$cb)" || bad "app CapEff=$cap (expected 0)"
docker exec "$C" sh -c 'p=$(pgrep -x Icedrive | head -1); tr "\0" "\n" < /proc/$p/environ' | grep -qE '^(ICEDRIVE_WEB_PASSWORD|WEB_AUTHENTICATION_PASSWORD)=' \
  && bad "web password visible in the app's environment" || ok "web password not in the app's environment"
docker logs "$C" 2>&1 | grep -qiE "password[:=]" && bad "credential-looking text in logs" || ok "no credential-looking text in logs"
perms="$(docker exec "$C" sh -c 'p=$(pgrep -x nginx | head -1); exec setpriv --reuid=$(stat -c %u /proc/$p) --regid=$(stat -c %g /proc/$p) --clear-groups sh -c "stat -c \"%a %n\" /config/webauth-htpasswd /config/keyring-pass"' 2>&1)"
echo "$perms" | sed 's/^/  /'
{ [ -n "$perms" ] && ! echo "$perms" | grep -vq '^600 '; } && ok "secret files are 0600" || bad "secret file permissions too open (or unreadable)"
echo "---- $pass passed, $fail failed"; exit $((fail>0))
