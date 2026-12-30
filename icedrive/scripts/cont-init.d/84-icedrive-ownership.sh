#!/bin/sh
# Replaces the base image's recursive "take ownership of /config" (TAKE_CONFIG_OWNERSHIP=0). It must not
# walk into the FUSE mountpoint: after an unclean stop that path can be a stale mount that blocks stat.
set -eu
u="$ICEDRIVE_WEB_UID"; g="$ICEDRIVE_WEB_GID"
chown "$u:$g" /config
timeout 120 find /config -xdev -mindepth 1 -path /config/Icedrive -prune -o -exec chown -h "$u:$g" {} + 2>/dev/null || true
mkdir -p /config/Icedrive 2>/dev/null || true
timeout 10 chown "$u:$g" /config/Icedrive 2>/dev/null || true   # the dir itself only, never its contents
