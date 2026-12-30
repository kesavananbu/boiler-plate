#!/bin/sh
# HOST-SIDE (run as root on the NAS). Makes MOUNT_DIR a *shared* mount point so FUSE mounts
# created inside the icedrive container propagate out to the host and to rslave consumers.
#
#   ./make-shared.sh --check   read-only: report current propagation, change nothing
#   ./make-shared.sh           apply (idempotent)
#
# What it changes (and nothing else): bind-mounts MOUNT_DIR onto itself and marks that
# mount rshared. Not persistent across reboot -> run from a DSM boot-up task (see readme.md).
# It does not touch DSM system files or any other mount.
set -eu
MOUNT_DIR="${MOUNT_DIR:-/volume1/docker/icedrive/mount}"
MODE="${1:-apply}"

# Uses /proc/self/mountinfo (DSM's findmnt may lack the PROPAGATION column).
REAL_DIR="$(readlink -f "$MOUNT_DIR" 2>/dev/null || echo "$MOUNT_DIR")"
# Prints: "<mountpoint> <shared|private|slave>" for the mount that contains MOUNT_DIR (longest prefix).
containing() {
  awk -v d="$REAL_DIR" '
    { mp=$5; if (d==mp || index(d, mp (mp=="/" ? "" : "/"))==1) {
        if (length(mp) >= best) { best=length(mp); bmp=mp; st="private";
          for (i=7;i<=NF && $i!="-";i++) { if ($i ~ /^shared:/) st="shared"; else if ($i ~ /^master:/ && st!="shared") st="slave" } } } }
    END { if (bmp!="") print bmp, st }' /proc/self/mountinfo
}
prop() { containing | awk '{print $2}'; }
ismp() { [ "$(containing | awk '{print $1}')" = "$REAL_DIR" ]; }

echo "MOUNT_DIR=$MOUNT_DIR"
[ -d "$MOUNT_DIR" ] || { echo "Directory missing. Create it first: mkdir -p $MOUNT_DIR"; exit 1; }
echo "containing mount: $(containing | awk '{print $1}')"
echo "is own mountpoint: $(ismp && echo yes || echo no)   propagation: $(prop)"

[ "$MODE" = "--check" ] && exit 0
[ "$(id -u)" = "0" ] || { echo "Run as root."; exit 1; }

ismp || { echo "+ mount --bind $MOUNT_DIR $MOUNT_DIR"; mount --bind "$MOUNT_DIR" "$MOUNT_DIR"; }
case "$(prop)" in
  *shared*) echo "already shared" ;;
  *) echo "+ mount --make-rshared $MOUNT_DIR"; mount --make-rshared "$MOUNT_DIR" ;;
esac
echo "result: propagation=$(prop)"
