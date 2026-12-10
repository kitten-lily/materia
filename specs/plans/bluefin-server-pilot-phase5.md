# Bluefin Server pilot — Phase 5 design

Design for Phase 5 of [the pilot plan](bluefin-server-pilot.md) ("Updates,
failures and recovery"), issue #179. Results go in
[the results file](bluefin-server-pilot-results.md). Steps 2-5 are designed
when step 1 has passed.

## Setting (2026-12-06)

- Control plane `bluefin-pilot-cp` runs on the second workstation, adora,
  since 2026-12-06 (melog's swap pressure caused F23). The worker
  `bluefin-pilot-node` runs on melog. Each is a persistent user unit
  (`bluefin-pilot-vm@cp`, `bluefin-pilot-vm@node`) whose stop powers the guest
  off over QMP. The HostUp edge is the production edge VPS from Phase 4b and
  is only observed in Phase 5; destructive tests run on local VMs.
- etcd 3.6.6 runs as a kubeadm static pod on the control plane, listening on
  the node's tailnet IP and 127.0.0.1. Every control-plane certificate,
  manifest and the etcd member URL name that tailnet IP.
- Each control-plane boot resets F22's patch-policy flag (#227); re-apply it
  after every planned control-plane reboot until #227 lands.

## Step 1: etcd backup and isolated restore

### Backup, on the live control plane

1. **Fixture, written before the snapshot**: namespace `pilot-restore` with a
   ConfigMap and a Secret, each holding 256 KiB of random data; record the
   sha256 of each data field. Also record `kubectl get pvc -A` and object
   counts (namespaces, ConfigMaps, Secrets, Deployments, PVs, PVCs, Argo CD
   Applications).
2. **Snapshot** with the etcd image's own client (matching version, 3.6.6):
   `etcdctl snapshot save` run inside the etcd container (`crictl exec`),
   authenticated with the healthcheck client certificate, to a file under
   `/var/lib/etcd`, then moved to `/var/lib/pilot-p5/`. Record
   `etcdutl snapshot status` (hash, revision, keys, size).
3. **Control-plane state**, which a snapshot alone cannot restore:
   `/etc/kubernetes` (PKI including the CAs and service-account key,
   kubeconfigs, static pod manifests) and the kubelet's
   `/var/lib/kubelet/{config.yaml,kubeadm-flags.env,pki}`, as one tarball.
4. Copy snapshot and tarball to the workstation
   (`~/.cache/bluefin-pilot/p5/`), sha256 on both sides. The tarball holds
   the cluster CAs: never tracked, never in the scratchpad.

### Restore target: `bluefin-pilot-cp-restore`, isolated

A fresh VM on melog (4 vCPU, 8 GB, 64 GB OS disk, no data disks), installed
from the pinned installer with the control plane's own Ignition (hostname
`bluefin-pilot-cp`, which the restored kubelet credentials name). It never
gets a Tailscale auth key, so `pilot-tailnet-prep` fails and `kubeadm-init`
(which requires it) never runs: the disk has Kubernetes binaries and no
cluster.

- **Boot 1, prepare** (`vm start --topology internet`: one user-mode NIC with
  internet, no auth key): first boot fetches and merges the sysexts
  (kubelet, kubeadm) from the network; pull the five control-plane images
  (`crictl pull`, same tags as the live node: etcd, kube-apiserver,
  kube-controller-manager, kube-scheduler, pause). No cluster state exists
  yet, so internet here is harmless. Power off.
- **Boot 2, restore** (`vm start --topology isolated`: user-mode NIC with
  `restrict=on`, only the SSH forward): the guest can send no packet off
  the host. A restored cluster carries live credentials (Tailscale
  operator OAuth, Argo CD repo access, workload secrets); with no egress,
  none of them can act, and nothing reaches the live nodes.

Restore procedure (timed from the first command):
1. Stand-ins for the tailnet, all runtime only (gone at reboot), so
   restored manifests, certificates and the etcd member URL apply
   unchanged: a dummy interface carrying the control plane's tailnet IP as
   /32; an `/etc/hosts` line for its MagicDNS name (the restored
   `admin.conf` names the API server by it); and a drop-in under `/run`
   making `pilot-tailnet-prep` a no-op that succeeds (the pilot's kubelet
   drop-in `Requires=` it, and each failed retry stops the kubelet). Found
   in the run; the design first had only the dummy interface. (A real
   recovery would restore `/var/lib/tailscale` to keep the same IP, or
   re-issue certificates for a new one; out of scope.)
2. Unpack the tarball into `/etc/kubernetes` and `/var/lib/kubelet`.
3. `etcdutl snapshot restore` (from the etcd image, via `ctr run`) into
   `/var/lib/etcd` with the member name, peer URL and initial cluster of
   the original, plus `--bump-revision 1000000000 --mark-compacted`
   (etcd's guidance for restores, so clients' cached revisions are never
   reused).
4. Start the kubelet; the static pods come up from the restored manifests.

Expected and not failures: worker and edge Nodes go `NotReady` and their
pods stay as recorded (no kubelet can reach this API); pods bound to the
control plane fail to pull images (no egress).

### Verify and pass

- `kubectl get --raw=/readyz` returns `ok` and `kubectl get pvc -A` matches
  the backup-time list, run on the restore VM with the restored
  `admin.conf`.
- The fixture's sha256 values match; object counts match.
- Threshold (plan): restore complete within 60 minutes of starting from the
  snapshot (step 1 of the procedure to `readyz` ok).

### Cleanup

Destroy `bluefin-pilot-cp-restore`; delete the `pilot-restore` namespace on
the live cluster; keep the snapshot and tarball in
`~/.cache/bluefin-pilot/p5/` until the pilot ends.

### Tooling

`mise bluefin:pilot:vm` gains the VM `bluefin-pilot-cp-restore` (its own SSH
port and MACs, the control plane's render) and two start topologies:
`internet` (no auth key) and `isolated` (`restrict=on`).

## Before steps 2-5

### Second release: v26.12.3412

Vetted 2026-12-06 with Phase 0's procedure (results, Phase 5). Kubernetes
v1.35.11, a patch release in the pinned minor, so no minor-version kubeadm
sequence. But an OS update only replaces the kubelet and kubeadm binaries;
the control-plane static pods move only with `kubeadm upgrade apply
v1.35.11`, which step 2 must include. Homelab add-ons identical to the pin
apart from the GPU operator. Upstream #708 widens the usr A/B partition
definitions to 2-4 GiB, applied by repart on every installed node at boot;
its author did not boot an installed disk through an update, which step 2
does.

### #227: keep EnvoyPatchPolicy enabled after every homelab apply

The release does not help (same Envoy Gateway v1.9.2; its
`ClientTrafficPolicy` has no GRO or datagram-size field). Upstream option
filed as projectbluefin/server#770 (operator, 2026-12-06). Until then, a
control-plane host unit we own:

- `pilot-eg-patch-policy.service`, oneshot, `WantedBy=` and `After=`
  `bluefin-homelab-apply.service`: it runs after every homelab apply, i.e.
  every control-plane boot. `Restart=on-failure` (60 s) for a slow API.
- Its script (`/etc/bluefin-pilot/eg-patch-policy`, kubectl and jq only,
  as the control plane has no python or awk): if `envoy-gateway-config`
  holds `extensionApis: {}`, set `enableEnvoyPatchPolicy: true` by
  server-side apply (field manager `pilot-eg-patch-policy`, forced: the
  homelab apply owns the field and takes it back at the next boot) and
  restart the controller. Any other shape of `extensionApis` fails the
  unit rather than guessing. Then wait up to 5 minutes for every
  EnvoyPatchPolicy to be `Accepted`; if the flag was already set but a
  policy is not accepted, restart the controller once and wait again.
- Installed on an existing control plane by `mise
  bluefin:pilot:eg-patch-policy` over SSH; `mise bluefin:pilot:bootstrap`
  calls it last, so a new cluster gets it too.
- Pass: after a control-plane reboot with no manual step, the flag is set,
  `pilot-edge-quic-gro` is `Accepted` and HTTP/3 answers `200`.

## Step 2: upgrade to v26.12.3412, worker first

Facts checked 2026-12-06 before the design:
- The vendor transfer files did not change between the two tags, so the
  pinned copies in `provisioning/bluefin/sysupdate-pin/` only need their
  release substituted.
- The new UKI verifies against the `db` certificate enrolled in the local
  VMs (`sbverify --cert`: OK). The key elements upstream changed are a
  build refactor, not a new signing key, so Secure Boot does not block the
  upgrade.
- `pilot-lvm2` carries `VERSION_ID=26.11.2506` (F11): under 26.12.3412
  systemd-sysext would not merge it, `pilot_data` would not activate, and
  the control plane's static PVs would vanish. A rebuild for 26.12.3412 is
  staged first; with a mismatched `VERSION_ID` it is ignored until the new
  OS boots. The worker's data disk is plain ext4 (no LVM).
- Version skew: a kubelet one patch release newer than the API server is
  within one minor, which the skew policy allows. The plan's order (worker,
  then control plane) stands.
- The edge stays on 26.11.2506 (kubelet v1.35.10, allowed) and is only
  observed: it is the production edge, and its upgrade is decided after
  Phase 5.

Tooling:
- `mise bluefin:pilot:sysupdate-pin --vm <bluefin-pilot-cp|bluefin-pilot-node> --release <tag>`:
  renders `provisioning/bluefin/sysupdate-pin/*.transfer` for the tag
  (refusing `releases/latest`, as render does) and writes them to the
  node's `/etc/sysupdate.d/` over SSH.
- `mise bluefin:pilot:lvm2-sysext --release <version>`: the same pinned
  Alpine package, `VERSION_ID` set to the given release.
- After step 2 passes, `render`, `vm` and the bootstrap's sysext path move
  their pin to v26.12.3412, so a new install matches the cluster.

Per node, the plan's verify set before and after: `updatectl list`,
`systemd-sysext list`, `kubectl get nodes -o wide`, `systemctl --failed`,
plus `sfdisk -d` of the OS disk and the initrd's repart log (#708), and the
fixture probes: every Application Synced/Healthy, every pod Running or
Completed, `echo` over the public edge by HTTP/2 and HTTP/3 and
`transfer`'s checksum file `200`, the tailnet-only route `200`, and one
backup run (`kubectl create job --from=cronjob/backup`) completing with a
new restic snapshot.

### Worker (`bluefin-pilot-node`)

1. Baseline as above. `kubectl cordon` and `drain --ignore-daemonsets
   --delete-emptydir-data` (pods on its local PVs wait until it returns).
2. `sysupdate-pin --release v26.12.3412`; `updatectl check` offers
   26.12.3412; `updatectl update` (usr, verity, UKI and the enabled
   sysexts); `systemctl reboot`.
3. After boot: `/etc/os-release` `VERSION_ID=26.12.3412`; `bootctl` boots
   the new UKI with 26.11.2506 kept; every sysext at 26.12.3412; kubelet
   v1.35.11; the partition table identical to the baseline and repart
   reporting no change; `uncordon`; the verify set.

### Control plane (`bluefin-pilot-cp`)

1. Baseline. Stage `pilot-lvm2_26.12.3412.raw` next to the old one.
2. `sysupdate-pin`, `updatectl update`, reboot (the edge keeps serving:
   Phase 4b step 4).
3. After boot: the keeper re-enables the patch policy (#227); `pilot-lvm2`
   26.12.3412 merged, `pilot_data` active, `/var/lib/pilot-data` mounted;
   node `Ready`.
4. `kubeadm upgrade plan`, then `kubeadm upgrade apply v1.35.11`. Bluefin
   installs no kube-proxy (Cilium KPR): if the plan offers to install or
   upgrade one, skip that addon phase (`--skip-phases addon/kube-proxy`)
   rather than let it run beside Cilium. Static pods move to v1.35.11
   (etcd stays 3.6.6 unless kubeadm says otherwise; recorded either way).
5. The verify set, plus `kubectl version` server v1.35.11 and the static
   pods' images.

Pass: each node `Ready` with the fixture probes passing within 10 minutes
of its reboot (plan threshold); no failed units; the backup run and the
data checks pass; the partition table unchanged. If a new boot fails,
boot counting falls back to 26.11.2506 (the deliberate test of that is
step 3); a manual fallback is `bootctl set-oneshot` on the old entry.

## Step 3: A/B fallback and the boot health gate, disposable VM

### What upstream actually does (v26.12.3412 source, read 2026-12-06)

- sysupdate installs the new UKI as `bluefin-server-<ver>+3-0.efi`;
  systemd-boot uses up one try per boot; `systemd-bless-boot` drops the
  counter once `boot-complete.target` is reached, which
  `systemd-boot-check-no-failures.service` blocks while any unit has
  failed.
- `bluefin-boot-deadline.timer` (boot-counted boots only, `OnBootSec=15min`,
  changeable by drop-in) runs `bluefin-boot-deadline`. On a boot that is
  still not blessed: a reboot lock (`/run/reboot-lock`, `/etc/reboot-lock`)
  holds it; **if kubelet or k0s is running, it only touches
  `/run/reboot-required` for kured** (a kubelet that failed or crash-loops
  does not count); otherwise it reboots, and after the last try
  systemd-boot falls back to the previous UKI. The last try ("dirty")
  reboots only if another UKI can be booted.
- So F3 is incomplete for Kubernetes nodes: with kubelet up and kured off
  (the pilot's setting since Phase 1), a failed host unit leaves the node
  on the unblessed image with only the sentinel. The plan's expectation
  ("a failed host unit must trigger the deadline reboot and fallback") holds
  only without a running kubelet, or with kured enabled (step 4).
- Upstream's own end-to-end check, `scripts/dogfood-installer.sh`, needs dev
  keys and a stick install; this step uses the same mechanism (a staged,
  signed update and its boot counter) with the official releases.

### Target

`bluefin-pilot-ab` on melog: a single-node control plane on the Phase 1
`lan` topology (static LAN IP 10.77.0.14 on its own segment, user-mode NIC
for internet), installed from the **v26.11.2506** installer with transfers
pinned to v26.11.2506, so the update to v26.12.3412 (both vetted) creates
a boot-counted entry. No tailnet, no auth key, not part of the pilot
cluster. `vm` and `render` gain the VM, with its release override.
Deadline shortened to 3 minutes by a drop-in. Persistent journal; a marker
file in `/var` and a ConfigMap written before the first update to check
that data survives.

### Rounds (one update, the counter re-armed by renaming the UKI back to `+3-0`, which is what sysupdate itself writes)

1. **Crash-looping pod, kubelet running.** A Deployment whose container
   exits 1. `sysupdate` to v26.12.3412, reboot. Expected: no failed unit,
   `boot-complete.target` reached, entry blessed (counter gone), node stays
   on 26.12.3412 while the pod is in `CrashLoopBackOff`.
2. **Failed host unit, kubelet running.** Re-arm the counter; add a host
   unit that fails only under 26.12.3412 (`Before=boot-complete.target`).
   Reboot. Expected (upstream design): not blessed; at the deadline
   `bluefin-boot-deadline` logs the failed unit and touches
   `/run/reboot-required`; no reboot (kured off).
3. **Failed host unit, no kubelet.** Re-arm; `kubelet` masked; the failing
   unit stays. Expected: deadline reboot on each try (`+2-1`, `+1-2`,
   `+0-3`), then systemd-boot boots 26.11.2506; there the unit does not
   fail. Verify `bootctl status`, `/usr/lib/os-release`, `systemctl
   --failed`, the marker file, and that the 26.12.3412 entry is spent.
   Recovery: unmask kubelet, node `Ready` on 26.11.2506 with its ConfigMap.

Record for each boot: the UKI file names on the ESP, `systemd-bless-boot
status`, the deadline's journal line, and timestamps. Pass: rounds 1 and 3
as expected (the plan's two outcomes), round 2 recorded as found. Data (the
marker and the ConfigMap) intact after fallback. No application-schema
rollback is inferred from the OS fallback. Cleanup: destroy the VM.

## Step 4: drain, control-plane outage, and automatic updates with interlocks

### Facts (v26.12.3412 and kured 1.23.0 source, read 2026-12-07)

- On a Kubernetes node upstream already routes every update reboot through
  kured: `systemd-sysupdate.service` runs `bluefin-host kured-flag` after
  each run (it touches `/run/reboot-required` when an update is staged),
  and `systemd-sysupdate-reboot.service` stands down while kubelet runs
  (`ExecCondition=bluefin-host kube-interlock`) and while
  `/run/reboot-lock` or `/etc/reboot-lock` exists. kured ignores those
  files. So the sysupdate path needs only verifying; the kured path needs
  the interlock.
- The homelab kured add-on offers only the reboot window
  (`HOMELAB_KURED_*_TIME`, `_REBOOT_DAYS`, `_TIME_ZONE`); no
  `--blocking-pod-selector`, and the default `--period` is 60 minutes. Its
  DaemonSet tolerates only the control-plane taint, so **kured never runs
  on the edge** (`pilot.bluefin/edge:NoSchedule`): enabling it cannot
  reboot the production edge.
- kured reads `KURED_<FLAG>` environment variables, but only for int,
  string, bool, duration, regexp and stringSlice flags; the blocking-pod
  selector is a stringArray (`Unsupported flag type`), so it has to be an
  argument. The homelab apply re-applies the DaemonSet with forced
  server-side apply at every control-plane boot (as with F22), so an added
  argument does not survive on its own.

### Tooling: kured settings kept after every homelab apply

`pilot-kured-config.service` on the control plane, built like the #227
keeper (wanted by and ordered after `bluefin-homelab-apply.service`,
`Restart=on-failure`): if the kured DaemonSet exists and lacks them, it
appends `--blocking-pod-selector=pilot.bluefin/reboot-block=true` and
`--period=5m` (the pilot's test cadence) to its arguments with a JSON patch,
then waits for the rollout. Installed by `mise bluefin:pilot:kured-config`;
`bootstrap` calls it after the #227 keeper. An upstream homelab option for
these settings would replace it (to propose, like #770).

### Part A: drain and control-plane outage under load (kured still off)

1. **Drain during a backup.** Start a backup Job; while restic writes to
   the REST server on the worker, `kubectl drain` the worker. Expected: the
   REST server is evicted, the backup run fails and retries (backoffLimit
   2); after `uncordon` a backup run completes with a new snapshot;
   `restic check` clean.
2. **Control plane down during load.** The 40 req/s public probe running,
   stop the control plane for 10 minutes (`systemctl --user stop
   bluefin-pilot-vm@cp` on adora, the clean QMP poweroff) across a backup
   schedule (`*/30`). Expected: the edge keeps serving; the missed CronJob
   run starts when the controller is back; worker and edge stay `Ready`;
   the control plane `Ready` with probes passing within 10 minutes of its
   start.

### Part B: automatic updates and reboots on, with interlocks

1. `HOMELAB_KURED=yes` in the control plane's `homelab.conf`, homelab apply
   restarted; `kured-config`; kured runs on the control plane and the
   worker only, with both arguments, also after a control-plane reboot.
2. Unmask and enable `systemd-sysupdate.timer` and
   `systemd-sysupdate-reboot.timer` on the control plane and the worker
   (masked since Phase 1). With the transfers pinned to v26.12.3412, which
   is installed, a run stages nothing: `systemctl start
   systemd-sysupdate.service` once on each node, checked to leave no
   `/run/reboot-required`.
3. **Interlock test on the worker.** A blocker Job pinned to the worker,
   labelled `pilot.bluefin/reboot-block=true`, sleeping 20 minutes. Then
   flag the reboot as an update would (`touch /run/reboot-required`) and
   run the sysupdate reboot by hand twice, with and without
   `/run/reboot-lock`.
   Expected: kured logs the reboot as blocked by the pod at each period
   and does not reboot; `systemd-sysupdate-reboot.service` is skipped by
   its lock condition, then by `kube-interlock`. When the Job finishes,
   kured takes its lock, cordons, drains and reboots the worker within one
   period (5 minutes); the worker returns `Ready` and uncordoned, the
   sentinel gone. Journal and timestamps are the evidence.

Pass (plan): the reboot stays deferred on each path while the job runs and
completes within the configured window after it ends; restarted nodes
`Ready` with probes passing within 10 minutes; backups succeed and check
clean; no failed units. Afterwards automatic updates and kured stay on for
step 5 (F26 closes: a failed boot on a Kubernetes node now gets its kured
reboot).

## Step 5: 72-hour final soak

Runs with everything steps 1-4 left on: v26.12.3412 on the local nodes,
automatic updates (pinned, so nothing new is staged) and kured with its
interlock. No synthetic load beyond the probes; the 48-hour capacity run is
Phase 4b's.

### Continuous evidence

- **Uptime log, external**: a user timer on melog runs the fixture probes
  every minute (nodes `Ready`, Applications Synced/Healthy, `echo` HTTP/2
  and HTTP/3, `transfer`'s checksum file, the tailnet-only route) and
  appends one CSV line each.
- **Events**: a timer on the control plane appends `kubectl get events -A
  -o json` every 5 minutes to `/var/log/pilot-p5-events.jsonl`, deduplicated
  by event UID at the end (event retention is 1 hour).
- **Host health at the end**: `systemctl --failed` and the journal's failed
  units per boot on every local node, kubepods `memory.events`
  (`oom_kill`), and eviction events.

### Scheduled actions (T = start)

| When | Action | Evidence |
| --- | --- | --- |
| T+1 h | **Argo change 1**: sync fixture `revision` 3 → 4, a signed commit pushed to `main` | Application history shows the commit; the consumer pod logs revision 4; no manual sync |
| T+2 h | **Data change A**: `soak-data` Job writes `p5-soak-a.bin` (16 MiB random) into the backed-up video volume, sha256 recorded; the next scheduled backup is run S1 | S1's snapshot ID and time match the schedule |
| T+24 h | **Worker restart through kured**: `touch /run/reboot-required` on the worker | kured drains and reboots; `Ready` with probes within 10 min |
| T+26 h | **Data change B**: `p5-soak-a.bin` overwritten with new random data, `p5-soak-b.bin` added; the next scheduled backup is run S2 | S2 a new snapshot ID; then `soak-restore` restores S2 by ID and compares both files' sha256 with the recorded values |
| T+36 h | **Control-plane restart through kured**: the same on the control plane | drained and rebooted; the keepers re-apply (#227, kured settings); `Ready` with probes within 10 min |
| T+48 h | **WAN outage test** (Phase 4's): resilience fixture on, 10-minute tailnet outage, then 10-minute NIC outage on the edge, fixture removed after | edge `Ready` within 5 min of each restore; transfers resume with zero checksum mismatches; the long-lived stream survives |
| T+50 h | **Argo change 2**: `revision` 4 → 5 | as change 1 |
| T+72 h | End: collect and analyse | below |

Both commits are prepared and signed ahead, then pushed at their time; if
`main` has moved in between, the second is rebased (a signing touch).

### Pass (plan)

Argo CD history shows both commits applied, all Applications
Synced/Healthy; S1 and S2 are new snapshots with timestamps on the
schedule; the S2 restore matches both checksums; each restarted node
`Ready` with probes within 10 minutes; the WAN outage criteria above; and
zero unexplained failed units, data corruption, OOM kills or repeated
evictions over the 72 hours. Probe gaps are explained by a scheduled action
or they count against the soak.

### Fixtures

`provisioning/bluefin/fixtures/soak-data.yaml` (a Job on the control plane
mounting the `video` PVC read-write, writing the named file from
`/dev/urandom` and printing its sha256) and `soak-restore.yaml` (restic
restores one snapshot ID's `p5-soak-*` files into an emptyDir, then prints
their sha256). Both are applied by hand with the file name or snapshot ID
substituted.

## After the soak: fixes for F28 and F29

### F29: one CoreDNS replica per node

**Facts (2026-12-10).** kubeadm owns the `coredns` Deployment (2
replicas, a *preferred* pod anti-affinity on `kubernetes.io/hostname`)
and the `kube-dns` Service; `kubeadm upgrade apply` rewrites both. Kured's
control-plane drain on 12-09 01:24 moved both replicas to the worker, and
nothing moved one back after the uncordon. Node-local lookups would need
`trafficDistribution: PreferSameNode` on `kube-dns` *and* Cilium's
`enable-service-topology`, which the homelab apply sets to `false` at every
control-plane boot: a platform change (upstream candidate), not a pilot
keeper.

**Fix.** Keep one replica on each schedulable node. With one replica per
node, a resolver retry after a lost cross-site lookup has an even chance of
reaching the local replica, and losing the link takes out at most half the
DNS capacity.
- `pilot-dns-spread.timer` on the control plane runs
  `pilot-dns-spread.service` every 5 minutes (and 2 minutes after boot). A
  timer rather than a boot unit: a worker reboot runs nothing on the
  control plane.
- The script lists the Ready, schedulable nodes CoreDNS can run on (no
  `NoSchedule`/`NoExecute` taint other than the control-plane one, so not
  the edge) and the running CoreDNS pods. If two pods share a node while an
  eligible node has none, and the Deployment is fully available, it deletes
  the newest pod on the doubled node; the anti-affinity places the
  replacement on the empty node. Otherwise it does nothing. Never more than
  one delete per run.
- Installed by `mise bluefin:pilot:dns-spread` and by bootstrap.
- kubeadm's Deployment is not edited, so `kubeadm upgrade apply` cannot
  undo it.

**Pass.** After install, one CoreDNS pod per local node; after a drain and
uncordon of either node, one per node again within 10 minutes; DNS lookups
from a control-plane pod succeed throughout.

### F28: the echo backend survives a drain

**Facts (2026-12-10).** `edge-backend` (agnhost netexec, stateless) and
`edge-blob` (a 1 GiB random file generated at pod start) each run one pod,
pinned to the worker by `nodeSelector`; no PodDisruptionBudget exists in the
cluster. The control plane has no taint; the edge's
`pilot.bluefin/edge:NoSchedule` keeps pods off it.

**Fix (`edge-backend` only).** Two replicas, the `nodeSelector` dropped, a
*required* pod anti-affinity on `kubernetes.io/hostname` (one pod per local
node; during a drain the evicted pod's replacement stays `Pending` and
lands back on its node after the uncordon, so no rebalancing is needed), a
PodDisruptionBudget `minAvailable: 1`, and a rolling update of
`maxSurge: 0, maxUnavailable: 1` (a surge pod could never schedule under the
required anti-affinity).

**Not changed: `edge-blob`.** Each pod generates its own random file, so
two replicas would serve different files and checksums, and the transfer
check would fail at random. It stays one pod on the worker; a drain of the
worker takes `transfer` down for the drain (F28).

**Production note.** Stateless services behind the edge follow the
`edge-backend` pattern. Workloads with node-local data (Jellyfin, the
databases) cannot run two replicas; for them the mitigation is kured's
reboot window (`HOMELAB_KURED_START_TIME`/`END_TIME`), so planned reboots
fall at night. The pilot keeps the all-day window.

**Pass.** After the sync, one `edge-backend` pod on each local node; a
drain of the worker under a steady `echo` probe through the public edge
loses no request to a `503`; after the uncordon, one pod per node again.
