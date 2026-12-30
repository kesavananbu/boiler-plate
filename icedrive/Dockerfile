# Official Icedrive Desktop 4 (Linux) in a browser, on jlesage/baseimage-gui.
# The base image provides: Xvnc + Openbox + noVNC + nginx (HTTPS), the web login page, runtime
# uid/gid mapping and a process supervisor. This file only adds what Icedrive needs:
# WebKitGTK, a Secret Service keyring, FUSE, and the pinned, checksum-verified vendor .deb.
#
# Pin the base by digest for reproducible builds (Dependabot can bump it); keep the tag for readability.
ARG BASE_IMAGE=jlesage/baseimage-gui:ubuntu-24.04-v4.15.4@sha256:c20071b2ea635a80fbf0ceba3cfae40c1478a5426c8c6c329230dc7e3248847e

# ---- Stage 1: fetch + verify the vendor package. A failed/flaky download never repeats the apt layer below.
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS fetch
ARG ICEDRIVE_VERSION=4.0.14
ARG ICEDRIVE_SHA256=7c9fa5a4a0b2433bae6d9e26a4f854c3d0221050e822cd0330f3e5a438b55201
ARG ICEDRIVE_URL=https://cdn.icedrive.net/static/apps/linux/Icedrive_${ICEDRIVE_VERSION}_amd64.deb
RUN apt-get -o Acquire::Retries=5 update \
 && apt-get -o Acquire::Retries=5 install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL --retry 6 --retry-all-errors --retry-delay 3 -o /icedrive.deb "$ICEDRIVE_URL" \
 && echo "$ICEDRIVE_SHA256  /icedrive.deb" | sha256sum -c - \
 || { echo "FATAL: download or SHA256 check failed for $ICEDRIVE_URL" >&2; exit 1; }
RUN [ "$(dpkg-deb -f /icedrive.deb Version)" = "$ICEDRIVE_VERSION" ] \
 || { echo "FATAL: .deb version does not match ICEDRIVE_VERSION=$ICEDRIVE_VERSION" >&2; exit 1; }

# ---- Stage 2: runtime
FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive

# The base ships /etc/passwd, /etc/group, /etc/shadow and /var/log as symlinks that are only filled in at
# container start, so package maintainer scripts fail at build time. Provide stock files for the install
# only; they are removed again below and the base regenerates them at runtime.
COPY --from=fetch /etc/passwd /tmp/.passwd
COPY --from=fetch /etc/group  /tmp/.group
COPY --from=fetch /etc/shadow /tmp/.shadow
RUN mkdir -p /config/log

# One heavy layer (WebKitGTK/Mesa), cached across rebuilds.
RUN apt-get -o Acquire::Retries=5 update \
 && apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
      ca-certificates curl procps dbus dbus-x11 gnome-keyring libsecret-tools fuse3 \
      libwebkit2gtk-4.1-0 libgtk-3-0 libayatana-appindicator3-1 adwaita-icon-theme fonts-dejavu-core \
 && rm -rf /var/lib/apt/lists/*

# Vendor package: offline install from the verified file (its deps are already present).
COPY --from=fetch /icedrive.deb /tmp/icedrive.deb
RUN apt-get install -y --no-install-recommends /tmp/icedrive.deb \
 && rm -rf /tmp/icedrive.deb /var/lib/apt/lists/* /tmp/.passwd /tmp/.group /tmp/.shadow /config/log

# fusermount3 shim: pass-through unless FUSE_ALLOW_OTHER=true (appends allow_other). Real binary stays setuid.
RUN echo user_allow_other >> /etc/fuse.conf \
 && dpkg-divert --local --rename --add /usr/bin/fusermount3 \
 && chmod u+s /usr/bin/fusermount3.distrib
COPY scripts/fusermount3-shim.sh /usr/bin/fusermount3
COPY scripts/startapp.sh /startapp.sh
COPY scripts/entrypoint.sh /usr/local/bin/icedrive-entrypoint.sh
COPY scripts/healthcheck.sh scripts/validate-mounts.sh /usr/local/bin/
COPY scripts/cont-init.d/ /etc/cont-init.d/
RUN chmod 0755 /usr/bin/fusermount3 /startapp.sh /usr/local/bin/icedrive-entrypoint.sh /usr/local/bin/healthcheck.sh /usr/local/bin/validate-mounts.sh /etc/cont-init.d/*-icedrive-*.sh

# HTTPS + web login are forced ON by scripts/entrypoint.sh at every start: the base image bakes
# SECURE_CONNECTION=0 and WEB_AUTHENTICATION=0 into its ENV, and image ENV beats /etc/cont-env.d, so
# set-cont-env cannot turn them on here. Credentials and the uid/gid also come from there (ICEDRIVE_WEB_*).
RUN set-cont-env APP_NAME "Icedrive"

ARG ICEDRIVE_VERSION=4.0.14
LABEL org.opencontainers.image.title="icedrive-desktop" \
      org.opencontainers.image.description="Official Icedrive Desktop ${ICEDRIVE_VERSION} behind HTTPS + web login (local build, not published)"
ENTRYPOINT ["/usr/local/bin/icedrive-entrypoint.sh"]
CMD ["/init"]
HEALTHCHECK --interval=30s --timeout=10s --start-period=90s --retries=3 CMD /usr/local/bin/healthcheck.sh
