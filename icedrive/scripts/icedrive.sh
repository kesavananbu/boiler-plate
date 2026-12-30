#!/bin/bash
# Starts the official Icedrive app once its prerequisites exist (X display, D-Bus, Secret Service).
set -u
umask 077
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/tmp/runtime/bus}"

for i in $(seq 1 60); do
  [ -S /tmp/.X11-unix/X1 ] && [ -S /tmp/runtime/bus ] && break
  sleep 1
done
[ -S /tmp/.X11-unix/X1 ] || { echo "[icedrive] X display never came up"; exit 1; }
[ -S /tmp/runtime/bus ] || { echo "[icedrive] D-Bus session never came up"; exit 1; }

# Wait for the Secret Service so the login can be persisted (needs an unlocked keyring).
for i in $(seq 1 30); do
  dbus-send --session --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus.NameHasOwner string:org.freedesktop.secrets 2>/dev/null | grep -q 'boolean true' && break
  sleep 1
done

# Optional: the vendor's "Open with Safe Graphics" action is exactly this env var.
if [ "${SAFE_GRAPHICS:-false}" = "true" ]; then
  export WEBKIT_DISABLE_COMPOSITING_MODE=1
  export WEBKIT_DISABLE_DMABUF_RENDERER=1
fi

# Mount points: the app hard-codes ~/Icedrive/Mount and ~/Icedrive/MountCrypto.
mkdir -p "$HOME/Icedrive/Mount" "$HOME/Icedrive/MountCrypto" 2>/dev/null || true

echo "[icedrive] launching official Icedrive $(dpkg-query -W -f='${Version}' icedrive 2>/dev/null)"
exec /usr/bin/Icedrive >>/logs/icedrive.log 2>&1
