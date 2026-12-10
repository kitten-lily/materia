# Results: Bluefin Server homelab pilot

Plan: [bluefin-server-pilot.md](bluefin-server-pilot.md). Issue #179.
Final report: [bluefin-server-pilot-report.md](bluefin-server-pilot-report.md).
Artifacts are cached outside the repo on the operator workstation under
`~/.cache/bluefin-pilot/<version>/` (not tracked). **Pinned release:
v26.11.2506** (re-pinned 2026-11-20, see "Re-pin" under Phase 0 step 3); the
v26.11.1701 evidence below is kept as the record of the first verification.
Since Phase 5 step 2 (2026-12-06) the local nodes run, and the tooling pins,
**v26.12.3412**; the edge stays on v26.11.2506.

## Phase summary

| Phase | Status | Evidence |
| --- | --- | --- |
| 0 — Baseline, release, recovery | **pass** (step 4's two checks ran in Phase 1, 2026-11-20) | below |
| 1 — Local control plane + worker | **pass** 2026-11-20 | below |
| 2 — Host VPN + cross-site networking | **pass** 2026-11-21, except `readyz` p95 (540 ms over DERP vs 500 ms), deferred to Phase 4 by decision | below |
| 3 — Persistent services as Kubernetes workloads | **pass** 2026-11-22: steps 0–6 all pass; step 1's push-to-rollout passes only with tuned polling (miss at the template's 412 s); findings F7–F11 | below |
| 4 — Hetzner edge worker | **pass** 2026-12-03: both arms pass steps 3–5 on the cpx22 (F19–F23); **Envoy chosen** (operator, 2026-12-03); server deleted 2026-12-03 | below |
| 4b — Edge on a hostup.se VPS XS | steps 1-5 **pass** 2026-12-06: 48 h, 6,912,000 requests all `200`, transfers 245/257 Mbit/s, steal ≤ 2.1 %; **production edge: VPS XS** (operator, 2026-12-06) (step 1 after F25: slow first-boot discard, worked around); TPM 2.0; direct tailnet path 14 ms, `readyz` p95 51 ms; Envoy arm only, compared against the cpx22 (a cx23 check was dropped: no UEFI, F1) | below |
| 5 — Updates, failures, recovery | **pass** 2026-12-10: step 1 **pass** 2026-12-06 (etcd snapshot restored into an isolated VM, `readyz` in 12 min 38 s, fixture checksums, PVCs and object counts match); step 2 **pass** 2026-12-06 (worker then control plane to **v26.12.3412**, Kubernetes v1.35.11 incl. `kubeadm upgrade apply`; probes passing 60 s / 7 min 55 s after reboot; upstream #708 repart `No changes.` on real disks; edge served 300/300 through the control-plane reboot); step 3 **pass** 2026-12-06 (crash-looping pod: release blessed; failed host unit without kubelet: three tries, fallback to 26.11.2506 in 9 min 34 s, data intact; with kubelet running only a kured flag, F26; gate covers ~10 s of boot, F27); step 4 **pass** 2026-12-07 (drain mid-backup: restic retried and finished, check and restore clean; control plane down 10 min: 60,000/60,000 edge requests `200`, missed backup ran on return; kured and sysupdate timers on, kured blocked by a labelled pod at every period and rebooted 3 min 33 s after it ended); step 5 **pass** 2026-12-10 (72 h soak with kured and automatic updates on: both Argo changes applied, kured reboots of both nodes with probes back within 3 min, S1 and S2 restores match, WAN outage criteria met, no evictions, OOM kills or failed units; F28 single-replica edge backends, F29 CoreDNS only on the worker); #227 kept by a control-plane unit, HTTP/3 survives a reboot unattended; control plane moved to adora, both local VMs persistent user units | below |
| 6 — Krytis runner (optional) | not started | |

## Phase 0 — 2026-11-09

### Step 1: production inventory (read-only) — pass, except traffic baseline

Collected over the tailnet with `hostnamectl`, `/sys/firmware/efi`, `free`,
`lsblk`, `df`, the live `materia-update.container`, `podman image inspect`,
`journalctl -u materia-update.service`, `systemctl --failed`, `nft list
tables`, `iptables -V` and `podman ps`.

| Fact | bow | flutterina |
| --- | --- | --- |
| Hardware | Dell OptiPlex 7090, i5-10500T, 12 threads | Hetzner vServer (KVM), AMD EPYC-Rome, 2 vCPU |
| Firmware | **UEFI** | **legacy BIOS** (SeaBIOS, "20171111") |
| OS | Flatcar 4757.2.3, kernel 6.12.114 | Flatcar 4757.2.3, kernel 6.12.114 |
| RAM | 31 GiB, ~28 GiB available, no swap | 3.7 GiB, 2.4 GiB available, no swap |
| Root disk | 931 GiB SSD, `/` 78% used (643/868 GiB) | 38 GiB, `/` 62% used (18/31 GiB) |
| Data | LVM `vg_data/lv_data` over two NVMe (1.8 + 3.6 TiB), ext4 5.5 TiB, **93% used**; LUKS2 USB 7.3 TiB XFS at `/mnt/usb`, 71% | none |
| Firewall | nftables active (`inet filter`) + netavark iptables-nft | no host nftables; netavark iptables-nft; Hetzner cloud firewall |
| Live Materia | `v0.8.0@sha256:7276f4a7…6d532d` | same |
| Last Materia runs | 2026-11-08 and -09 05:00, clean ("Nothing to do") | same |
| Failed units | none | none |
| Containers | 12 up (media, DBs, buildbarn, tailscale-gateway, beszel-agent) | 8 up (pangolin pod, newt, tailscale, beszel hub/agent) |

The provisioning templates pin Materia `v0.8.1@sha256:52c10659…`, but both
hosts still run v0.8.0. This is the expected "template pins don't reach a
running host" gap (`mise materia:sync-image` not yet run for v0.8.1). It is
not a pilot blocker: the pilot pins v0.8.1 (plan, Phase 3 step 3). The
production sync is separate work.

**Traffic baseline: pending.** Traefik has neither access logs nor metrics
enabled (`traefik_config.yml.gotmpl`), so flutterina's peak request rate and
concurrency cannot be read from existing data. Only throughput is available
(beszel). Getting a request-rate baseline needs a production config change
(Traefik metrics or access log), which needs its own approval. Until then,
Phase 4's load profile can only be specified as throughput.

### Step 2: home-side virtualization — pass

Candidate: the operator workstation (melog): 16 threads, 31 GiB RAM (~20 GiB
available under normal use), `/dev/kvm`, `qemu-system-x86_64`, OVMF
including Secure Boot variants (`OVMF_CODE_4M.secboot.fd`). libvirt is not
installed or running, so `virt-host-validate` is unavailable; plain QEMU is
enough. `/var` has 76 GiB free (92% used), which does not fit the plan's
allocation (64 + 2 data + 40 GiB) fully provisioned. Use sparse qcow2 and
shrink the OS disks, or pick another host.

UEFI console boot test, 2026-11-09, on melog:

- QEMU 10.2.4, `q35` with KVM, 4 vCPU, 8 GiB, `OVMF_CODE.fd` (the non-SMM
  build) with a fresh copy of `OVMF_VARS.fd`. The verified
  installer image was attached as a USB disk through a qcow2 overlay (the
  downloaded image is never written), plus an empty 64 GiB sparse virtio
  target disk. Console captured from serial and by QMP `screendump`. Run
  files are in `~/.cache/bluefin-pilot/vm/uefi-test/`.
- First boot: OVMF loaded the installer's systemd-boot, which found the
  firmware in Secure Boot setup mode, printed `Enrolling secure boot keys
  from directory: \loader\keys\auto` and `Custom Secure Boot keys
  successfully enrolled, rebooting the system now!`, then rebooted. **The
  installer enrolls its own PK/KEK/db into any firmware left in setup
  mode.** See F4.
- Second boot (same NVRAM): the systemd-boot menu offered "Bluefin Server
  26.11.1701" (installer), "Bluefin Home Server (home-server)", "Homelab:
  control plane", "Homelab: node" and "Reboot Into Firmware Interface". It
  auto-booted the default. The kernel came up at ~2.4 s, and about 60 s after
  start the VGA console showed the installer prompt: "Install Bluefin Server
  26.11.1701 to which disk? … 1) 64G unknown model /dev/vda … Disk number
  [1], or q to cancel". It listed only the target disk, not the USB it booted
  from, and says it confirms again before erasing.
- Serial noise only: 10 `Failed to preset all unit` lines for generated or
  masked units, and `systemd-gpt-auto-generator … exit status 1` (expected
  when booting from a USB image with no root-disk GPT). No unit failures are
  visible on the console.
- Stopped via QMP `quit` without answering the prompt. The target qcow2 stayed
  at ~200 KB, so nothing was installed.

Correction: the installer's `bluefin-installer-secure-boot.service` check
went straight to the disk prompt. Per upstream `usb-installer.md`, it does
that only when Secure Boot is on with the Bluefin certificate in `db`; every
other state shows a warning first. So after enrollment this firmware ran with
Secure Boot on, even on the non-SMM OVMF build (whose variable store is not
SMM-protected). Still needed in Phase 1: the SMM build
(`OVMF_CODE_4M.secboot.fd`, `smm=on`) for a tamper-resistant variable store,
an actual install, and the recovery boot from the installer over an installed
disk (Phase 0 step 4).

### Step 3: release verification — pass

- Release v26.11.1701, commit `b928b45bd7a0633de04febf3d654fa084c182e00`,
  published 2026-11-06T08:02Z, not a prerelease.
- Trust root taken from the **pinned git commit**, not the release assets:
  `files/os/sysupdate-keys/import-pubring.gpg` (sha256 `9d5a35be…3f239`),
  key `7A87 E575 D29F 60A4 9B20 D475 709B 5477 95F9 9C34`, "Bluefin Server
  Release Signing <releases@projectbluefin.io>", RSA 4096, created
  2026-07-10.
- `gpgv --keyring ./trust/import-pubring.gpg SHA256SUMS.gpg SHA256SUMS` →
  `Good signature`, made 2026-11-06 08:52 CET by that key.
- `sha256sum --check --ignore-missing SHA256SUMS` → all 12 selected assets
  `OK`, each listed individually (below). `SHA256SUMS` sha256
  `79c072df…25f3`.
- `gh attestation verify bluefin-server-installer_26.11.1701.raw --repo
  projectbluefin/server` → exit 0.

| Asset | sha256 |
| --- | --- |
| `bluefin-server-installer_26.11.1701.raw` | `580116f410b8f2de43afd7df68a63c5747bfe0e3ff43079eacbe3d0fa230e6c8` |
| `kubeadm_26.11.1701.raw.zst` | `6d5e97ae4eb34745886cfc8e3b0e0851afeec0082e7ee896006d3a8879110f97` |
| `homelab_26.11.1701.raw.zst` | `b2b572a30da88fb9ed451dc9f173f024c3ca433b55fb46a11c878d4c21245d37` |
| `podman_26.11.1701.raw.zst` | `8617d30f5e52454e9f500f862e82ebdb4dc3ae08fec326596ab0285b3e654d7b` |
| `tailscale_26.11.1701.raw.zst` | `f21ef7d71d4f3601744fd202c79331c6a4ccaa65ed2f0ae1ae159f969007a341` |
| `argo-workflows_26.11.1701.raw.zst` | `b741abd462b8cedd5d76aeb4ea31789beca2dadfd0aafb9cfdb7ce6699ad8882` |
| `mcp_26.11.1701.raw.zst` | `74aa6abf24349a8a50c0f687250d3dd7fb2e38e2912732b274684d281abf7b4a` |
| `kubestellar_26.11.1701.raw.zst` | `7501092503a64523c35900574ea1009e0ad0ffe439ff8fc5acfae94c48c56fbe` |
| `homelab-control-plane.bu` | `74f91db8018ab7842cc870d4afd1b2db0fcaae47ea714db1ded8abd0e77e2875` |
| `homelab-node.bu` | `531aaf4344e75421750bcd70532f651801f057e051b3adc7df8036cd4ad2e62d` |
| `homelab-control-plane.ign` | `1e337b4c8336337fd2c133f77f0b2f0a9361f9362b47bf69ad29b0811e91c786` |
| `homelab-node.ign` | `57db9d6ca0817dbae57aa410c308b8eb53eaf245a1bbe29533f360f8fcbf7bd3` |

Versions read from the extracted sysexts (`fsck.erofs --extract`):
Kubernetes **v1.35.10** (`kubeadm version`, `kubelet --version`),
containerd/runc/crictl shipped in the kubeadm sysext; Cilium **v1.20.2**
(`quay.io/cilium/cilium:v1.20.2` in the homelab manifests); kured
**1.23.0** (digest-pinned). All sysexts report `ARCHITECTURE=x86-64`.

Second release for update testing: superseded by the re-pin below; pick it
at Phase 5 from releases newer than v26.11.2506 and check its Kubernetes
minor first.

### Step 3 (repeat): re-pin to v26.11.2506 — pass, 2026-11-20

Why: upstream moved 47 commits between the old pin (`b928b45`) and the newest
release (`d7f2890`, v26.11.2506, published 2026-11-20 07:30 UTC; 48 releases
in two weeks, numbered by CI run). Reviewed `compare/b928b45...d7f2890`; most
commits are dependency bumps and CI fixes. Relevant to the pilot:

| Upstream change | Effect |
| --- | --- |
| #591 join loop skips candidates that cannot prove the passphrase; a restarted join no longer trusts a bare token | correctness and security fix for joining |
| #663 kubeadm sysext raises `fs.inotify.max_user_instances` 8192 and `max_user_watches` 1048576 | prevents "too many open files" once pods run |
| #648 Secure Boot `.auth` files signed with attributes 0x27 instead of 0x67 (#612: firmware rejected the enroll) | see the control run below: did not reproduce on melog's firmware |
| #595 release gate on A/B slot headroom; k0s keeps two images | background for Phase 5 |
| Tailscale 1.104.5 → 1.104.7, runc 1.3.6 → 1.3.7 | patch bumps |

Unchanged (so F2, F3 and the network decisions stand): the homelab templates
are byte-identical (same sha256 for `homelab-control-plane.bu`/`.ign` and
`homelab-node.bu`/`.ign`); the extracted homelab manifests are identical
(`diff -rq`); Kubernetes v1.35.10; Cilium v1.20.2; kured 1.23.0 (same digest);
the Podman sysext still has no Quadlet generator and no system units; the
Tailscale sysext still ships `tailscaled.service` disabled by preset.

Verification, same procedure as before:

- Trust root from the new pinned commit,
  `files/os/sysupdate-keys/import-pubring.gpg`: byte-identical to the one from
  `b928b45` (sha256 `9d5a35be…3f239`), same key
  `7A87 E575 D29F 60A4 9B20 D475 709B 5477 95F9 9C34`.
- `gpgv --keyring ./trust/import-pubring.gpg SHA256SUMS.gpg SHA256SUMS` →
  `Good signature`, made 2026-11-20 08:18 CET. `SHA256SUMS` sha256
  `4615a9ee…b299`.
- `sha256sum --check --ignore-missing SHA256SUMS` → all 12 selected assets
  `OK`, exit 0. `gh attestation verify` on the installer → exit 0.
- GitHub reports the release `immutable: false`, as before; the hashes below
  are the pin.

| Asset | sha256 |
| --- | --- |
| `bluefin-server-installer_26.11.2506.raw` | `68bac3c0e9ab4312b3e1d1d1a7b786916253fe619b30db0d0fe8c1da3525db14` |
| `kubeadm_26.11.2506.raw.zst` | `e49c715d52dca1e71a0274c869fd45aeafb6e303ed567963476ee81f981fd7da` |
| `homelab_26.11.2506.raw.zst` | `3ef02f12331a57a27e93a70025abfdc7bafd4945a5ac1ee5b3ab09040ed10066` |
| `podman_26.11.2506.raw.zst` | `853f59a6642d4a226313b2946747b5e89faf7615c67fef015fb6af2333bfe115` |
| `tailscale_26.11.2506.raw.zst` | `64685f39dd7620027aed17916e475313b893c86fbfdf6efb74bd2f7b76dd99a3` |
| `argo-workflows_26.11.2506.raw.zst` | `28ebd30d0638e3743d77adcc625eb982e2131ac00c680059c5696955fd8dacf9` |
| `mcp_26.11.2506.raw.zst` | `01f6690ce1f40dd3a6226eefab3c9e084a74293d9158e36239325b700b504539` |
| `kubestellar_26.11.2506.raw.zst` | `2c8ab7667bf5f404d742d11bbf8ba09ed2c4d4309c8f1524426a2e1f9d5125f8` |
| `homelab-control-plane.bu` | `74f91db8018ab7842cc870d4afd1b2db0fcaae47ea714db1ded8abd0e77e2875` |
| `homelab-node.bu` | `531aaf4344e75421750bcd70532f651801f057e051b3adc7df8036cd4ad2e62d` |
| `homelab-control-plane.ign` | `1e337b4c8336337fd2c133f77f0b2f0a9361f9362b47bf69ad29b0811e91c786` |
| `homelab-node.ign` | `57db9d6ca0817dbae57aa410c308b8eb53eaf245a1bbe29533f360f8fcbf7bd3` |

Versions from the extracted sysexts: Kubernetes **v1.35.10**, runc **1.3.7**,
Cilium **v1.20.2**, kured **1.23.0**, Tailscale **1.104.7**.

UEFI boot under SMM-protected Secure Boot firmware (the run the first test
deferred to Phase 1): QEMU `q35,smm=on` with
`-global driver=cfi.pflash01,property=secure,value=on`,
`OVMF_CODE_4M.secboot.fd` and a fresh `OVMF_VARS_4M.secboot.fd`. (A first try
had the device name wrong, `cfi.flash01`; QEMU warned `invalid class name`,
so that run was discarded and redone from fresh variables.)

- v26.11.2506: first boot printed `Custom Secure Boot keys successfully
  enrolled, rebooting the system now!`; second boot reached the installer's
  disk prompt with no Secure Boot warning, which per upstream happens only
  when Secure Boot is on with the Bluefin certificate in `db`.
- Control, v26.11.1701 on identical firmware and fresh variables: **the same
  result**, enrollment and a silent pass. #612's rejection does not reproduce
  with this OVMF build, so it depends on the firmware. The earlier claim in
  this session that 1701 "would most likely fail" under the SMM build was an
  inference and was wrong. Whether Hetzner's firmware is affected stays a
  Phase 4 check; on the pinned v26.11.2506 it is fixed either way.
- Both runs stopped at the disk prompt via QMP `quit`; target disks stayed at
  ~200 KB. Run files: `~/.cache/bluefin-pilot/vm/uefi-test-2506/` and
  `~/.cache/bluefin-pilot/vm/uefi-control-1701/`.

This also covers the Phase 1 item "Secure Boot under the SMM build" from the
first UEFI test.

### Step 4: recovery procedures — pass (checks ran in Phase 1, see "Phase 1 step 6")

Procedures and restore inputs:
[bluefin-server-pilot-recovery.md](bluefin-server-pilot-recovery.md).
Upstream facts that shaped them: no emergency shell (a failed boot reboots);
the installer is offline with no shell, so its "recovery boot" is a
reinstall; root is locked unless a console password is set at first boot.
Pilot policy: every node gets a console root password. Its two checks
(console access with networking off, reinstall over an installed disk) need
an installed node and run in Phase 1. The tailnet enrollment policy and the
pilot Proton Pass vault are proposed, not applied.

### Step 5: network posture — pass

Decided by the operator on 2026-11-09:

