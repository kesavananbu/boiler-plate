# Icedrive Desktop 4 in Docker (browser GUI + native FUSE drive)

Runs the **official Icedrive Desktop 4 Linux app** (DEB, pinned + SHA256-verified) in a container and
exposes its real GUI through a browser (noVNC), on top of [jlesage/baseimage-gui](https://github.com/jlesage/docker-baseimage-gui)
(Xvnc, Openbox, noVNC, nginx/TLS, web login and uid mapping are maintained upstream; this folder only adds Icedrive, WebKitGTK, a keyring and FUSE). The app itself creates the FUSE cloud drive; nothing
here re-implements it (no rclone/WebDAV/custom client).

> **Status: proof of concept.** Verified on Docker Desktop (Linux VM): image builds (~790 MB), all services start,
> the official app's sign-in screen renders, 14/14 authentication/security tests pass, bad settings fail at start. **Not yet verified** (needs your NAS and an Icedrive login):
> actual FUSE mounting, mount propagation on DSM, cross-container reads, reboot persistence,
> File Station, GUI rendering/login, encrypted-drive behaviour.

## Security model (container-enforced, independent of NPM/Authentik)

| Layer | Behaviour |
|---|---|
| Entry point | One HTTPS port (5800 in the container). Not published by default; reach it from NPM over the `internal` network (`https://icedrive:5800`) or publish on **`127.0.0.1` only** (see the commented `ports:` in the compose file) |
| Authentication | The base image's web login page: **every path including the websocket redirects to `/login/` until you sign in** (bcrypt hash in `/config/webauth-htpasswd`, session token 24 h). HTTPS and the login are forced on by `scripts/entrypoint.sh` on every start; there is no default password |
| Credentials | `ICEDRIVE_WEB_USERNAME` / `ICEDRIVE_WEB_PASSWORD` (min 12 chars) come from the env file (`/data/secret.env`, the Portainer data folder). The container refuses to start without them. The Icedrive app process never sees them; they are **never logged**. They are visible to anyone who can run `docker inspect` (root/docker group) |
| VNC | Unix socket inside the container; the VNC port 5900 is never published |
| TLS | Self-signed cert generated on first start in `/config/certs` (replace it there with your own if you like) |
| Process user | Starts as root for a moment so the base image's init can map its app user to `ICEDRIVE_WEB_UID:ICEDRIVE_WEB_GID`, then **every service and the app run as that non-root user** (no effective capabilities). Ids 0/non-numeric are rejected. Not privileged |
| Logs | no credentials echoed |

Limits: the login page has no account lockout, so the password must stay long/random.
`no-new-privileges` is intentionally **not** set: the setuid `fusermount3` helper needs it off.
`security_opt: apparmor=unconfined` is also required on DSM: Docker's default AppArmor profile denies `mount(2)` even with `SYS_ADMIN`, so the app's FUSE mount fails without it (verified with a bare FUSE mount test). It only lifts AppArmor for this container.
`SYS_ADMIN` is broad; it is the minimum that lets a non-root FUSE mount work without `privileged`. The other added
capabilities (`CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `KILL`, `SETUID`, `SETGID`, `SETPCAP`, `NET_BIND_SERVICE`) are what the base
image's root init needs; each was found by running with `cap_drop: ALL` and adding only what failed.

Optional: put NPM (+ Authentik) in front as a *second* layer: scheme **https**, host `icedrive`, port `5800` (same `internal`
network), ignore the self-signed cert, **Websockets Support on**. Expect two logins (Authentik, then the container's).

## What the official app does (from the DEB binary, v4.0.14; verified by inspection)

* Mount points are hard-coded (`HOME=/config` here, so `/config/Icedrive/...`): `~/Icedrive/Mount` (personal) and `~/Icedrive/MountCrypto` (encrypted). No setting to change them yet (the vendor said "soon" on 2026-12-07).
* Mount options contain `subtype=icedrive,auto_unmount,default_permissions` and **no `allow_other`**. Consequence: by default only the mounting UID can read it; other UIDs, **even root**, get denied.
* The login is stored in the **Secret Service keyring** (D-Bus). The container runs a private D-Bus session with `gnome-keyring` unlocked by a random passphrase kept in `/config/keyring-pass` (0600); the keyring file lives in `/config/xdg`.
* "Safe Graphics" = `WEBKIT_DISABLE_COMPOSITING_MODE=1` (set `SAFE_GRAPHICS=true`).
* DEB depends on `fuse3`, `libayatana-appindicator3-1`, `libwebkit2gtk-4.1-0`, `libgtk-3-0`.
* The vendor ships no checksums and has replaced files under the same URL. Hence our own pinned SHA256.

## Install on the NAS

Put these four keys in `/data/secret.env` (the Portainer data folder, same as the other stacks here). That file is
loaded by compose at runtime and is never committed:

```
ICEDRIVE_WEB_USERNAME=<gui login name>
ICEDRIVE_WEB_PASSWORD=<min 12 chars, long and random>
ICEDRIVE_WEB_UID=<numeric uid of a normal NAS user; `id <user>`; never 0>
ICEDRIVE_WEB_GID=<numeric gid; `id <user>`>
```
Use another file with `ICEDRIVE_SECRET_ENV=/path/to/file`. Non-secret options (`DATA_DIR`, `MOUNT_DIR`, `GUI_PORT`, ...) are
in `.env.example` and are optional.

```sh
# 1. folders, owned by the same uid:gid you put in secret.env
mkdir -p /volume1/docker/icedrive/{config,mount}
chown -R <uid>:<gid> /volume1/docker/icedrive/{config,mount}
# 2. (host) make the mount dir shared, see "Mount sharing"
sudo MOUNT_DIR=/volume1/docker/icedrive/mount sh scripts/host/make-shared.sh --check
# 3. deploy: Portainer "Repository" stack (compose path icedrive/docker-compose.yml), or on the NAS:
docker compose build && docker compose up -d      # builds locally, never pulls or publishes
```
Open the GUI (via NPM, or uncomment `ports:` and use `https://127.0.0.1:6443` from the NAS / an SSH tunnel `ssh -L 6443:127.0.0.1:6443 nas`) and
log in with `ICEDRIVE_WEB_USERNAME`/`ICEDRIVE_WEB_PASSWORD`. Then sign in to Icedrive and enable "connect at launch".
The app's cache lives under `/config/xdg/cache` (in the `config` volume) unless you change it in Settings.
Rotate the GUI password: edit `secret.env` and recreate the container (`docker compose up -d --force-recreate`).

## Backup & Sync without the virtual drive (optional)

To back up a NAS folder to Icedrive without connecting the drive, set `BACKUP_DIR` (Portainer stack environment, or a
git-ignored `.env`) to the folder, for example `/volume1/homes/<user>/Backups`, and redeploy. It appears inside the container
at `/backup`, read-only by default (`BACKUP_READ_ONLY=false` to allow writes). In the app, add `/backup` as the local folder
for Backup & Sync. The folder must be readable by `ICEDRIVE_WEB_UID`. Not tested with a real account yet. Unset,
`BACKUP_DIR` falls back to an empty `/volume1/docker/icedrive/backup`. Do not put the real path or your username in the compose file.

## Mount sharing (the critical part: untested on DSM)

Container mounts only reach the host/other containers through **shared bind propagation**:

1. `scripts/host/make-shared.sh` turns `MOUNT_DIR` into its own mount and marks it `rshared` (root, idempotent, `--check` is read-only). Not persistent: run `scripts/host/boot.sh` from DSM Task Scheduler (Triggered task > Boot-up, root).
2. The icedrive container binds `MOUNT_DIR` to `/config/Icedrive` (the app's `~/Icedrive`) with `rshared`. The app's mounts then appear at `MOUNT_DIR/Mount` and `MOUNT_DIR/MountCrypto` on the host.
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
* **Backups:** back up `config/` (contains keyring, credential hash, app cache; treat as secret).
* **Updating the base image:** bump the `BASE_IMAGE` tag **and** digest in the Dockerfile (releases: <https://github.com/jlesage/docker-baseimage-gui/releases>), rebuild, rerun `tests/test-auth.sh`. The base bakes `SECURE_CONNECTION=0`/`WEB_AUTHENTICATION=0` into its image ENV, which is why `scripts/entrypoint.sh` forces them on; the test suite fails if that ever stops working.
* **Black window:** `SAFE_GRAPHICS=true`.

## Known limitations / open questions

* Cloud-mount performance is not local-disk: expect poor random access for Jellyfin-type workloads (to be measured).
* Encrypted-drive key storage, cache plaintext handling, and lock/unlock semantics are **undocumented by the vendor**; do not assume NAS-side protection of cached plaintext.
* No automatic unlocking of the encrypted drive is configured.
* Linux sign-in problems ("security check took too long") were still being reported on 4.0.13.
* Lifetime plans cannot use Icedrive's own SFTP/WebDAV/DLNA servers (subscription-only).
