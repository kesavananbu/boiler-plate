#!/bin/bash
# Container entrypoint (runs as the non-root icedrive user).
# Bootstraps persistent state and credentials, then starts supervisord.
# Never prints passwords. Generated internal secrets (keyring password) go to 0600 files under /config/auth.
set -euo pipefail
umask 077

SCREEN="${SCREEN:-1600x900}"
export SCREEN
AUTH=/config/auth
TLS=/config/tls

log() { echo "[entrypoint] $*"; }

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
