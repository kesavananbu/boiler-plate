#!/bin/sh
# Started by the base image as the (non-root) app user. HOME=/config, so the app's hard-coded
# mountpoints ~/Icedrive/Mount and ~/Icedrive/MountCrypto are /config/Icedrive/{Mount,MountCrypto}.
umask 077
# The app never needs the web-login secrets.
unset ICEDRIVE_WEB_PASSWORD ICEDRIVE_WEB_USERNAME ICEDRIVE_WEB_UID ICEDRIVE_WEB_GID \
      WEB_AUTHENTICATION_PASSWORD WEB_AUTHENTICATION_USERNAME

# Vendor "Safe Graphics" = this env var. Software rendering is the safe default in a container.
export WEBKIT_DISABLE_COMPOSITING_MODE=1
if [ "${SAFE_GRAPHICS:-false}" = "true" ]; then export WEBKIT_DISABLE_DMABUF_RENDERER=1; fi

mkdir -p "$HOME/Icedrive/Mount" "$HOME/Icedrive/MountCrypto" 2>/dev/null || true

# Secret Service for the app's login session: a private D-Bus session + gnome-keyring, unlocked with a
# random per-install passphrase kept in /config (0600). The keyring file itself lives in /config too.
# The encrypted-drive password is NOT stored or unlocked here; that stays a manual action in the GUI.
KP="$HOME/keyring-pass"
[ -s "$KP" ] || { head -c 32 /dev/urandom | base64 > "$KP"; chmod 600 "$KP"; }

echo "[icedrive] launching official Icedrive $(dpkg-query -W -f='${Version}' icedrive 2>/dev/null)"
exec dbus-run-session -- sh -c 'gnome-keyring-daemon --unlock --components=secrets < "$HOME/keyring-pass" >/dev/null && exec /usr/bin/Icedrive'
