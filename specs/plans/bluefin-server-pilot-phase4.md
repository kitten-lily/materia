# Bluefin pilot Phase 4: implementation design

Implements Phase 4 of [the pilot plan](bluefin-server-pilot.md) (disposable
Hetzner edge worker) on the Phase 3 cluster, plus the comparison arm from
the [edge ingress investigation](bluefin-edge-ingress-investigation.md).
Evidence goes to [the results](bluefin-server-pilot-results.md). Release
v26.11.2506, pinned (F11). Status: **draft, 2026-11-22, revised the same
day after a Codex review** (unproven boot without the installer's EFI
variables, secrets on the ESP, no public-ingress rule in the host firewall,
a weakened load gate, no schedule cutoffs, plus verification gaps).
**Decided 2026-11-22** (operator): E4 a pilot subdomain of the production
zone with no DNS token (TLS-ALPN-01 for Pangolin, HTTP-01 on a temporary
tcp/80 for Envoy); E6 measure the baseline on flutterina, and amend the
transfer gate to the measured home uplink if it is below 170 Mbit/s; every
other recommendation (E1–E3, E5, E7–E10) as written. Nothing here is
deployed and no paid resource exists.

**Arm decided 2026-12-03** (operator): **Envoy Gateway + cert-manager**
replaces Pangolin at the edge, as the
[ingress investigation](bluefin-edge-ingress-investigation.md) recommended.
Both arms passed every gate on the cpx22 ([results](bluefin-server-pilot-results.md),
steps 3–5). Envoy had no failed request in 48 h (Pangolin: 4), a 34 MiB
working set (Pangolin's app: 654 MiB and growing, F21), half the CPU,
routes in git, and it served through a 10-minute control-plane outage
(step 4) and the stalls of F23. Before production:
- Make F22's HTTP/3 fix durable (#227): `enableEnvoyPatchPolicy` in the
  Envoy Gateway values that `bluefin-homelab-apply` renders, not only the
  live controller config.
- Replace what Pangolin did: health checks become Envoy active health
  checks plus an outside probe (Beszel); Media Manager, the only SSO app,
  moves to the tailnet-only tier; there is no dashboard.
- Production's edge VPS is chosen in Phase 4b: a HostUp VPS XS, or the
  cpx22 if the VPS XS fails (a cx23 cannot boot Bluefin: SeaBIOS, F1).

## Starting point (2026-11-22)

- Cluster: `bluefin-pilot-cp` + `bluefin-pilot-node` on melog, joined only
  over the tailnet, Cilium host firewall enforcing, 8 Argo CD Applications
  `Synced`/`Healthy` (checked 2026-11-22). The edge joins this cluster as a
  third node.
- Hetzner: firewall `bluefin-pilot` exists, applied to nothing (tcp/443,
  udp/443, udp/51820, udp/21820, udp/41641, icmp; no tcp/22, 6443, 6447,
  10250, udp/8472). No pilot server.
- cpx22 in hel1, read 2026-11-22: 2 shared vCPU, 4 GB, 80 GB disk,
  **€0.033/h gross** (F1's €0.039/h is stale), 20 TB traffic included.
  Seven days ≈ €5.55 plus the primary IPv4.
- The cluster host firewall (`fixtures/host-firewall.yaml`, policy
  `pilot-host`) admits from `world` **only udp/41641**. Host endpoints carry
  only `reserved:host`, so a hostname selector matched nothing. Public
  listeners on the edge need new rules (step 2).
- `tailnet-prep.sh` rewrites `/etc/default/kubelet`
  (`KUBELET_EXTRA_ARGS=--node-ip=…`) on every boot, so any other kubelet
  flag has to be added there, not in a second file.
- The render already leaves the 1.35 MB `pilot-lvm2` sysext out of Ignition
  (credentials over 1 MiB are refused), and bootstrap delivers it only to a
  node with the activation unit. The edge render just omits the data-disk
  units.
- Upstream facts (pinned source `d7f2890f`):
  - Node inputs arrive only as **system credentials**; `ignition.*` kernel
    arguments are ignored. Without SMBIOS/fw_cfg the documented path is
    encrypted `.cred` files in `/loader/credentials/` on the ESP, which
    systemd-stub passes on every boot (`tpm2-credential-sealing.md`,
    `usb-installer.md`).
  - A `--with-key=null` credential is obfuscated, not secret; upstream
    reserves it for non-secret payloads. It is refused on a machine with a
    TPM2 and Secure Boot on.
  - systemd-boot ships `secure-boot-enroll if-safe`, which enrolls the
    Bluefin keys by itself in VMs in Setup Mode. The keys and `loader.conf`
    are on the *installer's* ESP; whether the installed ESP carries what
    `if-safe` needs is **unproven** (local installs enrolled from the
    installer, stage 1, into a writable OVMF vars file that stays behind).
  - `bluefin-cluster` has `prepare`, `serve`, `join`, `hosts`, `passphrase`
    commands and **no passphrase rotation**.

## Decisions needed before implementation

Each has a recommendation. E1, E2, E6 and E10 block the paid step.

**E1: Install path.** Recommended: **install locally, rehearse locally,
stream the disk.**
1. Install with the proven `vm install` flow into a raw disk image of the
   cpx22 disk's size (Hetzner documents 80 GB; the exact byte count is
   read with `blockdev --getsize64` in the rescue boot, and the image is
   cut to it before streaming, never larger).
2. **Rehearsal (free, before any paid action):** boot a copy of that image
   in a new QEMU VM with **fresh, empty OVMF variables** (Setup Mode, no
   keys, like F1's cpx12), no SMBIOS or fw_cfg credentials at all, only
   what is on the image's ESP, user-mode networking only. Check: the
   fallback loader `\EFI\BOOT\BOOTX64.EFI` boots; what `if-safe` does
   (record `SetupMode`, `SecureBoot`, enrolled keys before and after); the
   ESP credentials are picked up (`systemd-creds list` at boot, Ignition
   staged in `/run/ignition/user.ign`); first-boot root creation; the
   release pin; and the E2 flow end to end against the real cluster (the
   rehearsal VM joins the tailnet with a throwaway key and the cluster as
   `bluefin-pilot-edge`, then is deleted with its tailnet device and Node).
   If anything fails here, fix it here.
3. On Hetzner: rescue boot, then a **full write** (no reliance on discard
   or sparse holes): `zstd -c disk.raw | ssh rescue 'zstd -d | dd of=<disk>
   bs=4M iflag=fullblock oflag=direct status=progress'`, where `<disk>` is
   the one disk `lsblk` shows (refuse if there is more than one). Zeros
   compress to almost nothing, so transfer stays small. Then `sync`,
   compare `sha256sum` of the whole device with the image's, check the GPT
   (`sgdisk -v`), and only then remove the temporary tcp/22 rule (operator
   IP only, recovery H3) and reboot.
Alternatives (fallbacks, in order): recovery H4.1 (installer on an
attached Hetzner Volume); H4.2 (write the OS DDI directly). Whichever path
passes, recorded with its exact commands, becomes procedure H4, and a
second run of it (reinstall, step 1e) is what proves provider recovery.

**E2: Secrets during first boot.** There is no way to get a secret onto a
Hetzner disk the provider cannot read without a TPM, and the join passphrase
cannot be rotated. Recommended: **keep the ESP secret-free and send
enrollment secrets over the tailnet.**
- ESP (null-key): `ignition.config` (SSH public key, units, the release
  pin; no secret) and the **Tailscale auth key**, as a new **single-use**,
  pre-approved, not ephemeral, 1-day key for `tag:bluefin-pilot` only.
  That key is the one unavoidable on-disk secret; single use means it is
  worthless once the node has joined. A bootstrap step deletes its `.cred`
  from the ESP after the join.
- Root's password field is `*` (a non-secret null-key credential, F13): a
  locked root refuses SSH keys. Once the node is on the tailnet, bootstrap
  sets a unique console password over SSH
  (`chpasswd -e` with a hash from new vault item
  `root-console-password-edge`), stored in `/etc/shadow`. Until then the
  console fallback is the rescue system (H3), not a login.
- The **join passphrase** goes over SSH on the tailnet into
  `homelab.conf` (`HOMELAB_JOIN_PASSPHRASE`) followed by a restart of the
  join unit; the template then removes it from `homelab.conf`. The
  rehearsal (E1.2) proves the join unit picks it up that way.
- The ESP is mounted at `/boot` on the node
  (`/boot/loader/credentials/`). Credentials stay in base64 text form (F12).
- Verify after cleanup: ESP inventory shows only the non-secret
  credentials (`ignition.config`, `firstboot.*`, `passwd.hashed-password.root`);
  a cold boot (`poweroff`/`poweron`) brings the node back with the same
  tailnet identity, Ignition still staged, console login with the new
  password, Node `Ready`.
If a TPM is present (`ls /sys/class/tpm` in rescue) **and** Secure Boot
ends up on, null-key credentials are refused: then `ignition.config` and
the auth key are sealed on the node itself, from the rescue system, with
`systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs=` (no PCRs: the rescue
and installed boot chains differ, so any PCR policy would fail to unseal),
and step 1c proves the installed UKI decrypts them after enrolment and a
cold boot. Rejected: `ignition.config.url` (moves the secret to a server,
and every later boot needs the URL too).

**E3: Public ingress through the host firewall. Built and passed on the
rehearsal (results, Phase 4).** `fixtures/edge-public.yaml` holds three
`CiliumClusterwideNetworkPolicy` objects, each with `nodeSelector` on the
edge label: `pilot-edge-public` (`world` → tcp/443, udp/443, always on,
applied by the cluster bootstrap), `pilot-edge-gerbil` (udp/51820, udp/21820,
Pangolin arm only) and `pilot-edge-acme-http` (tcp/80, the Envoy arm's
HTTP-01 window only, E4). The edge's host endpoint carries its node labels,
so the selector matches; the cluster-wide fallback is not needed.
`mise bluefin:pilot:edge-fw-check` proves it with known hostNetwork
listeners (`fixtures/edge-public-check.yaml`) and the edge agent's
`policy-verdict` records: an allowed port must answer and log `allow`, a
denied one must stay silent and log a deny, and 8080/tcp is a control that
no policy opens. A probe that is neither answered nor recorded fails, so a
Hetzner firewall drop is never mistaken for Cilium's.

**E4: Test DNS and ACME. Decided: a pilot subdomain, no DNS token.** The
production DNS-01 token (`cfDnsApiToken`, Cloudflare) can edit the whole
production zone (tokens scope to a zone, not a subdomain), so the pilot
uses none. The operator adds `*.pilot.<production domain>` (A only, E8)
pointing at the edge IP by hand in Cloudflare after creation; it is more
specific than the production wildcard, so production names are unaffected.
Both arms use Let's Encrypt **staging** and per-hostname certificates (no
wildcard without DNS-01). Pangolin's Traefik uses **TLS-ALPN-01** on 443
(a pilot-only `tlsChallenge` resolver, not the production `dnsChallenge`).
cert-manager has no TLS-ALPN-01 solver, so the Envoy arm uses **HTTP-01**
through a Gateway listener on tcp/80, which is opened in the
`bluefin-pilot` Hetzner firewall and in `pilot-edge-public` (E3) for the
Envoy arm only and closed again after its certificates are issued and one
renewal-path check (`cmctl renew`) has passed. Cleanup deletes the record.

**E5: Running the two arms.** Both need 443/tcp+udp on the one IPv4.
Recommended: **sequential on the same node**, Pangolin arm first, same
hostnames and load profile. Before the Envoy clock starts, the Pangolin
Application, pod and its sockets must be gone (`ss -lntup`). Alternatives:
a floating IP (≈€0.005/h plus host config); alternate ports (breaks the
like-for-like HTTP/3 check). Each arm gets the full plan gate; an arm that
misses its window is reported **incomplete**, not passed.

**E6: Load baseline (fixed before step 5). Decided: measure it.** The
plan gate is "HTTPS at 2× the Phase 0 peak request rate and concurrency,
plus a sustained tunnel transfer at flutterina's recorded peak throughput
(170 Mbit/s, beszel) for ≥ 1 h per day". flutterina's Traefik has neither
metrics nor access logs, so:
- **Request rate and concurrency:** a minimal Traefik access log on
  flutterina (decided 2026-11-22 over Prometheus metrics, which would need a
  scraper and sample concurrency only once a minute). JSON to stdout, so it
  lands in `traefik.service`'s journal; every field dropped except
  `StartUTC`, `Duration`, `RouterName`, `DownstreamStatus` and
  `RequestProtocol` (no client IPs, paths, hosts or headers; checked against
  the pinned v3.7.19 image locally). Deployed through materia: one
  `traefik.service` restart, safe since BUG-009's `ExitPolicy=continue`.
  Collect 7 days while the free parts of this phase are built, export the
  journal lines to `~/.cache/bluefin-pilot/`, then remove the block. Peak
  request rate per second and per minute, and peak concurrency (requests
  in flight, from start + duration), excluding Pangolin-internal routers;
  the gate is 2× each. Recorded in the results before step 5.
- **Transfer:** measure the home uplink first (the workstation is the load
  source). If it carries 170 Mbit/s, the gate stands. If not, the plan is
  amended **before step 5** to the measured uplink figure, and the result
  is stated as "sustained at N Mbit/s (home uplink bound)", never as sized
  for flutterina's peak.

**E7: What "tunnel" means here.** Since #163 app traffic reaches the edge
over Tailscale. Recommended: the sustained transfer uses the future data
path, edge pod → Cilium VXLAN over the tailnet → a backend pinned to the
home worker (a dedicated HTTP fixture with a pinned image; not Jellyfin,
whose claim is tied to the control plane's data PV). Plus one Gerbil check:
a Newt pod on the home worker registered as a pilot site, which proves
Gerbil's WireGuard under `hostNetwork` beside Cilium; it is a function
check, not the load gate.

**E8: IPv6 (F6).** The homelab Cilium is IPv4-only, so the host firewall
does not see IPv6. Recommended: disable IPv6 on the public NIC (sysctl via
Ignition) and show, per port (tcp/22, 443, 6443, 6447, 10250; udp/443,
8472, 41641), from an external IPv6 host, that nothing answers; the Hetzner
firewall stays as a second layer. Alternatives: the Hetzner firewall alone;
Cilium IPv6 (cluster-wide, out of scope).

**E9: Optional cloud control-plane variant.** Recommended: **defer** until
both arms pass; it needs a second paid server (cpx32, €0.060/h) and its own
confirmation.

**E10: Schedule.** The cloud pilot runs at most 7 days from `server
create`. Recommended plan (hours from creation):

| Window | Work | Latest start |
| --- | --- | --- |
| 0–12 h | install, steps 1–2 | — |
| 12–30 h | Pangolin steps 3–4 | 24 h |
| 30–78 h | Pangolin 48 h run | 36 h |
| 78–90 h | switch, Envoy steps 3–4 | 90 h |
| 90–138 h | Envoy 48 h run | 100 h |
| 138–156 h | spare: one voided window's retry, reinstall test (1e) | — |
| by 160 h | export evidence, teardown, inventory empty | — |

A window not started by its latest start is skipped and reported
incomplete. Deletion happens by the confirmed deadline unless the user
extends it in writing; a Phase 5 hand-over counts against the same
deadline. Everything that can be built and rehearsed without the server
(tooling, fixtures, both arms' manifests on the home worker with test
ports, the load and probe harness) is done before creation.

## Layout

| Item | Where |
| --- | --- |
| Edge render | `mise bluefin:pilot:render --vm bluefin-pilot-edge --topology tailnet`: role node, no data/backup units, no root password credential, IPv6 sysctl; `tailnet-prep.sh` gains the edge's kubelet flags (`--node-labels`, `--register-with-taints=pilot.bluefin/edge=true:NoSchedule`) in the same `KUBELET_EXTRA_ARGS` line |
| Disk image | `mise bluefin:pilot:vm install --vm bluefin-pilot-edge --raw --size <bytes>` and `vm rehearse` (fresh OVMF vars, ESP credentials only); `mise bluefin:pilot:esp-creds` writes null-key `.cred` files with `mtools` |
| Hetzner | `mise bluefin:pilot:hz status\|create\|rescue\|stream\|close-ssh\|acme-http-open\|acme-http-close\|console\|delete`: `pilot=bluefin` labels, the `bluefin-pilot` firewall at creation, the temporary tcp/22 rule limited to the operator's IP, the temporary tcp/80 rule for the Envoy arm's HTTP-01 window (E4), refuses any server name but `bluefin-pilot-edge` |
| Edge bootstrap | `mise bluefin:pilot:edge-bootstrap --via tailnet\|local` (a separate task: the cluster `bootstrap` runs from the control plane, this one on the node): console password, join passphrase over SSH, Node Ready with label/taint/tailnet IP, ESP auth-key removal. The `pilot-edge-public` policy (E3) goes into the cluster bootstrap |
| Home backend | `provisioning/bluefin/gitops/workloads/edge-backend/`: netexec (`echo`) and the 1 GiB random blob with its sha256 (`transfer`, `blob.yaml`) on the home worker. `apps/edge-backend.yaml` syncs in wave 1 |
| Pangolin setup | `mise bluefin:pilot:edge-pangolin-setup --via local\|public [--newt]`: admin, org, local site, `echo`/`transfer` resources (health checks off on the local site); `--newt` adds the Newt site, its Secret and `fixtures/edge-newt.yaml` on the home worker, and the health-checked `echo-newt` |
| Pangolin arm | `provisioning/bluefin/gitops/workloads/edge-pangolin/` holds the shared hostNetwork Deployment, Gerbil host policy, local PV and configuration |
| Envoy arm | `provisioning/bluefin/gitops/workloads/edge-envoy/` holds the hostNetwork proxy configuration, Gateway, ACME issuer and certificate, routes, backend grant and traffic policies |
| Arm switch | `provisioning/bluefin/gitops/arms/` holds both wave 2 Applications and the operator procedure. Move only the selected arm into `apps/` |
| Edge state | Retained local PV on the edge (`/var/lib/pilot-edge/pangolin`, created by `edge-bootstrap`; kubelet creates the `config`/`letsencrypt` subPaths), synthetic data only |
| Probes | `mise bluefin:pilot:edge-fw-check` (E3) and `mise bluefin:pilot:edge-load requests\|transfer --via local\|public` (`provisioning/bluefin/load/edge_load.py`, stdlib only: fixed rate and concurrency with per-request CSV and the < 0.1 % gate, or checksummed 1 GiB downloads); restart outages measured with a 1/s probe of the same kind |
| Evidence | raw captures, renders, credentials and disk images stay under `~/.cache/bluefin-pilot/` (0700); the results file gets redacted figures only |

## Steps and verification (plan Phase 4, with thresholds)

Thresholds are the plan's (or a prospective amendment, E6); each is
recorded in the results before its step. Before creation: the tailnet
policy tests (pilot ↔ production denial) re-run, and again after any grant
change.

1. **Install.**
   a. `hcloud server create` cpx22 hel1, firewall at creation, label
      `pilot=bluefin`, rescue enabled. In rescue: `lsblk`, `blockdev
      --getsize64`, `ls /sys/class/tpm`, `efibootmgr -v`, `SetupMode` /
      `SecureBoot` variables, enrolled keys.
   b. Stream (E1.3), verify readback, remove tcp/22, reboot to disk.
   c. Over the tailnet once joined (no console login exists yet):
      `test -d /sys/firmware/efi; bootctl status; findmnt /`, os-release
      2506, sysupdate transfers pinned (F11), Secure Boot state and keys
      after `if-safe` (F4), `systemd-creds list`.
   d. Bootstrap (E2), then reboot twice and `poweroff`/`poweron` once,
      recording Secure Boot state each time (does NVRAM persist?). H1
      console: root login works with `tailscaled` stopped.
   e. In the spare window: reinstall over the installed disk by the same
      path (procedure H4), back to `Ready`.
   Pass: boots from disk, release 2506, the three restarts clean, H4
   recorded. Fail: fallbacks per E1, each attempt recorded.
2. **Join and network.** First Node object already has the tailnet
   `InternalIP`, the edge label and the taint (`kubectl get node -o yaml`
   from the first registration). MetalLB speakers and L2 announcements
   exclude the edge. Then Phase 2's tests: `cilium connectivity test`
   under enforcement; E3's control and denial probes against the public
   IPv4 (tcp 22, 6443, 6447, 10250 refused; udp 8472 judged by Cilium
   verdict, not silence); E8's IPv6 probes; 10-minute tailnet outage and
   10-minute NIC outage on the edge: `Ready` within 5 min of restore,
   repeated 64 MiB transfers between pods pinned to opposite sites with
   zero checksum mismatches; a long-lived TCP stream across each outage;
   DNS from an edge pod; pod-to-tailnet from an edge pod. `readyz` p95 from
   the edge over the path actually used (`tailscale status`: direct or
   relay, recorded), threshold 500 ms carried from Phase 2.
3. **Edge pod (each arm).** Pangolin: one pod, app + Gerbil + Traefik,
   `hostNetwork`, Gerbil `NET_ADMIN`, nodeSelector + toleration, state on
   the edge PV, staging ACME on the E4 domain, digests as in
   `components/pangolin/`. Envoy: Gateway with an EnvoyProxy bound on the
   edge (its generated Deployment's placement and TCP/UDP binds checked),
   cert-manager staging issuer, `ClientTrafficPolicy` HTTP/3, the same
   routes as `HTTPRoute`s. Verify per arm: all containers ready; `ss
   -lntup` diffed against the pre-deploy capture shows exactly the
   intended public ports; from outside, HTTPS and `curl --http3-only`
   with the staging root as trust, checking hostname, chain and the HTTP
   version actually negotiated; a route to the home backend (E7); a health
   check request (Pangolin: a target health check on the home backend
   turns healthy; Envoy: active health check); Pangolin only: the Newt
   site check; E3/step 2 denials repeated with the arm running; SSH over
   the tailnet. Envoy only: one tailnet-only route via the Tailscale
   operator, and existing routes keep serving for 10 minutes with the
   control plane stopped.
4. **Restarts under probe load.** Pangolin: back up the pilot state,
   restore into a fresh pod on a clean PV (database readable, org and
   resources present), then (a) kill the app process: pod UID unchanged,
   only the app's `restartCount` moves; (b) delete the pod. Envoy: (a)
   delete the proxy pod; (b) delete the controller pod. Pass for each:
   (a) outage ≤ 2 min, (b) ≤ 5 min, no crash loop, no manual action, from
   the probe log; endpoints and (Pangolin) the database readiness query
   pass afterwards.
5. **48 hours per arm** with the E6 profile. Pass: zero OOMs, zero kubelet
   pressure/eviction events, ≥ 25 % RAM and disk headroom, 5xx +
   connection errors < 0.1 % outside deliberate restarts. Sampled each
   minute: `free`, `df`, CPU and `%steal`, per-container memory, the load
   tool's error counts. A control-plane outage on the workstation voids
   that window (retry in the spare window). Fail → report the larger size
   and cost.
6. **Cleanup** by the deadline: delete the server and its primary IPs,
   rescue SSH keys, the `*.pilot` DNS record and the tcp/80 rule if still open (E4), the edge's
   tailnet device and auth key; `hcloud {server,primary-ip,ssh-key,volume}
   list -l pilot=bluefin` empty. The `bluefin-pilot` firewall stays until
   the whole pilot ends.

Exit (plan): provider install and recovery work, the edge worker is stable
across the WAN, and each arm serves ingress beside cluster networking at a
measured capacity, or is reported incomplete.

## Paid actions and confirmation

**Decided 2026-11-23:** cost and deletion rule confirmed by the operator,
but the server is created only once the full 7-day E6 baseline is in
(~2026-11-29), so the Pangolin 48 h run gets the real peak. The rehearsal
edge was retired the same day (VM stopped, Node and tailnet device
deleted, Pangolin arm removed). On the day: check the single-use auth key
in `tailscale-auth-key` has not expired (1-day keys will have), export the
Traefik access log and compute the peaks, remove the access-log block, then
`hz create --confirm-cost`.

Creating the server (step 1a) is the first paid action, and only after the
E1.2 rehearsal has passed. Before it, the user confirms cost (cpx22
€0.033/h, ≈ €5.55 for 7 days, plus IPv4), the deletion deadline (creation +
7 days, written into the results), and that the E6 baseline is in. A
floating IP or a cpx32 each need their own confirmation.

## Risks and open points

- **Secure Boot auto-enrol on Hetzner** may enable enforcement on first
  boot; if NVRAM does not persist, every power cycle is a fresh Setup Mode
  and the credential outcome may change between boots. The rehearsal shows
  what the image does; step 1d shows what Hetzner keeps.
- **No console login until the tailnet works.** If the first boot never
  reaches the tailnet, the only access is the rescue system (H3). The
  rehearsal makes that unlikely; accepted for a disposable node.
- **Cilium on a public NIC** is new. Keep `--reapply-firewall` ready and
  the H1 console open while enforcing.
- **The control plane is on the workstation**, which OOMs and reboots now
  and then; see the void rule in step 5.
- **Pangolin's first-run setup** (admin, org) is interactive: script it
  through the API with synthetic values, or record it as a manual step.
- **Public repo:** tailnet prep logs the node IP and control-plane FQDN;
  results get redacted copies only. Scan every commit and issue comment.

### Open points from the manifests

- **Pangolin startup and routing.** The probes and `SERVER_SECRET` follow
  the production Quadlet (`/usr/bin/curl -f http://localhost:3001/api/v1/`).
  Confirm the pinned image accepts the Secret and read-only config
  mounts with a fresh database. Verify Gerbil can bootstrap or retry
  after migrations, recover after an app-only restart, and bind its two
  UDP ports with the host kernel's WireGuard support and the production
  `NET_ADMIN`/`SYS_MODULE` capabilities. Confirm Traefik's HTTP provider
  recovers from startup errors and that generated HTTPS routes still
  work with no `web` entrypoint for HTTP-only redirects. Verify badger
  catalog access and plugin loading before taking traffic.
- **Local state.** The edge hostname and label must match the PV and
  Deployment placement. Pre-create both directories and check write
  access, database/key persistence, and the backup and clean-PV restore
  exercise. The configured PV capacity is a binding value and needs host
  free space. Check the Gerbil pilot CIDR against existing routes before
  assigning it.
- **Gerbil's /24 if Pangolin wins.** Moot since Envoy was chosen
  (2026-12-03). Gerbil's default `100.89.128.0/24` lies inside the
  tailnet's 100.64.0.0/10; no tailnet address used it on Hetzner (step 3),
  but the coordination server could assign one.
- **Envoy Gateway.** Check live GatewayClass acceptance of the namespaced
  EnvoyProxy reference and the generated Deployment's namespace, PSA
  admission, inherited image digest, Recreate strategy, edge placement,
  and TCP/UDP binds. This uses
  `provider.kubernetes.useListenerPortAsContainerPort`,
  `envoyDeployment.patch`, and `envoyDeployment.container.securityContext`.
  Confirm the runtime grants the distroless UID effective
  `NET_BIND_SERVICE` and the HTTPS listener's `ClientTrafficPolicy.http3`
  programs QUIC. Test that the route-scoped
  `BackendTrafficPolicy.healthCheck.active` probes both routes' backend
  and that the cross-namespace ReferenceGrant resolves.
- **ACME and ingress.** Verify cert-manager Gateway API support and
  HTTP-01 solver attachment while the HTTPS listener waits for its Secret.
  Test both staging challenges, DNS, chain, renewal, UDP/443 and the open
  and closed port-80 windows. Verify Cilium socket LB, host policies and
  cross-site routing allow the expected path from each hostNetwork proxy.
- **GitOps and load.** Confirm the real KSOPS build and Argo CD sync with
  filled, encrypted templates and the pilot key, plus cascade deletion
  including the Gerbil policy and Envoy-generated resources. Pangolin
  resource and Newt site setup are operator steps. Netexec exercises
  small requests only. Supply the static blob fixture on the home worker,
  wire both transfer routes to it, and check the checksum before the
  sustained-transfer gate. The tailnet-only route and control-plane
  outage are live Envoy checks.
