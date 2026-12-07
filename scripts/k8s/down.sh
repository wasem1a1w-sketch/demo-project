#!/usr/bin/env bash
#
# Delete the local kind cluster. The generated secrets.env is kept.
#
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-myproject}"

if ! command -v kind >/dev/null 2>&1; then
    for candidate in "${K8S_BIN_DIR:-$HOME/.local/bin}/kind" "$(command -v kind || true)"; do
        [ -x "$candidate" ] && PATH="$(dirname "$candidate"):$PATH" && break
    done
fi

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
    echo "kind cluster '${CLUSTER_NAME}' does not exist"
    exit 0
fi

kind delete cluster --name "$CLUSTER_NAME"
