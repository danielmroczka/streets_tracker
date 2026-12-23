#!/usr/bin/env bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $0 <geofabrik_pbf_url>"
  echo "Example: $0 https://download.geofabrik.de/europe/czech-republic-latest.osm.pbf"
  exit 1
fi

NEW_URL="$1"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
DEFAULT_POLAND="https://download.geofabrik.de/europe/poland-latest.osm.pbf"

touch "${ENV_FILE}"
CURRENT_URLS="$(grep -E '^VALHALLA_TILE_URLS=' "${ENV_FILE}" | cut -d'=' -f2- || true)"
if [ -z "${CURRENT_URLS}" ]; then
  CURRENT_URLS="${DEFAULT_POLAND}"
fi

if echo " ${CURRENT_URLS} " | grep -q " ${NEW_URL} "; then
  UPDATED_URLS="${CURRENT_URLS}"
  echo "URL already present in VALHALLA_TILE_URLS."
else
  UPDATED_URLS="${CURRENT_URLS} ${NEW_URL}"
  if grep -q '^VALHALLA_TILE_URLS=' "${ENV_FILE}"; then
    sed -i "s|^VALHALLA_TILE_URLS=.*|VALHALLA_TILE_URLS=${UPDATED_URLS}|" "${ENV_FILE}"
  else
    echo "VALHALLA_TILE_URLS=${UPDATED_URLS}" >> "${ENV_FILE}"
  fi
  echo "Updated VALHALLA_TILE_URLS in ${ENV_FILE}"
fi

cd "${ROOT_DIR}"
docker compose stop valhalla || true
docker compose rm -f valhalla || true

VOL_NAME="$(docker volume ls -q | grep valhalla_tiles || true)"
if [ -n "${VOL_NAME}" ]; then
  echo "Removing old Valhalla tiles volume: ${VOL_NAME}"
  docker volume rm "${VOL_NAME}"
fi

docker compose up -d valhalla
echo "Tailing Valhalla logs (Ctrl+C to exit once tiles are loaded)..."
docker logs -f streets_tracker_valhalla
