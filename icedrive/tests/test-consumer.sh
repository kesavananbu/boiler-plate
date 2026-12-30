#!/bin/bash
# Test C: independent container reads the REAL Icedrive mount. Run on the NAS host as root/docker user,
# AFTER logging in and connecting the drive in the GUI.
# Usage: ./test-consumer.sh <relative-file-in-cloud> [large-file]
set -u
MOUNT_DIR="${MOUNT_DIR:-/volume1/docker/icedrive/mount}"
ICEDRIVE_WEB_UID="${ICEDRIVE_WEB_UID:?set ICEDRIVE_WEB_UID}"; ICEDRIVE_WEB_GID="${ICEDRIVE_WEB_GID:?set ICEDRIVE_WEB_GID}"; OTHER_UID="${OTHER_UID:-1234}"
SMALL="${1:-}"; LARGE="${2:-}"
run() { docker run --rm "$@"; }
mnt=(--mount "type=bind,source=$MOUNT_DIR/Mount,target=/cloud/icedrive,readonly,bind-propagation=rslave")

echo "== 1. same UID ($ICEDRIVE_WEB_UID): list"
run --user "$ICEDRIVE_WEB_UID:$ICEDRIVE_WEB_GID" "${mnt[@]}" alpine:3.20 sh -c 'timeout 15 ls -lah /cloud/icedrive | head -20'
echo "== 2. different UID ($OTHER_UID): list (expected DENIED unless FUSE_ALLOW_OTHER works)"
run --user "$OTHER_UID:$OTHER_UID" "${mnt[@]}" alpine:3.20 sh -c 'timeout 15 ls /cloud/icedrive >/dev/null && echo ALLOWED || echo DENIED'
echo "== 3. root in consumer (expected DENIED without allow_other)"
run "${mnt[@]}" alpine:3.20 sh -c 'timeout 15 ls /cloud/icedrive >/dev/null && echo ALLOWED || echo DENIED'
[ -n "$SMALL" ] && { echo "== 4. read small file + checksum"; run --user "$ICEDRIVE_WEB_UID:$ICEDRIVE_WEB_GID" "${mnt[@]}" alpine:3.20 sh -c "timeout 60 sha256sum '/cloud/icedrive/$SMALL'"; }
[ -n "$LARGE" ] && { echo "== 5. partial read (first 1 MiB, then 1 MiB at offset 512 MiB)"
  run --user "$ICEDRIVE_WEB_UID:$ICEDRIVE_WEB_GID" "${mnt[@]}" alpine:3.20 sh -c "
    dd if='/cloud/icedrive/$LARGE' bs=1M count=1 2>&1 | tail -1;
    dd if='/cloud/icedrive/$LARGE' bs=1M skip=512 count=1 2>&1 | tail -1"; }
echo "== 6. write attempt on read-only consumer (expected failure)"
run --user "$ICEDRIVE_WEB_UID:$ICEDRIVE_WEB_GID" "${mnt[@]}" alpine:3.20 sh -c 'touch /cloud/icedrive/.t 2>&1 || echo "write blocked (good)"'
