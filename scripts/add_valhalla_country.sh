#!/usr/bin/env bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $0 <geofabrik_pbf_url> [--update]"
  echo "Example: $0 https://download.geofabrik.de/europe/czech-republic-latest.osm.pbf"
  exit 1
fi

NEW_URL="$1"
FORCE_UPDATE=false
if [ "${2:-}" = "--update" ]; then
  FORCE_UPDATE=true
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
PBF_DIR="${ROOT_DIR}/backend/data/pbf"
PBF_FILE="${PBF_DIR}/$(basename "${NEW_URL}")"
DEFAULT_POLAND="https://download.geofabrik.de/europe/poland-latest.osm.pbf"

mkdir -p "${PBF_DIR}"

if [ -f "${PBF_FILE}" ]; then
  echo "Found local PBF: ${PBF_FILE}"
  if [ "${FORCE_UPDATE}" = true ]; then
    echo "Downloading updated PBF (--update)..."
    curl -fL -o "${PBF_FILE}.tmp" "${NEW_URL}" && mv "${PBF_FILE}.tmp" "${PBF_FILE}"
  elif [ -t 0 ]; then
    REMOTE_MOD="$(curl -fsI "${NEW_URL}" | tr -d '\r' | awk -F': ' 'tolower($1)=="last-modified"{print $2; exit}' || true)"
    if [ -n "${REMOTE_MOD}" ]; then
      REMOTE_TS="$(date -d "${REMOTE_MOD}" +%s 2>/dev/null || echo 0)"
      LOCAL_TS="$(stat -c %Y "${PBF_FILE}" 2>/dev/null || echo 0)"
      if [ "${REMOTE_TS}" -gt "${LOCAL_TS}" ]; then
        read -r -p "Newer PBF available (${REMOTE_MOD}). Download update? [y/N]: " ANSWER
        if [[ "${ANSWER}" =~ ^[Yy]$ ]]; then
          curl -fL -o "${PBF_FILE}.tmp" "${NEW_URL}" && mv "${PBF_FILE}.tmp" "${PBF_FILE}"
        else
          echo "Reusing local PBF file."
        fi
      else
        echo "Local PBF is up to date."
      fi
    fi
  else
    echo "Non-interactive mode: reusing local PBF file."
  fi
fi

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
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-streets_tracker}"
docker compose stop valhalla || true
docker compose rm -f valhalla || true
# Also remove any orphaned container created under a different compose project name
docker rm -f streets_tracker_valhalla >/dev/null 2>&1 || true

docker volume ls -q | grep valhalla_tiles | while read -r vol; do
  if [ -n "${vol}" ]; then
    echo "Removing old Valhalla tiles volume: ${vol}"
    docker volume rm "${vol}" || true
  fi
done

# Create the volume and seed it with matching local PBF files to avoid re-downloading from Geofabrik
docker compose create valhalla
VOL_NAME="$(docker volume ls -q | grep valhalla_tiles | head -n 1 || true)"
if [ -n "${VOL_NAME}" ]; then
  SEED_FILES=""
  for u in ${UPDATED_URLS}; do
    fname="$(basename "${u}")"
    if [ -f "${PBF_DIR}/${fname}" ]; then
      SEED_FILES="${SEED_FILES} ${fname}"
    fi
  done
  if [ -n "${SEED_FILES}" ]; then
    echo "Seeding ${VOL_NAME} with local PBF files:${SEED_FILES}"
    SEED_SRC="${HOST_PBF_DIR:-${PBF_DIR}}"
    if [ "${SEED_SRC}" = "/workspace/backend/data/pbf" ]; then
      echo "WARN: Running inside container without HOST_PBF_DIR; skipping local PBF seed (Valhalla will download from URLs)."
    else
      docker run --rm -v "${VOL_NAME}:/custom_files" -v "${SEED_SRC}:/local_pbf:ro" alpine sh -c \
        "for f in ${SEED_FILES}; do cp -n \"/local_pbf/\$f\" \"/custom_files/\$f\" 2>/dev/null || cp \"/local_pbf/\$f\" \"/custom_files/\$f\"; done" \
        || echo "WARN: Local PBF seed failed; Valhalla will download from URLs."
    fi
  fi
fi

docker compose up -d valhalla
if [ -t 1 ]; then
  echo "Tailing Valhalla logs (Ctrl+C to exit once tiles are loaded)..."
  docker logs -f streets_tracker_valhalla
else
  echo "Valhalla container started in background (non-interactive mode)."
fi
