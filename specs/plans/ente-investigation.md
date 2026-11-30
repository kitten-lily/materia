# Ente Photos feasibility

Investigation date: 2026-11-30. Investigation only: no component, vault or
host changes.

## Recommendation

Feasible, with one real unknown: **the Storage Box has no S3 API.** Hetzner
sells S3 as a separate product (Object Storage). A Storage Box speaks
SFTP/SCP, FTP(S), SMB/CIFS, WebDAV, rsync and borg only. To use the box
for Ente, an S3 gateway has to sit in front of it.

Proposed shape:

| Piece | Host | Notes |
|---|---|---|
| `museum` (Ente API) + Postgres | bow | Same pattern as silentsuite/pinepods. Its DB is dumped by `db-dump` and backed up by restic. |
| Ente web apps (photos, accounts, albums) | bow | One `ghcr.io/ente-io/web` container serves all the apps on separate ports. |
| S3 gateway (Garage) | **flutterina** | `data_dir` on an SMB mount of a new Storage Box subaccount. `metadata_dir` on a local named volume. |

Why put the gateway on flutterina, not bow: Ente clients upload and download
the encrypted files **directly** to the S3 endpoint through presigned URLs.
Museum only hands out the URLs. With Garage on flutterina, the photo bytes go
client → Pangolin/Traefik → Garage → Storage Box, all inside hel1. They never
cross bow's home uplink. If Garage ran on bow, every byte would go
edge → bow → back out to hel1, using the uplink in both directions. Garage is
light, around 100–200 MB RSS. Flutterina's measured headroom is about 2 GB of
RAM. Its disk is the tight resource (see `vps-benchmark-harness.md`). Only
Garage's small metadata DB lands there, because the objects stay on the box.

Gateway choice:

- **Garage (recommended).** It is built for self-hosting, has an official Ente
  integration page, and supports presigned URLs, multipart uploads and bucket
  CORS. Its metadata DB must stay on local disk. The data blocks can go on a
  network mount.
- **`rclone serve s3` straight to SFTP.** Not recommended. Upstream still
  marks it experimental. There are open reports of multipart uploads failing
  when auth is on, of signature mismatches behind a base URL or proxy, and of
  refused headers on presigned uploads. Ente depends on exactly those paths.
- **MinIO (the old setup).** Ruled out. The community edition went into
  maintenance mode in Dec 2025 and was archived in 2026. Community images
  stopped in Oct 2025, and CVEs have since been published with no community
  fixes.
- **Fallback: Hetzner Object Storage.** It is real S3 in hel1 and needs no
  gateway, at about €5/month for 1 TB storage and 1 TB egress. Use it if the
  Garage-on-SMB spike below fails.

## What the old deployment looked like

Backup on bow's USB drive: `/mnt/usb/Backup/@opt/server-config/ente/`
(`compose.yaml`, `museum.yaml`, `minio-setup.sh`, `.env`). It ran
Docker Compose on the pre-Flatcar host:

- `minio` (`ente-minio` volume), with buckets `b2-eu-cen`,
  `wasabi-eu-central-2-v3` and `scw-eu-fr-v3`, created by `minio-setup.sh`.
  Only `b2-eu-cen` was set up as a public endpoint. The other two pointed at
  `localhost:3200`, so replication was effectively off.
- `postgres:17-alpine` (`ente-pgsql` volume), with DB `ente_db` and user `ente`.
- `museum` (`ente-data` volume at `/data`).
- `web`.
- Its own `newt` sidecar to the Pangolin edge.
- Hostnames were `api.ente.`, `accounts.ente.` and `b2.ente.` (S3), plus a
  separate public-albums domain. All of these belong in the vault, not here.
- `internal.disable-registration: true` and SMTP via useSend. Passkey RP ID
  is the `ente.` apex.
- Two image refs carry a typo, `ghcr.io/ghcr.io/ente-io/{server,web}`.

The volume data is in `/mnt/usb/Backup/@docker/volumes/` (root `0710`).
The owner inventoried it on 2026-11-30:

