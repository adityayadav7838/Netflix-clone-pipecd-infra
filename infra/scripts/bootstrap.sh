#!/usr/bin/env bash
# bootstrap.sh
# End-to-end idempotent local bootstrap for a fresh clone of this repository.
#
# Usage:
#   ./infra/scripts/bootstrap.sh [--tmdb-api-key <key>] [--with-platform] [--cluster-name <name>]
#
# Flags:
#   --tmdb-api-key   TMDB V3 API key (or set TMDB_V3_API_KEY env var)
#   --with-platform  Also install Headlamp, Inspektor Gadget, OpenBao, ESO, OpenObserve, and OTel Collector
#   --cluster-name   kind cluster name (default: pipecd-lab)
#   --help, -h       Show this help message

set -euo pipefail

CLUSTER_NAME="pipecd-lab"
TMDB_KEY="${TMDB_V3_API_KEY:-}"
WITH_PLATFORM=false
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tmdb-api-key)
      TMDB_KEY="${2:-}"
      shift 2
      ;;
    --with-platform)
      WITH_PLATFORM=true
      shift
      ;;
    --cluster-name)
      CLUSTER_NAME="${2:-}"
      shift 2
      ;;
    --help|-h)
      sed -n '2,13p' "$0" | sed 's/^# \?//'
      exit 0
      ;;
    *)
      echo "Unknown flag: $1" >&2
      exit 1
      ;;
  esac
done

# ── 1. Check required CLIs ───────────────────────────────────────────────────
IAC_BIN="tofu"
if ! command -v tofu &>/dev/null; then
  if command -v terraform &>/dev/null; then
    IAC_BIN="terraform"
  else
    echo "Error: Neither 'tofu' nor 'terraform' is installed." >&2
    exit 1
  fi
fi

for cmd in docker kind kubectl; do
  if ! command -v "$cmd" &>/dev/null; then
    echo "Error: '$cmd' is required but not in PATH." >&2
    exit 1
  fi
done

if [[ "$WITH_PLATFORM" == "true" ]] && ! command -v helm &>/dev/null; then
  echo "Error: 'helm' is required when --with-platform is enabled." >&2
  exit 1
fi

# ── 2. Create kind cluster if missing ────────────────────────────────────────
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
  echo "==> kind cluster '${CLUSTER_NAME}' already exists."
else
  echo "==> Creating kind cluster '${CLUSTER_NAME}'..."
  kind create cluster --name "${CLUSTER_NAME}" --config "${REPO_ROOT}/infra/kind/cluster-config.yaml"
fi

kubectl config use-context "kind-${CLUSTER_NAME}"

# ── 3. Install nginx-ingress-controller ──────────────────────────────────────
echo "==> Ensuring nginx-ingress-controller is installed..."
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=180s

# ── 4. Apply OpenTofu dev infrastructure + Kustomize app manifests ───────────
echo "==> Applying OpenTofu dev environment (${IAC_BIN})..."
pushd "${REPO_ROOT}/infra/tofu/envs/dev" >/dev/null
${IAC_BIN} init
TF_ARGS=(-auto-approve -var="kube_context=kind-${CLUSTER_NAME}")
if [[ -n "${TMDB_KEY}" ]]; then
  TF_ARGS+=(-var="tmdb_api_key=${TMDB_KEY}")
fi
${IAC_BIN} apply "${TF_ARGS[@]}"
popd >/dev/null

