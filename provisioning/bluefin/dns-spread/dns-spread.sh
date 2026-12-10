#!/bin/bash
# Bluefin pilot (#179, F29): run by pilot-dns-spread.timer on the control
# plane. kubeadm gives CoreDNS only a preferred anti-affinity, so a drain can
# leave both replicas on one node, and nothing moves one back. If two CoreDNS
# pods share a node while an eligible node has none, delete the newest one on
# the doubled node; the scheduler puts the replacement on the empty node.
# At most one delete per run, only when the Deployment is fully available.
# kubectl and jq only: the host has no python or awk.
# Design: specs/plans/bluefin-server-pilot-phase5.md ("F29").
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf
ns=kube-system
log() { echo "pilot-dns-spread: $*"; }

dep="$(kubectl -n "$ns" get deploy coredns -o json)"
want="$(jq '.spec.replicas' <<<"$dep")"
avail="$(jq '.status.availableReplicas // 0' <<<"$dep")"
if [[ "$avail" != "$want" ]]; then
  log "coredns ${avail}/${want} available; not touching it"
  exit 0
fi

# Ready, schedulable nodes whose taints CoreDNS tolerates (the control-plane
# taint only; the edge's NoSchedule taint excludes it).
eligible="$(kubectl get nodes -o json | jq -r '
  .items[]
  | select(.spec.unschedulable != true)
  | select(any(.status.conditions[]; .type == "Ready" and .status == "True"))
  | select(all((.spec.taints // [])[];
      .effect == "PreferNoSchedule"
      or .key == "node-role.kubernetes.io/control-plane"))
  | .metadata.name' | sort)"

pods="$(kubectl -n "$ns" get pods -l k8s-app=kube-dns -o json | jq -r '
  .items[]
  | select(.metadata.deletionTimestamp == null and .status.phase == "Running")
  | [.spec.nodeName, .metadata.creationTimestamp, .metadata.name] | @tsv' | sort)"

used="$(cut -f1 <<<"$pods" | sort -u)"
empty="$(comm -23 <(echo "$eligible") <(echo "$used") | grep -v '^$' || true)"
doubled="$(cut -f1 <<<"$pods" | sort | uniq -d | head -1)"

if [[ -z "$empty" || -z "$doubled" ]]; then
  log "spread ok ($(cut -f1 <<<"$pods" | sort | uniq -c | sed 's/^ *//' | tr '\n' ' '))"
  exit 0
fi
victim="$(grep "^${doubled}	" <<<"$pods" | tail -1 | cut -f3)"
log "both on ${doubled}, none on $(paste -sd" " <<<"$empty"); deleting ${victim}"
kubectl -n "$ns" delete pod "$victim" --wait=false