| Item | Decision | Why |
| --- | --- | --- |
| Tailscale netfilter mode | **off** on every pilot node (`--netfilter-mode=off`) | keeps Tailscale from writing rules next to Cilium's; the pilot nodes advertise no routes and are not exit nodes, so only the 100.64.0.0/10 anti-spoof drop is lost |
| Host firewall | **Cilium host policies** (host firewall, `CiliumClusterwideNetworkPolicy` with a node selector) | Bluefin ships no host firewall at all (no nftables files in the source tree); Kubernetes-native; also covers the `hostNetwork` Pangolin pod; production bow would need the same to replace its nftables posture |
| Pilot Hetzner firewall | created now, rules below | free; required before Phase 4 creates a server |
| Tailscale relay | the pilot does not use flutterina's production peer relay | no production dependency; udp/41641 is open on the edge instead |

Facts behind the decisions, from the extracted sysexts: `tailscaled.service`
runs natively on the host with `--port=${PORT}` (41641 by default, from
`/usr/share/bluefin/tailscale/tailscaled.defaults`, overridable in
`/etc/default/tailscaled`) and is **disabled** by preset (`80-tailscale.preset`),
so the pilot Butane must enable it. Cilium runs in `routing-mode: tunnel`,
`tunnel-protocol: vxlan` (udp/8472) with `enable-ipv4-masquerade`. Joining
defaults to mDNS plus a passphrase on TCP 6447; `HOMELAB_CONTROL_PLANE`
skips mDNS and is set on every node.

Pilot firewall `bluefin-pilot` (id 12011815, label `pilot=bluefin`),
created 2026-11-09 20:51 CET, **not applied** to any server; Phase 4
attaches it at server creation. Inbound, from `0.0.0.0/0` and `::/0`:

| Protocol/port | Purpose |
| --- | --- |
| tcp/443 | Traefik HTTPS (Pangolin test) |
| udp/443 | Traefik HTTP/3 |
| udp/51820 | Gerbil WireGuard |
| udp/21820 | Gerbil client relay |
| udp/41641 | Tailscale direct peer connections |
| icmp | diagnostics |

No rule for tcp/22, 6443, 6447, 10250 or udp/8472: SSH, the API, joining,
kubelet and VXLAN all go over the tailnet. Verified with `hcloud firewall
describe bluefin-pilot`. Remove it in the pilot cleanup.

Operator actions: the `bluefin-pilot` Proton Pass vault was created on
2026-11-09 (`pass-cli vault list` shows it; it holds no items yet). The
tailnet policy was applied on 2026-11-20 (recovery doc, T2), with two
changes from the proposal after comparing it with the live policy: no
separate operator grant (the existing `autogroup:member` → `*` grant already
covers operator devices), and `tag:bluefin-pilot` added to the `nodeAttrs`
`ipPool` target (`100.64.0.0/12`), so pilot nodes cannot get addresses inside
Gerbil's `100.89.128.0/20` tunnel range. The policy carries `tests` asserting
pilot ↔ production denial. Auth key generated (reusable, 7-day expiry, not
ephemeral, pre-approved, `tag:bluefin-pilot` only) and stored in the
`bluefin-pilot` vault as `tailscale-auth-key`, field `key`; read back with
`pass-cli item view --vault-name bluefin-pilot --item-title
tailscale-auth-key --field key` (exit 0, one 61-character line starting
`tskey-auth-`; value not printed). **Phase 0 operator prerequisites are
complete.**

## Phase 1 — 2026-11-20

Design: [bluefin-server-pilot-phase1.md](bluefin-server-pilot-phase1.md).
Tooling: `mise bluefin:pilot:render`, `mise bluefin:pilot:vm`. Fixtures:
`provisioning/bluefin/fixtures/`. Release v26.11.2506, both VMs on melog
under SMM Secure Boot OVMF, control plane `10.77.0.10`, worker `10.77.0.11`
on the loopback-bound QEMU multicast segment.

| Step | Result | Evidence |
| --- | --- | --- |
| 1 Render | pass | butane 0.29.0 `--strict` exit 0 for both; control plane 6.3 KB, worker 2.4 KB |
| 2 Install + first boot | pass | both: unattended `sysinstall=success 0`; `bootctl`: `Secure Boot: enabled (user)`; `/usr` = `/dev/mapper/usr` erofs; sysexts merged (cp: kubeadm, homelab, argo-workflows, mcp, kubestellar; worker: kubeadm, homelab); `systemctl --failed` empty; both sysupdate timers `masked`; `passwd -S root` = `P`; no kured DaemonSet |
| 3 Init, join, dataplane | pass | cp `Ready` 61 s after first boot; worker `Ready` 61 s after its first boot (threshold 20 min); InternalIPs `10.77.0.10`/`.11`; join log `got a join token … endpoint=10.77.0.10:6443`; `ciliumnodes` and `cilium-dbg node list` show only `10.77.0.x`; pod↔pod across nodes both ways, Service-by-name backed only by the other node's pod both ways, `kubernetes.default` → `10.96.0.1` from both; `cilium-dbg status` OK; `/readyz` ok |
| 4 Components, storage | pass | applier `all enabled components applied`; 39 pods, none failing; `local-path` default; PVC fixture on the worker sha256 `3326f462…668b` = expected, unchanged after both worker reboots |
| 4b Add-on access | pass, 13/13 | Gateway `10.77.0.240` (pool); TLS for argo/mcp/kubestellar verifies against `homelab-ca`; port 80 → `301 https://`; Argo 401 / 200 with `kubectl create token`; MCP 401 / read OK with `mcp-client`, tool list read-only, write refused and no object created; Console `/auth/github` 401 / 3xx with `kc_auth` cookie; Console login not in the journal |
| 5 Reboots | pass | worker 105 s and 111 s to both `Ready`; control plane 32 s and 27 s (threshold 10 min); node UIDs unchanged; no failed units; fixture checksum unchanged. One CoreDNS replica needed ~3 min to pass readiness after the last control-plane reboot (inside the 10-minute pod threshold) |
| 6a Console, no network | pass | both NICs link down via QMP `set_link` (`no-carrier`, SSH timed out); root logged in on tty1 with the vault password (`uid=0(root)`); links restored, both nodes `Ready` 12 s later |
| 6b Reinstall worker, keep data | pass | node deleted (K1), OS disk reinstalled from the installer with enrolled firmware (L3, `--reinstall`), worker rejoined and `Ready` 158 s after the reinstall began with a new node UID; data disk xfs UUID `0b47be81…` and fixture sha256 `22b92180…` unchanged; root password applied on the fresh disk's first boot |

Defects found and fixed during the run (all in the pilot tooling, none
upstream):

- **Root password hash with a trailing newline.** `openssl passwd -6` ends
  its output with `\n`; upstream requires a crypt(5) hash with none. Root
  stayed locked (`!unprovisioned`), so console login failed, and sshd (no
  PAM) also refused the key for the locked account. The credential applies
  only on an installed disk's first boot, so the control plane was
  reinstalled. `render` now strips the newline and checks the `$6$` prefix.
- **SSH offered the agent's keys first.** The workstation agent's four
  security keys used up sshd's attempts before the pilot key. The pilot ssh
  config (`~/.cache/bluefin-pilot/secrets/ssh_config`) sets
  `IdentitiesOnly yes` and `IdentityAgent none`.
- **PVC fixture used `nodeName`.** With `WaitForFirstConsumer` the PVC binds
  only after the scheduler picks a node; `nodeName` bypasses the scheduler, so
  it stayed `Pending`. The fixture uses a `nodeSelector`.
- **`install` assumed fresh firmware.** A reinstall over enrolled firmware
  has no enrollment reset; `vm install --reinstall` skips that stage.

Observations to follow up:

- The worker takes ~5× longer than the control plane to reboot (105–111 s
  vs 21–22 s to a new boot). Not a failure; look at its shutdown journal
  before Phase 5's timing thresholds.
- The secrets added to the `bluefin-pilot` vault: `ssh-root`,
  `root-console-password`, `join-passphrase` (alongside
  `tailscale-auth-key`).

## Phase 2 — 2026-11-20/21

Design: [bluefin-server-pilot-phase2.md](bluefin-server-pilot-phase2.md).
Both VMs rebuilt with `--topology tailnet`: one NIC each (QEMU user-net NAT),
no shared segment, so every node-to-node packet crosses Tailscale. Control
plane `<cp-tailnet-ip>`, worker `<worker-tailnet-ip>` (tailnet IPs; the MagicDNS
suffix is kept out of the repo).

| Step | Result | Evidence |
| --- | --- | --- |
| 1 Host Tailscale before Kubernetes | pass | `pilot-tailnet-prep` finished before `bluefin-cluster-join`, `kubeadm-init` and kubelet on both (cp 9.7 s, worker 53.7 s monotonic); `tailscale debug prefs`: `NetfilterMode: 0`, `CorpDNS: true`, tag `tag:bluefin-pilot`; worker has one NIC (`enp0s4`) plus `tailscale0`; no failed units. Note: Bluefin ships **no `nft` and no `iptables`**, so "no Tailscale firewall rules" rests on `NetfilterMode: 0`, not on a ruleset listing (an earlier `nft list` check silently failed and proved nothing) |
| 1 Ordering of `init.yaml` writers | pass | final `init.yaml` matches the prep unit's own checksum (`sha256sum -c` OK): neither `kubeadm-init-config` nor `bluefin-cluster-prepare` changed it |
| 2 Endpoint and identity | pass | cp `Ready` 96 s after the (fixed) boot, worker `Ready` 108 s after its first boot; InternalIPs are the tailnet IPs; worker join log `endpoint=bluefin-pilot-cp.<tailnet>.ts.net:6443`; TLS to the FQDN verifies against the cluster CA from the workstation over the tailnet (`Verify return code: 0`) and from the worker (`readyz` 200, `ssl_verify=0`); SANs = FQDN, short name, tailnet IP; a wrong name fails verification (curl exit 60) |
| 3a Dataplane over the tailnet | pass | pod↔pod across nodes both ways, Service by name backed by the other node's pod both ways, `kubernetes.default` → `10.96.0.1` from both; Cilium node IPs are the tailnet IPs; pod-to-tailnet: a pod on the cp fetched `pilot-tailnet-ok` from a `tailscale serve` endpoint on the worker's host across the tailnet; 64 MiB pod→pod transfer checksum-intact at ~18.5 Mbit/s |
| 3a Path | DERP | both directions relayed by Tailscale DERP (`ams` one way, `lhr` the other), ~50 ms; `PeerRelay` empty; `netcheck` `MappingVariesByDestIP: true` on both (QEMU user-net behaves as hard NAT). The production peer relay is not granted to `tag:bluefin-pilot` by design, so the local numbers are a worst case |
| 3a MTU | correct | pod `eth0` 1280 (Tailscale's MTU, Cilium's device MTU) with the pod default route at **mtu 1230** (1280 − 50 VXLAN), as Cilium's `getRouteMTU` intends; a 64 MiB transfer moved none of the fragment counters |

