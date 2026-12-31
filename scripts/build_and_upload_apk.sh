#!/usr/bin/env bash
set -euo pipefail

# Build Flutter release APK locally and upload it to the Docker host so the
# backend immediately serves it at /api/v1/app/android/latest.apk.
#
# Usage:
#   ./scripts/build_and_upload_apk.sh
#   REMOTE_HOST=daniel@inspiron API_BASE_URL=https://example.com/api/v1 ./scripts/build_and_upload_apk.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

API_BASE_URL="${API_BASE_URL:-https://inspiron.tail48f56d.ts.net/api/v1}"
REMOTE_HOST="${REMOTE_HOST:-daniel@inspiron}"
REMOTE_DIR="${REMOTE_DIR:-~/workspace/streets_tracker/backend/data/releases}"
REMOTE_FILE="${REMOTE_DIR}/streets-tracker-latest.apk"
APK_PATH="${REPO_DIR}/mobile/build/app/outputs/flutter-apk/app-release.apk"

echo "==> Building release APK with API_BASE_URL=${API_BASE_URL}"
cd "${REPO_DIR}/mobile"
flutter build apk --release --dart-define="API_BASE_URL=${API_BASE_URL}"

if [[ ! -f "${APK_PATH}" ]]; then
  echo "ERROR: APK not found at ${APK_PATH}" >&2
  exit 1
fi

echo "==> Ensuring remote directory exists: ${REMOTE_HOST}:${REMOTE_DIR}"
ssh "${REMOTE_HOST}" "mkdir -p ${REMOTE_DIR}"

echo "==> Uploading APK to ${REMOTE_HOST}:${REMOTE_FILE}"
scp "${APK_PATH}" "${REMOTE_HOST}:${REMOTE_FILE}"

echo "==> Done! New APK is live at ${API_BASE_URL%/api/v1}/api/v1/app/android/latest.apk"
