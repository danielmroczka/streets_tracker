#!/usr/bin/env bash
set -euo pipefail

# Build routing tiles for a single country into backend/data/valhalla_tiles/<slug>.tar
# without affecting any other country (no cross-border continuity required).
#
# Usage:
#   ./scripts/build_valhalla_single.sh austria https://download.geofabrik.de/europe/austria-latest.osm.pbf

SLUG="${1:-}"
URL="${2:-}"

if [[ -z "$SLUG" || -z "$URL" ]]; then
  echo "Usage: $0 <country-slug> <geofabrik-pbf-url>" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PBF_DIR="${REPO_DIR}/backend/data/pbf"
OUT_DIR="${REPO_DIR}/backend/data/valhalla_tiles/${SLUG}"
PBF_FILE="$(basename "$URL")"

mkdir -p "$OUT_DIR"

if [[ -f "${PBF_DIR}/${PBF_FILE}" && ! -f "${OUT_DIR}/${PBF_FILE}" ]]; then
  echo "==> Reusing local PBF: ${PBF_DIR}/${PBF_FILE}"
  ln -sf "${PBF_DIR}/${PBF_FILE}" "${OUT_DIR}/${PBF_FILE}" 2>/dev/null || cp "${PBF_DIR}/${PBF_FILE}" "${OUT_DIR}/${PBF_FILE}"
fi

echo "==> Building isolated Valhalla tiles for '${SLUG}'..."
docker run --rm \
  -v "${OUT_DIR}:/custom_files" \
  -e "tile_urls=${URL}" \
  -e "build_elevation=False" \
  -e "build_admins=False" \
  -e "build_time_zones=False" \
  -e "serve_tiles=False" \
  ghcr.io/gis-ops/docker-valhalla/valhalla:latest

if [[ -f "${OUT_DIR}/valhalla_tiles.tar" ]]; then
  echo "==> Done! Tiles saved at ${OUT_DIR}/valhalla_tiles.tar"
else
  echo "ERROR: valhalla_tiles.tar was not produced in ${OUT_DIR}" >&2
  exit 1
fi
