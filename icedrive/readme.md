# Icedrive Desktop 4 in Docker (browser GUI + native FUSE drive)

Runs the **official Icedrive Desktop 4 Linux app** (DEB, pinned + SHA256-verified) in a container and
exposes its real GUI through a browser (noVNC). The app itself creates the FUSE cloud drive; nothing
here re-implements it (no rclone/WebDAV/custom client).

> **Status: proof of concept.** Verified on Docker Desktop (Linux VM): image builds, all services start,
> the official app runs, authentication tests pass. **Not yet verified** (needs your NAS and an Icedrive login):
> actual FUSE mounting, mount propagation on DSM, cross-container reads, reboot persistence,
> File Station, GUI rendering/login, encrypted-drive behaviour.

## Security model (container-enforced, independent of NPM/Authentik)

| Layer | Behaviour |
|---|---|
| Entry point | One TLS port (8443 in container), published **only on `127.0.0.1:${GUI_PORT}`** |
| Authentication | nginx inside the container: **mandatory HTTP basic auth on every path incl. websocket**, bcrypt hash, no default password |
| Credentials | `ICEDRIVE_WEB_USERNAME` / `ICEDRIVE_WEB_PASSWORD` (min 12 chars) come from the Portainer stack environment or a private, git-ignored `.env`. Compose refuses to start without them. Re-hashed (bcrypt) on each start and removed from the process environment; **never logged**. They are visible to anyone who can run `docker inspect` (root/docker group) |
| VNC / websockify | Bound to `127.0.0.1` *inside* the container, never published |
| TLS | Self-signed cert generated on first start (drop your own `server.crt`/`server.key` in `config/tls/`) |
| Process user | Non-root (`ICEDRIVE_WEB_UID:ICEDRIVE_WEB_GID`, never 0), `cap_drop: ALL`, only `SYS_ADMIN` added, not privileged |
| Logs | nginx access log disabled; no credentials echoed |

Limits: basic auth has no lockout (only a coarse rate limit), so the password must stay long/random.
`no-new-privileges` is intentionally **not** set: the setuid `fusermount3` helper needs it off.
`SYS_ADMIN` is broad; it is the minimum that lets a non-root FUSE mount work without `privileged`.