| Volume | Size | Contents |
|---|---|---|
| `ente_ente-minio` | 63 GB | Everything is in `b2-eu-cen`. `wasabi-eu-central-2-v3`, `scw-eu-fr-v3` and a stray `ente` bucket are empty, which confirms replication was off. |
| `ente_ente-pgsql` | 92 MB | `PG_VERSION` 17 |
| `ente_ente-data` | 0 | Empty. Drop it. |

There is also a 50 GB plaintext export at `/mnt/usb/Backup/Downloads/Ente/`.
It is the fallback if the volumes turn out to be unusable.

Storage Box `backup` (BX11, 1 TB) holds about 6.0 GB today (5.7 GB data,
0.3 GB snapshots, per `hcloud storage-box describe` on 2026-11-30). 63 GB of
Ente objects fits with plenty of room, so BX11 stays.

## Migrating the old data

Keep the user account, albums and shares rather than re-uploading:

1. **Secrets must carry over unchanged.** `key.encryption`, `key.hash` and
   `jwt.secret` come from the old `.env` (`ENTE_KEY_ENCRYPTION`,
   `ENTE_KEY_HASH`, `ENTE_JWT_SECRET`). Museum encrypts and hashes columns such
   as emails with them, so new values make the restored DB unreadable. Put
   them in the vault through the file-based multiline workflow, then consume
   them with `secretEnv`.
2. **Postgres 17 → 18.** Start a throwaway `postgres:17-alpine` on a *copy* of
   the `ente-pgsql` volume and take a `pg_dump -Fc ente_db`. Restore it into
   the new `ente-postgres`, pinned to the same 18.x image as the other
   components. Compare row counts the way `db-dump`'s `counts.pre`/`counts.post`
   does.
3. **Objects.** The MinIO volume is not plain files. Since 2022 single-drive
   MinIO uses the erasure-set layout (`xl.meta` plus part files, with small
   objects inlined). Bring up a temporary MinIO from the last community
   release on a copy of the volume, then copy everything across with
   `rclone sync minio:b2-eu-cen garage:b2-eu-cen`. Object keys must stay
   identical, because the DB references them. Check the result with
   `rclone check`. This is a one-shot workstation or bow task, not a component.
4. **`ente-data`** is museum's scratch `/data`. Check whether it holds anything
   before discarding it.
5. Point museum at Garage, log in from one client, and confirm that existing
   thumbnails and originals load. Only then retire the backups.

## S3 / Pangolin constraints

- In `museum.yaml`, `b2-eu-cen` gets `are_local_buckets: false` (TLS),
  `use_path_style_urls: true`, an `endpoint` of the public S3 hostname, and a
  `region` equal to Garage's `s3_region`. Replication stays off. Self-hosted
  Ente uses only `b2-eu-cen` unless replication is enabled.
- The endpoint must work from museum (on bow) **and** from every client.
  Museum signs URLs against the same host, so it must be the public hostname.
- Set bucket CORS on `b2-eu-cen` for the web app origins. Without it the web
  uploader fails while the mobile apps still work.
- In the Pangolin resources, turn **off** Pangolin SSO on the S3 and API
  hostnames, as with beszel. Presigned requests and the apps' own auth cannot
  answer a 302 to the login page. Also confirm Traefik passes large bodies and
  long uploads without buffering or timeouts. Traefik must not rewrite or add
  signed headers, or the signatures break.
- Pin the `ente-io/server`, `ente-io/web` and Garage images by digest and add
  Renovate rules. Museum runs DB migrations on start, so treat every museum
  bump like silentsuite's: `pg_dump` first and never automerge.

## Storage Box specifics

- Give Ente its own subaccount (for example `ente`, home `ente/`) with
  **SMB enabled**. The box is currently SSH-only, so this needs a
  `hz:storagebox:subaccount` variant or flag. Mount it on flutterina with a
  `.mount` unit (`cifs`, credentials file from a Materia secret, `nofail`,
  `_netdev`). Garage's container gets it as a bind mount.
  - Verify Flatcar ships `mount.cifs`/the `cifs` module (expected, unverified).
  - Garage on SSHFS/FUSE is not considered. Its fsync and rename semantics are
    too weak.
- **Capacity.** Settled. About 63 GB of Ente plus about 6 GB of restic fits
  in the 1 TB BX11. Its snapshot space grows with Ente churn, but that is
  small for a photo library.
