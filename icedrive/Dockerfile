# Icedrive Desktop 4 (official Linux DEB) with a browser GUI (noVNC) that
# enforces its own authentication + TLS inside the container.
#
# Base image pinned by digest (ubuntu:24.04 as of 2026-12-29).
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

# --- Icedrive artifact: pinned version + SHA256, build fails on any mismatch ---
# The vendor publishes no checksums and re-uploads files under the same name,
# so the hash below was computed by us. To update, see readme.md.
ARG ICEDRIVE_VERSION=4.0.14
ARG ICEDRIVE_SHA256=7c9fa5a4a0b2433bae6d9e26a4f854c3d0221050e822cd0330f3e5a438b55201
ARG ICEDRIVE_URL=https://cdn.icedrive.net/static/apps/linux/Icedrive_${ICEDRIVE_VERSION}_amd64.deb

# Placeholder ids for the 'icedrive' account. At container start the entrypoint re-maps it to
# ICEDRIVE_WEB_UID/ICEDRIVE_WEB_GID (read from the env file at runtime) and drops root.
ARG PUID=1000
ARG PGID=1000

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl openssl apache2-utils procps psmisc \
      tigervnc-standalone-server novnc websockify \
      nginx-light supervisor \
      dbus dbus-x11 gnome-keyring libsecret-tools \
      xfce4-session xfwm4 xfce4-panel xfdesktop4 xfce4-settings xfce4-terminal thunar \
      fonts-dejavu-core adwaita-icon-theme \
      fuse3 \
    && rm -rf /var/lib/apt/lists/*

# Download the official DEB, verify, check it is the version we asked for,
# then install (pulls libwebkit2gtk-4.1-0, libgtk-3-0, libayatana-appindicator3-1, fuse3).
RUN set -eu; \
    curl -fsSL --retry 6 --retry-all-errors --retry-delay 3 -o /tmp/icedrive.deb "$ICEDRIVE_URL"; \
    echo "${ICEDRIVE_SHA256}  /tmp/icedrive.deb" | sha256sum -c - \
      || { echo "FATAL: SHA256 mismatch for Icedrive DEB. The vendor file changed or the URL is wrong. Refusing to build." >&2; exit 1; }; \
    got="$(dpkg-deb -f /tmp/icedrive.deb Version)"; \
    [ "$got" = "$ICEDRIVE_VERSION" ] \
      || { echo "FATAL: DEB version $got != expected $ICEDRIVE_VERSION" >&2; exit 1; }; \
    apt-get update; apt-get install -y --no-install-recommends /tmp/icedrive.deb; \
    rm -rf /tmp/icedrive.deb /var/lib/apt/lists/*

# Ubuntu 24.04 ships a uid-1000 "ubuntu" user; replace it with ours.
RUN (userdel -r ubuntu 2>/dev/null || true) && (groupdel ubuntu 2>/dev/null || true) \
    && (getent group "$PGID" >/dev/null || groupadd -g "$PGID" icedrive) \
    && useradd -m -u "$PUID" -g "$PGID" -d /home/icedrive -s /bin/bash icedrive \
    && mkdir -p /config /cache /logs \
    && chown "$PUID:$PGID" /config /cache /logs

# FUSE: allow non-root mounts to request allow_other (needed only if the
# fusermount3 shim below is enabled). Shim: the app mounts with
# "default_permissions,auto_unmount" and NO allow_other, so by default only its
# own UID can read the mount. When FUSE_ALLOW_OTHER=true the shim appends
# allow_other to the options the app passes to fusermount3. The official app
# still performs and owns the mount.
RUN echo "user_allow_other" >> /etc/fuse.conf \
    && dpkg-divert --local --rename --add /usr/bin/fusermount3
COPY scripts/fusermount3-shim.sh /usr/bin/fusermount3
RUN chmod 0755 /usr/bin/fusermount3 && chmod u+s /usr/bin/fusermount3.distrib \
    && ln -sf /usr/bin/fusermount3 /usr/bin/fusermount

# Landing page served (behind auth) at "/": opens noVNC auto-connected and resizing to the window.
RUN printf '%s\n' '<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=vnc.html?autoconnect=true&resize=remote&path=websockify">' \
    > /usr/share/novnc/autoconnect.html
COPY config/nginx.conf /etc/nginx/icedrive.conf
COPY config/supervisord.conf /etc/supervisor/icedrive.conf
COPY scripts/entrypoint.sh scripts/icedrive.sh scripts/healthcheck.sh \
     scripts/validate-mounts.sh /usr/local/bin/
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/icedrive.sh \
      /usr/local/bin/healthcheck.sh /usr/local/bin/validate-mounts.sh

# No USER directive: entrypoint.sh starts as root only to map ids, then drops to the app user.
ENV HOME=/home/icedrive \
    XDG_CONFIG_HOME=/config/xdg/config \
    XDG_DATA_HOME=/config/xdg/data \
    XDG_CACHE_HOME=/cache/xdg \
    XDG_RUNTIME_DIR=/tmp/runtime \
    DISPLAY=:1

# Only the TLS+auth endpoint is exposed. VNC (5901) and websockify (6081) listen on 127.0.0.1 inside the container.
EXPOSE 8443
HEALTHCHECK --interval=30s --timeout=10s --start-period=90s --retries=3 \
  CMD /usr/local/bin/healthcheck.sh
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
