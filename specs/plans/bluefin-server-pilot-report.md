# Report: Bluefin Server homelab pilot

Issue #179. Pilot run 2026-11-09 to 2026-12-10. Evidence:
[results](bluefin-server-pilot-results.md) (per-step tables, findings
F1–F29); plan: [bluefin-server-pilot.md](bluefin-server-pilot.md). This
report summarises the evidence for the migration decision; the decision is
the operator's.

## Outcome

**Core pilot (Phases 0–5): pass.** An installed Bluefin Server control
plane and a public cloud worker ran the homelab templates, and bow's and
flutterina's services ran as Kubernetes workloads reconciled from this
repository by Argo CD, through upgrades, rollback, drains, outages and a
72-hour soak with automatic updates on.

| Phase | Result |
| --- | --- |
| 0 Baseline, release, recovery | pass |
| 1 Local control plane + worker | pass |
| 2 Host VPN + cross-site networking | pass, except `readyz` p95 over the DERP relay (540 ms vs 500 ms); on a direct path 51 ms (Phase 4b) |
| 3 Services as Kubernetes workloads | pass; push-to-rollout needs tuned Argo CD polling (196 s; template defaults 412 s vs 300 s) |
| 4 Hetzner edge worker | pass, both arms; **Envoy Gateway chosen** over Pangolin (operator, 2026-12-03) |
| 4b HostUp VPS XS edge | pass; **production edge: VPS XS** (operator, 2026-12-06) |
| 5 Updates, failures, recovery | pass: etcd restore, release upgrade incl. Kubernetes patch, A/B fallback, drain/outage, kured with interlocks, 72 h soak |
| 6 Krytis runner (optional) | deferred: #235 |

**Recommendation:** the evidence supports migrating, with the production
work below done first, in particular the bow hardware checks, which no
pilot phase could cover.

**Decision: migrate** (operator, 2026-12-10), starting with the production
work below. Plan: [bluefin-migration.md](bluefin-migration.md).

## bow

**Proven in VMs:** runtime, persistent state and networking.
- MediaManager, PostgreSQL and Jellyfin on production image pins, data on
  static volumes over an LVM volume group shaped like bow's (two PVs, one
  linear LV). Database contents survived pod deletion, reboots and a hard
  kill (marker rows checksum identical).
- Backups: the production `dump.bash` and restic image in a CronJob every
  30 minutes; `restic check --read-data` clean; restores verified by file
  checksums, hardlinks, a dump load with exact table counts.
- Reinstall of both OS disks with the data disks kept: the same volume
  group and filesystem UUIDs, every Application `Synced`/`Healthy`
  20 min 54 s after the control plane's first boot (threshold 30 min).
- Buildbarn reachable over the tailnet as a Kubernetes Service; the
  BuildStream round trip passes.

**Pending (hardware, needs a non-destructive Bluefin boot on bow):** its
NIC, LVM activation on its real disks (Bluefin's initrd does not activate
LVM, F7; the pilot uses an unsigned `pilot-lvm2` sysext rebuilt per
release), `/dev/dri` transcoding for Jellyfin, and the USB drive's unlock
and mount. The current USB token has no PCR binding; test it rather than
assume re-enrollment.

## flutterina

- **Provider and size:** HostUp VPS XS, ≈ €6.13/month (Hetzner cpx22
  €20.61/month as the fallback; a cx23 cannot boot Bluefin, F1). Over 48 h:
  6,912,000 requests all `200`, p95 34 ms; transfers 245/257 Mbit/s; RAM
  available ≥ 70 %, CPU max 80 %, steal ≤ 2.1 %.
