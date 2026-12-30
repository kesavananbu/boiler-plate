#!/bin/sh
# HOST-SIDE recovery (root). Safe, ordered, no restart loop:
#  1. report state  2. lazily unmount ONLY stale FUSE mounts  3. restart the container once.
set -u
MOUNT_DIR="${MOUNT_DIR:-/volume1/docker/icedrive/mount}"
C="${CONTAINER:-icedrive}"

echo "container: $(docker inspect -f '{{.State.Status}} / health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$C" 2>&1)"
for m in Mount MountCrypto; do
  d="$MOUNT_DIR/$m"
  if grep -q " $d fuse" /proc/self/mountinfo 2>/dev/null; then
    if timeout 5 stat "$d" >/dev/null 2>&1; then echo "$m: ok"
    else echo "$m: STALE -> umount -l $d"; umount -l "$d" || echo "  (umount failed; stop consumers using it first)"; fi
  else echo "$m: not mounted"; fi
done
[ "${1:-}" = "--restart" ] && { echo "restarting $C"; docker restart "$C"; } \
  || echo "(add --restart to also restart the container)"