- **Backups.** The objects share the box with the restic repos, so Hetzner's
  snapshots of that box are not a real second copy. The second copy is
  decided: see "Off-box copy".

## Spike before building (go/no-go)

On flutterina, or a throwaway cx23 in hel1 to keep the edge untouched:
Garage with `data_dir` on an SMB-mounted test subaccount, behind a Pangolin
resource with SSO off. Then run a museum and web pair on the workstation
against it:

1. Upload a >100 MB video from the web app (multipart, CORS, presigned PUT).
2. Upload from a mobile app.
3. Download and view.
4. `systemctl restart` the mount mid-upload and confirm Garage recovers.
   A retry must not leave corruption.
5. Record throughput and Garage RSS.

If any of 1–4 fails, switch to Hetzner Object Storage. Museum's config is the
only thing that changes.

## If we move to Bluefin Server (Kubernetes)

Context: the #179 pilot (`bluefin-server-pilot*.md`). bow is the sole
kubeadm control plane and flutterina joins as a worker. Argo CD reconciles
`provisioning/bluefin/gitops/` and KSOPS decrypts the secrets. Per the
2026-11-09 decision, workloads move to Kubernetes-native manifests and
Materia goes away. Nothing in the Ente design above is Materia-specific
except the packaging, so the same architecture carries over:

| Materia piece | Bluefin equivalent | Proven in #179? |
|---|---|---|
| `components/ente` on bow (museum, web, Postgres) | `gitops/workloads/ente` in namespace `ente`: Deployments for museum and web, Postgres as a single-replica StatefulSet, all pinned to bow by node affinity. The Application lives in `gitops/apps/ente.yaml`. | Yes. The media workload (MediaManager + Postgres) has the same shape. |
| Vault attributes + `secretEnv` | `ente.sops.yaml` (`stringData` only) through KSOPS. The Application must sync with `ServerSideApply=true`, because client-side apply leaves decrypted `stringData` in the `last-applied-configuration` annotation (pilot finding). | Yes |
| Postgres named volume | A static PV (`Retain`, pre-bound by `claimRef`, node affinity to bow) on the data LV, not `local-path`. That way the DB survives an OS reinstall and re-import. | Yes. Phase 3 step 6 reinstall and import. |
| `museum.yaml.gotmpl` | A ConfigMap generated from the same file. Domains and keys come from the KSOPS Secret as env (`ENTE_*` overrides, as the old compose did). | Pattern yes, Ente no |
| Garage container + SMB `.mount` on flutterina | A Garage StatefulSet pinned to the edge node. Metadata on a static local PV on flutterina. Data on the Storage Box through **csi-driver-smb** (static PV, credentials in a KSOPS Secret). The CSI driver ships its own `mount.cifs`, so Bluefin's sysext set never needs CIFS tooling, an open question on Flatcar. Fallback: a host `.mount` unit from Ignition plus a static PV, as the pilot did for the data LV. | No. Neither csi-driver-smb nor CIFS on Bluefin has been tried. |
| Pangolin resources (Newt or local site) | Pangolin arm: resources point straight at the cluster Services (`museum.ente.svc`, `garage.ente.svc`). Envoy arm: Gateway listeners plus HTTPRoutes for `api.`, `accounts.`, the albums host and the S3 host. Either way, Garage traffic stays on the edge node. For Envoy, raise the request and idle timeouts (`ClientTrafficPolicy`/`BackendTrafficPolicy`) and confirm no header rewriting on the S3 route. | Arms yes. Large presigned uploads no. |
| `db-dump` + `restic-backup` | The Phase 3 CronJob pattern: init `dump.bash`, then the restic image. Adding the `ente` DB is one more entry. | Yes. Phase 3 step 5. |
| Off-box mirror job on bow (`/mnt/usb`) | A CronJob on bow with a static PV on `/mnt/usb/ente-mirror`. The job must check `mountpoint -q /mnt/usb` first. The pilot's missing-disk test showed a static path silently falling through to an empty directory on the root disk, and an rclone `sync` against an empty target is only half the danger: a mirror that syncs *deletions* to Filen from an empty source would wipe the remote copy. | Mount fall-through yes, job no |
| Renovate digest pins in quadlets | Digest pins in the kustomization (`images:`). The same no-automerge rule applies for museum. | Pattern yes |