- **Edge:** Envoy Gateway with cert-manager; HTTP/3 needs an
  `EnvoyPatchPolicy` that the homelab apply disables at every
  control-plane boot, kept by a host unit (F22, #227, upstream #770). The
  echo backend survives a worker drain with two replicas and a disruption
  budget (325/325 `200`, F28).
- **Boot and recovery:** UEFI with TPM 2.0, Secure Boot in setup mode. The
  first boot needs a longer device timeout set by hand (F25,
  projectbluefin/server#786); no hosted rescue system, an ISO and browser
  console from the panel only; the provider firewall is set in the panel.
- **Tailnet:** direct path to home, 14 ms. After 10-minute tailnet and NIC
  outages the edge was `Ready` again within 27 s and 10 s.

## krytis-runner

Deferred with no blocker found yet: nothing was tested. The investigation
(host features, workflows on a pilot-only label, reboot deferral) is #235.
The existing Debian runner is unchanged.

## Operations

**Restore times (measured):**
- etcd snapshot restored into an isolated VM: API `readyz` in 12 min 38 s;
  fixtures, PVCs and object counts match.
- Full reinstall to all Applications healthy: 20 min 54 s from first boot.
- Node reboots: worker `Ready` in 20 s; control plane 2 min; through kured
  (drain, reboot, uncordon) about 3 minutes.
- Release fallback after a failed boot (three tries): 9 min 34 s.

**Expected migration outage (estimate, not measured):** about 30 minutes
of cluster bring-up and sync (the reinstall figure plus the bootstrap),
plus the time to copy bow's data onto the new layout and restore the
databases from their dumps, plus DNS for the public names. The data copy
dominates; measure it on bow's real volumes before booking the window.

**Ongoing maintenance:**
- Per release: vet it (signatures, attestation, template diff), rebuild
  the `pilot-lvm2` sysext for the new `VERSION_ID` and stage it before the
  upgrade (F11), and run `kubeadm upgrade apply` for Kubernetes patch
  releases.
- Updates: pinned sysupdate transfers (F11); kured drains and reboots with
  a blocking-pod selector for long jobs.
- Keepers that fight the homelab apply at every control-plane boot: the
  `EnvoyPatchPolicy` flag (#227) and kured's arguments; plus the CoreDNS
  spread timer (F29). Each disappears if upstream adds the setting.
- Renovate for image pins as today; Argo CD reconciles from `main`.
- HostUp install, rescue and firewall are panel work.

**Monthly cost:** edge VPS XS ≈ €6.13 (plus a flat 12.50 kr/month above
2 TB); bow is existing hardware.

## Remaining production work

1. bow hardware checks (above), then a production design for bow as the
   control plane (data disks, LVM activation, USB, GPU).
2. Placement: services that must stay up through drains need two replicas
   and a disruption budget (F28); workloads with node-local data cannot, so
   set kured's reboot window to the night (`HOMELAB_KURED_START_TIME`/
   `END_TIME`).
3. Cross-site links: the pilot's DERP-relayed node link caused F24 and
   F29; production (bow and the edge) has a direct path, but check it at
   cutover.
4. Boot health: F26 (no rollback with kured off; keep kured on) and F27
   (the gate covers only ~10 s of boot; a later health signal would need
   upstream work).
5. Upstream, each needing the operator's permission: kured's selector
   as a homelab setting, F27, F29 node-local DNS
   (`PreferSameNode` with Cilium service topology). Filed upstream in
   projectbluefin/server, each with an open fix PR as of 2026-12-14:
   #770 (F22) → PR #808, a `HOMELAB_ENVOY_PATCH_POLICY=yes` switch that
   would retire the #227 keeper once released and checked on a cluster;
   #786 (F25) → PR #788, repart with `--discard=no`, ready for merge (test
   the first release with it on the VPS XS and report the repart timing);
   #789 (Alertmanager receivers, Watchdog included, cannot be routed)
   → PR #807, matcher strategy `None`.
6. A HostUp task or skill for install, rescue and firewall, when production
   moves there.
7. Migration runbook: data copy, database restore, DNS cutover, rollback
   plan, and retiring the old edge (flutterina's Pangolin and Newt).

## Pilot resources

Torn down 2026-12-10 (operator): both local VMs stopped and deleted, their
user units removed; the VPS XS stopped by the operator. A production edge
on it needs a reinstall and a join to the production cluster. Evidence and
the v26.12.3412 release cache are kept on the operator workstation.
