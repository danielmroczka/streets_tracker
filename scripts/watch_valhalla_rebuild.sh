#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REQ_FILE="$REPO_DIR/backend/data/pbf/valhalla_rebuild_request.json"
LOG_FILE="$REPO_DIR/backend/data/pbf/valhalla_rebuild.log"

if [[ ! -f "$REQ_FILE" ]]; then
  exit 0
fi

# Extract URL from JSON payload without requiring jq
URL="$(sed -n 's/.*"url":"\([^"]*\)".*/\1/p' "$REQ_FILE" | head -n 1)"
if [[ -z "$URL" ]]; then
  echo "[$(date -Is)] ERROR: Missing url in $REQ_FILE" >> "$LOG_FILE"
  rm -f "$REQ_FILE"
  exit 1
fi

echo "[$(date -Is)] Starting Valhalla rebuild for: $URL" >> "$LOG_FILE"
rm -f "$REQ_FILE"
chmod +x "$REPO_DIR/scripts/add_valhalla_country.sh"
"$REPO_DIR/scripts/add_valhalla_country.sh" "$URL" >> "$LOG_FILE" 2>&1
echo "[$(date -Is)] Finished Valhalla rebuild for: $URL" >> "$LOG_FILE"
