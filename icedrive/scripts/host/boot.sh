#!/bin/sh
# HOST-SIDE. Paste/point a DSM Task Scheduler "Triggered Task > Boot-up" (user: root) at this file.
# Order matters: the shared mount must exist BEFORE the container starts.
# Logs to $DATA_DIR/logs/boot.log.
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/icedrive}"
MOUNT_DIR="${MOUNT_DIR:-$DATA_DIR/mount}"
export MOUNT_DIR
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DATA_DIR/logs" 2>/dev/null
LOG="$DATA_DIR/logs/boot.log"

{
  echo "== $(date) boot =="
  # Clear a stale FUSE mount left by a crash before re-sharing.
  for d in "$MOUNT_DIR"/Mount "$MOUNT_DIR"/MountCrypto; do
    grep -q " $d fuse" /proc/self/mountinfo 2>/dev/null && ! timeout 5 stat "$d" >/dev/null 2>&1 \
      && { echo "stale $d -> lazy unmount"; umount -l "$d"; }
  done
  "$HERE/make-shared.sh"
  # Wait for the Docker daemon (up to 5 min), then start (not rebuild) the container.
  for i in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 5; done
  cd "$DATA_DIR/stack" 2>/dev/null && docker compose up -d
} >>"$LOG" 2>&1
