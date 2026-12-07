#!/usr/bin/env bash
#
# Re-run migrations as a fresh Job. Helm-style "migrate then serve" without
# running migrations from every app replica.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

OVERLAY="${OVERLAY:-k8s/overlays/local}"

kubectl -n myproject delete job migrate --ignore-not-found --wait=true
kubectl apply -k "$OVERLAY"

if ! kubectl -n myproject wait --for=condition=complete job/migrate --timeout=300s; then
    echo "Migration failed; last logs:" >&2
    kubectl -n myproject logs job/migrate --tail=200 >&2 || true
    exit 1
fi

kubectl -n myproject logs job/migrate --tail=50 || true
