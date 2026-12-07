#!/usr/bin/env bash
#
# Create a kind cluster, build the image, and deploy the whole stack.
# Idempotent: safe to re-run after changing manifests or code.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

CLUSTER_NAME="${CLUSTER_NAME:-myproject}"
KIND_VERSION="${KIND_VERSION:-v0.33.0}"
KUBECTL_VERSION="${KUBECTL_VERSION:-}"
INGRESS_NGINX_VERSION="${INGRESS_NGINX_VERSION:-controller-v1.15.1}"
HTTP_HOST_PORT="${HTTP_HOST_PORT:-8088}"
HTTPS_HOST_PORT="${HTTPS_HOST_PORT:-8443}"
IMAGE="${IMAGE:-myproject:local}"
OVERLAY="${OVERLAY:-k8s/overlays/local}"
SECRETS_FILE="${SECRETS_FILE:-$OVERLAY/secrets.env}"
BIN_DIR="${K8S_BIN_DIR:-$HOME/.local/bin}"
BUILD_IMAGE="${BUILD_IMAGE:-1}"

export PATH="$BIN_DIR:$PATH"

log()  { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

case "$(uname -m)" in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64) ARCH=arm64 ;;
    *) die "Unsupported architecture: $(uname -m)" ;;
esac

command -v docker >/dev/null 2>&1 || die "docker is not installed."
if ! docker info >/dev/null 2>&1; then
    die "Cannot talk to the Docker daemon. Add your user to the docker group and re-login:
  sudo usermod -aG docker \"\$USER\"
Then start a new shell and re-run this script."
fi

log "Checking local tools"
if ! command -v kubectl >/dev/null 2>&1; then
    mkdir -p "$BIN_DIR"
    [ -n "$KUBECTL_VERSION" ] || KUBECTL_VERSION="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
    log "Installing kubectl ${KUBECTL_VERSION} into ${BIN_DIR}"
    curl -fsSLo "$BIN_DIR/kubectl" "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl"
    chmod +x "$BIN_DIR/kubectl"
fi
if ! command -v kind >/dev/null 2>&1; then
    mkdir -p "$BIN_DIR"
    log "Installing kind ${KIND_VERSION} into ${BIN_DIR}"
    curl -fsSLo "$BIN_DIR/kind" "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-linux-${ARCH}"
    chmod +x "$BIN_DIR/kind"
fi

if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
    log "Creating kind cluster '${CLUSTER_NAME}' (host ports ${HTTP_HOST_PORT}/https ${HTTPS_HOST_PORT})"
    KIND_CONFIG="$(mktemp)"
    cat >"$KIND_CONFIG" <<EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    kubeadmConfigPatches:
      - |
        kind: InitConfiguration
        nodeRegistration:
          kubeletExtraArgs:
            node-labels: "ingress-ready=true"
    extraPortMappings:
      - containerPort: 80
        hostPort: ${HTTP_HOST_PORT}
        protocol: TCP
      - containerPort: 443
        hostPort: ${HTTPS_HOST_PORT}
        protocol: TCP
EOF
    kind create cluster --name "$CLUSTER_NAME" --config "$KIND_CONFIG"
    rm -f "$KIND_CONFIG"
else
    log "kind cluster '${CLUSTER_NAME}' already exists"
fi

kubectl config use-context "kind-${CLUSTER_NAME}" >/dev/null

log "Installing ingress-nginx ${INGRESS_NGINX_VERSION}"
kubectl apply -f "https://raw.githubusercontent.com/kubernetes/ingress-nginx/${INGRESS_NGINX_VERSION}/deploy/static/provider/kind/deploy.yaml"
kubectl wait --namespace ingress-nginx \
    --for=condition=ready pod \
    --selector=app.kubernetes.io/component=controller \
    --timeout=300s

if [ "$HTTP_HOST_PORT" != "8088" ]; then
    warn "The local overlay hardcodes APP_URL/Ingress for port 8088; update k8s/overlays/local/configmap-patch.yaml and ingress-patch.yaml to match HTTP_HOST_PORT."
fi

if [ ! -f "$SECRETS_FILE" ]; then
    log "Creating ${SECRETS_FILE} from example"
    cp "$OVERLAY/secrets.example.env" "$SECRETS_FILE"
    chmod 600 "$SECRETS_FILE"
fi

# Fill only blank values, so re-runs never rotate secrets unexpectedly.
set_secret() {
    local key="$1" value="$2" current
    current="$(grep -E "^${key}=" "$SECRETS_FILE" | head -n1 | cut -d= -f2- || true)"
    if [ -n "$current" ]; then
        return 0
    fi
    if grep -qE "^${key}=" "$SECRETS_FILE"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$SECRETS_FILE"
    else
        printf '%s=%s\n' "$key" "$value" >>"$SECRETS_FILE"
    fi
}

set_secret APP_KEY "$(printf 'base64:%s' "$(openssl rand -base64 32)")"
set_secret DB_PASSWORD "$(openssl rand -hex 16)"
set_secret DB_ROOT_PASSWORD "$(openssl rand -hex 16)"
set_secret REVERB_APP_SECRET "$(openssl rand -hex 32)"

if [ "$BUILD_IMAGE" = "1" ]; then
    log "Building ${IMAGE}"
    docker build -t "$IMAGE" .
    log "Loading ${IMAGE} into kind"
    kind load docker-image "$IMAGE" --name "$CLUSTER_NAME"
else
    warn "BUILD_IMAGE=0: reusing the image already loaded in kind"
fi

log "Applying ${OVERLAY}"
kubectl apply -k "$OVERLAY"

log "Waiting for MySQL"
kubectl -n myproject rollout status statefulset/mysql --timeout=300s

log "Running migrations"
"$ROOT/scripts/k8s/migrate.sh"

# The app may have started before the schema existed; recycle the consumers
# of the database so they come up against the migrated schema.
kubectl -n myproject rollout restart deploy/app deploy/queue-worker deploy/reverb >/dev/null

log "Waiting for workloads"
for dep in app reverb queue-worker \
    worker-activity-logs worker-order-notifications worker-order-analytics worker-payments \
    dispatcher scheduler; do
    kubectl -n myproject rollout status "deployment/${dep}" --timeout=600s
done

"$ROOT/scripts/k8s/smoke.sh" || true

log "Stack is up"
printf '  App:       http://myproject.127.0.0.1.nip.io:%s\n' "$HTTP_HOST_PORT"
printf '  Kafka UI:  kubectl -n myproject port-forward svc/kafka-ui 8082:8080\n'
printf '  Status:    kubectl -n myproject get pods,svc,ingress,pvc\n'
printf '  App logs:  kubectl -n myproject logs -f deploy/app\n'
