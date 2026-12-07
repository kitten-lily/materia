#!/bin/bash
# Bluefin pilot (#179, Phase 5 step 4): run by pilot-kured-config.service on
# the control plane after every homelab apply. The homelab kured add-on has no
# setting for a blocking-pod selector (kured reads it only as an argument: a
# stringArray flag has no KURED_* env form), and the apply resets the
# DaemonSet at every control-plane boot. This puts the pilot's arguments back.
# kubectl and jq only: the host has no python or awk.
# Design: specs/plans/bluefin-server-pilot-phase5.md ("Step 4").
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf
ns=kube-system
ds=kured
want='["--blocking-pod-selector=pilot.bluefin/reboot-block=true","--period=5m"]'
log() { echo "pilot-kured-config: $*"; }

if ! json="$(kubectl -n "$ns" get ds "$ds" -o json 2>/dev/null)"; then
  log "no kured DaemonSet (HOMELAB_KURED is off); nothing to do"
  exit 0
fi
i="$(jq '[.spec.template.spec.containers[].name] | index("kured")' <<<"$json")"
[[ "$i" =~ ^[0-9]+$ ]] || { log "no kured container in ${ns}/${ds}"; exit 1; }
old="$(jq -c --argjson i "$i" '.spec.template.spec.containers[$i].args // []' <<<"$json")"
# Drop any earlier value of the two flags, then append the pilot's.
new="$(jq -c --argjson w "$want" \
  'map(select(startswith("--blocking-pod-selector=") or startswith("--period=") | not)) + $w' <<<"$old")"
if [[ "$new" == "$old" ]]; then
  log "arguments already set"
else
  jq -n -c --argjson i "$i" --argjson a "$new" \
    '[{op: "replace", path: "/spec/template/spec/containers/\($i)/args", value: $a}]' \
    | kubectl -n "$ns" patch ds "$ds" --type json --patch-file /dev/stdin
  log "arguments set (the homelab apply had reset them)"
fi
kubectl -n "$ns" rollout status "ds/${ds}" --timeout=600s
log "kured running with $(jq -r 'join(" ")' <<<"$want")"
