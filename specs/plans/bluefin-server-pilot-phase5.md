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
