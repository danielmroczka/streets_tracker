#!/usr/bin/env bash
set -euo pipefail

GHCR_USER="${GHCR_USER:-danielmroczka}"
TAG="${TAG:-latest}"
PLATFORM="${PLATFORM:-linux/amd64}"
API_URL="${API_URL:-/api/v1}"
REGISTRY="ghcr.io"

BACKEND_IMAGE="${REGISTRY}/${GHCR_USER}/streets-tracker-backend:${TAG}"
FRONTEND_IMAGE="${REGISTRY}/${GHCR_USER}/streets-tracker-frontend:${TAG}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

echo "==> Target platform : ${PLATFORM}"
echo "==> Backend image   : ${BACKEND_IMAGE}"
echo "==> Frontend image  : ${FRONTEND_IMAGE}"
echo "==> Frontend API_URL: ${API_URL}"

if [[ -n "${GHCR_TOKEN:-}" ]]; then
  echo "==> Logging in to ${REGISTRY} as ${GHCR_USER}..."
  echo "${GHCR_TOKEN}" | docker login "${REGISTRY}" -u "${GHCR_USER}" --password-stdin
else
  echo "==> GHCR_TOKEN not set; using existing docker login session."
fi

echo "==> Building and pushing backend..."
docker build \
  --platform "${PLATFORM}" \
  -t "${BACKEND_IMAGE}" \
  ./backend
docker push "${BACKEND_IMAGE}"

echo "==> Building and pushing frontend..."
docker build \
  --platform "${PLATFORM}" \
  --build-arg "API_URL=${API_URL}" \
  -t "${FRONTEND_IMAGE}" \
  ./mobile
docker push "${FRONTEND_IMAGE}"

echo ""
echo "==> Done! On the remote server run:"
echo "    docker compose pull backend frontend && docker compose up -d postgres backend frontend"