# ── 5. Optional: Deploy full production platform stack ───────────────────────
if [[ "$WITH_PLATFORM" == "true" ]]; then
  echo "==> Installing platform Helm repositories..."
  helm repo add headlamp https://kubernetes-sigs.github.io/headlamp/ >/dev/null 2>&1 || true
  helm repo add openbao https://openbao.github.io/openbao-helm >/dev/null 2>&1 || true
  helm repo add external-secrets https://charts.external-secrets.io >/dev/null 2>&1 || true
  helm repo add openobserve https://charts.openobserve.ai >/dev/null 2>&1 || true
  helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts >/dev/null 2>&1 || true
  helm repo update headlamp openbao external-secrets openobserve open-telemetry

  echo "==> Installing Headlamp..."
  helm upgrade --install headlamp headlamp/headlamp \
    --namespace headlamp --create-namespace \
    -f "${REPO_ROOT}/infra/k8s/platform/headlamp/values.yaml" --wait --timeout 300s

  echo "==> Installing Inspektor Gadget..."
  helm upgrade --install gadget oci://ghcr.io/inspektor-gadget/inspektor-gadget/charts/gadget \
    --version 0.58.1 --namespace gadget --create-namespace \
    -f "${REPO_ROOT}/infra/k8s/platform/gadget/values.yaml" --wait --timeout 360s

  echo "==> Installing OpenBao + External Secrets Operator..."
  helm upgrade --install openbao openbao/openbao \
    --version 0.30.8 --namespace openbao --create-namespace \
    -f "${REPO_ROOT}/infra/k8s/platform/openbao/values.yaml"

  helm upgrade --install external-secrets external-secrets/external-secrets \
    --version 2.15.0 --namespace external-secrets --create-namespace \
    -f "${REPO_ROOT}/infra/k8s/platform/eso/values.yaml" --wait --timeout 360s

  echo "==> Waiting for openbao-0 pod to start..."
  kubectl wait --namespace openbao --for=jsonpath='{.status.phase}'=Running pod/openbao-0 --timeout=240s

  INIT_FILE="${HOME}/.openbao-${CLUSTER_NAME}-init.json"
  IS_INIT=$(kubectl exec -n openbao openbao-0 -- bao status -format=json 2>/dev/null | awk -F: '/"initialized"/{gsub(/[ ,]/,"",$2); print $2}' || echo "false")
  if [[ "${IS_INIT}" != "true" ]]; then
    kubectl exec -n openbao openbao-0 -- bao operator init -key-shares=1 -key-threshold=1 -format=json > "${INIT_FILE}"
    chmod 600 "${INIT_FILE}"
  fi

  if [[ -f "${INIT_FILE}" ]]; then
    UNSEAL_KEY=$(awk '/"unseal_keys_b64":/{getline; gsub(/[", ]/, ""); print}' "${INIT_FILE}")
    ROOT_TOKEN=$(awk -F'"' '/"root_token":/{print $4}' "${INIT_FILE}")
    kubectl exec -n openbao openbao-0 -- bao operator unseal "${UNSEAL_KEY}" || true

    O2_EMAIL="admin@netflix-clone.local"
    O2_PASS="OpenObserveLocal#2026"
    O2_BASIC="Basic $(printf '%s:%s' "${O2_EMAIL}" "${O2_PASS}" | base64 -w0)"
    TMDB_LIVE=$(kubectl get secret tmdb-api-key -n netflix-clone -o jsonpath='{.data.TMDB_V3_API_KEY}' | base64 -d || echo "${TMDB_KEY}")
    DOCKERCFG_LIVE=$(kubectl get secret dockerhub-credentials -n netflix-clone -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d || echo '{"auths":{}}')

    kubectl exec -i -n openbao openbao-0 -- env BAO_TOKEN="${ROOT_TOKEN}" sh -s <<EOF
set -e
bao secrets enable -path=secret kv-v2 2>/dev/null || true
bao kv put secret/netflix-clone/tmdb TMDB_V3_API_KEY='${TMDB_LIVE}'
bao kv put secret/netflix-clone/dockerhub .dockerconfigjson='${DOCKERCFG_LIVE}'
bao kv put secret/observability/openobserve ZO_ROOT_USER_EMAIL='${O2_EMAIL}' ZO_ROOT_USER_PASSWORD='${O2_PASS}' OTLP_AUTH_HEADER='${O2_BASIC}'
bao auth enable kubernetes 2>/dev/null || true
bao write auth/kubernetes/config kubernetes_host="https://kubernetes.default.svc"
bao policy write eso-netflix-clone - <<'POLICY'
path "secret/data/netflix-clone/*" { capabilities = ["read"] }
path "secret/metadata/netflix-clone/*" { capabilities = ["read", "list"] }
POLICY
bao policy write eso-observability - <<'POLICY'
path "secret/data/observability/*" { capabilities = ["read"] }
path "secret/metadata/observability/*" { capabilities = ["read", "list"] }
POLICY
bao write auth/kubernetes/role/eso-netflix-clone \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  policies=eso-netflix-clone,eso-observability \
  ttl=1h
EOF
  fi

  kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
  kubectl apply -f "${REPO_ROOT}/infra/k8s/platform/eso/cluster-secret-store.yaml"
  kubectl apply -f "${REPO_ROOT}/infra/k8s/platform/eso/external-secrets-netflix-clone.yaml"
  kubectl apply -f "${REPO_ROOT}/infra/k8s/platform/observability/openobserve-external-secret.yaml"

  echo "==> Installing OpenObserve + OpenTelemetry Collector..."
  helm upgrade --install openobserve openobserve/openobserve-standalone \
    --version 1.1.10 --namespace observability \
    -f "${REPO_ROOT}/infra/k8s/platform/observability/openobserve-values.yaml" --wait --timeout 360s

  helm upgrade --install otel-collector open-telemetry/opentelemetry-collector \
    --version 0.184.1 --namespace observability \
    -f "${REPO_ROOT}/infra/k8s/platform/observability/otel-collector-values.yaml" --wait --timeout 360s
fi

echo ""
echo "==> Bootstrap complete!"
echo "    Add to /etc/hosts if not already present: 127.0.0.1 netflix-clone.local"
echo "    App URL:          http://netflix-clone.local:8080/"
if [[ "$WITH_PLATFORM" == "true" ]]; then
  echo "    Headlamp UI:      http://headlamp.localhost:8080/"
  echo "    OpenBao UI:       http://openbao.localhost:8080/"
  echo "    OpenObserve UI:   http://openobserve.localhost:8080/"
fi

