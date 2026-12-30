# Icedrive Desktop 4 (official Linux DEB) with a browser GUI (noVNC) that
# enforces its own authentication + TLS inside the container.
#
# Build layout (why it is split): a failed RUN is never cached, so anything flaky must not share a
# layer with the big package install. Stage "fetch" = small, network-flaky download + verification.
# The final stage's heavy apt layer (~700 MB) does not depend on the Icedrive version/hash, so a failed
# or repeated download never repeats it, and updating Icedrive reuses it.
#
# Base image pinned by digest (ubuntu:24.04 as of 2026-12-29).

# ---------- stage 1: fetch + verify the official DEB (small, cheap to retry) ----------
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS fetch
# Pinned version + SHA256, build fails on any mismatch. The vendor publishes no checksums and
# re-uploads files under the same name, so the hash below was computed by us. To update, see readme.md.
ARG ICEDRIVE_VERSION=4.0.14
ARG ICEDRIVE_SHA256=7c9fa5a4a0b2433bae6d9e26a4f854c3d0221050e822cd0330f3e5a438b55201
ARG ICEDRIVE_URL=https://cdn.icedrive.net/static/apps/linux/Icedrive_${ICEDRIVE_VERSION}_amd64.deb
RUN apt-get -o Acquire::Retries=5 update \
    && apt-get -o Acquire::Retries=5 install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
RUN set -eu; \
    curl -fsSL --retry 6 --retry-all-errors --retry-delay 3 -o /icedrive.deb "$ICEDRIVE_URL"; \
    echo "${ICEDRIVE_SHA256}  /icedrive.deb" | sha256sum -c - \
      || { echo "FATAL: SHA256 mismatch for Icedrive DEB. The vendor file changed or the URL is wrong. Refusing to build." >&2; exit 1; }; \
    got="$(dpkg-deb -f /icedrive.deb Version 2>/dev/null || true)"; \
    [ "$got" = "$ICEDRIVE_VERSION" ] \
      || { echo "FATAL: DEB version '$got' != expected $ICEDRIVE_VERSION" >&2; exit 1; }

# ---------- stage 2: runtime image ----------
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

# One heavy layer: all packages INCLUDING the Icedrive DEB's own dependencies (fuse3, WebKitGTK 4.1,
# GTK 3, appindicator), so installing the DEB later needs no `apt-get update` and no download.
# Acquire::Retries retries individual package downloads on flaky connections.
RUN apt-get -o Acquire::Retries=5 update && apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
      ca-certificates curl openssl apache2-utils procps psmisc \
      tigervnc-standalone-server novnc websockify \
      nginx-light supervisor \
      dbus dbus-x11 gnome-keyring libsecret-tools \
      xfce4-session xfwm4 xfce4-panel xfdesktop4 xfce4-settings xfce4-terminal thunar \
      fonts-dejavu-core adwaita-icon-theme \
      fuse3 libwebkit2gtk-4.1-0 libgtk-3-0 libayatana-appindicator3-1 \
    && rm -rf /var/lib/apt/lists/*

# Install the verified DEB. Its dependencies are already present, so this is offline and quick.
COPY --from=fetch /icedrive.deb /tmp/icedrive.deb
RUN apt-get install -y --no-install-recommends /tmp/icedrive.deb \
    && rm -f /tmp/icedrive.deb

# Placeholder ids for the 'icedrive' account. At container start the entrypoint re-maps it to
# ICEDRIVE_WEB_UID/ICEDRIVE_WEB_GID (read from the env file at runtime) and drops root.
ARG PUID=1000
ARG PGID=1000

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
