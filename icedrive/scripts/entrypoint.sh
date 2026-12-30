#!/bin/bash
# Container entrypoint.
# Phase 1 (root, < 1 s): map the app user to ICEDRIVE_WEB_UID/GID (read at RUNTIME from the env file,
#   so they can live in secret.env), then permanently drop to that non-root user. Nothing else runs as root.
# Phase 2 (non-root): bootstrap persistent state and credentials, then start supervisord.
# Never prints passwords. Generated internal secrets (keyring password) go to 0600 files under /config/auth.
set -euo pipefail
umask 077

log() { echo "[entrypoint] $*"; }

if [ "$(id -u)" = "0" ]; then
  uid="${ICEDRIVE_WEB_UID:-}"; gid="${ICEDRIVE_WEB_GID:-}"
  case "$uid" in ''|*[!0-9]*) log "FATAL: ICEDRIVE_WEB_UID must be a number (e.g. from 'id <nas-user>')."; exit 1 ;; esac
  case "$gid" in ''|*[!0-9]*) log "FATAL: ICEDRIVE_WEB_GID must be a number (e.g. from 'id <nas-user>')."; exit 1 ;; esac
  if [ "$uid" -eq 0 ] || [ "$gid" -eq 0 ]; then
    log "FATAL: ICEDRIVE_WEB_UID/GID must not be 0 (root). Use a normal NAS user's ids."; exit 1
  fi
  # Point the pre-created 'icedrive' account at the requested ids (edits only /etc/passwd and /etc/group;
  # no recursive chown, so a FUSE mount under the home directory is never touched).
  getent group "$gid" >/dev/null || groupmod -o -g "$gid" icedrive
  sed -i "s|^icedrive:x:[0-9]*:[0-9]*:|icedrive:x:${uid}:${gid}:|" /etc/passwd
  chown "$uid:$gid" /home/icedrive
  # Docker's log pipes are created for root; supervisor re-opens /dev/stdout later as the app user.
  chown "$uid:$gid" /proc/self/fd/1 /proc/self/fd/2 2>/dev/null || true
  unset ICEDRIVE_WEB_UID ICEDRIVE_WEB_GID
  # Drop privileges for good and shrink the capability bounding set to SYS_ADMIN (needed for FUSE only).
  exec setpriv --reuid="$uid" --regid="$gid" --clear-groups \
       --bounding-set=-setuid,-setgid,-chown,-setpcap --inh-caps=-all \
       /usr/local/bin/entrypoint.sh "$@"
fi

SCREEN="${SCREEN:-1600x900}"
export SCREEN
AUTH=/config/auth
TLS=/config/tls

# --- persistent dirs (volumes) ---
mkdir -p "$AUTH" "$TLS" /config/xdg/config /config/xdg/data /cache/xdg /logs \
         /tmp/runtime /tmp/nginx
chmod 0700 /tmp/runtime "$AUTH" "$TLS"
[ -w /config ] && [ -w /cache ] && [ -w /logs ] \
  || { log "FATAL: /config, /cache and /logs must be writable by uid $(id -u). Fix ownership on the host (see readme.md)."; exit 1; }

# --- GUI credentials: required, no defaults, never logged ---
# Supplied via ICEDRIVE_WEB_USERNAME / ICEDRIVE_WEB_PASSWORD (Portainer stack env or private .env).
# Re-hashed on every start, so rotating the password = change the variable and recreate the container.
[ -n "${ICEDRIVE_WEB_USERNAME:-}" ] || { log "FATAL: ICEDRIVE_WEB_USERNAME is not set."; exit 1; }
[ -n "${ICEDRIVE_WEB_PASSWORD:-}" ] || { log "FATAL: ICEDRIVE_WEB_PASSWORD is not set."; exit 1; }
[ "${#ICEDRIVE_WEB_PASSWORD}" -ge 12 ] || { log "FATAL: ICEDRIVE_WEB_PASSWORD must be at least 12 characters."; exit 1; }
case "$ICEDRIVE_WEB_USERNAME" in *:*|*[[:space:]]*) log "FATAL: ICEDRIVE_WEB_USERNAME must not contain ':' or spaces."; exit 1 ;; esac
printf '%s' "$ICEDRIVE_WEB_PASSWORD" | htpasswd -B -i -c "$AUTH/htpasswd" "$ICEDRIVE_WEB_USERNAME" >/dev/null
# Drop the secret from this process environment so children (the app, the desktop) never inherit it.
unset ICEDRIVE_WEB_PASSWORD
log "GUI login configured for user '$ICEDRIVE_WEB_USERNAME'."

# --- keyring password (protects the stored Icedrive session) ---
if [ ! -s "$AUTH/keyring-pass" ]; then
  head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 32 > "$AUTH/keyring-pass"
  echo >> "$AUTH/keyring-pass"
  log "Created keyring password file (0600)."
fi

# --- self-signed TLS cert (replace with your own by dropping files in /config/tls) ---
if [ ! -s "$TLS/server.crt" ] || [ ! -s "$TLS/server.key" ]; then
  san="DNS:localhost,IP:127.0.0.1${GUI_TLS_SAN:+,$GUI_TLS_SAN}"
  openssl req -x509 -newkey rsa:3072 -nodes -days 3650 \
    -keyout "$TLS/server.key" -out "$TLS/server.crt" \
    -subj "/CN=icedrive" -addext "subjectAltName=$san" >/dev/null 2>&1
  log "Generated self-signed TLS certificate (SAN: $san)."
fi
chmod 0600 "$TLS/server.key" "$AUTH"/* 2>/dev/null || true

# --- diagnostics (no secrets) ---
log "uid=$(id -u) gid=$(id -g) screen=$SCREEN safe_graphics=${SAFE_GRAPHICS:-false} fuse_allow_other=${FUSE_ALLOW_OTHER:-false}"
[ -e /dev/fuse ] && log "/dev/fuse present" || log "WARNING: /dev/fuse missing; the cloud drive cannot mount."
log "Starting services. Icedrive mounts appear at ~/Icedrive/Mount and ~/Icedrive/MountCrypto once connected in the GUI."

exec supervisord -c /etc/supervisor/icedrive.conf
