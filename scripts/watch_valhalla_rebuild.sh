#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PBF_DIR="$REPO_DIR/backend/data/pbf"
REQ_FILE="$PBF_DIR/valhalla_rebuild_request.json"
QUEUE_FILE="$PBF_DIR/valhalla_rebuild_queue.jsonl"
STATUS_FILE="$PBF_DIR/valhalla_rebuild_status.json"
LOCK_FILE="$PBF_DIR/.valhalla_rebuild.lock"
LOG_FILE="$PBF_DIR/valhalla_rebuild.log"

mkdir -p "$PBF_DIR"

# Move single legacy request file into the FIFO queue if present
if [[ -f "$REQ_FILE" ]]; then
  cat "$REQ_FILE" >> "$QUEUE_FILE"
  echo "" >> "$QUEUE_FILE"
  rm -f "$REQ_FILE"
fi

# Ensure only one country rebuilds at a time
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  exit 0
fi

cleanup() {
  rm -f "${LOG_FILE}.tmp" "${QUEUE_FILE}.tmp" "$PBF_DIR/valhalla_build.log.tmp" "$PBF_DIR/valhalla_stop_request"
}
trap cleanup EXIT

# Keep watcher log bounded (last 500 lines) safely under flock
if [[ -f "$LOG_FILE" ]]; then
  tail -n 500 "$LOG_FILE" > "${LOG_FILE}.tmp" && mv "${LOG_FILE}.tmp" "$LOG_FILE"
fi

write_status() {
  local state="$1"
  local country="$2"
  local url="$3"
  local exit_code="$4"
  local queued="$5"
  local now
  now="$(date -Is)"
  cat > "$STATUS_FILE" <<EOF
{"state":"${state}","country":"${country}","url":"${url}","exitCode":${exit_code},"queuedCount":${queued},"updatedAt":"${now}"}
EOF
}

# Remove empty lines from queue
if [[ -f "$QUEUE_FILE" ]]; then
  sed -i '/^[[:space:]]*$/d' "$QUEUE_FILE"
fi

if [[ ! -s "$QUEUE_FILE" ]]; then
  if [[ -f "$STATUS_FILE" ]] && grep -qE '"state":"IN_PROGRESS"' "$STATUS_FILE"; then
    HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' streets_tracker_valhalla 2>/dev/null || echo 'missing')"
    if [[ "$HEALTH" == "healthy" ]]; then
      write_status "IDLE" "" "" 0 0
    fi
  fi
  exit 0
fi

# Pop first line from FIFO queue
LINE="$(head -n 1 "$QUEUE_FILE")"
tail -n +2 "$QUEUE_FILE" > "${QUEUE_FILE}.tmp" && mv "${QUEUE_FILE}.tmp" "$QUEUE_FILE"
REMAINING="$(wc -l < "$QUEUE_FILE" | tr -d ' ')"

COUNTRY="$(echo "$LINE" | sed -n 's/.*"country":"\([^"]*\)".*/\1/p' | head -n 1)"
URL="$(echo "$LINE" | sed -n 's/.*"url":"\([^"]*\)".*/\1/p' | head -n 1)"

if [[ -z "$URL" ]]; then
  echo "[$(date -Is)] ERROR: Missing url in queue entry: $LINE" >> "$LOG_FILE"
  write_status "FAILED" "${COUNTRY:-unknown}" "" 1 "$REMAINING"
  exit 1
fi

write_status "IN_PROGRESS" "${COUNTRY:-unknown}" "$URL" 0 "$REMAINING"
echo "[$(date -Is)] Starting Valhalla rebuild for ${COUNTRY:-unknown}: $URL (queued: $REMAINING)" >> "$LOG_FILE"

chmod +x "$REPO_DIR/scripts/add_valhalla_country.sh"
if "$REPO_DIR/scripts/add_valhalla_country.sh" "$URL" >> "$LOG_FILE" 2>&1; then
  STOP_FILE="$PBF_DIR/valhalla_stop_request"
  echo "[$(date -Is)] Waiting for streets_tracker_valhalla to finish building tiles and become healthy..." >> "$LOG_FILE"
  while true; do
    if [[ -f "$STOP_FILE" ]]; then
      rm -f "$STOP_FILE"
      docker stop streets_tracker_valhalla >/dev/null 2>&1 || true
      echo "[$(date -Is)] Valhalla rebuild stopped by user request" >> "$LOG_FILE"
      write_status "IDLE" "${COUNTRY:-unknown}" "$URL" 0 "$REMAINING"
      exit 0
    fi
    HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' streets_tracker_valhalla 2>/dev/null || echo 'missing')"
    if [[ "$HEALTH" == "healthy" ]]; then
      echo "[$(date -Is)] Completed Valhalla rebuild for ${COUNTRY:-unknown} (container healthy)" >> "$LOG_FILE"
      write_status "COMPLETED" "${COUNTRY:-unknown}" "$URL" 0 "$REMAINING"
      break
    elif [[ "$HEALTH" == "exited" || "$HEALTH" == "dead" || "$HEALTH" == "missing" ]]; then
      echo "[$(date -Is)] FAILED Valhalla rebuild for ${COUNTRY:-unknown} (container state=$HEALTH)" >> "$LOG_FILE"
      write_status "FAILED" "${COUNTRY:-unknown}" "$URL" 1 "$REMAINING"
      exit 1
    fi
    docker logs --tail 60 streets_tracker_valhalla > "$PBF_DIR/valhalla_build.log.tmp" 2>&1 || true
    if [[ -s "$PBF_DIR/valhalla_build.log.tmp" ]]; then
      mv "$PBF_DIR/valhalla_build.log.tmp" "$PBF_DIR/valhalla_build.log"
    fi
    sleep 10
  done
else
  RC=$?
  echo "[$(date -Is)] FAILED Valhalla rebuild for ${COUNTRY:-unknown} (exit=$RC)" >> "$LOG_FILE"
  write_status "FAILED" "${COUNTRY:-unknown}" "$URL" "$RC" "$REMAINING"
  exit "$RC"
fi
