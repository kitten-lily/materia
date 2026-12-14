# Plan: migrate bow and flutterina to Bluefin Server

Decision: migrate (operator, 2026-12-10), after the pilot (#179) passed
Phases 0–5. Evidence: [pilot report](bluefin-server-pilot-report.md) and
[results](bluefin-server-pilot-results.md). This plan sets the order, the
gates and the rollback for each stage; each stage gets its own design
section or document before any change is made, as the pilot's phases did.

## Target

| Node | Machine | Role |
| --- | --- | --- |
| control plane | new HostUp **VPS SM** (4 vCPU, 8 GB, 100 GB NVMe, 5 TB; 123.75 kr/month) | Kubernetes control plane, Argo CD, cluster add-ons; **no app workloads** |
| edge | the existing HostUp **VPS XS**, reinstalled | public entry: Envoy Gateway + cert-manager (the pilot's chosen arm), tainted |
| bow | existing bare metal | worker: every stateful service, data on its own disks |

Order: **control plane → edge → bow**, then retire the old hosts. Moving
the control plane to bow later is optional (stage M5), decided after a
few weeks in production.

Why this order: bow, the machine with the data, changes last and once;
its Materia services keep running until its own stage. The control plane
and the edge sit in the same data centre, with no home link between them
(the pilot's F24 and F29 came from a relayed link between home VMs).

Size of the control plane: estimated ~3–3.5 GiB for the control plane and
add-ons without app workloads (the pilot never measured its control plane
alone); 8 GB leaves room for upgrades and syncs without swap. Measure in the
first week; HostUp bills monthly, so a smaller plan is possible if use
stays well under 4 GiB.

## Rules for every stage

- A stage starts only when the previous stage's gate has passed, with the
  evidence recorded in a results document.
- Every paid resource needs the operator's OK before it is ordered.
- The old service keeps running until its replacement has passed its
  checks; each cutover has a written rollback.
- Kured's reboot window is set to the night before any user-facing service
  runs on the cluster (F28: workloads with node-local data cannot run two
  replicas).
- The pilot's keepers carry over until upstream fixes them: the
  EnvoyPatchPolicy flag (#227, upstream #770), kured's arguments, the
  CoreDNS spread timer (F29).
- The production tree goes in the fully private `home-network` repository
  (#237, decided 2026-12-10). This repository stays public and keeps its
  rule: no domains, tailnet names, IPs or secrets in tracked files.

## M0: preparation (no paid resources)

1. **Production tooling.** Generalise the pilot's tasks
   (`bluefin:pilot:*`: render, bootstrap, keepers, sysupdate pin, lvm2
   sysext, etcd backup) into production tasks with production names, or
   parameterise them. The production GitOps tree, the tooling and the
   tailnet policy go in the private `kitten-lily/home-network` repository
   (#237; its earlier docs are on `archive/network-docs`). It needs a
   read-only deploy key for Argo CD. The restic image stays public in this
   repository (operator, 2026-12-10); a separate images repository may
   come later.
2. **Secrets.** A new production age key for the cluster (the pilot's key
   is retired), its SOPS rule, and production vault items in Proton Pass.
3. **Tailnet policy.** Production tags for the control plane, the edge,
   bow as a cluster node and the in-cluster operator, with grants; ideally
   as part of #236.
4. **etcd.** Encryption at rest for Secrets (kubeadm
   `EncryptionConfiguration`): the control plane sits on a provider's
   disk. Scheduled etcd snapshots and the cluster CA copied off-site
   (the Storage Box), with a restore drill planned for M1.
5. **HostUp install path.** Write down, or script, the install from the
   pilot (netboot.xyz → System Rescue, `zstd | dd`, sha256 and GPT check),
   with F25's workaround for the first boot unless upstream #786 is fixed.
6. **App manifests.** Port the bow services the pilot did not cover to
   Kubernetes manifests: Navidrome and Aonsoku, Grimmory with MariaDB,
   Audiobookshelf, PinePods with Postgres and Valkey, SilentSuite with
   Postgres, and the database dumps (db-dump) as CronJobs. Production image
   pins carried over from the components.
7. **Monitoring: Bluefin's own add-ons on bow** (operator, 2026-12-10):
   kube-prometheus-stack, Loki and Alloy, scheduled on bow, not the control
   plane. Before relying on them, check which settings survive the homelab
   apply (retention, storage, above all the Alertmanager receivers); each
   one that does not needs a keeper or an upstream setting (receivers:
   projectbluefin/server#789, fix PR #807). Plus an
   external check that still alerts when bow or the home link is down
   (healthchecks pings or Gatus, #176), and confirm bow's disks and
   filesystems are covered as Beszel covers them today.

**Gate:** tooling renders a production control plane and edge; manifests
pass a server-side dry run against a test cluster; the release to install
is vetted (signatures, attestation, template diff) and pinned.

## M1: control plane on the VPS SM

1. Order the VPS SM (operator OK). From the rescue system: confirm UEFI and
   TPM 2.0, and run a `fio` fsync test (etcd's guidance: 99th percentile
   under 10 ms).
2. Install the pinned release with F25's workaround; with a ~95 GB root,
   first-boot repart's discard may take ~3 minutes (900 s timeout covers
   it). Join the tailnet; host firewall enforcing.
3. Bootstrap: lvm2 sysext only if needed (no data disks here), keepers,
   KSOPS and Argo CD on the production tree, kured with the night window.
   Taint against app workloads.
4. etcd snapshot schedule running; one restore drill into an isolated VM
   (as Phase 5 step 1).
5. **Rehearse the app manifests** on the control plane before tainting it,
   or on a throwaway worker: each app starts, its database migrates on
   test data, its backup CronJob runs. Remove them afterwards.

**Gate:** API `readyz` p95 well under the pilot's 500 ms threshold from bow
and the edge; the restore drill matches; memory and CPU sampled for 72 h;
`fio` within etcd's guidance.

**Rollback:** nothing depends on it yet; cancel the VPS.

## M2: edge on the VPS XS

1. Wipe and reinstall the VPS XS (it was joined to the torn-down pilot
   cluster), join it to the production control plane with its taint and
   label.
2. Envoy Gateway and cert-manager with production Let's Encrypt; the
   HTTP/3 patch policy through the keeper.
3. **What the edge serves before bow joins: nothing public** (operator,
   2026-12-10). flutterina keeps serving until each app moves at M3, and
   each public name is cut over with its app. Until then the edge is
   checked with test names only. (Routing public names to bow's Materia
   apps over the tailnet was the alternative; it needs `enableBackend`, one
   more Envoy Gateway setting the homelab apply resets.)
4. Beszel stays on flutterina until M4; the native monitoring comes up
   with bow at M3, the external check at M1.

**Gate (either way):** the pilot's edge checks: probes through the public
edge, h2 and h3, certificate valid, firewall verified with
`edge-fw-check`, 24 h with no unexplained failures.

**Rollback:** public DNS back to flutterina (still running until M4).

## M3: bow

1. **Hardware check, non-destructive.** Install Bluefin to a **spare OS
   disk** in bow, leaving the current OS disk and the data disks untouched.
   This answers whether Bluefin can run bow before anything is lost, and
   makes the rollback a change of boot order. Verify: NIC, LVM activation
   on the real data disks (F7: through the lvm2 sysext, rebuilt per
   release), `/dev/dri` for Jellyfin transcoding, and the USB drive's
   unlock and mount (its current token has no PCR binding: test, don't
   assume). Boot back to the old disk afterwards.
2. **Data inventory and copy plan.** For every bow component: where its
   data lives (bind paths, Podman named volumes, the shared video bind for
   MediaManager's hardlinks), its size, and how it reaches a static PV
   (in place on the data disks, or copied). Databases move by their
   dumps (db-dump), restored into the new database pods. Measure the copy
   time on the real volumes: it sets the window.
3. **Maintenance window.** Final backups (restic to the Storage Box and
   the dumps); stop Materia on bow; boot the spare disk; join bow as a
   worker; bring the apps up one at a time, each checked (data, logins,
   database counts against the dumps) before the next. Public names cut
   over per app if M2 chose (b).
4. Backups on the cluster to the existing Storage Box (restic CronJobs,
   the pilot's pattern), with a restore check before the window closes.

**Gate:** every app reachable as before (public names, tailnet names, the
BST cache as `svc:bst-cache`); backups and dumps scheduled and one restore
check passed; a 72 h soak with kured on; nothing left on the old OS disk
that the cluster needs.

**Rollback:** until the soak passes, boot bow's old OS disk: Materia comes
back with its data untouched, provided nothing wrote to the data disks in
place during the window (copy, don't move, wherever possible).

## M4: retire the old setup

- flutterina deleted at Hetzner once nothing points at it (operator OK).
- Materia components for bow and flutterina retired from `MANIFEST.toml`;
  Pangolin, Gerbil, Newt, the Tailscale gateway and sqlite-dump removed
  (#163's Newt backhaul ends here).
- Tailnet policy: old tags and grants removed (#236).
- bow's old OS disk kept for a few weeks, then wiped.
- krytis-runner is unaffected (#235 is separate).

## M5 (optional): control plane to bow

Only if a few weeks in production give a reason (cost, latency, home
independence matters less than expected). First check whether Bluefin's
join supports a second control-plane member; if not, the move is an etcd
snapshot restore onto a reinstalled bow, with an API outage of ~15–20 min
and bow's services down during its reinstall. Designed separately.

## Expected downtime

| Stage | Public services | bow's services |
| --- | --- | --- |
| M1 | none | none |
| M2 | DNS change per name; (a) moves all names, (b) none yet | none |
| M3 | per app, during the window | the whole window: final backup + boot + data copy + app bring-up; the pilot's reinstall reached all apps healthy in 21 min, the data copy comes on top and is measured in M3 step 2 |
| M4 | none | none |

## Decisions

1. M2: keep flutterina serving until each app moves at M3 (operator,
   2026-12-10).
2. Monitoring: Bluefin's own add-ons (kube-prometheus-stack, Loki,
   Alloy) on bow, with an external check (operator, 2026-12-10).
3. Repositories: the fully private `kitten-lily/home-network` for the
   production tree, tooling and tailnet policy (operator, 2026-12-10;
   #237).
4. Spare OS disk for bow: the operator is arranging one. Without it, M3
   step 1 needs another way to check bow's hardware without touching its
   current disks, decided before M3.

## Costs

| Item | Monthly |
| --- | --- |
| VPS SM, control plane | 123.75 kr |
| VPS XS, edge | ≈ €6.13 (12.50 kr/month add-on over 2 TB) |
| flutterina (Hetzner) | ends at M4 |
| spare SSD for bow | one-off |