| 3a Connectivity test (baseline) | 81/82 | `cilium connectivity test` (CLI v0.20.2, sha256-verified; compatible with Cilium 1.17+), 56 skipped (CLI-marked unsafe tests incl. its own host-firewall tests, disabled features, k8s-localhost tests). The one failure, `no-unexpected-packet-drops`, reports exactly the pre-guard fragment-drop counts (5,539 / 6,967), unchanged across the whole run and across an agent restart: Cilium keeps drop metrics in a pinned BPF map. No new drops occurred. The first run (before the agent restart) also failed `check-log-errors` on the worker agent's 19:51–19:52 API timeouts from the loop window; after the restart that check passes |
| 3a Denial controls | pass (controls) | with the host firewall off, through the non-tailnet NIC: cp 6443 → 200, cp 10250 → 401, cp 6447 → connection arrives (seen on the guest with `ss`), worker 10250 → 401; worker 6443/6447 have no listener (negatives). Two probe-harness faults found and fixed first: the workstation has no `nc` (every earlier "closed" was the probe failing to run), and QEMU's forward accepts locally before trying the guest (a bare connect always "succeeds") |
| 3b Audit mode | pass, after 3 policy fixes | see "Step 3b findings" below. A short window then showed only the denial probes as would-deny. Running the connectivity test in audit mode failed 48/82: `policy-audit-mode` is node-wide, so it also made every pod-level deny policy audit-only (all failures were `*-deny`, L7, FQDN and entity-policy tests), which also means audit mode cannot be left on while validating pod policies |
| 3c Enforce: denial tests | pass (partial coverage) | through the non-tailnet NIC every probe is blocked on both nodes: tcp 6443, 10250, 6447 (no connection arrives on the guest) and udp 8472; Cilium's drop log records each as `Policy denied` from `10.0.2.2`, the UDP one decoded as a VXLAN tunnel packet. Partial: a private NAT, not a public address, and IPv4 only (see F6) |
| 3c Enforce: legitimate traffic | pass, after 4 more fixes | API from the workstation over the tailnet `Verify return code: 0`; worker → API by FQDN 200; dataplane fixture (pod↔pod both ways, Service by name, DNS) passes; `kubectl top` (metrics-server → kubelet 10250) and `exec` (API server → worker kubelet) work. Fixes found by the enforced connectivity test: Envoy L7 replies (11 L7 tests got 503), ICMP errors for PMTU, pod ICMP to the host, and Hubble Relay (crash-looped; see below). Final enforced run: **82/82 pass, 683 actions** (56 skipped as before) |
| 3c Pod-to-tailnet under enforcement | not tested | the only allowed pilot tailnet targets are the cluster nodes themselves, and pod → node host ports are deliberately denied (the drop log shows `Policy denied` from the pod identity to the worker's host port). The host firewall filters ingress to nodes only, so pod traffic to a non-node tailnet service should be unaffected; [INFERENCE] confirming it needs a pilot-tagged non-node tailnet device. Before enforcement, pod-to-tailnet passed (3a) |
| 3d Reboots (enforced) | pass | each node cold-rebooted twice (QEMU stop/start, so the current Ignition with the routing guard applies), one at a time; recovered = new bootID in the node status, node Ready, both Cilium agents ready: worker 33 s and 48 s, control plane 28 s and 24 s (threshold 10 min); every boot: prep unit success first try, both guard `ip rule`s installed by the drop-in, no failed units, no pod-network Tailscale path, host firewall enforcing on both devices. While the control plane is down the worker's agent crash-loops on API timeouts and recovers by itself. Fragment-drop counters were 0 after the reboots, and the connectivity test's drop check passed |

| 4 Resilience (run 2, valid) | pass, except `readyz` p95 | fixture `provisioning/bluefin/fixtures/resilience.yaml`: 64 MiB checksum transfers through a Service across nodes, every 15 s, plus a long-lived TCP connection. **Tailnet-only outage** (`tailscale down` on the worker for 10 min, with the leak below blocked and proven blocked: API by tailnet IP `000`): node `NotReady` after 57 s; after `tailscale up`, node `Ready` +22 s and first good transfer +63 s (threshold 300 s). **Whole-NIC cut** (extra test, QMP `set_link` 10 min): `NotReady` after 52 s; `Ready` +16 s, good transfer +47 s. 18 good transfers, 80 with no data (all inside the outages), 2 short reads, each beginning 6 s after an outage started (streams cut off, not corrupted); no full-length transfer ever had wrong data. **`readyz` from the worker over the tailnet: p50 151 ms, p95 540 ms, max 1.12 s (threshold p95 < 500 ms): miss**, on a DERP-relayed path (run 1: p95 1.08 s). Long-lived connection: **inconclusive** (`nc` never noticed its server pod being evicted and recreated; the server's own log was lost with the pod) |
| 4 Run 1 (invalid, kept for the record) | — | (a) **Harness leak:** with Tailscale down, the worker's route to the control plane's tailnet IP falls back to `via 10.0.2.2` (QEMU NAT on the workstation), and the workstation, itself a tailnet member allowed to reach pilot nodes, forwarded it: the API still answered 200, kubelet lease failures stopped after ~90 s, and the node never went `NotReady`. Pod traffic still failed (VXLAN from the workstation's address is not a known tunnel endpoint). Run 2 blocks it with `ip route add unreachable 100.64.0.0/10` on the worker for the duration of the outage. (b) The server pods were bare pods; evicted after the default 300 s unreachable toleration they were never recreated, so the NIC run "never recovered". Run 2 uses Deployments |

Step 4 observations:

- **Pods on the far side are evicted after 5 minutes of WAN outage.** In both
  outages the worker's pods were evicted at the default
  `node.kubernetes.io/unreachable` toleration of 300 s and recreated when the
  node returned. For a home control plane with a cloud worker (or the
  reverse), any WAN outage over 5 minutes reschedules every pod on the
  unreachable side. Site-pinned or stateful workloads need deliberate
  tolerations.
- **Leak block, now permanent (decided 2026-11-21):** the `tailscaled`
  drop-in also runs `ip route replace unreachable 100.64.0.0/10` before
  Tailscale starts. Tailscale's table 52 is consulted first, so it changes
  nothing while Tailscale is up (`ip route get <cp-tailnet-ip>` → `dev
  tailscale0 table 52`); when it is down, tailnet-bound traffic fails cleanly
  instead of leaking to the underlay. More specific routes inside the range
  (Gerbil's `100.89.128.0/20` on an edge node) still win. Installed on both
  VMs by hand and re-checked after a `tailscaled` restart: with Tailscale
  down on the worker, `ip route get <cp-tailnet-ip>` gives `No route to host`
  and the API by tailnet IP fails at once; after `tailscale up`, table 52
  again, `readyz` by FQDN 200, both nodes `Ready`, Cilium `OK`.
- **`readyz` p95 and throughput are DERP-bound locally.** Both VMs sit behind
  QEMU's user-mode NAT (`MappingVariesByDestIP: true`) and the pilot is not
  allowed to use the production peer relay, so every packet goes through
  Tailscale's public DERP relays (~50 ms, ~18.5 Mbit/s). The threshold has to
  be re-measured over a direct path (the Hetzner node, Phase 4) before the
  plan's "recommend separate clusters" clause is considered. **Decided
  2026-11-21: the miss does not block; Phase 4 re-measures `readyz` p95 over
  the direct path.**

Step 3b findings (host firewall in audit mode), each found because the plan
required checking effective state rather than trusting the applied objects:

- **Device list.** `devices: "tailscale0,enp0s5"` attached the firewall to
  only `tailscale0` on the worker, whose NIC is `enp0s4`. Now
  `tailscale0,en+` (Cilium's prefix wildcard); `cilium-dbg status` shows
  `Host firewall: Enabled [enp0s4, tailscale0]` / `[enp0s5, tailscale0]`.
- **Selector.** A `nodeSelector` on `kubernetes.io/hostname` selected
  nothing: the host endpoint carried only `reserved:host`, none of the Node's
  labels, so enforcement stayed `Disabled` and audit mode produced no host
  verdicts at all. Now `nodeSelector: {}` (every node here is a pilot node).
  Why the Node labels never reached the host endpoint is not yet understood;
  production must understand it before relying on a label selector.
- **Enforcement-only gaps, found by running the connectivity test enforced:**
  (1) Cilium's Envoy L7 proxy connects to backends from the node's
  `cilium_host` address, and the host firewall did not treat the backends'
  replies as replies, so every L7 test got 503; now pods may reach the host on
  TCP 32768–60999 (the kernel's ephemeral range; the only host listeners in
  it are `cilium-agent`/`containerd` on 127.0.0.1 and `tailscaled`'s peer API
  on the tailnet address). (2) ICMP destination-unreachable from outside was
  denied at the host, which would break path-MTU discovery over Tailscale's
  1280-byte MTU; ICMP types 3 and 11 are now allowed from anywhere. (3) Pods
  pinging the node. (4) **Hubble Relay crash-looped** (46 restarts) because it
  reaches each agent's Hubble server on the host network (tcp 4244, via the
  `hubble-peer` Service). The audit window missed it because the relay's
  connection predated it. Lesson: audit mode only shows flows that start
  while it runs; long-lived connections must be forced to reconnect (restart
  their pods) during the audit.
- **Identities.** On the worker, traffic from the control plane's host
  carries identity `kube-apiserver`, not `remote-node`, so every rule written
  for `remote-node` missed it. Audit also showed MetalLB memberlist (tcp
  7946) and Cilium node health pings (ICMP echo) between nodes with no rule.
  All three are now allowed. After that, a short audit window showed only the
  denial probes as would-deny: `10.0.2.2 →` 6443, 6447, 10250 and **udp
  8472** on both nodes, which is also the receiver-side positive control for
  the UDP probe.

Defects found and fixed during the run (all pilot tooling unless noted):

- **`/etc/default` does not exist** on Bluefin's factory `/etc`; writing
  `/etc/default/kubelet` failed and the prep unit retried every 30 s. The
  script creates the directory.
- **`homelab.conf` had no trailing newline,** so appending glued two settings
  into `HOMELAB_KURED=noHOMELAB_K8S_SERVICE_HOST=…`: Cilium fell back to the
  FQDN as its API host and the kured value was corrupt (kured happened not to
  deploy). The render now ends the template with a newline and the script
  checks before appending. The running control plane was repaired in place
  (applier re-run; Cilium rolled out with the tailnet IP) because a rebuild
  would have registered a second tailnet device and renamed the node.
- **Tailscale used the pod network as a "direct" path (tunnel in a tunnel).**
  See finding F5.

## Phase 3 — 2026-11-21 (in progress)

Design: [bluefin-server-pilot-phase3.md](bluefin-server-pilot-phase3.md).
Runs on the Phase 2 cluster until step 6 rebuilds it.

| Step | Result | Evidence |
| --- | --- | --- |
| 0 Unsigned sysext | pass | `pilot-lvm2_26.11.2506.raw` (EROFS, built by `mise bluefin:pilot:lvm2-sysext` from Alpine `lvm2-static` 2.03.32-r0, apk sha256 `ee262d61…`) merged by `systemd-sysext refresh` with the release's own extensions; `lvm version` 2.03.32 from `/usr/bin/lvm`; cluster stayed `Ready` through the refresh. The release's own sysexts are plain EROFS images too (no dm-verity signature): their trust comes from sysupdate's `SHA256SUMS.gpg`, so the static-path fallback was not needed |
| 0 Create | pass | PVs on `virtio-bluefin-data1/2` (checked empty with `blkid -p` first), VG `pilot_data` (2 PVs), LV `data` 15.99 GiB linear across both (bow's shape), ext4 label `pilot-data`, filesystem UUID recorded for the mount unit; fixtures (32/16 MiB media files, 256 MiB random, a hardlink pair across `Downloads/`→`Movies/`) written only after `findmnt` matched that UUID; a second `create` refuses. One creation-only quirk: the LV was made by our lvm with udev rules off and formatted afterwards, so `/dev/disk/by-uuid` appeared only after `udevadm trigger --action=change` |
| 0 Activation at boot | pass, **not by the initrd** | after reboot: `pilot-lvm-activate.service` activated the VG at 9.4 s, mounted 9.45 s, kubelet started 10.2 s; fixtures and hardlink inode intact. The initrd did nothing (no `pvscan` line), although the disks appeared there at 2.46 s: see F7 |
| 0 Missing disk | pass (pod half pending step 3) | booted with `--without-data 2`: lvm `Refusing activation of partial LV pilot_data/data` (missing PV, last on `/dev/vdc`), the unit failed after its minute of retries, the mount failed at 97 s (`dependency`), kubelet ran, both nodes `Ready`, `/var/lib/pilot-data` on the root disk empty. Disk reattached: same VG/LV UUIDs, fixtures intact |
| 1 Root and first sync | pass | `HOMELAB_ARGOCD_ROOT_REPO/REVISION/PATH` = this repository, `main`, `provisioning/bluefin/gitops/apps`; applier re-run (24 s) created `homelab-root` (template: `selfHeal: true`, `prune: false`), which created `pilot-sync-fixture`; both `Synced`/`Healthy` with no manual sync |
| 1 Pushed change, template defaults | **miss**: 412 s (threshold 300 s) | revision 1→2: Argo CD synced at +377 s, Reloader rolled the pod 1 s later. Cause: the controller's comparison expiry (`timeout.reconciliation` default 120 s plus up to 60 s jitter) stacked on the repo-server's cache of what `main` resolves to (`--revision-cache-expiration`, 3 min): the refresh at +158 s still saw the old commit, the next came at +376 s. Worst case at defaults ≈ 7 min |
| 1 Pushed change, tuned | pass: 196 s | `argocd-cm` `timeout.reconciliation: 60s`, `timeout.reconciliation.jitter: 10s` (keys the template does not set, so the applier's server-side apply should leave them: re-checked in step 2), controller restarted. Revision 2→3 in 196 s; worst case ≈ 3 min cache + 70 s ≈ 4.2 min. The revision cache itself has only a command-line flag (no `argocd-cmd-params-cm` key, no env var), and the template owns the repo-server's args, so it stays at 3 min. Production alternative: a git webhook, which needs the Argo CD API reachable from GitHub |
| 1 Hand edit | pass: 13 s | ConfigMap `revision` and Deployment `replicas` (3) changed with kubectl; both reverted by self-heal 13 s later. Reloader rolled the pod for the edit and again for the revert (expected churn: an annotated workload restarts on any drift of its ConfigMap) |
| 1 Broken manifest | recorded | a ConfigMap with list-valued `data` pushed: `OutOfSync`/**`Healthy`** after ~2.8 min, auto-sync then retried 5 times with backoff for 5.5 min before recording `SyncError` (the API server's unmarshal message) and a `Warning` `OperationCompleted` event. During the retries the application list shows only `OutOfSync`; the running workload was untouched. After the revert: `Synced`/`Healthy` 119 s after the push, but `operationState.phase` stays `Failed` (no new sync ran because live already matched), so "last sync failed" outlives the fix until the next real sync. Alerting on sync failure has to key on the `SyncError` condition or the event, not on health |
| 2 Key and KSOPS | pass | pilot-only age key generated in memory into the `bluefin-pilot` vault (item `sops-age-key`; public key in `.sops.yaml`, rule `provisioning/bluefin/gitops/.*\.sops\.yaml$`, only `data`/`stringData` encrypted). `mise bluefin:pilot:bootstrap`: key Secret from the vault on stdin, `argocd-cm` (`kustomize.buildOptions`, polling) and the repo-server patch (KSOPS v4.5.1 init container, pinned by index digest) by server-side apply under field manager `pilot-bootstrap`. Encrypted fixture synced 197 s after the push; consumer logged the expected sha256 prefix |
| 2 Rotation | pass: 43 s, and 84 s under server-side apply | revision 1→2 pushed: Argo CD synced at +7 s, Reloader rolled the consumer, new prefix logged at +43 s (lucky phase of the 60 s poll). Revision 2→3 (after switching to server-side apply) +84 s. No manual step |
| 2 No accidental disclosure | pass, one finding | Every value, plain and base64, scanned (patterns over stdin, never argv): 0 matches in git history (all refs, all patches), `kubectl get events -A`, the logs of every pod in `argocd`, `pilot-secret` and `reloader`, and the whole journal since boot. Argo CD's API views mask the Secret (`++++++++`, 0 matches): `/manifests` (behind `argocd app manifests`), the UI resource view and `/managed-resources` (the diff view). Authorised plaintext, by design of the model: the repo-server renders the decrypted Secret and its manifest cache (redis) holds it. **Finding:** with Argo CD's default client-side apply, the decrypted `stringData` sat **in plaintext** in the Secret's `kubectl.kubernetes.io/last-applied-configuration` annotation (Argo's views mask it, but any reader of the Secret, or of a backup or an etcd dump, gets plaintext beyond `data`). Fixed with `ServerSideApply=true` on the Application: the next real sync (the rotation) was an `Apply` and removed the annotation with no manual step. Every KSOPS Application should sync server-side. A slip: one check printed 30 characters of revision 2's base64 into the local session; revision 3 retired that value |
| 2 Template re-apply and reboot | pass | Before, after `systemctl restart bluefin-homelab-apply` (Result `success`) and after a control-plane reboot (applier `success` again): repo-server keeps the init container, both mounts and `SOPS_AGE_KEY_FILE`, `argocd-cm` keeps all three keys, the Deployment's generation stays 2 (the template's server-side apply did not even roll it), and a hard refresh still renders the encrypted app `Synced`/`Healthy`. The data LV mounted again on the way |
| Add-on teardown (before step 4) | pass | `HOMELAB_ARGO_WORKFLOWS/MCP/KUBESTELLAR_CONSOLE=no`, then `kubectl delete -f` of each add-on's own manifests from the merged sysext (a server dry run first listed only their objects; Argo CD's CRDs untouched) and the Phase 2 fixture namespaces. Stayed gone across a reboot (applier `success`). CRDs 57 → 49; control-plane memory available 3794 → 4976 MiB, mostly `kube-apiserver` (1787 → 1040 MiB) |
| 3 Static volumes | pass | `platform/static-volumes`: StorageClass `pilot-static` (no provisioner), PVs pre-bound by `claimRef`, `Retain`, node affinity; each bound only to its named claim. Check pod (`fixtures/static-volume-check.yaml`, UID 1000 like MediaManager): fixture checksums via the rw `video/` volume; existing hardlink pair one inode; a new `Downloads/`→`Movies/` hardlink works; the ro Movies/TVShows volumes see the same files, mounted `ro`, and refuse writes (`Read-only file system`). MediaManager's own `run_filesystem_checks()`: "Successfully created test hardlink in TV directory", no cross-device error |
| 3 Missing disk, pod half | pass | boot with `--without-data 2` and the workloads present: every consumer refused with `MountVolume.NewMounter initialization failed … path "/var/lib/pilot-data/…" does not exist` (Jellyfin 3 volumes, MediaManager 2, postgres 1), pods `0/1`; the root disk's `/var/lib/pilot-data` empty; cluster and all Applications healthy. Disk reattached: all three pods back with no manual step, 143 s after QEMU start |
| 4 Readiness and gating | pass (MediaManager/postgres/Jellyfin) | production image pins; postgres `Ready` +32 s, MediaManager and Jellyfin +83 s, all 12 migrations on the first try, zero restarts. Gate test: postgres scaled to 0 and MediaManager's pod deleted: the new pod sat in `Init:0/1` for 150 s (init container `wait-for-db` retrying an authenticated `select 1` every 3 s); postgres back: gate passed in 4 s, `Ready` 17 s later, init and app restarts 0 |
| 4 Database survival | pass | 1000 rows in `pilot_marker`, `md5(string_agg(…))` identical after deleting the postgres pod, after a control-plane reboot, and after the unplanned hard kill below |
| 4 Buildbarn reachability | pass | Argo CD synced the Tailscale operator (chart 1.104.7) and Buildbarn; the operator's OAuth Secret from the vault via the bootstrap. Proxy device `bluefin-pilot-bst` (`tag:bluefin-pilot-svc`, address inside the `ipPool`). Blockers found and fixed: F9 (the proxy's CGNAT drop rule ate the API server's replies, so containerboot hung before installing its DNAT; and a `tag:bluefin-pilot → tag:bluefin-pilot-svc` grant made the nodes peers and pulled the API route into the proxy's tailnet, removed) and F10 (Cilium socket LB in pods; `bpf-lb-sock-hostns-only`), which also removes F9's cause, so F9's temporary node attribute was dropped again. Final policy: tags, ipPool, no extra node attribute, no pilot→svc grant. Then from the workstation over the tailnet: TLS on 7981 and 7982 verifies against the pinned pilot cert (`Verify return code: 0`, ALPN `h2`), a wrong name fails (`62 hostname mismatch`); in-cluster both ports serve the same cert (fingerprint match). Both nodes `Ready`, all Applications `Synced`/`Healthy` after the Cilium agents restarted |
| 4 Buildbarn round trip | pass | `mise bluefin:pilot:bst-roundtrip` (harness written by Codex, reviewed; BuildStream 2 in krytis's pinned `bst2` image, krytis's remote layout: index on 7981, storage on 7982, `server-cert` + `access-token`), pilot JWTs minted from the vault key into mode-600 files. Push: a 64 MiB import artifact built and pushed with the push token (30 s). Pull: into an empty cache with the pull token, checked out, sha256 equal (2 s). No token: both remotes `UNAUTHENTICATED: No valid authorization header containing a bearer token provided`. Pull token writing: upload refused with gRPC 7 (`PERMISSION_DENIED`), a fresh-cache pull reports `SKIPPED Pull` (not on the server). 150 MiB blob: refused with gRPC 3 (`INVALID_ARGUMENT`), the per-blob ceiling (~108 MiB, CLAUDE.md BUG-006 class), not stored. Wrong hostname (IP literal): `Peer name … is not in peer certificate`. First run's four negatives were harness misjudgements (BuildStream 2 prints gRPC codes as numbers, reports a server miss as `SKIPPED Pull`, and exits outside 1–124 when every remote fails to initialise); criteria fixed and rerun, all six `PASS` |
| 5 Scheduled backup | pass | CronJob `*/30`, one pod: init `dump` (production `dump.bash`, byte-identical copy checked by `mise check:bluefin-dump-copy`) then the production restic image to a REST server on the worker's own backup disk (ext4 `pilot-backup`, PV `pilot-restic`). Scheduled runs 14:30 (306.7 MiB, 2:01) and 15:00 UTC (84 KiB, 2 s) each saved a snapshot after their dump; the 16:30 run missed during the outage below ran at 16:41 when the cluster came back. Daily retention pruned the same day's earlier snapshot (the production gotcha) |
| 5 Freshness guard | pass | the CronJob's pod with a wrong `PGPASSWORD` (`fixtures/backup-restore-check.yaml`): dump init container exit 2 (`password authentication failed`), the restic container never started, snapshot count 2 → 2, the previous dump set byte-identical, no `.tmp` left. First attempt invalid: the fixture named the dump-script ConfigMap without kustomize's hash suffix and never left `PodInitializing`; that ConfigMap now has no hash suffix (each CronJob run is a new pod anyway) |
| 5 Check and restore | pass | `restic check --read-data`: 21/21 packs, no errors. `restore latest` (snapshot `fef7a07e`, 306.5 MiB) into an empty volume: every fixture checksum, the hardlink pair still one inode, the dump set present; the dump loaded into a fresh postgres with per-table counts **exactly** `counts.post`, `pilot_marker` 1000 rows |
| Unplanned: hard kill | recorded | 15:15 UTC: the **workstation** ran out of memory (an 11 GiB `zig` build, Steam) and its OOM killer killed the control plane's QEMU. Restarted 16:41: XFS root and the LV's ext4 replayed their journals, postgres ran crash recovery (`not properly shut down; automatic recovery`), marker rows and fixtures intact, media pods `1/1` 188 s after start, the missed backup ran. For a real host: an outage of the API server's host does nothing worse than a reboot to this stack |
| 6 Reinstall and import | pass, with deviations | Before (19:31 UTC, 11-21): VG `pilot_data` qhhzsl-…, LV uqN24A-…, PVs QyWPEG-…/benMps-…, ext4 ae24577e-…, fixtures manifest 9220bb1e…, 1000 marker rows md5 2b7fc90e…, two restic snapshots on the worker's disk, all 8 Applications healthy. Both VMs stopped, all four tailnet devices deleted (nodes, operator, proxy), both OS disks reinstalled, data disks untouched. **Deviations on the way, each now fixed in the tooling:** (a) Ignition with the 2.2 MB sysext embedded exceeded QEMU's 128 KiB argv string limit as an SMBIOS credential, and then systemd's 1 MiB credential limit as a fw_cfg credential (`larger than allowed limit (1.3M > 1M), skipping`, so that boot had no Ignition and was discarded): Ignition now goes by fw_cfg file and carries only the small units, and the bootstrap delivers the sysext over SSH by checksum; (b) F11, the first good install upgraded itself to 26.11.2641 and was discarded, pinned and reinstalled; (c) the bootstrap's audit-mode check expected `policy-enabled=ingress` where audit mode reports `audit-ingress`, failed after its retries and restored the enforcing fixture as designed; fixed, and `--reapply-firewall` re-ran audit → 120 s of no audit verdicts → enforce, verified on every agent; (d) the add-ons came back with the fresh `homelab.conf`: render now sets them off. After: one boot each on 26.11.2506, Kubernetes v1.35.10, control plane `Ready` 535 s and worker 76 s after QEMU start; the bootstrap delivered the sysext, the VG activated and **mounted with the same UUIDs** (PV, VG, LV, filesystem), fixtures and hardlink inode intact, the production data-disk initialisation never run; **every Application `Synced`/`Healthy` 20 min 54 s after the control plane's first boot** (threshold 30 min), including the failed and repeated firewall step; all static PVs bound to their named claims again; marker rows md5 identical; static-volume check 7/7; restore check from snapshot `c0843f9b` (taken before the reinstall, from the worker's surviving repository): `restic check --read-data` clean, fixtures, dump load, exact counts, markers all pass; host firewall enforcing, Phase 2 denial probes all blocked (6443 and 10250 no answer, no 6447 connection from `10.0.2.2`, 8 UDP 8472 probes `action deny`); all four tailnet names reused; Buildbarn TLS on both ports and the BuildStream round trip 6/6. Manual steps beyond the bootstrap: deleting the four devices, relaying the new join passphrase into the vault, and the four fixes above |

## Phase 4 — 2026-11-22/23 (in progress)

Design: [bluefin-server-pilot-phase4.md](bluefin-server-pilot-phase4.md),
decisions recorded 2026-11-22.

### Step 1: install on Hetzner, 2026-11-29 (in progress)

Server `bluefin-pilot-edge` created 2026-11-29 08:50 UTC (cpx22, hel1,
firewall `bluefin-pilot` attached at creation, label `pilot=bluefin`);
**delete by 2026-12-06 08:50 UTC**. Step 1a facts from Hetzner's rescue
system (tcp/22 open for the operator's /32 only):

| Fact | Value |
| --- | --- |
| Disk | one disk, `sda`, **81,923,145,728 bytes** (76.3 GiB): not 80 GB decimal, so the rehearsal image (80,000,000,000 bytes) was rebuilt at this size |
| Firmware | UEFI (F1) |
| TPM | none (`/sys/class/tpm` empty) |
| Secure Boot | no `SecureBoot` or `SetupMode` variable at all |
| `zstd` in rescue | yes |
| Boot order | `Boot0002` (network rescue) first, then the disk (`Boot0001`, auto-created) |

So E2's null-key branch applies (no TPM), and with no Secure Boot
variables the installed disk's `if-safe` enrolment has nothing to act on.

Install and first boot:
- Image rebuilt at the disk's exact size, ESP credentials staged, then
  `hz stream`: full write, sha256 of the disk equal to the image's, GPT
  verified, tcp/22 rule removed, disk booted: **6 min 55 s** end to end.
- First boot: repart created the 71 GB root and the B slots; Ignition, the
  release pin and `tailscaled` ran. `tailscale up` was refused: `invalid
  key: API key … not valid`. The vault held two items named
  `tailscale-auth-key`; the lookup by title returned the old, trashed one,
  not the new key (`pass-cli` title lookups also match trashed items).
  Fixed from the rescue system: the new key, encrypted the same way, written
  to the ESP by item ID; the node joined ~60 s after boot. `esp-creds` now
  resolves titles among active items only and refuses duplicates.
- `edge-bootstrap --via tailnet` then stalled on the join (F17), and after
  the fix finished in 37 s: console password, join, Node `Ready` with
  label, taint and tailnet InternalIP, ESP auth key removed.
- Step 1c: UEFI 2.70 (Ubuntu EDK II), `Secure Boot: disabled
  (unsupported)`, entry `bluefin-server-26.11.2506.efi`, root xfs 71 GB,
  release 26.11.2506, 9 transfers pinned, none `releases/latest`, no TPM,
  IPv6 off; 3.8 GB RAM, 2.8 GB available after the join; 3.2 GB of / used.
  Two failed units (F18), cleared.

**F17 — On a cloud node, Go programs resolve MagicDNS names through the
provider's DNS and fail.** Bluefin's `/etc/resolv.conf` is resolved's
*uplink* file, listing every link's servers; on Hetzner the DHCP resolvers
(185.12.64.x) come before MagicDNS. `bluefin-cluster join` (Go) asked
Hetzner for `bluefin-pilot-cp.<tailnet>`, got NXDOMAIN and retried forever;
`getent` (nss-resolve) worked, so the tailnet step's own check passed. The
local VMs never hit it: MagicDNS happens to come first there, and QEMU's DNS
forwards to the workstation, which resolves MagicDNS itself. Fix: link
`/etc/resolv.conf` to resolved's stub (`127.0.0.53`), which routes
`*.ts.net` to MagicDNS; pods are unaffected (kubelet uses
`/run/systemd/resolve/resolv.conf`). In the edge render; applied by hand on
the live node. Any production node joined by MagicDNS name needs the same.

**F18 — systemd's IMDS import fails on a Hetzner vServer and would roll back
every OS update.** `systemd-imds-import.service` starts (cloud detected
from DMI "Hetzner vServer") and fails: `No IMDS endpoint information
provided or detected, cannot operate`. It runs **in the initrd** (it
imports the hostname, then a further metadata request fails), and the
booted system inherits the failed state, so a mask in `/etc` does nothing
(tested: still failed after two reboots and a power cycle). The failed unit
makes `systemd-boot-check-no-failures` fail, which on a boot-counted boot
after an update is a rollback (F3). The only switches are kernel arguments
(`systemd.imds=`, `systemd.imds.import=`), sealed in the signed UKI. Fix in
the edge render: `pilot-imds-reset-failed.service`, a oneshot before the
health check that runs `systemctl reset-failed` on exactly that unit
(`RemainAfterExit=yes`, errors ignored: a daemon-reload re-queued it once
and it then failed on the already-cleared unit). After a reboot: 0 failed
units, `systemd-boot-check-no-failures` passes. A production cloud node
needs this or an upstream fix.

Step 1d, before the F18 fix: two reboots back in ~29 s each and a Hetzner
power-off/power-on in ~49 s, each time Node `Ready`, the stub resolver link
and Secure Boot `disabled (unsupported)` unchanged (NVRAM question moot:
there are no Secure Boot variables), 2 / 2 / 1 failed units (F18). After
the fix, one more reboot: 0 failed units.

### Step 2: join and network on Hetzner, 2026-11-29

- Node `Ready` with the edge label, `NoSchedule` taint and tailnet
  InternalIP from its first registration; only Cilium's DaemonSet pods on
  it. MetalLB speakers run on the two home nodes only, and no address pool
  exists, so nothing is announced from the edge.
- Tailnet path to both home nodes **direct** (not relayed), 26-27 ms.
- **`readyz` from the edge to the API over that path: p50 89 ms, p95 91 ms,
  p99 113 ms, max 148 ms, 300/300 `200`** (a fresh TLS connection each),
  against the 500 ms threshold carried from Phase 2 (540 ms over DERP):
  **pass**.
- Public side, `edge-fw-check --via public` (now aware of the provider
  firewall: a port the Hetzner firewall does not open must get no answer
  and no Cilium record): 443 tcp/udp answered with Cilium `allow`;
  51820/21820 udp (open at Hetzner, Gerbil policy off) no answer and a
  Cilium `deny`; tcp/80 and tcp/8080 dropped by Hetzner: **pass**. tcp/22,
  6443, 6447 and 10250 on the public IPv4: no answer.
- IPv6: Hetzner routes a /64 to the server but sends no router
  advertisement, and nothing configures it, so the edge has **no global
  IPv6 address** (link-local only); the Hetzner firewall applies the same
  rule set to `::/0`. The sysctl `disable_ipv6` does not reach `enp1s0`
  (networkd re-enables it per link), so absence of an address is what
  closes it. **Not probed from outside**: neither the workstation nor
  flutterina has working public IPv6.
- Cross-site dataplane (`fixtures/resilience-edge.yaml`: clients on the
  edge, servers on the home worker): repeated 64 MiB transfers through a
  Service, checksum match, 8-9 s each (~60 Mbit/s); DNS from an edge pod;
  pod to tailnet under enforcement (an edge pod reaches the API's `readyz`
  by tailnet IP and by MagicDNS name). The long-lived TCP stream hung at
  first: its client started before the server had an endpoint, Cilium
  dropped the SYN and busybox `nc` waits forever (likely Phase 2's
  "inconclusive" too); recreated after the server, it streams.

- **10-minute outages on the edge** (restore scheduled on the edge with
  `systemd-run`): tailnet (`tailscaled` stopped) and whole NIC (`enp1s0`
  down). Node `Unknown` after ~70 s, **`Ready` again 38 s and 28 s after
  restore** (threshold 300 s): **pass**. 64 MiB transfers failed while down
  (empty reads, one cut transfer at the start), never an `ok` with a wrong
  checksum, and the first transfer after each restore was `ok`. 0 failed
  units afterwards. Long-lived stream: did not reconnect on its own within
  the window (open point, as in Phase 2).

### Step 3: Pangolin arm on Hetzner, 2026-11-29

- Argo CD `pilot-edge-pangolin` Synced/Healthy about 90 s after the push;
  KSOPS decrypted the arm's secret; the pod (app, Gerbil, Traefik) 3/3 on
  the edge.
- **Staging ACME over TLS-ALPN**: per-hostname certificates for the
  dashboard, `echo`, `transfer` and `echo-newt`, issued by `(STAGING)
  Ersatz Emmer YR2`, chain verified against `(STAGING) Pretend Pear X1`
  with hostname checks: **pass**.
- **HTTP/3**: `Alt-Svc: h3=":443"` on HTTP/2; `curl --http3-only` with
  the staging root as trust, negotiated version 3, 3/3 `200` in 90-110 ms:
  **pass**.
- `edge-pangolin-setup --via public --newt`: local site routes to `echo`
  and `transfer`, Newt site on the home worker, `echo-newt` health check
  **healthy**, all three routes `200`: **pass**, after two fixes:

  **F19 — Newt must trust the staging root.** With Let's Encrypt staging,
  Newt fails with `x509: certificate signed by unknown authority`. The
  fixture now ships the staging root X1 as a ConfigMap and sets
  `SSL_CERT_FILE` (Go replaces its system pool; Newt dials only the pilot
  Pangolin).

  **F20 — An HTTP health check without `hcMethod` never runs.** Pangolin
  1.26 skips it when it builds `newt/healthcheck/add`, logs that only at
  debug, and the target stays `unhealthy`. Setup now sends
  `hcMode: http, hcMethod: GET`.
- Gerbil beside Cilium: Newt's tunnel up, `wg0` carries traffic both ways,
  `pilot-edge-gerbil` valid. Gerbil's /24 lies in 100.64.0.0/10 like the
  tailnet; no tailnet address falls in it today, but nothing prevents one
  (open point, as in production).
- Listeners with the arm running (`ss -lntup` against step 2): new tcp 443,
  3000-3003, 3005 (Pangolin), 8443 (Gerbil), udp 443, 21820 and 51820. No
  tcp/80 (TLS-ALPN). `edge-fw-check`'s listener fixture cannot run beside
  an arm (it binds the same ports), so the denials were repeated by hand:
  from outside, tcp 22, 80, 111, 3000-3005, 3205, 4240, 4244, 8080, 8443,
  9964, 10250 and 30401 give no answer; only tcp/443 answers: **pass**.
- **Burst**: `edge-load requests --rate 680 --concurrency 240 --duration
  10` over the public edge: 6,683 requests (98 % of the target rate), 0
  errors, p50 118 ms, p95 592 ms: **pass** (gate: < 0.1 % errors).
- SSH to the edge over the tailnet throughout.

### Step 4: Pangolin restarts and restore under probe, 2026-11-29

A 1/s probe of `echo` (local site) and `echo-newt` (Newt site) over the
public edge with full certificate verification: 1,091 requests, 36 failed,
all inside the three disruptions below.

- **Backup and clean-PV restore.** Argo CD's automated sync paused (with
  `selfHeal` it would undo the scale-down), scale to 0, tar the state
  (2.4 MB, copied to the workstation), move the directory aside, extract
  into an empty one, scale to 1, sync re-enabled (Synced/Healthy). Admin
  login, org `pilot`, both sites (Newt `online`), all three resources,
  `echo-newt` health check `healthy`; Gerbil key and `acme.json` identical
  (sha256), so no re-issuance. Probe: `000` then `404` for ~9 s while the
  pod was down and Traefik loaded its routes: **pass**. Manual steps: the
  sync pause and resume.
- **(a) SIGKILL of the app process** from the host: same pod UID, only
  `app`'s `restartCount` moved (0 → 1), 4 failed probes in ~5 s (`500`
  from badger; limit 2 min): **pass**.
- **(b) Pod deleted**: new pod, no restarts, ~7 s of failed probes
  (`000`, then `404`; limit 5 min): **pass**.
- Afterwards: the state check above passes again, 0 failed units on the
  edge, no crash loop, no manual action for (a) and (b).

### Step 5: Pangolin 48-hour run, 2026-11-29 18:22 to 12-01 18:22 UTC: pass

- **Home uplink** over the transfer path itself (blob on the home worker →
  tailnet → edge → public → workstation): four 1 GiB downloads in 120 s,
  200-264 Mbit/s, checksums match. Above 170 Mbit/s, so the transfer gate
  stands unamended.
- Load from the workstation as transient user units (`systemd-inhibit`
  against suspend): `edge_load.py requests` at 40 req/s over 240
  connections to `echo` for 172,800 s, ending 2026-12-01 18:22 UTC; the
  first minute 40.0 req/s, all `200`. Two 1-hour `transfer` runs, at +15
  min and +24 h 15 min.
- Sampling each minute: on the edge `free`, `df`, `/proc/stat` (CPU and
  steal), the kubepods `memory.events` (OOM kills) and per-container
  working set from `crictl stats`; on the control plane the edge node's
  conditions and Warning events (evictions, OOM, pressure). Both as
  transient timers, logs under `/var/log/pilot-p4-*.log`.
- The step 2 resilience fixture was removed first: its 64 MiB transfer
  every 20 s would have added unmetered traffic.
- **Transfer 1** (2026-11-29 18:37-19:37 UTC): 105 × 1 GiB, all checksums
  match, per download 183-335 Mbit/s (median 253), **250 Mbit/s
  aggregate** over 3,603 s, against 170: **pass**. The request load in that
  hour: 144,000 requests, all `200`, p50 64 ms, p95 97 ms.
- At 22.8 h: 3,286,336 requests at 40.0 req/s, one `500`, p50 56 ms, p95
  59 ms; edge RAM available never below 2,038 of 3,811 MiB (53 %), disk 8 %
  used, kubepods `oom_kill` 0.
- The control-plane sampler failed for its first 23 h: under its transient
  unit `kubectl` had no kubeconfig (`localhost:8080 refused`); fixed
  2026-11-30 17:12 UTC. The gap was checked after the fact: the edge
  node's pressure conditions have been `False` since 2026-11-29 10:12 UTC
  (before the run), and the edge's kubelet and kernel journals show no
  eviction or OOM since the start.
- **Transfer 2** (2026-11-30 18:37-19:38 UTC): 104 × 1 GiB, all checksums
  match, per download 145-315 Mbit/s (median 243; one below 170), **247
  Mbit/s aggregate** over 3,624 s: **pass**. Requests in that hour: 144,948,
  all `200`, p50 66 ms, p95 102 ms.
- At 29.1 h: 4,183,860 requests at 40.0 req/s, still one `500`; RAM
  available never below 2,009 MiB (53 %); `oom_kill` 0; 375 control-plane
  samples since the fix, all conditions clean.
- **Result over 48 h**: 6,912,000 requests at 40.0 req/s, 6,911,996 `200`,
  three `500` (single, hours apart: 11-30 00:36, 12-01 09:06 and 17:01) and
  one 10 s client timeout (12-01 15:11): 0.00006 % against < 0.1 %; p50 56
  ms, p95 61 ms. No deliberate restarts in the window; all three containers
  at `restartCount` 0 at the end.
- Edge over 2,883 minute samples: RAM available never below 1,956 of 3,811
  MiB (**51 %**, gate ≥ 25 %); disk at most 9 % used; CPU busy median 11 %,
  p99 70 %, max 75 % (during transfer 2); steal 0.00 % throughout (cpx22's
  shared vCPU reported none). kubepods `oom_kill` 0; no eviction or pressure
  line in the kubelet journal, no OOM in the kernel log; node conditions
  unchanged since before the run (1,512 clean control-plane samples after
  the fix); 0 failed units. Max working set: app 654 MiB, cilium-agent
  406, Traefik 119, cilium-envoy 29, Gerbil 10. **Pass** on every
  criterion.
- **F21: Pangolin keeps a row per request.** `db.sqlite` grew from 2.3 MB
  to **1.1 GB** (~160 bytes per request, `requestAuditLog`), and the app's
  working set climbed with it, fast to ~555 MiB in the first 4 h, then
  ~2 MiB/h to 648 MiB (anon 628 MiB, file cache 755 MiB at the end).
  Retention defaults to 7 days per org (`settingsLogRetentionDaysRequest`),
  so at the pilot's 40 req/s the table would settle near 3.9 GB, above the
  PV's declared 2 Gi (a local PV does not enforce it). At production's
  measured mean of 0.15 req/s that is ~90,000 rows, ~15 MB. If Pangolin is
  kept: size the PV for the retention at the expected rate, or lower the
  retention, and check whether the app's memory settles once cleanup
  starts deleting (not reached in 48 h).

### Arm switch, 2026-12-01 18:25-18:33 UTC

Per `arms/README.md`: Pangolin's Application moved back to `arms/`, root
synced, Application deleted with cascade (workload, PVC, PV and the Gerbil
policy gone; the state directory kept on disk), the Newt fixture's
Deployment, ConfigMap and Secret deleted by hand (not Argo-managed),
`ip link del wg0`; afterwards no listener on 443, 80, 3000-3005, 8443,
51820 or 21820 and no `100.89.128.0/24` route. tcp/80 opened
(`hz acme-http-open` + `pilot-edge-acme-http`), then Envoy's Application
moved into `apps/`.

### Step 3: Envoy arm on Hetzner, 2026-12-01: pass (HTTP/3 after F22's fix)

- Argo CD: Healthy, but **OutOfSync** on the Gateway and the three
  HTTPRoutes indefinitely (the rehearsal applied this arm by hand, so it
  never showed). The API server fills defaults into list items
  (`parentRefs` group/kind, `backendRefs` group/kind/weight, the default
  `PathPrefix /` match), which a client-side diff reports as drift.
  `argocd.argoproj.io/compare-options: ServerSideDiff=true` on the
  Application: Synced within 5 s.
- **Staging HTTP-01**: one Certificate for `echo` and `transfer`, chain
  verified against the staging root with hostname checks. **Renewal**: the
  TLS Secret deleted, cert-manager placed a new order, `valid` over
  HTTP-01, revision 2 served from outside. tcp/80 then closed at Hetzner
  and the policy deleted; tcp/80 from outside: no answer. **Pass**.
- HTTP/2 `200` from outside with `Alt-Svc: h3=":443"`.
- **HTTP/3: fail.** `curl --http3-only` times out. Envoy counts every
  datagram in `udp.downstream_rx_datagram_dropped`, and its debug log shows
  `Dropping truncated UDP packet with size: 2400`: two 1,200-byte QUIC
  Initials arrive as one UDP GRO-coalesced 2,400-byte read, larger than
  Envoy's default 1,500-byte `max_rx_datagram_size`. The listener runs on
  defaults (`downstream_socket_config: {}`, Envoy 1.39.1). Pangolin's
  Traefik served h3 over the same NIC and policy. Envoy Gateway's API does
  not expose those fields; changing them needs an EnvoyPatchPolicy, which
  must be enabled in the Helm-installed controller config (`extensionApis`
  is empty). Browsers fall back to HTTP/2 when h3 fails.

  **F22 — Envoy's QUIC listener needs `prefer_gro`.** Fixed during the
  48-hour run (19:20 UTC): `extensionApis.enableEnvoyPatchPolicy: true` in
  the live `envoy-gateway-config` plus a controller restart, then the
  EnvoyPatchPolicy `pilot-edge-quic-gro` (`workloads/edge-envoy/quic-gro.yaml`)
  adding `prefer_gro: true` to the `https-quic` listener: Envoy requests
  GRO itself and splits reads by segment size. `curl --http3-only` 5/5
  `200` (~86 ms), `rx_datagram_dropped` 0, policy Accepted/Programmed,
  Argo CD Synced. Envoy swapped the listener in place: the load saw no
  error. **Not durable:** `bluefin-homelab-apply` re-applies the add-on's
  ConfigMap with forced server-side apply at every control-plane boot and
  offers no override for it (only `HOMELAB_<ID>=yes|no`), so after a
  reboot the policy is no longer accepted and h3 fails again. A production
  Envoy edge on Bluefin needs an upstream option for the Envoy Gateway
  config, or a post-apply step owned elsewhere.
- Active health checks: `echo` healthy over the cross-site path. `transfer`
  failed every check: the shared policy probed `/echo` on the blob server,
  so it served only through Envoy's panic routing. Its own policy now
  checks `/data/blob-1g.sha256`: healthy.
- Listeners: Envoy binds tcp 80, 443, 19001 and 19003 on all addresses
  and udp/443 (19000 admin on loopback). From outside tcp 22, 80, 111,
  3205, 4240, 4244, 8080, 9964, 10250, 19000, 19001, 19003 and 30401 give
  no answer; only tcp/443 answers: **pass**.
- **Burst**, 680 req/s over 240 connections for 10 s: 6,791 requests, 0
  errors, p50 53 ms, p95 55 ms (Pangolin: p95 592 ms): **pass**.
- Tailnet-only route: `bluefin-pilot-gw` serves the home backend's
  `/hostname` by MagicDNS name from the workstation: **pass**.

### Step 4: Envoy restarts under probe, 2026-12-01: pass

1/s probe of `echo` over the public edge with certificate verification.
- (a) Proxy pod deleted: 7 failed probes (~7 s, the 5 s drain), new pod,
  no restarts: **pass**. (b) Controller pod deleted: no failed probe:
  **pass**.
- **Control plane stopped 10 minutes** (`vm stop` 18:56:00, `vm start`
  19:06:03, API ready 19:06:32): 536/536 probes `200` while it was down;
  all three nodes `Ready` and all ten Applications Synced/Healthy 10 s
  after the API returned: **pass**.

### Step 5: Envoy 48-hour run, 2026-12-01 19:07 to 12-03 19:07 UTC: pass

Same profile and sampling as the Pangolin run (both samplers fixed, new log
files `pilot-p4-envoy-*.log`): 40 req/s over 240 connections to `echo`
until 2026-12-03 19:07 UTC; first minute 40.0 req/s, all `200`; 1-hour
transfers at +15 min and +24 h 15 min.
- **Transfer 1** (2026-12-01 19:22-20:22 UTC): 104 × 1 GiB, all checksums
  match, per download 147-330 Mbit/s (median 248), **247 Mbit/s
  aggregate** over 3,617 s: **pass**. Requests in that hour: 144,703, all
  `200`, p95 102 ms.
- At 4.1 h: 585,145 requests at 40.0 req/s, all `200`; edge RAM available
  never below 2,612 of 3,811 MiB (69 %; Envoy's working set 33 MiB against
  Pangolin's app at 654), disk 9 %, CPU busy median 6 %, max 77 % (during
  the transfer), `oom_kill` 0; 245 control-plane samples, all clean.
- **Transfer 2** (2026-12-02 19:22-20:22 UTC): 98 × 1 GiB, all checksums
  match, per download 109-316 Mbit/s (median 241), **233 Mbit/s
  aggregate** over 3,619 s: **pass**. Requests in that hour: 144,767, all
  `200`, p95 99 ms.
- At 35.4 h: 5,092,091 requests, all `200`; RAM available never below 2,581
  MiB (68 %), Envoy's working set at most 34 MiB, disk 9 %, steal 0,
  `oom_kill` 0; 2,124 control-plane samples, all clean.
- **Result over 48 h**: 6,912,000 requests at 40.0 req/s, **all 6,912,000
  `200`**: no `5xx`, no connection error (Pangolin: 3 `500` and 1 timeout);
  p50 54 ms, p95 56 ms (Pangolin: 56 and 61). The edge proxy pod at
  `restartCount` 0.
- Edge over 2,894 minute samples: RAM available never below 2,581 of 3,811
  MiB (**68 %**, gate ≥ 25 %; Pangolin 51 %); disk at most 9 %; CPU busy
  median 5.6 %, p99 69 %, max 77 % (transfer 1; Pangolin median 11 %);
  steal 0.00 %. kubepods `oom_kill` 0 (`sock_throttled` stayed at 352, its
  value before the run); 0 failed units; 2,893 control-plane samples, all
  conditions clean. Max working set: cilium-agent 403 MiB, Envoy 34,
  cilium-envoy 30, shutdown-manager 24. **Pass** on every criterion.
- **F23: the pilot's control plane stalls; the edge rides through.** The
  Envoy Gateway controller restarted 4 times in the run, the last at
  2026-12-03 18:22 UTC: it failed to renew its leader lease (`leader
  election lost`), stopped, and the kubelet killed it on liveness. The
  kube-controller-manager and scheduler restarted at the same moment.
  etcd logged 4,348 `took too long` warnings in the 48 h, 1,352 above 1 s
  and up to 14.7 s, clustered in the transfer hours (whose blob is read
  from the home node) and 2026-12-03 18:00-19:00 UTC (2,401). The
  control-plane VM runs on the workstation, which was running builds and
  test VMs alongside, and the evidence points there: at the end the
  workstation was 82 % into swap, with 2.8 GiB of the control-plane VM's
  memory and 1.5 GiB of the worker VM's swapped out on the host. Inside the
  guest, memory pressure stayed near zero, but IO "full" stall totalled
  ~2,030 s and steal ~4,470 s. Hour by hour, every hour with stalls also had
  container or VM starts on the host. The quiet stretch, 2026-12-01 21:00
  to 12-02 14:00 UTC, logged 6 warnings and none above 1 s, under the
  same 40 req/s load. Not an Envoy fault and invisible on
  the data path (no failed request); it repeats step 4's finding that the
  edge serves through a control-plane outage. Production's control plane
  runs on server hardware; watch etcd latency there.

### Step 6: cleanup, 2026-12-03 19:45 UTC

Evidence exported first (edge and control-plane sample logs, the edge's
journal, etcd's slow-request lines; kept locally under
`~/.cache/bluefin-pilot/evidence/phase4/`). `hz delete --confirm` deleted
the server and the rescue SSH key (no tcp/22 or tcp/80 rule was open);
`hcloud {server,primary-ip,ssh-key,volume,floating-ip} list -l
pilot=bluefin` empty; the `bluefin-pilot` firewall stays until the pilot
ends. Node `bluefin-pilot-edge` deleted from the cluster. The edge's
tailnet device, its spent auth key and the `*.pilot` DNS record are
removed by the operator in the admin consoles.

### E6 baseline: done, 2026-11-29

Minimal Traefik access log on flutterina from 2026-11-22 19:10 UTC (commit
`fb96c3e`; lines carry only start time, duration, router, status and
protocol), closed at 6.54 days (operator decision, 2026-11-29 08:07 UTC), no
gap over 30 min. Raw lines kept locally only.

| | All requests | Routed only |
| --- | --- | --- |
| Requests | 87,274 (mean 0.154 req/s) | 51,346 |
| Peak 1 s | 338 (all unrouted `404`: a scanner burst) | 279 |
| Peak 1 min | 1,175 = 19.6 req/s (841 unrouted `404`, 331 Jellyfin `404`) | 691 = 11.5 req/s |
| Peak concurrency (start + duration) | 120 (116 without the 195 requests over 60 s; longest ~73 h, a stream) | 116 |

Status classes: 2xx 38,730, 3xx 3,111, 4xx 45,250, 5xx 39. Protocols:
HTTP/2 58 %, HTTP/1.1 37 %, HTTP/3 5.5 %.

**Load gate, decided 2026-11-29 before any Phase 4 result** (operator):
each arm's 48 h run sustains **40 req/s over 240 connections** (2x the peak
1-minute rate and 2x peak concurrency, scanner traffic included, ~260x the
mean), `mise bluefin:pilot:edge-load requests --rate 40 --concurrency 240`,
with the < 0.1 % error gate and the daily 1 h transfer. The scanner burst
is a separate step 3 check: 10 s at 680 req/s (2x the peak 1 s), recorded
but not part of the 48 h gate. The access-log block is removed the same day.

### E1.2 rehearsal: pass, 2026-11-23

`bluefin-pilot-edge` installed with the usual two stages into an
80,000,000,000-byte raw disk, credentials staged on its ESP with
`mise bluefin:pilot:esp-creds`, then booted by `vm rehearse`: fresh OVMF
variables (Setup Mode), virtio-scsi disk, no SMBIOS or fw_cfg credentials,
one user-mode NIC. Three boots:

1. **Fail:** `bluefin-ignition-credentials` failed at step CREDENTIALS
   (`Invalid argument`); the node rebooted in a loop. Cause in F12.
2. **Fail (partial):** Ignition, the release pin, the tailnet step and the
   join unit all worked; SSH refused the key for the locked root (F13).
3. **Pass**, with both fixes:
   - SSH up ~20 s after start; `systemd-creds list` shows all six ESP
     credentials imported; root's field `*`; release 26.11.2506; 9 transfers
     pinned, none `releases/latest`; IPv6 disabled; no TPM.
   - Firmware `UEFI 2.70`, **Secure Boot `disabled (setup)`**: the installed
     disk never enrols keys (its `loader/keys` is empty, `loader.conf` has
     no `secure-boot-enroll`). F4 answered for an installed disk.
   - Tailnet step logged in with the single-use key (~40 s); kubelet line
     carries `--node-labels=pilot.bluefin/edge=true
     --register-with-taints=pilot.bluefin/edge=true:NoSchedule`.
   - Bootstrap by hand (E2): console password via `chpasswd -e` over SSH
     stdin; join passphrase appended to `/etc/bluefin/homelab.conf` over SSH
     stdin and the join unit restarted; `pilot.tailscale-authkey.cred`
     deleted from the ESP, which is mounted at **`/boot`**.
   - Node `Ready` ~30 s later, first registration already labelled, tainted
     (`pilot.bluefin/edge=true:NoSchedule`) and on its tailnet IP; only
     DaemonSet pods (Cilium, cilium-envoy) scheduled. The join removed the
     passphrase from `homelab.conf`.
   - Reboot with the auth key gone: back in ~25 s, new boot ID, no new
     tailnet login (saved state), no failed units, Node `Ready` again; ESP
     holds only the five non-secret credentials.

Node deleted from the cluster and VM stopped afterwards; its tailnet device
and the spent key are to be removed in the admin console.

### Edge bootstrap: pass, 2026-11-23

`mise bluefin:pilot:edge-bootstrap --via local` against a fresh rehearsal
boot (new single-use key, vault item `root-console-password-edge`): console
password set, join passphrase delivered, Node `Ready` with label, taint and
tailnet InternalIP, ESP auth key removed, in 34 s. A second run changed
nothing (every step reported done); after a reboot the password held (the
ESP's `*` credential is first-boot only), no failed units, and a third run
again changed nothing. A `--resume` boot of a disk whose tailnet device had
been deleted cannot rejoin (`tailscale status` shows it offline; the tailnet
step fails on MagicDNS and kubelet waits), so the rehearsal node is kept as
the stand-in edge for the E3 firewall and workload work.

### E3 public-ingress policies: pass on the rehearsal, 2026-11-23

Three `CiliumClusterwideNetworkPolicy` objects in
`fixtures/edge-public.yaml`, each selecting `pilot.bluefin/edge=true`: the
edge's host endpoint carries that node label (`k8s:pilot.bluefin/edge=true`
beside `reserved:host`), so the label selector matches and the cluster-wide
fallback was not needed. `mise bluefin:pilot:edge-fw-check --via local` puts
hostNetwork agnhost listeners on 443/tcp+udp, 51820/udp, 21820/udp, 80/tcp
and a control on 8080/tcp, probes them from the workstation through QEMU
forwards (source 10.0.2.2, Cilium `world`), and judges each by the edge
agent's `policy-verdict`/drop records:

| Round | Policies | Result |
| --- | --- | --- |
| 1 | `pilot-host` only | all six unreachable, all six `deny` verdicts: pass |
| 2 | + public, gerbil, acme-http | five answer with `allow`, control 8080 `deny`: pass |
| 3 | + public only | 443 tcp/udp `allow`, the other four `deny`: pass |

The home nodes' host endpoints carry no rule derived from a `pilot-edge-*`
policy. The cluster bootstrap now applies `pilot-edge-public`; the gerbil and
acme-http policies go on and off with their arm. Still for Hetzner: the same
check `--via public`, where the provider firewall is in front (the check
fails any port that gets neither an answer nor a Cilium record).

### Pangolin arm on the rehearsal edge: first checks pass, 2026-11-23

`workloads/edge-pangolin` (secrets filled from the vault into a local copy,
then committed SOPS-encrypted) applied by hand with `kubectl`, before any
push, beside `workloads/edge-backend` on the home worker:
- All three containers `Ready` ~50 s after apply, no restarts; all run as
  UID 0. The app created its exit node, Gerbil fetched its config,
  Traefik loaded badger v1.8.0 (`Plugins loaded`) and started TLS-ALPN-01
  against Let's Encrypt staging (cannot succeed here: no public address,
  no DNS record yet).
- External HTTPS through the QEMU forward: `200` over HTTP/2;
  `curl --http3-only`: `200` over `h3`.
- State on the local PV: `db/`, Gerbil's `key`, `letsencrypt/`, root-owned.
- First-run setup through the API over the edge's 443 (synthetic admin,
  org `pilot`, a local site, resources `echo` and `transfer` with targets
  `edge-backend.pilot-edge-backend.svc.cluster.local:8080`, SSO off):
  `https://echo.<pilot domain>/hostname` returns the backend pod's name on
  the **home worker**, over HTTP/2 and over HTTP/3: edge → tailnet → home.
- **Health check: not possible on a local site.** With `hcEnabled` the
  target stays `unhealthy` (nothing probes local sites, as on flutterina)
  and Pangolin removes it from Traefik's servers (`503 no available
  server`). Targets run with `hcEnabled: false`; Pangolin's health check
  needs the Newt site, which needs a public edge (deferred to Hetzner, E7).
- **Step 4 on the rehearsal, under a 1/s probe:** (a) SIGKILL of the app's
  process from the host: same pod UID, only `app` restarted, 3 failed
  probes (~3 s, `500` from badger while the app was down; limit 2 min):
  **pass**. (b) pod deleted: new pod, no restarts, 5 failed probes (~5 s;
  limit 5 min): **pass**. Restore: scale to 0, tar the state (1.3 MB),
  move it aside, extract into an empty directory, scale to 1: admin login,
  both resources and the route work, Gerbil key identical (sha256):
  **pass**.

**F14 — With `hostNetwork`, the Pangolin pod's internal listeners are host
listeners.** In the production pod, the app's 3000-3003 and 3005 and
Gerbil's 8443 bind inside the pod's own network namespace. On the edge they
bind on every host address (`ss -lntup`), next to the OS's own rpcbind
(111) and iSNS (3205). So the plan's "`ss` shows exactly the intended public
ports" cannot hold literally; the Cilium host firewall is what keeps them
private. Probed from `world` through temporary QEMU forwards, all nine
(3000, 3001, 3002, 3003, 3005, 8443, 111, 3205, 10250) got no answer and an
`action deny` verdict. On Hetzner the provider firewall is a second layer;
a production edge on this design depends on the host firewall staying
enforced.

**F15 — Gerbil's WireGuard interface outlives the Pangolin pod.** With
`hostNetwork`, `wg0` (`100.89.128.1/24`, its route, udp/51820) is created in
the host's network namespace; deleting the pod (or the whole arm) leaves it.
A recreated pod reuses it, which is part of why (b) recovers in seconds, but
after the arm is removed it is stale state on a public host (the firewall
still blocks the port once `pilot-edge-gerbil` is gone). The arm switch now
deletes it by hand (`arms/README.md`).

### Envoy arm on the rehearsal edge, 2026-11-23

Pangolin arm removed (and `wg0`, F15), `workloads/edge-envoy` applied by
hand. Three fixes before it served, now in `proxy.yaml`:

**F16 — A hostNetwork Envoy on a Cilium node needs its own `--base-id` and
root with `NET_BIND_SERVICE`.** (1) The proxy crash-looped with `unable to
bind domain socket with base_id=0, errno=98`: Envoy's hot-restart socket is
an abstract Unix socket, scoped to the network namespace, and
`cilium-envoy` already runs in the host namespace with `--base-id 0`.
`EnvoyProxy.spec.extraArgs: ["--base-id", "1"]` fixes it. (2) Listeners then
failed with `cannot bind '0.0.0.0:80': Permission denied`: the capability
added to the distroless UID 65532 is not effective without ambient
capabilities, and root alone is not enough because Envoy Gateway's default
context drops ALL. Root plus `capabilities.add: [NET_BIND_SERVICE]` (ALL
else dropped) binds 80 and 443. (3) The default 60 s drain made a proxy-pod
delete a 61 s outage (Recreate on host ports: the replacement waits for the
old pod); `spec.shutdown.drainTimeout: 5s` brings it to ~7 s.

- GatewayClass `pilot-edge` accepted with the namespaced EnvoyProxy; the
  proxy runs on the edge with `hostNetwork`, binds tcp/80, tcp/443 and
  udp/443.
- Staging HTTP-01 cannot complete here (no public address, no DNS); for the
  rehearsal only, the Certificate was pointed at the cluster's `selfsigned`
  ClusterIssuer (not in git).
- `https://echo.<pilot domain>/hostname`: `200` over HTTP/2 and over `h3`
  from the home worker's pod. tcp/80 from outside: no answer, as intended
  (`pilot-edge-acme-http` not applied).
- Active health check (BackendTrafficPolicy): both routes' endpoint (the
  home pod) `healthy` in Envoy's admin `/clusters`. Unlike Pangolin's local
  site, this checks the real cross-site path.
- Restarts under the probe: proxy pod deleted, 7 failed probes (~7 s) with
  the 5 s drain (61 s at the default): **pass**; controller pod deleted: no
  failed probe: **pass**.
- **Control plane stopped for 10 minutes** (`vm stop`, boot gap 11:37:20 →
  11:47:31 UTC): 565/565 probes `200` through the edge while it was down,
  189/189 after; the edge kept serving from its last xDS config. All nodes
  `Ready` and all Applications `Synced`/`Healthy` afterwards.
- **Tailnet-only route** (`tailnet.yaml`): a second EnvoyProxy without
  `hostNetwork`, Service `LoadBalancer` class `tailscale`. The operator's
  proxy and the Envoy proxy run off the edge; tailnet device
  `bluefin-pilot-gw` serves `/hostname` from the home backend by IP and by
  MagicDNS name; nothing of it binds on the public edge.
- **Sustained-transfer fixture** (`edge-backend/blob.yaml`): 1 GiB of random
  bytes plus its sha256, generated at pod start on the home worker and
  served by `agnhost test-webserver`; the arms' `transfer` route points at
  it. The first fetch stopped at ~40 MB: Envoy's default 15 s route timeout,
  now `timeouts.request: 0s` on that route. Then 1,073,741,824 bytes in
  394 s, checksum match, ~22 Mbit/s: the rehearsal's tailnet path between
  the two NATed VMs is a DERP relay (Phase 2: 18.5 Mbit/s), so this says
  nothing about the Hetzner path's capacity. Through the Pangolin arm with
  `mise bluefin:pilot:edge-load transfer`: 1,073,741,824 bytes in 394 s,
  21.8 Mbit/s, checksum match (Traefik's 30 min `readTimeout` holds a long
  download; same DERP ceiling as the Envoy run).
- Not covered on the rehearsal: staging ACME and renewal (needs the public
  edge and the `*.pilot` record), the 48-hour run, and the public-side
  probes; all on Hetzner.

## Phase 4b — 2026-12-03/06

HostUp VPS XS (Älvsjö, Stockholm), Envoy arm only, compared against the
cpx22's Phase 4 results (a cx23 cannot boot Bluefin, F1). Panel by hand:
boot mode UEFI + TPM 2.0 set before the first start; provider firewall on
with the Phase 0 set (tcp/443, udp/443, udp/51820, udp/21820, udp/41641,
icmp) plus tcp/22 for the operator's /32 during the install; IPv6 not
enabled.

### Step 1: install and first boot, 2026-12-03/04 — pass, after F25

Rescue: netboot.xyz (it started under UEFI), then System Rescue 13.03 with
its "rootpass" menu toggle (sshd up, one-time password shown on the
console); the pilot rescue key was installed over that password.

| | VPS XS |
| --- | --- |
| Disk | one disk, `sda` (virtio-scsi behind a PCI bridge), **53,687,091,200 bytes** (50 GiB exactly) |
| Firmware | UEFI 2.70, Proxmox distribution of EDK II |
| TPM | **TPM 2.0** (`tpm0`) |
| Secure Boot | `SecureBoot` 0, `SetupMode` 1 |
| `zstd` in rescue | yes |
| CPU, RAM | 2 × AMD EPYC-Rome (KVM), 3.8 GiB |

Install: image built locally at the disk's exact size, ESP credentials
staged (auth key from a fresh vault item), then the `hz stream` steps by
hand over the rescue SSH: full `zstd | dd` write in 242 s, sha256 of the
disk equal to the image's, `sfdisk --verify` clean.

First boot failed (F25): the initrd timed out waiting for
`/dev/gpt-auto-root` at 90 s while repart was still discarding the new
root partition, and the failure handler's reboot killed repart before it
wrote the partition table, so every boot started over. A local boot of
the same image with swtpm, fresh Setup-Mode OVMF variables and
virtio-scsi passed, which ruled out the TPM. Worked around for this boot
with a second `options` line on the loader entry
(`systemd.default_device_timeout_sec=900`; Secure Boot is off, so
systemd-stub accepts a loader command line); repart then finished at
~100 s (partition 5's discard alone ~88 s) and the boot went on. Both
debug `options` lines were removed after the join.

After boot:
- `edge-bootstrap --via tailnet`: console password, join, Node `Ready`
  with label, taint and tailnet InternalIP, ESP auth key removed. Its ESP
  check stopped on two files the cpx22 never had,
  `nvpcr-anchor.<machine-id>.cred` and `pcrlock.<machine-id>.cred`:
  systemd's own TPM state on a node with a TPM, no pilot secret. The check
  now allows both patterns.
- Step 1c: `bootctl`: Secure Boot `disabled (setup)` (no keys enrolled,
  F4 holds), TPM2 support yes, measured UKI and OS yes; release
  26.11.2506, 12 transfers, none `releases/latest`; root `/dev/sda6` xfs
  44.7 G, 2.7 G used; IPv6 off; 0 failed units; 2.8 GiB available after
  the join. Boot: 2.5 s kernel, 1 min 39 s initrd (repart), 51 s
  userspace.
- Tailnet path to the home nodes: **direct**, 14 ms to both the control
  plane and the worker (`tailscale ping`).

### Step 2: join and network on HostUp, 2026-12-04 — pass

- Node `Ready` with the edge label, `NoSchedule` taint and tailnet
  InternalIP; only Cilium's DaemonSet pods on it.
- Tailnet path to both home nodes **direct**, 14 ms (cpx22: 26-27 ms);
  `netcheck`: UDP yes, `MappingVariesByDestIP: false`, nearest DERP
  Helsinki.
- **`readyz` from the edge to the API: p50 49 ms, p95 51 ms, p99 56 ms,
  max 71 ms, 300/300 `200`** (cpx22: p95 91 ms; threshold 500 ms): **pass**.
- Public side, `edge-fw-check --via public --provider-ports` (new flag: the
  HostUp firewall's open ports given by hand, here the Phase 0 set plus
  tcp/80, which the operator had opened for step 3): 443 tcp/udp answered
  with Cilium `allow`; 51820/21820 udp and tcp/80 no answer and a Cilium
  `deny`; tcp/8080 dropped by the provider: **pass**. tcp 22, 2379, 6443,
  6447 and 10250 on the public IPv4: no answer.
- IPv6: HostUp sends router advertisements (a default route via a
  link-local gateway appears) but no prefix with "Enable IPv6" off, so the
  edge has **no global IPv6 address**; not probed from outside (no public
  IPv6 here either).
- Cross-site dataplane (`fixtures/resilience-edge.yaml`): 64 MiB
  transfers through a Service, checksum match, 7-8 s each (~70 Mbit/s;
  cpx22 8-9 s); DNS from an edge pod; pod to tailnet (`readyz` `200` by
  tailnet IP and MagicDNS name); long-lived stream up.
- **10-minute outages** (restore scheduled on the edge with `systemd-run`),
  run twice:
  - Run 1: node `Unknown` after 56 s, `Ready` again 35 s (tailnet) and
    5 s (NIC) after restore, but transfers never resumed. Not the edge:
    the fixture's busybox `nc -l` server sat on a half-open connection
    from a client lost mid-outage (`ESTABLISHED`, nothing to send, no
    keepalive) and accepted no one else, so even a pod on the home worker
    got 0 bytes; the edge pod's SYNs were traced arriving at the server
    pod, and no Cilium drop on either node. The server now runs under
    `timeout 150` (both resilience fixtures).
  - **Run 2: node `Unknown` after 46 s; `Ready` again 55 s (tailnet) and
    9 s (NIC) after restore (threshold 300 s); first good transfer 14 s
    and 30 s after restore. 18 good, 60 empty reads (all inside the
    outages), 0 wrong checksums. The long-lived TCP stream survived both
    outages without reconnecting** (Phase 2's "inconclusive" settled for
    this path). 0 failed units on the edge: **pass**.

### Step 3: Envoy arm on HostUp, 2026-12-04 — pass

- Argo CD: `pilot-edge-envoy` created from `gitops/arms/edge-envoy.yaml`
  with `kubectl apply` (the signing key was out of reach, so no commit
  moved the file into `apps/`; root pruning is off, so the result is the
  same Application). Synced/Healthy in under a minute; both Gateways
  programmed.
- **Staging HTTP-01** (tcp/80 opened in the HostUp panel by the operator,
  `pilot-edge-acme-http` applied): one Certificate for `echo` and
  `transfer`, Ready within 49 s, issued by `(STAGING) Dastardly Durum
  YR1`, chain verified against the staging root with hostname checks.
  **Renewal**: TLS Secret deleted, a new order `valid` 14 s later,
  revision 2 served from outside (new serial). The Cilium policy was then
  deleted; tcp/80 from outside: no answer. **Pass**.
- HTTP/2 `200` with `Alt-Svc: h3=":443"`; **HTTP/3 5/5 `200`** (50-100 ms):
  F22's `prefer_gro` patch policy still applies (the control plane has not
  rebooted since 12-01). `transfer` serves the blob's checksum file `200`.
- Listeners: Envoy binds tcp 80, 443, 19001, 19003 and udp/443 (19000 on
  loopback); envoy-gateway 19002; a Cilium NodePort 32185. From outside
  tcp 22, 80, 111, 3205, 4240, 4244, 8080, 9964, 10250, 19000-19003,
  30401 and 32185 give no answer; only tcp/443 answers: **pass**.
- **Burst**, 680 req/s over 240 connections for 10 s: 6,793 requests, 0
  errors, **p50 29 ms, p95 79 ms** (cpx22: p50 53 ms, p95 55 ms; the
  operator is nearer Stockholm than Helsinki, the tail is longer): **pass**.
- Tailnet-only route: `bluefin-pilot-gw` serves the home backend's
  `/hostname` by MagicDNS name from the workstation: **pass**.
- tcp/80 removed from the HostUp panel by the operator afterwards.

### Step 4: Envoy restarts under probe, 2026-12-04 — pass

1/s probe of `echo` over the public edge with certificate verification:
995 probes, 7 failed, all in (a).
- (a) Proxy pod deleted: 7 failed probes (~7 s; the replacement waited
  for the old pod's host ports, one `FailedScheduling` event), new pod,
  no restarts: **pass**. (b) Controller pod deleted: no failed probe:
  **pass**.
- **Control plane stopped 10 minutes** (`vm stop` 08:05:10, `vm start`
  08:15:13, API ready 08:15:50): **604/604 probes `200`** while it was
  down; all three nodes `Ready` and all ten Applications Synced/Healthy
  right after: **pass**.
- F22 seen again: `bluefin-homelab-apply` finished at 08:20 and reset
  `extensionApis` to `{}`. The patch policy stayed Accepted until the next
  controller restart, so the live edit was repeated (flag set, controller
  restarted): policy Accepted, HTTP/3 `200`. #227 stays the durable fix.

### Step 5: Envoy 48-hour run, 2026-12-04 08:22 to 12-06 08:22 UTC: pass

As Phase 4's: `edge_load.py requests` at 40 req/s over 240 connections to
`echo` for 172,800 s; two 1-hour `transfer` runs at +15 min and +24 h 15
min; per-minute samples on the edge (`/var/log/pilot-p4b-sample.log`:
memory, disk, `/proc/stat` incl. steal, kubepods OOM events, per-container
working set) and on the control plane (`/var/log/pilot-p4b-node.log`: the
edge node's conditions and Warning events). The resilience fixture was
removed first. The workstation started the run with 11.6 of 15.6 GiB swap
in use (the F23 condition) and ended it with swap full.
- **Transfer 1** (2026-12-04 08:37-09:37 UTC): 103 × 1 GiB, all checksums
  match, per download 204-311 Mbit/s (median 232), **245 Mbit/s
  aggregate** over 3,610 s: **pass**. Requests in that hour: 144,396, all
  `200`, p95 99 ms.
- **Transfer 2** (2026-12-05 08:37-09:37 UTC): 108 × 1 GiB, all checksums
  match, per download 191-320 Mbit/s (median 287), **257 Mbit/s
  aggregate** over 3,608 s: **pass**. Requests in that hour: 144,329, all
  `200`, p95 94 ms. No download in either transfer fell below 170 Mbit/s
  (cpx22: one, at 109). Per-download rates sit in bands near 207, 232
  and 290 Mbit/s rather than spreading evenly; the cause was not looked
  into.
- **Result over 48 h**: 6,912,000 requests at 40.0 req/s, **all 6,912,000
  `200`**: no `5xx`, no connection error; p50 30 ms, p95 34 ms, p99 72 ms
  (cpx22: p50 54, p95 56; from the workstation, nearer Stockholm). The
  slowest request took 4.4 s: 29 requests above 1 s, all within half a
  second at 2026-12-05 15:26:41 UTC, all `200`. The edge's minute samples
  around it are flat; the cause was not found (the workstation's swap was
  near full). The edge proxy pod at `restartCount` 0.
- Edge over 2,984 minute samples, no gap: RAM available never below 2,681
  of 3,846 MiB (**70 %**, gate ≥ 25 %; cpx22 68 %); disk at most 8 %; CPU
  busy median 6.9 %, p95 8.9 %, max 80 % (transfer 1; cpx22 max 77 %).
  During the transfers the 2 vCPUs ran ~75 % busy, nearly all kernel
  (system 35 %, softirq 19 %, user 17 %): tailnet WireGuard, VXLAN and TLS
  at ~250 Mbit/s, the same headroom as the cpx22. **Steal median 0.57 %,
  p99 1.4 %, max 2.1 %** (transfers: max 1.8 %; cpx22 0.00 %): a shared
  vCPU, but not one that slowed anything here. kubepods `oom_kill` 0; 0
  failed units. Max working set: Envoy 31 MiB.
- Control plane: all 2,984 samples show the edge `Ready` with every
  condition clean; the only Warning events were 4 from step 4, which aged
  out by 09:16 UTC on 12-04. F23 repeated on the workstation's VMs:
  kube-controller-manager, kube-scheduler, cilium-operator and the Envoy
  Gateway controller restarted together at 2026-12-05 ~12:30 and 18:05 UTC
  (etcd: 217 `took too long` warnings in the run, cpx22 run 4,348). The
  edge served through both. **Pass** on every criterion.

### Provider comparison: VPS XS against cpx22

| | HostUp VPS XS (Phase 4b) | Hetzner cpx22 (Phase 4) |
| --- | --- | --- |
| Price | ≈ €6.13/month gross, monthly billing; over 2 TB a flat 12.50 kr/month add-on | €20.61/month gross, hourly billing |
| Install path | netboot.xyz → System Rescue by hand from the panel, `zstd \| dd` over SSH (242 s), sha256 and GPT check; first boot needs F25's longer device timeout | `hz stream` from Hetzner's rescue, scripted end to end |
| Recovery | no hosted rescue: boot an ISO from the panel; browser console only | hosted rescue system and console through the API (`hz rescue`) |
| Firewall | provider firewall in the panel only (API exists, not used); rules checked with `edge-fw-check --provider-ports` | `hcloud` firewall from the repo, read back by `edge-fw-check` |
| Firmware | UEFI + TPM 2.0, Secure Boot off (setup mode) | UEFI, no TPM |
| Tailnet path to home | direct, 14 ms; `readyz` p95 51 ms | direct, 26-27 ms; `readyz` p95 91 ms |
| Capacity, 48 h | RAM available ≥ 70 %; CPU max 80 %; steal ≤ 2.1 % | RAM available ≥ 68 %; CPU max 77 %; steal 0 |
| Transfer | 245 and 257 Mbit/s; slowest download 191 | 247 and 233 Mbit/s; slowest download 109 |
| Requests, 48 h | 6,912,000, all `200`; p95 34 ms | 6,912,000, all `200`; p95 56 ms |

Both pass every Phase 4 gate. The VPS XS matches or beats the cpx22 on
the data path and costs under a third as much. What it costs instead is
tooling: its install, rescue and firewall are panel work today, and its
first install needs F25 fixed in the image or set by hand.

**Choice of production edge VPS: the VPS XS** (operator, 2026-12-06).
Follow-ups: a HostUp task or skill for install, rescue and firewall, and
F25 fixed in the image.

## Phase 5 — 2026-12-06/10

Design: [Phase 5](bluefin-server-pilot-phase5.md). Setting changes first:
- **Control plane moved to the second workstation** (adora) on 2026-12-06:
  clean poweroff on melog 10:53:51 UTC, disks, firmware variables and
  Ignition copied with sha256 checks, up on adora 11:01:34 (API `readyz`
  30 s after boot), same tailnet IP and Node. melog's full swap was the F23
  cause. Control plane to worker is DERP-relayed (52 ms), as for Phase 2's
  NATed VMs; edge to control plane direct (16 ms).
- **Both local VMs are persistent user units** (`bluefin-pilot-vm@cp` on
  adora, `bluefin-pilot-vm@node` on melog; lingering on, enabled at boot).
  Stop powers the guest off over QMP and waits, 180 s before a kill;
  tested on the worker (`system_powerdown sent`, `guest powered off`).
  QEMU writes its pidfile, so `mise bluefin:pilot:vm status` and `stop`
  still see the worker.
- Each control-plane boot reset F22's flag again; re-applied by hand each
  time (#227).

### Step 1: etcd backup and isolated restore, 2026-12-06 — pass

- **Backup** (15:31:55 UTC): fixture namespace `pilot-restore` with a
  ConfigMap and a Secret of 256 KiB random data each (sha256 recorded;
  created with `kubectl create`, since `apply`'s last-applied annotation
  is capped at 256 KiB). `etcdctl snapshot save` 3.6.6 from inside the
  etcd container (server 3.6.0 storage version): revision 2,273,580, 998
  keys, 48 MB, in 0.34 s. Object counts identical before and after the
  snapshot (20 namespaces, 50 ConfigMaps, 29 Secrets, 29 Deployments, 9
  PVs, 9 PVCs, 10 Applications). `/etc/kubernetes` and the kubelet's
  config, flags and PKI as a 39 KiB tarball. Both copied to the
  workstation, sha256 verified.
- **Target**: `bluefin-pilot-cp-restore`, freshly installed from the
  pinned installer with the control plane's Ignition and no auth key.
  Boot 1 with internet: all six sysexts merged, `pilot-tailnet-prep`
  failed (no key), so `kubeadm-init` never ran and `/etc/kubernetes` held
  an empty `manifests/`; the five control-plane images pulled, image IDs
  equal to the live node's. Boot 2 **isolated** (`restrict=on`): from the
  guest, 1.1.1.1:443, the worker's and edge's tailnet IPs, the QEMU host
  gateway and DNS were all unreachable; Tailscale logged out.
- **Restore**, timed from the start of the copy onto the VM (15:36:07):
  dummy interface with the control plane's tailnet IP, tarball unpacked,
  `etcdutl snapshot restore` (etcd image via `ctr run`, original member
  name and peer URL, `--bump-revision 1000000000 --mark-compacted`) done
  by 15:36:07. Two stand-ins the design lacked, both runtime only: the
  pilot's kubelet drop-in `Requires=pilot-tailnet-prep`, so the kubelet
  stopped at that unit's next failed retry (the static pods it had started
  kept running); and the restored `admin.conf` names the API server by
  its MagicDNS name, unresolvable offline. With an `/etc/hosts` line and a
  `/run` drop-in making `pilot-tailnet-prep` succeed, **`readyz` `ok` at
  15:48:45: 12 min 38 s** including that troubleshooting (threshold 60
  min): **pass**.
- **Verify**: fixture sha256 **both match**; `kubectl get pvc -A`
  **identical** (9, all `Bound`); object counts **identical**; Server
  v1.35.10. All three Nodes `NotReady` in the restored cluster (no kubelet
  can reach it; no CNI without egress), as designed. The live cluster
  stayed `Ready` with all Applications Synced/Healthy throughout.
- **Cleanup**: restore VM destroyed; `pilot-restore` and the on-node copy
  of the backup deleted from the live cluster; backup set kept in
  `~/.cache/bluefin-pilot/p5/` until the pilot ends.

### Second release vetted: v26.12.3412, 2026-12-06 — pass

Phase 0's procedure:
- Release v26.12.3412, commit `4c602fb053b80f49b840f8fa1fc66d3c0d82a287`,
  published 2026-12-04T17:03Z, not a prerelease (`immutable: false`, as
  before; the hashes below are the pin).
- Trust root from that commit, `files/os/sysupdate-keys/import-pubring.gpg`:
  byte-identical to the pin's (sha256 `9d5a35be…3f239`), key
  `7A87 E575 D29F 60A4 9B20 D475 709B 5477 95F9 9C34`.
- `gpgv` → `Good signature`, made 2026-12-04 17:51 CET. `SHA256SUMS`
  sha256 `b978eee6…731e`. `sha256sum --check --ignore-missing` → all 12
  selected assets `OK`, exit 0. `gh attestation verify` on the installer →
  exit 0: built by `build.yml` on `main` from commit `4c602fb`.
- The four Butane/Ignition templates are byte-identical to v26.11.2506's.

| Asset | sha256 |
| --- | --- |
| `bluefin-server-installer_26.12.3412.raw` | `7d2f94a16a4004b9545d92b9f231a332e4275b6f0afff0432ef68fa4df60b354` |
| `kubeadm_26.12.3412.raw.zst` | `5353206c737df7ac0cd34cc8b1c3b6bc1f3832828a2895c537b7208a81b682a7` |
| `homelab_26.12.3412.raw.zst` | `bf2de5d8cb1bc4ab042fb2c8bc678f9337289e8a6b4f092306062224494ac381` |
| `podman_26.12.3412.raw.zst` | `eb50d99707f9d4266b50bd73cf06ff8f6b5b0225aa3fa1d828143f4f261236c4` |
| `tailscale_26.12.3412.raw.zst` | `e1b2fc9c01d3c67d20917a19338ac5b3ce6aabe75361b7cf74790a3b0b7e5be5` |
| `argo-workflows_26.12.3412.raw.zst` | `c82a395d7f6b727734008f0b549195fc80bf102d1ada17843a7b90752bbe9420` |
| `mcp_26.12.3412.raw.zst` | `0cd00bfe803404a73f804516994a2625c9dac36bd8045ec2b54e1e32b4d8637d` |
| `kubestellar_26.12.3412.raw.zst` | `5e4ac49b21d0621eedd1b0eb73c6a4c098541cb482334e9dde088e4c2845ed6c` |

Versions read from the extracted sysexts (`fsck.erofs --extract`; binaries
read with `strings`, not executed): Kubernetes **v1.35.11** (kubeadm,
kubelet, kubectl; `init.yaml`'s `kubernetesVersion` the only other change
in the kubeadm sysext), a patch release in the pinned minor. containerd,
runc, crictl and `tailscaled` (1.104.7) byte-identical to the pin's. The
homelab add-ons are identical apart from the GPU operator: Cilium v1.20.2,
Envoy Gateway v1.9.2, Envoy distroless-v1.39.1, cert-manager v1.21.2, kured
1.23.0.

50 upstream commits since the pin (`d7f2890...4c602fb`), most tests and
dependency bumps. Relevant: #708 widens the usr A/B partition definitions to
2-4 GiB (`SizeMinBytes=2G`, `SizeMaxBytes=4G`), applied by repart on every
installed node at boot; its author checked existing disks in a container
only ("did not boot a real installed disk through an update"), which step 2
does. For step 2: the OS update moves the kubelet and kubeadm binaries; the
control-plane static pods need `kubeadm upgrade apply v1.35.11`.

### #227: EnvoyPatchPolicy kept after every homelab apply, 2026-12-06 — pass

The new release does not help: Envoy Gateway v1.9.2's `ClientTrafficPolicy`
has no GRO or datagram-size field (its `http3` is an empty object), and the
homelab add-on still ships `extensionApis: {}`. The upstream option is filed
as projectbluefin/server#770 (operator's approval, 2026-12-06).
- `pilot-eg-patch-policy.service` on the control plane
  (`provisioning/bluefin/eg-patch-policy/`, installed by `mise
  bluefin:pilot:eg-patch-policy`, which `bootstrap` now calls last), wanted
  by and ordered after `bluefin-homelab-apply.service`.
- With the flag already set: `flag already set`, `all EnvoyPatchPolicies
  Accepted`.
- **Control-plane reboot, no manual step** (17:57:52 UTC): the homelab
  apply finished at 95.25 s of uptime and reset the flag; the unit started
  at once, logged `flag set (the homelab apply had reset it)`, restarted the
  controller and finished at 98.99 s. Afterwards the flag was `true`,
  `pilot-edge-quic-gro` `Accepted`, and **HTTP/3 3/3 `200`** from outside:
  **pass**. Its acceptance check ran 50 ms after the rollout, possibly on
  the old controller's status; it now waits 30 s after a restart first.

### Step 2: upgrade to v26.12.3412, worker then control plane, 2026-12-06 — pass

Before the run: the vendor transfers did not change between the tags (only
the pinned copies' release moves); the new UKI verifies against the `db`
certificate enrolled in the local VMs (`sbverify --cert`: OK; upstream's key
changes were a build refactor); `pilot-lvm2` was rebuilt as
`pilot-lvm2_26.12.3412.raw` (`VERSION_ID=26.12.3412`, sha256 `7b1828e9…6dcd`,
same pinned Alpine package). New tasks: `mise bluefin:pilot:sysupdate-pin`
and `lvm2-sysext --release`. Fixture probes (`echo` HTTP/2 and HTTP/3,
`transfer`'s checksum file, the tailnet-only route, nodes, Applications,
pods, and one backup Job with a new restic snapshot) passed before the run
(snapshot `4eb80d9c`).

**Worker** (`bluefin-pilot-node`):
- Cordoned and drained 18:57:36-18:58:10 UTC; `sysupdate-pin --release
  v26.12.3412`. `updatectl check` also offered the k0s and
  nvidia-container-toolkit components; only the host target was updated
  (`updatectl update host`, 18:58:20-19:03:43): usr and verity into the B
  slot (UUIDs `77dc860f…`/`fb819249…`, the release's), UKI
  `bluefin-server-26.12.3412+3-0.efi` (three boot-counted tries), sysexts
  homelab, kubeadm and tailscale at 26.12.3412.
- Rebooted 19:03:54; **Node `Ready` on kubelet v1.35.11 20 s later**.
  `VERSION_ID=26.12.3412`, Secure Boot `enabled (user)`, current entry the
  new UKI with 26.11.2506 kept, 0 failed units.
- **#708 on a real installed disk**: the initrd's repart printed both usr
  slots at 2G and logged `No changes.`; the partition table's starts,
  sizes, types and attributes are identical to the baseline (only slot B's
  label and UUID changed, i.e. the update itself).
- Uncordoned; all probes passed at 19:04:54 (**60 s after the reboot**),
  backup snapshot `42e3873b`.

**Control plane** (`bluefin-pilot-cp`, on the second workstation):
- `pilot-lvm2_26.12.3412.raw` staged next to the old one; pin; `updatectl
  update host` in 25 s; rebooted 19:06:06. **Ready on kubelet v1.35.11 at
  121 s** (most of it the clean shutdown; 25 s of guest uptime).
- All seven 26.12.3412 sysexts merged, **`pilot-lvm2_26.12.3412` among
  them**; `pilot_data` active, `/var/lib/pilot-data` mounted. The #227
  keeper re-enabled the patch policy unattended. Repart `No changes.`,
  partition table identical. 0 failed units.
- **The edge kept serving**: a 1/s probe of `echo` over the public edge
  from 19:06:06 to 19:11:28 returned 300/300 `200`.
- `kubeadm upgrade plan`: cluster v1.35.10 → v1.35.11; CoreDNS v1.13.1 and
  etcd 3.6.6-0 unchanged; it listed `kube-proxy` for upgrade although none
  is installed (`configmaps "kube-proxy" not found`). A dry run with
  `--skip-phases addon/kube-proxy` only read the kube-proxy ConfigMap and
  would write the three manifests and the kubelet config; that config
  differed from the live one only in `containerRuntimeEndpoint`
  (`/var/run/…` vs `/run/…`; `/var/run` links to `/run`).
- `kubeadm upgrade apply v1.35.11 --yes --skip-phases addon/kube-proxy`
  19:11:02-19:13:10: `SUCCESS!`. `--node-ip` (the tailnet IP) survived in
  `kubeadm-flags.env`; kubelet restarted. Server v1.35.11; apiserver,
  controller-manager and scheduler on v1.35.11 images, etcd 3.6.6-0; no
  kube-proxy objects created.
- All probes passed at 19:14:01, **7 min 55 s after the reboot** including
  the kubeadm upgrade; backup snapshot `a0289c12`.

The edge stays on 26.11.2506 (kubelet v1.35.10, within the skew policy),
observed only. **Pass**: both nodes `Ready` with probes passing well
inside 10 minutes, no failed units, backups and data intact, partition
tables unchanged. Afterwards `render`, `vm` (installer sha256
`7d2f94a1…b354`), `bootstrap` and `lvm2-sysext` moved their pin to
v26.12.3412 (`kubernetesVersion: v1.35.11` in the rendered `init.yaml`).

### Step 3: A/B fallback and the boot health gate, 2026-12-06 — pass

Disposable `bluefin-pilot-ab` on melog: a single-node control plane on the
Phase 1 `lan` topology (10.77.0.14, no tailnet), installed from the
v26.11.2506 installer with transfers pinned to it (`vm`/`render` gained the
VM and its release override). Cluster up 9 minutes after first boot.
Boot deadline shortened to 3 minutes by a drop-in; persistent journal; a
marker file in `/var` (sha256 recorded) and a ConfigMap written first.

On this fresh install the firmware booted the installer's BLS entry
`bluefin-server-commit_1.26.11.2506.conf`, not the type-2 UKI
(`bluefin-server-26.11.2506+3-0.efi`), so that first boot was not counted
(`systemd-bless-boot status`: `clean`).

Injection and recovery commands (on the VM, as root):
- update: `sed -i 's|/v26.11.2506/|/v26.12.3412/|' /etc/sysupdate.d/*.transfer`;
  `updatectl update host`; `systemctl reboot`;
- re-arm the counter (what sysupdate itself writes): `mv
  /boot/EFI/Linux/bluefin-server-26.12.3412.efi
  /boot/EFI/Linux/bluefin-server-26.12.3412+3-0.efi`;
- failing host unit: `pilot-ab-fail.service`, oneshot,
  `WantedBy=multi-user.target`, `ExecStart=/bin/sh -c '! grep -qx
  "VERSION_ID=26.12.3412" /usr/lib/os-release'` (fails under 26.12.3412
  only);
- no kubelet: `systemctl mask kubelet.service`; recovery: `systemctl unmask
  kubelet.service && systemctl start kubelet.service`.

| Round | Setup | Result |
| --- | --- | --- |
| 1 | Crash-looping pod (`RunContainerError`), kubelet running; update to 26.12.3412, reboot 19:42:01 | `Health check: no failed units`, **`Marked boot as 'good'` at 9.7 s** of uptime; UKI renamed `bluefin-server-26.12.3412.efi`; node `Ready` on kubelet v1.35.11 while the pod kept failing: **pass** (a crash-looping pod does not roll the OS back) |
| 2 | Counter re-armed, failing unit enabled, kubelet running; reboot 19:42:43 | unit failed at 9.06 s, health check `1 units have failed`, entry `+2-1` `indeterminate`; at 183 s the deadline logged `…kubelet.service is active: flagged /run/reboot-required for kured to drain and reboot` and **did not reboot**; with kured off the node stays on the unblessed image (F26) |
| 3 | Re-armed, failing unit, kubelet masked; reboot 19:47:25 | tries at 19:47:34, 19:50:46 and 19:53:50, each: unit failed, deadline reboot ~3 min later (the last: `its boot entry is dirty; rebooting so systemd-boot falls back after the last try`); **19:56:59 booted 26.11.2506**, no failed units, marked `good` at 19:57:06 (9 min 34 s after the reboot): **pass** |

After the fallback: `bootctl` current entry `bluefin-server-26.11.2506.efi`,
Secure Boot `enabled (user)`, `VERSION_ID=26.11.2506`, `systemctl --failed`
empty, the spent entry `bluefin-server-26.12.3412+0-3.efi` left on the ESP,
and the console banner `26.12.3412 failed its boot tries, staying on
26.11.2506`. Data: the `/var` marker's sha256 `OK`, the ConfigMap intact.
Recovery: kubelet unmasked and started, node `Ready` on v1.35.10, every pod
back except the deliberate crash loop. No application-schema rollback is
inferred from the OS fallback. VM destroyed afterwards.

### Step 4: drain, control-plane outage, automatic updates with interlocks, 2026-12-07 — pass

**A1, drain during a backup.** A backup Job started 05:43:59; restic was
running by 05:44:03 and the worker was drained at 05:44:07-05:44:10 (REST
server, edge backend, blob server and the Envoy Gateway controller
evicted; the REST server `Pending` on the cordoned node). The backup itself
had already saved snapshot `6b669134` (incremental, ~4 s); the drain landed
in the wrapper's `forget --prune`, which restic retried with growing
backoff (`Load(<config/0000000000>…) operation successful after 8
retries`) and finished 27 s after the uncordon (05:47:13). The pod never
failed, so the Job's retries were not needed. A follow-up backup saved
`ada4ea33`; the Phase 3 `backup-restore-check.yaml`: `restic check
--read-data` `no errors were found`, 67 files (305.7 MiB) restored, all
verify lines `PASS` (dump artifacts, PostgreSQL dump load, exact table
counts, marker rows): **pass**.

**A2, control plane down 10 minutes under load.** 40 req/s over 240
connections on the public edge for 1,500 s from 05:52:42; the control plane
stopped through its user unit on the second workstation (`systemctl --user
stop bluefin-pilot-vm@cp`: `system_powerdown sent`, `guest powered off`,
05:55:27-05:57:02), started 06:07:02-06:08:03; API `readyz` 06:08:27.
- **60,000/60,000 requests `200`**, p50 and p95 30 ms; `echo` `200` at
  every minute of the outage.
- The tailnet-only route answered nothing while the control plane was down:
  its Envoy and Tailscale proxy pods run there (placement, not a fault; the
  public edge does not depend on them).
- The 06:00 backup, missed during the outage, was created as soon as the
  controller returned (`backup-29943720`) and completed in 42 s.
- All probes passing at 06:09:43, **1 min 40 s after the start**: **pass**.

**B1-B2, automatic updates and kured on.** `HOMELAB_KURED=yes` and a homelab
apply (06:18:03); `mise bluefin:pilot:kured-config` added
`--blocking-pod-selector=pilot.bluefin/reboot-block=true` and `--period=5m`
(`pilot-kured-config.service`). kured runs on the control plane and the
worker, **not on the edge** (2 desired). `systemd-sysupdate.timer` and
`systemd-sysupdate-reboot.timer` unmasked and enabled on both local nodes;
a sysupdate run on each: `success`, nothing staged, no
`/run/reboot-required`. After a control-plane reboot (06:47:19) the homelab
apply reset the DaemonSet at 180.8 s and the keeper restored both
arguments at 181.0 s (rolled out by 247.8 s); probes passing 5 min 53 s
after the reboot.

**B3, interlocks on the worker.** Blocker Job pinned to the worker,
labelled `pilot.bluefin/reboot-block=true`, sleeping 20 minutes
(06:20:52-06:40:52); `/run/reboot-required` touched at 06:20:52.
- `systemd-sysupdate-reboot.service` with `/run/reboot-lock`: `skipped,
  unmet condition check ConditionPathExists=!/run/reboot-lock`; without it:
  skipped by `exec-condition` (`bluefin-update-pending`: no newer version
  pending); `bluefin-host kube-interlock` run directly: `kubelet.service is
  active: leaving the reboot to kured`, exit 1. The sysupdate path never
  reboots a running Kubernetes node.
- kured: `Reboot blocked: matching pods: [p5-reboot-blocker-xmbsx]` at
  06:24:21, 06:29:21, 06:34:21 and 06:39:21; at 06:44:21 `Draining node
  bluefin-pilot-node`, 06:44:25 `systemctl reboot` (3 min 33 s after the
  Job ended, inside one period); back with a new boot ID by 06:44:54,
  uncordoned by kured 06:46:30; sentinel gone, 0 failed units; probes
  passing with backup snapshot `8bc6477d`: **pass**.

Automatic updates and kured stay on for step 5. The edge is unchanged:
kured cannot schedule there and its sysupdate timers stay masked.

### Step 5: 72-hour soak, 2026-12-07 13:20 to 12-10 13:20 UTC — pass

Automatic updates and kured on, Renovate paused (`enabled: false`) so that
only the soak's two commits moved `main`. An uptime log on the second
workstation recorded one line a minute (nodes not `Ready`, Applications not
Synced/Healthy, public `echo` over h2 and h3, public `transfer`, tailnet
route): 4,523 lines over the soak. A control-plane timer logged every
cluster event to a JSONL file.

| When (UTC) | Action | Result |
| --- | --- | --- |
| 12-07 13:20 | Argo change 1 (sync fixture revision 4, `ef38ba9`) | pushed 13:20:38, applied 13:22:23, pod `started with revision 4` 13:22:24 |
| 12-07 15:20 | data change A: `p5-soak-a.bin` (16 MiB random) | sha256 `d978c157…3498` |
| 12-08 13:20 | worker reboot through kured (`/run/reboot-required`) | flagged 13:20:18, draining 13:24:44, reboot 13:25:16, new boot 13:25:31, uncordoned 13:27:01; probes passing by 13:28 |
| 12-08 15:20 | data change B: `a.bin` overwritten, `p5-soak-b.bin` added | `fe007473…0e74`, `fa64fedd…d1a9` |
| 12-09 01:20 | control-plane reboot through kured | flagged 01:20:06, reboot 01:24:24, new boot 01:24:35; homelab apply 01:27:09, #227 keeper `Accepted` 01:27:45, kured keeper 01:28:18; probes passing by 01:27 |
| 12-09 13:10 | WAN outage test on the edge | below |
| 12-09 15:20 | Argo change 2 (revision 5, `a0595c3`, pushed by a timer) | pushed 15:20:10, deployed 15:20:29, pod `started with revision 5` 15:20:31 |

**Argo CD.** `pilot-sync-fixture` history ends with `ef38ba9`
(12-07 13:22:23) and `a0595c3` (12-09 15:20:29); all ten Applications
Synced/Healthy at the end: **pass**.

**Backups and restore.** The media backup runs every 30 minutes; its
retention keeps one snapshot a day, so the 15:30 snapshots planned as S1
and S2 were pruned by the end. The fixture files did not change between
15:30 and 23:30 on either day, so the daily snapshots stand in:
`f6b7b6b5` (12-07 23:30) for S1 and `a70b031a` (12-08 23:30) for S2.
Restored with `soak-restore.yaml`: S1 `p5-soak-a.bin` `d978c157…3498`
only; S2 `p5-soak-a.bin` `fe007473…0e74` and `p5-soak-b.bin`
`fa64fedd…d1a9`. All three match what the data Jobs printed: **pass**. Two
of the ~144 runs failed (F29); the next run each time succeeded.

**Reboots.** Both nodes `Ready` with probes passing within 3 minutes of the
reboot (threshold 10). The worker reboot cost the public `echo` and
`transfer` routes 3 minutes of `503` (13:25-13:27): F28. The control-plane
reboot cost the tailnet route 2 minutes (01:24-01:25); its pods run on the
control plane (as in step 4, A2).

**WAN outage test.** The Phase 4 resilience fixture on the edge, then:

| Cut | Window | Edge `Ready=Unknown` | `Ready` after restore |
| --- | --- | --- | --- |
| tailnet only | 13:12:22-13:22:22 | at 56 s | 27 s (threshold 300 s) |
| whole NIC | 13:24:58-13:34:58 | at 57 s | 10 s (threshold 300 s) |

The edge-side transfers failed throughout each window (30 each, no data)
and resumed after it; all 8 completed transfers have the same checksum
(`3b6a07d0…`): zero mismatches. The long-lived stream logged no
reconnect in either window; 0 failed units on the edge; fixture removed
13:37:57: **pass**. The public routes answered nothing from 13:13 to 13:35,
as expected with the edge cut off.

**Unscheduled probe failures.** Three, all explained:
- 12-08 19:08 (1 minute) and 23:15-23:16 (2 minutes): every check from
  the workstation failed, including the public edge on the VPS. At 23:15:57
  the control plane marked the worker and the edge `NotReady` (`Ready`
  again 23:16:55 and 23:17:10), and the workstation's Tailscale logged DNS
  failures and timeouts to its control server over the same minutes. The
  home connection dropped; the cluster recovered by itself.
- 12-09 17:02-17:29 and 22:02-22:29: `pilot-media` `Degraded` after the
  17:00 and 22:00 backup Jobs failed (F29); Healthy again with the next
  successful run.

**Health over 72 hours.** No evictions and no OOM kills (events deduplicated
by UID; kernel logs on every boot of both local nodes). No failed units on
either local node in any boot. The edge's one failed unit is
`bluefin-cluster-join` on 12-04 (no join passphrase), before the soak. The
other events (probe `Unhealthy`, `Killing`, `BackOff`, `FailedScheduling`)
cluster at the two reboots, the WAN test and the home outage. No data
corruption: all restore checksums match: **pass**.

Evidence (not in the repo): uptime CSV, event log, actions, WAN log and
snapshot list in the pilot cache's `p5/step5/`. The collectors were stopped
at the end; Renovate is re-enabled in the following commit.

## Findings

**F29 — Pods on the control plane resolve names through CoreDNS on the
worker only.** Both CoreDNS replicas were scheduled on the worker, so every
lookup from the control plane crosses the control-plane-to-worker tailnet
link (DERP-relayed in this pilot). The 17:00 and 22:00 media backups on
12-09 failed all three tries at the dump stage with `could not translate
host name "mediamanager-postgres" to address: Temporary failure in name
resolution`. Nothing else was down at those times (public probes `200`,
no node `NotReady`), and the cause of the lookup failures was not found.
The next runs at 17:30 and 22:30 succeeded, so the backups fell behind by
one 30-minute run at most. The same failure as F24 (12-01), with the same
underlying cause: the two local VMs reach each other only through the DERP
relay. F24's `backoffLimit: 2` did not help: each try failed after ~22 s
and all three fell within 71 s (17:00:00-17:01:11, 22:00:00-22:01:10),
too short to outlast the outage; a bridged network for the local VMs
would remove the cause.
Cause of the placement: kubeadm gives CoreDNS
only a preferred anti-affinity, kured's control-plane drain on 12-09 01:24
moved both replicas to the worker, and nothing moved one back.

*Mitigated 2026-12-10* by `pilot-dns-spread.timer` on the control plane
(`mise bluefin:pilot:dns-spread`, also in bootstrap): every 5 minutes, if
both replicas share a node while an eligible node has none, it deletes one
and the anti-affinity places the replacement on the empty node. Test:
installed with both on the worker, one moved to the control plane at once;
then the control plane cordoned, its replica deleted (both on the worker),
uncordoned at 17:15:00; the timer moved one back at 17:19:58, both
`Running` 314 s after the uncordon; 25/25 lookups from a control-plane pod
succeeded throughout. This halves, not removes, the cross-site lookups: the
`kube-dns` Service still balances across both replicas. Node-local lookups
need `trafficDistribution: PreferSameNode` plus Cilium's
`enable-service-topology`, which the homelab apply sets to `false`: an
upstream candidate. A second, unplanned test came with the F28 drain
(below): the drain moved the worker's replica to the control plane; the
timer moved one back at 17:50:00, 171 s after the uncordon.

**F28 — The edge backends are single replicas on the worker.**
`edge-backend` and `edge-blob` each run one pod, on the worker, so any drain
of the worker takes the public `echo` and `transfer` routes down until the
pods are rescheduled: 3 minutes of `503` at the step 5 kured reboot. A
second replica on another node, with a PodDisruptionBudget, would keep a
route up through a planned drain. The same holds for the tailnet route's
pods on the control plane.

*Mitigated for `edge-backend` 2026-12-10* (commit `99007f7`): two replicas,
a required pod anti-affinity (one per local node; the edge's taint keeps
it off there), a PodDisruptionBudget `minAvailable: 1`, rolling update
`maxSurge: 0, maxUnavailable: 1`. The first sync left the second pod
`Pending`: an earlier server-side `kubectl apply` still co-owned the
Deployment's `nodeSelector`, and Argo CD's server-side apply does not
remove a field another manager owns. Removing the stale field by hand
(`kubectl patch --type json`, `remove`) let the rollout finish, one pod on
each node, Synced/Healthy. Test: the worker drained 17:44:40-17:45:15 and
held for 2 minutes, uncordoned 17:47:15, while a probe fetched `echo`
through the public edge every 0.5 s: **325/325 `200`**; the replacement pod
`Running` on the worker 5 s after the uncordon. `edge-blob` stays one pod
(each pod generates its own file and checksum), so `transfer` was down
for the drain, as designed. For production: stateless services follow this
pattern; workloads with node-local data cannot, and need kured's reboot
window (`HOMELAB_KURED_START_TIME`/`END_TIME`) instead.

**F27 — The boot health gate judges only the first ~10 s of a boot.**
`systemd-boot-check-no-failures` runs once, after `multi-user.target`, and
`systemd-bless-boot` marks the entry good right after: at 9.7 s of uptime in
Phase 5 step 3, before the kubelet had pods running. A unit that fails
later (the #227 keeper runs at ~95 s, after the homelab apply; a kubelet
that dies later; anything in the cluster) cannot keep a bad release from
being blessed, and a crash-looping pod never could. So the gate catches a
release that breaks early boot, not one that breaks the node's job. A later
health signal (for example a unit ordered before `boot-complete.target` that
waits for the node to be `Ready`) would be the way to widen it; upstream
candidate, not filed.

**F26 — On a Kubernetes node with kured off, a failed boot never rolls
back.** `bluefin-boot-deadline` reboots an unblessed boot-counted boot only
when no kubelet (or k0s) is running; with kubelet up it touches
`/run/reboot-required` and leaves the drain and reboot to kured (Phase 5
step 3, round 2, verbatim in the results). The pilot has run with
`HOMELAB_KURED=no` since Phase 1, so a node whose new release fails a host
unit stays on that release, unblessed, until someone reboots it; with the
kubelet absent the same failure falls back in three tries (round 3). F3's
"any failed unit by the deadline reboots" is true only without a running
kubelet. Step 4 enables kured, which closes this; until then a manual
`systemctl reboot` (three times) is the rollback. **Closed in step 4 (2026-12-07):** kured is on
(control plane and worker), so the deadline's `/run/reboot-required` now
leads to a drained reboot, deferred while a `pilot.bluefin/reboot-block`
pod runs.

**F25 — On HostUp, first-boot repart outlasts the initrd's 90 s wait for
the root device, and the node boot-loops.** Bluefin's repart definitions
create the B slots and a root partition filling the disk on first boot,
and repart discards each new partition before writing. HostUp's virtual
disk discards slowly: 2 GiB in 3 s, the 44.7 GiB root in ~88 s. systemd's
default device timeout (90 s) for `/dev/gpt-auto-root` runs out first;
Bluefin's failure handler reboots and kills repart, which writes the
partition table last, so nothing is kept and every boot fails the same
way. Workaround on a node with Secure Boot off: a loader-entry `options`
line with `systemd.default_device_timeout_sec=900` for the first boot
only (later boots find root at once). Upstream candidates (not filed;
the operator decides): a longer device timeout for gpt-auto-root while
repart runs, or `--discard=no` / a time limit on repart's discard of a
fresh partition. A provider with slow discard and Secure Boot on would
need the fix in the image.

**F24 — Pilot backups fail on a lost packet across the relayed node link
(2026-12-03).** The pilot-media backup failed 3 times in ~530 half-hourly
runs: 12-01 14:00 and 16:00 UTC in the `dump` init container
(`could not translate host name "mediamanager-postgres"`, after 12-20 s,
unanswered queries rather than a missing Service), and 11-23 02:00 in
`restic` (`dial tcp` to the REST server: `i/o timeout` for 14 min). Each
next run passed, so the cost was a 30-minute gap. Cause: the two local VMs
reach each other only through Tailscale's public DERP relay (`ams`, ~49 ms;
`MappingVariesByDestIP: true` behind QEMU user-net, Phase 2 step 3a, still
true on 2026-12-03), and one CoreDNS replica and the REST server sit on the
worker while the backup pod runs on the control plane; with relay latency
and the host stalls of F23, a lookup or connection occasionally drops. The
dump makes one attempt and the Job had `backoffLimit: 0`, so one lost
packet failed the run. The 11-23 case is less certain (tailscaled shows
endpoint churn then, nothing conclusive, and it predates later host
firewall fixes). Fixed: `backoffLimit: 2`, each retry a fresh pod that
dumps again, keeping the freshness guard. Production differs (bow is the
control plane, the edge has a direct path); a bridged network for the local
VMs would remove the cause and is worth weighing before Phase 5.

**F13 — A locked root refuses SSH keys.** Root ships as `!unprovisioned`
and Bluefin's sshd runs without PAM, so with no password credential every
key login is refused, on the user-net forward and the tailnet alike. A
headless node needs root's field set to `*` (no password login, not
locked) as a `passwd.hashed-password.root` credential, which is not a
secret; upstream's own unattended recipe does the same
(`usb-installer.md`). The local VMs never hit it because they always got a
real hash.

**F12 — ESP credentials must stay in `systemd-creds`' base64 text form.**
A base64-decoded (binary) envelope is rejected with `Invalid argument`,
both by the node's initrd (`bluefin-ignition-credentials` fails at step
CREDENTIALS and the node reboot-loops) and by the workstation's own
`systemd-creds decrypt`. Upstream notes the one exception:
`systemd-ssh-generator` reads `ssh.listen` only in binary form.


**F11 — A fresh install does not stay on the release it was installed from.**
Step 6 reinstalled the control plane from the pinned v26.11.2506 installer,
with `systemd-sysupdate.timer` and `systemd-sysupdate-reboot.timer` masked.
On first boot `bluefin-sysext-fetch.service` logged "fetching for
26.11.2506: …" and then fetched "through systemd-sysupdate (features: …)",
which read `releases/latest/download/SHA256SUMS`, logged `Selected update
'26.11.2641' for install`, wrote the 270 MB `bluefin_usr_26.11.2641` into the
B slot, and the node rebooted into 26.11.2641 four minutes after install
(boot −2 19:47–19:51 UTC; 2506 stays as the fallback entry). Phases 1 and 2
did not show it only because 2506 was then the newest release. Consequences:
an install is not reproducible (bow reinstalled next month would run an
untested release), masking the sysupdate timers does not prevent it, and a
version-locked sysext of our own (`pilot-lvm2`, `VERSION_ID=26.11.2506`)
stops merging. Also on that boot `pilot-lvm-activate.service` failed (the
sysext had not been delivered yet), which failed
`systemd-boot-check-no-failures.service`, the unit Bluefin's boot counting
watches: a data-disk problem must not count against the OS image. **Pinned
(2026-11-22):** Codex read the v26.11.2506 source: the helper's installed-node
fallback runs an unversioned `systemd-sysupdate update` over the whole host
target (`/usr`, verity, UKI and the enabled sysexts, all on
`releases/latest/download/`), then itself calls `systemctl reboot` when a newer
version is pending (`sysextfetch.go:308–327`; documented upstream, so it is
intended, not a bug); confirmed in the journal (`the release is newer than
26.11.2506; its sysexts arrived with it, rebooting into it`). Fix: render
writes full copies of the nine host transfers to `/etc/sysupdate.d/` (they
shadow `/usr/lib/sysupdate.d/`), each byte-identical to the 2506 vendor file
except `[Source] Path=…/releases/download/v26.11.2506/`
(`provisioning/bluefin/sysupdate-pin/`). Reinstalled with it: one boot only,
`Selected update '26.11.2506' is already installed, but incomplete.
Repairing.`, the six sysexts fetched at 2506, the only boot entry 26.11.2506,
no failed units. Advancing the pin means re-copying the new tag's transfers.
For bow the same pin is needed before any reinstall. The activation unit now
skips (exit 0, with a message) while no `lvm` is installed, so it cannot fail
`systemd-boot-check-no-failures`; a missing PV still fails it. Open for
production: a genuinely missing data disk still counts against the OS image
in Bluefin's boot counting.

**F10 — With Cilium's kube-proxy replacement, a pod that forwards packets to a
ClusterIP needs per-packet Service translation.** KPR turns socket
load-balancing on for every pod ("Socket LB Coverage: Full", even with
`bpf-lb-sock=false`), and Cilium then skips per-packet translation in pods.
The Tailscale operator's L4 proxy DNATs tailnet traffic to its Service's
ClusterIP and forwards it: those packets were never a socket `connect()`,
so nothing translated them (39 forwarded, 2 back; clients hung). Fix:
`bpf-lb-sock-hostns-only: "true"` in the pilot's `CiliumNodeConfig`
(Coverage then "Hostns-only"), which Tailscale's operator documentation
requires for Cilium KPR. Cost: pods use per-packet load-balancing instead of
socket rewriting; the host keeps the socket path. It also removes F9's cause:
replies to pods now arrive rev-NATed as `10.96.0.1`, so the proxy's CGNAT drop
rule never sees them (tested by removing F9's node attribute).

**F9 — An in-cluster Tailscale proxy cannot reach a Kubernetes API that is
addressed by its tailnet IP.** Phase 2 made the API endpoint the control
plane's tailnet address (`100.68.x`, inside CGNAT 100.64.0.0/10). The Tailscale
operator's L4 proxy (v1.104.7, kernel mode, nftables) installs Tailscale's
standard anti-spoofing rule in its own pod: `iifname != "tailscale0" ip saddr
100.64.0.0/10 drop`. Cilium's socket load-balancing connects the pod straight
to the backend, so the API server's replies arrive on `eth0` with a CGNAT
source and are dropped (counter 85 → 90 during one probe). The proxy's first
Secret write happens before its rules exist and works; the post-login
`device_id` PATCH then hangs forever (goroutine dump: `StrategicMergePatchSecret`
in `roundTrip`, `containerboot/main.go:874`, the kube client has no timeout),
so containerboot never reaches `Installing proxy rules`: no DNAT, the device
is `Running` on the tailnet but refuses every connection, the Service never
gets a LoadBalancer status, and the pod is `Ready` with no error logged.
Diagnosis: Codex read the v1.104.7 source and narrowed it to the post-login
calls; the dump and the nft counters pinned it. First fix: the tailnet node
attribute `disable-linux-cgnat-drop-rule` (nodecap.go:377), scoped to
`tag:bluefin-pilot-svc`. **Superseded by F10 (2026-11-21):** with Cilium's
socket load-balancing host-only, the pod reaches the API by per-packet
translation and the replies arrive rev-NATed from `10.96.0.1`, not from the
CGNAT backend address. With the attribute removed from the policy and the
proxy restarted, the drop rule is back (`… 100.64.0.0/10 … drop`, 0 packets),
containerboot logs `Installing proxy rules` / `Startup complete`, and TLS on
both ports verifies. So F10's setting alone suffices; the attribute is a
fallback for a cluster that keeps socket LB in pods. The same applies to anything running kernel-mode
Tailscale inside a pod of a cluster addressed by tailnet IPs. The host
Tailscale avoids it only because Phase 2 runs it with netfilter off.

**F8 — MediaManager logs its generated admin password in plaintext.** On an
empty database it creates a default admin even when `admin_emails` is set,
and prints the password to stdout (`create_default_admin_user(): Password
…`). In Kubernetes that is the container log, readable by anyone with
`pods/log` and kept by any log shipper. The production component's comment
("Without it MediaManager mints a random admin and prints the credentials")
implies `admin_emails` avoids this; on 1.12.3 it does not, so bow's journal
probably holds its first-start password too. Also: an `admin_emails` address
on a special-use domain (`.invalid`) is rejected by its email validation.

**F7 — Bluefin has no usable LVM outside the initrd, and the initrd never
autoactivates.** Upstream removed lvm2 from `/usr` (projectbluefin/server#487,
2026-10-17: nothing in the image used it) and kept `lvm`, `pvscan`,
`vgchange` and `69-dm-lvm.rules` in the initrd (#489). But the
freedesktop-sdk lvm2 build compiles in `global/event_activation = 0` (the
initrd's `lvm.conf` documents it as the automatic default, with nothing
overriding it), so the rule's `pvscan` answers `LVM_EVENT_ACTIVATION=0` and
nothing is ever activated: confirmed by running the initrd's own `lvm`
(2.03.43) with its own config and libraries on the node. So an existing VG
(bow's two-NVMe `vg_data`) needs tooling we supply: the pilot's `pilot-lvm2`
sysext (static lvm) and `pilot-lvm-activate.service`, ordered before the data
mount and kubelet. It works, but it is a self-maintained binary on the boot
path of bow's data. Production options: keep our sysext (rebuild per release,
since its `extension-release` is locked to the image version like upstream's),
or ask upstream for an lvm2 feature/sysext with activation (needs the
operator's permission). No upstream issue mentions lvm2; ZFS ships as a signed
`zfs` feature but is coupled to the kernel (#678).


**F6 — The homelab Cilium runs IPv4-only, so the host firewall does not
cover IPv6 at all.** The homelab manifest sets `enable-ipv6: 'false'`; Cilium
attaches no IPv6 policy. The local VMs have only link-local and QEMU's
`fec0::` IPv6, so this was not exercised. The Hetzner node has a public IPv6
address: Phase 4 must test IPv6 reachability of 6443/6447/10250/8472
explicitly and decide what protects IPv6 (the provider firewall alone, which
has no IPv6 rules for those ports, or another host layer).

**F5 — Host Tailscale on a Cilium node routes itself through the pod
network unless prevented.** Tailscale advertises every local interface
address as a direct endpoint and skips only ZeroTier (`zt*`) and NetBird
(`wt0`) interfaces (`net/netmon/state.go`, `isProblematicInterface`,
v1.104.7). It therefore advertised Cilium's `cilium_host` address
(`10.244.0.190`), and the worker reached the control plane `direct
10.244.0.190:41641`: WireGuard inside Cilium's VXLAN inside WireGuard, at
**739 ms** per ping, unstable (a ping alternated between a DERP pong and a
timeout). WireGuard datagrams of ~1,360 bytes into the 1230-byte pod route were
fragmented, which produced the connectivity test's ~12,500 "First logical
datagram fragment not found" drops and ~2 million fragmented packets, all
dated to that window (the counters stayed flat afterwards). The worker's
Cilium agent also lost its API connection in that window (19:51:55–19:52:40
UTC). [INFERENCE] the loop caused it. There is no supported Tailscale setting
to exclude an interface, and Bluefin has no `nft`/`iptables`. Fix:
policy routing that makes the pod and service ranges unreachable for traffic
carrying Tailscale's socket mark (`ip rule … fwmark 0x80000/0xff0000 to
10.244.0.0/16 prohibit`, same for `10.96.0.0/12`), installed by a
`tailscaled.service` drop-in (`provisioning/bluefin/tailscaled-no-pod-paths.conf`)
so it is in place before Tailscale picks paths. After it, the path is DERP at
~49 ms. The same drop-in now also installs `unreachable 100.64.0.0/10` in the
main table (step 4's leak block, made permanent). **Any production node running host Tailscale beside Cilium needs this
guard.**


**F1 — Firmware depends on the Hetzner server-type generation. RESOLVED:
UEFI is available, but not on CX.** flutterina (cx23, created 2025-10-30) has
no `/sys/firmware/efi` and reports SeaBIOS firmware. Bluefin boots via
systemd-boot/UKI with A/B boot counting, and the release ships only x86-64
assets (no arm64 release artifacts, so the CAX/Arm line is not an option).

Probe, 2026-11-09 (operator chose option 1a). **CX23 cannot be ordered**:
`hcloud server-type list` shows cx23/cx33/cx43/cx53 available in no location.
So the probe used the closest orderable x86 type, `cpx12` in hel1
(€0.023/h), with a temporary SSH key and a firewall allowing tcp/22 from the
operator's IP only, all labelled `pilot=bluefin`:

- Debian 13 system image: `/sys/firmware/efi` present, `efi: EFI v2.7 by
  Ubuntu distribution of EDK II`, DMI still "Hetzner vServer 20171111". The
  disk has both a BIOS-boot and an EFI System partition. No `SecureBoot`
  variable and no PK/KEK/db enrolled, so Secure Boot is unavailable or off.
- Rebuilt from the **same Flatcar snapshot flutterina was built from**
  (`flatcar-stable-x86`): still UEFI. The image does not select the
  firmware; the server type does.
- Server, firewall and SSH key deleted about 2 minutes after creation.
  `hcloud {server,firewall,ssh-key} list -l pilot=bluefin` all empty, and
  only flutterina remains.

Consequences:
- Phase 4 uses **`cpx22`** (2 vCPU, 4 GB, €0.039/h in hel1), the orderable
  equivalent of cx23's RAM, instead of CX23. Capacity results are measured on
  a different CPU generation (AMD EPYC-Genoa, faster per core per the
  2026-09-24 benchmarks), so they are not a like-for-like sizing of
  flutterina's current box.
- Secure Boot is off on Hetzner. Phase 1 step 2 already treats an insecure
  exception as a provider constraint; record it as such.
- Rechecked 2026-12-03, when cx23 was orderable again: a fresh cx23 in
  hel1 booted its rescue system under BIOS (no `/sys/firmware/efi`, no
  `SecureBoot` or `SetupMode` variable; disk 40,961,572,864 bytes) and was
  deleted without an install. CX still cannot run Bluefin.
- Not Bluefin-specific: CX types are currently unorderable. A
  delete-and-recreate of flutterina (as opposed to `hz:rebuild`, which keeps
  the server) would have to move to another type.

**F2 — Bluefin's Podman sysext is rootless-only and ships no Quadlet
generator. Not a blocker, per the operator decision below.** Extracted `podman_26.11.1701.raw.zst`
contains only *user* units (`bluefin-podman.service`/`.socket` under
`/usr/lib/systemd/user`), private binaries under `/usr/lib/bluefin/podman`
(podman, crun, conmon, netavark, aardvark-dns, pasta), and **no quadlet
binary and no system generator**. Materia installs Quadlets to
`/etc/containers/systemd/` and needs rootful Quadlet plus
`/run/podman/podman.sock`. Unless Phase 3 finds a supported path, running
Materia needs a self-maintained rootful Podman/Quadlet sysext. The plan says
to record that cost and reconsider the migration before more service tests
(Phase 3 exit).

*Operator decision, 2026-11-09:* Materia is not a long-term requirement on
Bluefin. If Bluefin Server is adopted, services are expected to move to
Kubernetes-native deployment, replacing Materia rather than running beside
it. The plan's Phase 3 (Materia/rootful Quadlet compatibility) and the
Materia timer requirements in the Phase 5 soak therefore need rescoping
toward Kubernetes-native equivalents. The plan was revised the same day
(b22e9ce): Phase 3 now trials Argo CD-reconciled workloads, and the Phase 5
soak checks Argo CD syncs and scheduled backup jobs.

**F4 — The installer auto-enrolls its own Secure Boot keys into firmware in
setup mode.** Seen on the melog UEFI test. The Hetzner cpx12 probe had no
PK/KEK/db enrolled (results, F1), so the same will likely happen on a
Hetzner pilot node. Two things to check in Phase 4 before relying on it:
whether Hetzner's firmware NVRAM persists across stop/start and rebuilds
(otherwise the node is back in setup mode after each one), and whether
enrollment actually turns enforcement on there. Either way it is a firmware
state change on the node; for bow's physical firmware it would replace
whatever keys are enrolled today, which needs a separate decision before any
bow hardware test.

**F3 — Reboot and update controls (feeds Phase 1 step 1 and Phase 5).**
- kured: disable with `HOMELAB_KURED=no` in `homelab.conf` (on by default).
- Presets enable `systemd-sysupdate.timer` (downloads into the inactive
  slot) and `systemd-sysupdate-reboot.timer` (04:10 nightly).
  `bluefin-fleet-reboot.timer` is `PartOf=` the reboot timer. Disabling or
  masking both sysupdate timers stops every automatic update and reboot, and
  keeps the pilot on the pinned release until Phase 5.
- `/etc/reboot-lock` (or `/run/reboot-lock`) holds the sysupdate reboot and
  `bluefin-boot-deadline`; kured has its own lock and ignores these files.
  This is a ready-made primitive for the Phase 5 host-job interlock.
- **Boot health gate:** `systemd-boot-check-no-failures.service` +
  `bluefin-boot-deadline.timer` mean a boot-counted (post-update) boot with
  *any* failed unit by the deadline reboots, and systemd-boot then falls
  back. A single failing Materia-managed container after an OS update could
  therefore roll the OS back. Phase 5 should test this deliberately.
  **Tested in Phase 5 step 3:** true only without a running kubelet (F26),
  and only for units failed by ~10 s into the boot (F27).
