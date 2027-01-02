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
  local started_at="${6:-}"
  local now
  now="$(date -Is)"
  local active_urls_json
  active_urls_json="$(read_active_urls_json)"
  if [[ -z "$started_at" ]]; then
    started_at="$now"
  fi
  cat > "${STATUS_FILE}.tmp" <<EOF
{"state":"${state}","country":"${country}","url":"${url}","exitCode":${exit_code},"queuedCount":${queued},"startedAt":"${started_at}","updatedAt":"${now}","activeUrls":${active_urls_json}}
EOF
  mv "${STATUS_FILE}.tmp" "$STATUS_FILE"
}

read_active_urls_json() {
  local raw
  raw="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' streets_tracker_valhalla 2>/dev/null | awk -F= '$1=="tile_urls"{sub(/^tile_urls=/,""); print; exit}' || true)"
  if [[ -z "$raw" ]]; then
    echo "[]"
    return
  fi
  printf '%s' "$raw" | tr ' ' '\n' | awk 'NF' | jq -R . | jq -s . 2>/dev/null || echo "[]"
}

capture_valhalla_logs() {
  docker logs --tail 80 streets_tracker_valhalla 2>&1 | awk '
    {
      gsub(/\r/, "\n");
      n = split($0, parts, "\n");
      last = "";
      for (i = n; i >= 1; i--) {
        if (parts[i] != "") { last = parts[i]; break; }
      }
      if (last != "") print last;
    }
  ' > "$PBF_DIR/valhalla_build.log.tmp" 2>/dev/null || true
  if [[ -s "$PBF_DIR/valhalla_build.log.tmp" ]]; then
    tail -n 80 "$PBF_DIR/valhalla_build.log.tmp" > "$PBF_DIR/valhalla_build.log.tmp2" && mv "$PBF_DIR/valhalla_build.log.tmp2" "$PBF_DIR/valhalla_build.log"
  fi
  rm -f "$PBF_DIR/valhalla_build.log.tmp"
}

# Remove empty lines from queue
if [[ -f "$QUEUE_FILE" ]]; then
  sed -i '/^[[:space:]]*$/d' "$QUEUE_FILE"
fi

if [[ ! -s "$QUEUE_FILE" ]]; then
  HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' streets_tracker_valhalla 2>/dev/null || echo 'missing')"
  CUR_STATE=""
  CUR_STARTED=""
  CUR_COUNTRY=""
  CUR_URL=""
  if [[ -f "$STATUS_FILE" ]]; then
    CUR_STATE="$(jq -r '.state // ""' "$STATUS_FILE" 2>/dev/null || echo "")"
    CUR_STARTED="$(jq -r '.startedAt // .updatedAt // ""' "$STATUS_FILE" 2>/dev/null || echo "")"
    CUR_COUNTRY="$(jq -r '.country // ""' "$STATUS_FILE" 2>/dev/null || echo "")"
    CUR_URL="$(jq -r '.url // ""' "$STATUS_FILE" 2>/dev/null || echo "")"
  fi
  if [[ "$HEALTH" == "healthy" ]]; then
    if [[ "$CUR_STATE" == "IN_PROGRESS" || "$CUR_STATE" == "FAILED" ]]; then
      write_status "COMPLETED" "${CUR_COUNTRY}" "${CUR_URL}" 0 0 "${CUR_STARTED}"
    fi
  elif [[ "$HEALTH" == "starting" || "$HEALTH" == "unhealthy" ]]; then
    capture_valhalla_logs
    if [[ -f "$PBF_DIR/valhalla_build.log" ]] && grep -qiE "couldn't find usable tiles" "$PBF_DIR/valhalla_build.log"; then
      if [[ "$CUR_STATE" != "FAILED" ]]; then
        write_status "FAILED" "${CUR_COUNTRY:-Valhalla}" "${CUR_URL}" 1 0 "${CUR_STARTED}"
      fi
    elif [[ -f "$PBF_DIR/valhalla_build.log" ]] && grep -qiE "Downloading |Running build tiles|valhalla_build_tiles|Parsing ways|Parsing nodes|Enhancing local graph|HierarchyBuilder" "$PBF_DIR/valhalla_build.log"; then
      if [[ "$CUR_STATE" != "IN_PROGRESS" ]]; then
        C_STARTED="$(docker inspect --format '{{.State.StartedAt}}' streets_tracker_valhalla 2>/dev/null || date -Is)"
        write_status "IN_PROGRESS" "${CUR_COUNTRY:-Manual / multi-country build}" "${CUR_URL}" 0 0 "${C_STARTED}"
      fi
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

BUILD_STARTED_AT="$(date -Is)"
write_status "IN_PROGRESS" "${COUNTRY:-unknown}" "$URL" 0 "$REMAINING" "$BUILD_STARTED_AT"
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
      write_status "IDLE" "${COUNTRY:-unknown}" "$URL" 0 "$REMAINING" "$BUILD_STARTED_AT"
      exit 0
    fi
    HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' streets_tracker_valhalla 2>/dev/null || echo 'missing')"
    if [[ "$HEALTH" == "healthy" ]]; then
      echo "[$(date -Is)] Completed Valhalla rebuild for ${COUNTRY:-unknown} (container healthy)" >> "$LOG_FILE"
      write_status "COMPLETED" "${COUNTRY:-unknown}" "$URL" 0 "$REMAINING" "$BUILD_STARTED_AT"
      DATES_FILE="$PBF_DIR/valhalla_rebuilt_dates.json"
      NOW_DONE="$(date -Is)"
      if [[ -f "$DATES_FILE" ]]; then
        jq --arg c "${COUNTRY:-unknown}" --arg t "$NOW_DONE" '.[$c] = $t' "$DATES_FILE" > "${DATES_FILE}.tmp" && mv "${DATES_FILE}.tmp" "$DATES_FILE" || true
      else
        jq -n --arg c "${COUNTRY:-unknown}" --arg t "$NOW_DONE" '{($c): $t}' > "${DATES_FILE}.tmp" && mv "${DATES_FILE}.tmp" "$DATES_FILE" || true
      fi
      break
    elif [[ "$HEALTH" == "exited" || "$HEALTH" == "dead" || "$HEALTH" == "missing" ]]; then
      echo "[$(date -Is)] FAILED Valhalla rebuild for ${COUNTRY:-unknown} (container state=$HEALTH)" >> "$LOG_FILE"
      write_status "FAILED" "${COUNTRY:-unknown}" "$URL" 1 "$REMAINING" "$BUILD_STARTED_AT"
      exit 1
    fi
    capture_valhalla_logs
    sleep 10
  done
else
  RC=$?
  echo "[$(date -Is)] FAILED Valhalla rebuild for ${COUNTRY:-unknown} (exit=$RC)" >> "$LOG_FILE"
  write_status "FAILED" "${COUNTRY:-unknown}" "$URL" "$RC" "$REMAINING" "$BUILD_STARTED_AT"
  exit "$RC"
fi