Optional: put NPM (+ Authentik) in front as a *second* layer. NPM runs with `network_mode: host`, so point it at
`https://127.0.0.1:6443` (scheme **https**, ignore the self-signed cert, **Websockets Support on**). Expect two
logins (Authentik, then the container's basic auth).

## What the official app does (from the DEB binary, v4.0.14; verified by inspection)

* Mount points are hard-coded: `~/Icedrive/Mount` (personal) and `~/Icedrive/MountCrypto` (encrypted). No setting to change them yet (the vendor said "soon" on 2026-12-07).
* Mount options contain `subtype=icedrive,auto_unmount,default_permissions` and **no `allow_other`**. Consequence: by default only the mounting UID can read it; other UIDs, **even root**, get denied.
* The login is stored in the **Secret Service keyring** (D-Bus). The container runs `gnome-keyring` unlocked with a random password kept in `config/auth/keyring-pass` (0600).
* "Safe Graphics" = `WEBKIT_DISABLE_COMPOSITING_MODE=1` (set `SAFE_GRAPHICS=true`).
* DEB depends on `fuse3`, `libayatana-appindicator3-1`, `libwebkit2gtk-4.1-0`, `libgtk-3-0`.
* The vendor ships no checksums and has replaced files under the same URL. Hence our own pinned SHA256.

## Install on the NAS

Required variables (no defaults, nothing is committed): `ICEDRIVE_WEB_USERNAME`, `ICEDRIVE_WEB_PASSWORD`,
`ICEDRIVE_WEB_UID`, `ICEDRIVE_WEB_GID`. Set them as environment variables of the **Portainer stack**
(same way the other stacks here use `${UID}`/`${GID}`), or in a private `.env` copied from `.env.example`.
Get the ids with `id <nas-user>` (use a normal user, not root).

```sh
# 1. folders (use your ICEDRIVE_WEB_UID:ICEDRIVE_WEB_GID)
mkdir -p /volume1/docker/icedrive/{config,cache,logs,mount,stack}
chown -R <uid>:<gid> /volume1/docker/icedrive/{config,cache,logs,mount}
# 2. copy this folder's contents to /volume1/docker/icedrive/stack, then:
cd /volume1/docker/icedrive/stack && cp .env.example .env && chmod 600 .env   # fill the 4 variables
# 3. (host) make the mount dir shared, see "Mount sharing"
sudo MOUNT_DIR=/volume1/docker/icedrive/mount sh scripts/host/make-shared.sh --check
# 4. build locally (never published) and start
docker compose build && docker compose up -d
```
Open `https://127.0.0.1:6443` (from the NAS, or via SSH tunnel `ssh -L 6443:127.0.0.1:6443 nas`) and log in with
`ICEDRIVE_WEB_USERNAME`/`ICEDRIVE_WEB_PASSWORD`. Then sign in to Icedrive, point the **virtual drive cache location**
to `/cache` in Settings, and enable "connect at launch".
Rotate the GUI password: change the variable and `docker compose up -d --force-recreate`.

## Mount sharing (the critical part: untested on DSM)

Container mounts only reach the host/other containers through **shared bind propagation**:

1. `scripts/host/make-shared.sh` turns `MOUNT_DIR` into its own mount and marks it `rshared` (root, idempotent, `--check` is read-only). Not persistent: run `scripts/host/boot.sh` from DSM Task Scheduler (Triggered task > Boot-up, root).
2. The icedrive container binds `MOUNT_DIR` to `~/Icedrive` with `rshared`. The app's mounts then appear at `MOUNT_DIR/Mount` and `MOUNT_DIR/MountCrypto` on the host.
3. Consumers bind `MOUNT_DIR/Mount` **read-only with `rslave`** (see `docker-compose.consumer-example.yml`). Keep personal and encrypted separate: only bind the one you need.
4. **Permissions:** run consumers as the same `ICEDRIVE_WEB_UID:ICEDRIVE_WEB_GID`. For other UIDs try `FUSE_ALLOW_OTHER=true` (a documented `fusermount3` shim adds `allow_other`; the app still does the mount). This is **unproven**; if the app or kernel rejects it, use the fallback below.

Fallback (Docker-only, no DSM changes): serve the existing mount from inside the icedrive container (same UID) over a read-only NFS/SMB/SFTP gateway on the `internal` network. Not built yet; decide after the PoC results.

## Proof-of-concept checklist (run in this order)

```sh
sudo sh scripts/host/make-shared.sh --check            # propagation of MOUNT_DIR
docker exec icedrive healthcheck.sh                    # gui/auth/process state
ICEDRIVE_WEB_USERNAME=<user> ICEDRIVE_WEB_PASSWORD='<pw>' sh tests/test-auth.sh                  # Test E
# log in + connect drive in the GUI, then:
docker exec icedrive validate-mounts.sh                # inside the container
sudo sh scripts/host/recover.sh                        # state report only
sudo sh tests/test-consumer.sh <file> [large-file]     # Test C: same UID, other UID, root, partial read
```

## Operations

* **Health:** `docker inspect -f '{{.State.Health.Status}}' icedrive`; detail via `docker exec icedrive healthcheck.sh` (reports gui/auth, processes, mount state; a not-yet-logged-in app is *not* unhealthy).
* **Recover stale mount / crash:** `sudo sh scripts/host/recover.sh --restart` (lazy-unmounts only stale FUSE mounts, then one restart).
* **Update Icedrive:** get the new DEB URL from `https://icedrive.net/apps/desktop-laptop`, download it, `sha256sum` it, review `dpkg-deb -I`, set `ICEDRIVE_VERSION`/`ICEDRIVE_SHA256` in `.env`, rebuild. The build fails on any hash/version mismatch. The app may self-update inside the container; updates are not persisted across image rebuilds (unverified whether it self-updates on Linux).
* **Backups:** back up `config/` (contains keyring + credentials hashes; treat as secret). `cache/` is disposable.
* **Black window:** `SAFE_GRAPHICS=true`.

## Known limitations / open questions

* Cloud-mount performance is not local-disk: expect poor random access for Jellyfin-type workloads (to be measured).
* Encrypted-drive key storage, cache plaintext handling, and lock/unlock semantics are **undocumented by the vendor**; do not assume NAS-side protection of cached plaintext.
* No automatic unlocking of the encrypted drive is configured.
* Linux sign-in problems ("security check took too long") were still being reported on 4.0.13.
* Lifetime plans cannot use Icedrive's own SFTP/WebDAV/DLNA servers (subscription-only).