**Sequencing.**

- **If Ente ships on Materia before the cutover,** moving it later is cheap.
  - The S3 hostname, buckets and Garage data on the Storage Box stay where
    they are. Only Garage's metadata volume is copied to the new PV, and
    museum's config does not change.
  - Postgres moves by `pg_dump`/restore through the existing CronJob
    tooling.
  - Do not migrate the object data twice. The one-time MinIO → Garage copy
    happens once, whichever platform comes first.
- **If the cutover is close,** skip Materia for Ente: build it directly as
  a gitops workload and add its spike to #179's Phase 4/5 instead of
  flutterina's Flatcar.
- **Bluefin-specific risks.**
  - flutterina's RAM headroom after the join was about 2.8 GB of 3.8 GB,
    before the edge arm. Garage at about 200 MB fits, but measure it during
    the 48 h load run rather than assuming.
  - The boot-health gate rolls back an OS update if any unit has failed by
    the deadline. A host `.mount` unit for SMB that fails during a Storage
    Box outage would trigger that rollback. This is another argument for
    csi-driver-smb over a host mount.

## Owner decisions (2026-11-30)

1. **Off-box copy: yes, to Proton Drive or Filen via their CLI.** The
   provider is not chosen yet. See "Off-box copy" below.
2. **Old hostnames: probably keep them.** Not final. Nothing in the build
   depends on it, because the hostnames are vault attributes either way.
3. **Garage gateway: flutterina.**

## Off-box copy

**What to copy.** Do not copy Garage's `data_dir`. Garage stores
content-addressed blocks, and they cannot be restored without its metadata
DB. Copy the objects through the S3 API instead. A restore also needs the
museum DB, which `db-dump` and restic already cover once the `ente` dump
is added. The objects are Ente ciphertext, and the per-file keys sit in the
DB, encrypted under the users' keys. So nothing readable leaves the hosts,
and the provider's own E2EE is a bonus rather than a requirement.

**Where it runs.** The job runs on bow, in two stages:

1. `rclone sync garage:b2-eu-cen /mnt/usb/ente-mirror/` pulls from the
   public S3 endpoint with a read-only Garage key. This gives a plain-file
   local copy on the USB drive, with 2.2 TB free. Flutterina's disk is far
   too small to stage the copy there.
2. The provider CLI then uploads the mirror directory.

As the usb-drive notes require, the job is a `mnt-usb.mount`-triggered or
timer job that checks the mount. It must never use a static `Volume=/mnt/usb`.
Stage 1 alone already gives a second copy on separate hardware.

**Deletions must propagate.** Ente object keys are immutable, so
uploads are incremental by nature. Deleted photos are different. Once Ente
empties its trash, the objects go away, and an upload-only mirror grows
without limit.

- **Proton Drive:** the #103 POC (`issue-103-poc-results.md`) found the
  `proton-drive` CLI upload-only. `replace` and delete move files to the
  trash, which still counts against the quota until it is emptied. The POC
  also hit several traps: the `-v` position, empty-folder cost, the GPG
  session secret, and exit 0 with nothing uploaded. Using it would mean
  reusing the #103 harness lessons plus a delete pass that compares listings
  and empties the trash.
- **Filen:** `@filen/cli` has a `sync` command with mirror modes. Its
  local-to-cloud mode is documented to propagate deletions, which would
  remove the delete pass entirely. This is not verified here. Check the
  current CLI docs and run a small POC like the #103 one, covering headless
  auth, session portability, an incremental no-op and delete propagation,
  before choosing.

There is a flip side to propagating deletions. Both stages must refuse to
run against an empty or unmounted source, using `mountpoint -q` and a
minimum object count. A sync from an empty `/mnt/usb` or an unreachable
Garage would otherwise delete the remote copy.

Leaning: **Filen**, if its sync mode really propagates deletes headlessly,
because Proton needs a hand-written delete half. Both need remote-side
verification after each run, since exit 0 proves nothing (#103).
