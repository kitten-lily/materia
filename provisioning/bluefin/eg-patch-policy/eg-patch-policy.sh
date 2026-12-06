#!/bin/bash
# Bluefin pilot (#179, #227): run by pilot-eg-patch-policy.service on the
# control plane after every homelab apply. Sets
# extensionApis.enableEnvoyPatchPolicy in envoy-gateway-config when the apply
# has reset it, restarts the controller, and waits for every EnvoyPatchPolicy
# to be Accepted. kubectl and jq only: the host has no python or awk.
# Design: specs/plans/bluefin-server-pilot-phase5.md ("#227").
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf
ns=envoy-gateway-system
cm=envoy-gateway-config
log() { echo "pilot-eg-patch-policy: $*"; }

restart_controller() {
  kubectl -n "$ns" rollout restart deploy/envoy-gateway
  kubectl -n "$ns" rollout status deploy/envoy-gateway --timeout=300s
  # Right after the rollout a policy's status can still be the old
  # controller's; give the new one time to reconcile before trusting it.
  sleep 30
}

# All EnvoyPatchPolicies Accepted (or none exist) within 5 minutes.
policies_accepted() {
  local i pending
  for i in $(seq 1 30); do
    pending="$(kubectl get envoypatchpolicy -A -o json | jq -r '.items[]
      | select(any(.status.ancestors[]?.conditions[]?; .type == "Accepted" and .status == "True") | not)
      | "\(.metadata.namespace)/\(.metadata.name)"')"
    [[ -z "$pending" ]] && return 0
    (( i == 30 )) || sleep 10
  done
  log "not Accepted after 5 min: ${pending//$'\n'/ }"
  return 1
}

yaml="$(kubectl -n "$ns" get cm "$cm" -o jsonpath='{.data.envoy-gateway\.yaml}')"
if grep -q '^  enableEnvoyPatchPolicy: true$' <<<"$yaml"; then
  log "flag already set"
  policies_accepted && { log "all EnvoyPatchPolicies Accepted"; exit 0; }
  log "restarting the controller once"
  restart_controller
elif [[ "$(grep -c '^extensionApis: {}$' <<<"$yaml")" == 1 ]]; then
  # shellcheck disable=SC2001 # sed anchors the whole line; ${var//} cannot
  new="$(sed 's/^extensionApis: {}$/extensionApis:\n  enableEnvoyPatchPolicy: true/' <<<"$yaml")"
  jq -n --arg ns "$ns" --arg cm "$cm" --arg v "$new" \
    '{apiVersion: "v1", kind: "ConfigMap", metadata: {name: $cm, namespace: $ns}, data: {"envoy-gateway.yaml": $v}}' \
    | kubectl apply --server-side --force-conflicts --field-manager=pilot-eg-patch-policy -f -
  log "flag set (the homelab apply had reset it); restarting the controller"
  restart_controller
else
  log "unexpected extensionApis in ${ns}/${cm}; not changing it:"
  grep -A3 '^extensionApis' <<<"$yaml" >&2 || true
  exit 1
fi
policies_accepted
log "all EnvoyPatchPolicies Accepted"
