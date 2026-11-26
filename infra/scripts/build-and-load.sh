#!/usr/bin/env bash
# build-and-load.sh
# Builds the Netflix Clone Docker image and pushes it to DockerHub.
#
# The TMDB API key is NO LONGER a build argument — it is injected at runtime
# via a Kubernetes Secret. See infra/k8s/base/secret.yaml for instructions.
#
# Usage:
#   ./infra/scripts/build-and-load.sh \
#     --dockerhub-username <username> \
#     --dockerhub-password <token> \
#     [--cluster-name <kind_cluster>]
#
# Flags:
#   --dockerhub-username  DockerHub username (required)
#   --dockerhub-password  DockerHub access token or password (required)
#   --cluster-name        Unused; kept for backwards compatibility
#
# Requirements: 2.1, 2.5

set -euo pipefail

# ── Defaults ────────────────────────────────────────────────────────────────
DOCKERHUB_USERNAME=""
DOCKERHUB_PASSWORD=""
CLUSTER_NAME="kind"
DOCKERFILE_CONTEXT="Application-Code"

# ── Argument parsing ─────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dockerhub-username)
      DOCKERHUB_USERNAME="${2:-}"
      shift 2
      ;;
    --dockerhub-password)
      DOCKERHUB_PASSWORD="${2:-}"
      shift 2
      ;;
    --cluster-name)
      CLUSTER_NAME="${2:-}"
      shift 2
      ;;
    --help|-h)
      sed -n '2,20p' "$0" | sed 's/^# \?//'
      exit 0
      ;;
    *)
      echo "Unknown flag: $1" >&2
      echo "Run with --help for usage." >&2
      exit 1
      ;;
  esac
done

# ── Validate credentials ─────────────────────────────────────────────────────
if [[ -z "${DOCKERHUB_USERNAME}" ]]; then
  echo "Error: --dockerhub-username is required." >&2
  echo "Run with --help for usage." >&2
  exit 1
fi

if [[ -z "${DOCKERHUB_PASSWORD}" ]]; then
  echo "Error: --dockerhub-password is required." >&2
  echo "Run with --help for usage." >&2
  exit 1
fi

# ── Validate dependencies ────────────────────────────────────────────────────
if ! command -v docker &>/dev/null; then
  echo "Error: 'docker' is not installed or not in PATH." >&2
  exit 1
fi

if [[ ! -f "${DOCKERFILE_CONTEXT}/Dockerfile" ]]; then
  echo "Error: Dockerfile not found at ${DOCKERFILE_CONTEXT}/Dockerfile" >&2
  echo "Run this script from the repository root." >&2
  exit 1
fi

# ── Derive image tags ────────────────────────────────────────────────────────
GIT_SHA="$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")"
IMAGE_BASE="${DOCKERHUB_USERNAME}/netflix-clone"
IMAGE_LATEST="${IMAGE_BASE}:latest"
IMAGE_SHA="${IMAGE_BASE}:${GIT_SHA}"

# ── Build ────────────────────────────────────────────────────────────────────
echo "==> Building image: ${IMAGE_LATEST}"
echo "    (TMDB API key injected at runtime via Kubernetes Secret — not needed here)"

docker build \
  -t "${IMAGE_LATEST}" \
  -t "${IMAGE_SHA}" \
  "${DOCKERFILE_CONTEXT}"

# ── Login ────────────────────────────────────────────────────────────────────
echo "==> Logging in to DockerHub as ${DOCKERHUB_USERNAME}"

echo "${DOCKERHUB_PASSWORD}" | docker login \
  --username "${DOCKERHUB_USERNAME}" \
  --password-stdin

# ── Push ─────────────────────────────────────────────────────────────────────
echo "==> Pushing ${IMAGE_LATEST}"
docker push "${IMAGE_LATEST}"

echo "==> Pushing ${IMAGE_SHA}"
docker push "${IMAGE_SHA}"

echo ""
echo "==> Done. Pushed:"
echo "    ${IMAGE_LATEST}"
echo "    ${IMAGE_SHA}"
echo ""
echo "    Next: ensure the dockerhub-credentials imagePullSecret exists in the cluster:"
echo "    kubectl create secret docker-registry dockerhub-credentials \\"
echo "      --docker-username=${DOCKERHUB_USERNAME} \\"
echo "      --docker-password=<token> \\"
echo "      --docker-email=<email> \\"
echo "      -n netflix-clone"
