#!/bin/sh
# Container entrypoint (runs as root, before the base image's /init). The base image reads USER_ID, GROUP_ID and
# WEB_AUTHENTICATION_* from the container environment at the very start of /init, so the mapping from our
# ICEDRIVE_WEB_* settings (normally from /data/secret.env) has to happen here. Values are never printed.
set -eu
die() { echo "ERROR: $*" >&2; exit 1; }
num() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

num "${ICEDRIVE_WEB_UID:-}" && [ "$ICEDRIVE_WEB_UID" != 0 ] \
  || die "ICEDRIVE_WEB_UID must be a numeric, non-zero uid (see 'id <user>' on the NAS)"
num "${ICEDRIVE_WEB_GID:-}" && [ "$ICEDRIVE_WEB_GID" != 0 ] \
  || die "ICEDRIVE_WEB_GID must be a numeric, non-zero gid (see 'id <user>' on the NAS)"
[ -n "${ICEDRIVE_WEB_USERNAME:-}" ] || die "ICEDRIVE_WEB_USERNAME is not set"
case "$ICEDRIVE_WEB_USERNAME" in *[!A-Za-z0-9._@-]*) die "ICEDRIVE_WEB_USERNAME may only contain letters, digits and . _ @ -" ;; esac
[ "${#ICEDRIVE_WEB_PASSWORD}" -ge 12 ] 2>/dev/null || die "ICEDRIVE_WEB_PASSWORD must be set and at least 12 characters"

export USER_ID="$ICEDRIVE_WEB_UID" GROUP_ID="$ICEDRIVE_WEB_GID"
export WEB_AUTHENTICATION_USERNAME="$ICEDRIVE_WEB_USERNAME" WEB_AUTHENTICATION_PASSWORD="$ICEDRIVE_WEB_PASSWORD"
# Always on, whatever the environment says (image ENV defaults are 0, and a stray override must not disable them).
export SECURE_CONNECTION=1 WEB_AUTHENTICATION=1 WEB_AUTHENTICATION_ALLOW_INSECURE=0
# The base's recursive chown would walk into the FUSE mountpoint; cont-init.d/84-icedrive-ownership.sh does it safely.
export TAKE_CONFIG_OWNERSHIP=0 KEEP_APP_RUNNING=1
echo "icedrive: web login user and app uid/gid ($USER_ID:$GROUP_ID) accepted"
exec "$@"
