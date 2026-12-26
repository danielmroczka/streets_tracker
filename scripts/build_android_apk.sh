#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_VERSION="${1:-0.9.1}"
BUILD_NUMBER="${2:-10}"
API_URL="${3:-http://localhost:8080/api/v1}"
BUILD_TIME="$(date '+%Y-%m-%d %H:%M')"

cd "$ROOT_DIR/mobile"
flutter build apk --release \
  --target-platform android-arm64 \
  --obfuscate \
  --split-debug-info=build/debug-info \
  --dart-define="APP_VERSION=$APP_VERSION" \
  --dart-define="BUILD_NUMBER=$BUILD_NUMBER" \
  --dart-define="BUILD_TIME=$BUILD_TIME" \
  --dart-define="API_URL=$API_URL"

mkdir -p "$ROOT_DIR/backend/data/releases"
cp "$ROOT_DIR/mobile/build/app/outputs/flutter-apk/app-release.apk" \
   "$ROOT_DIR/backend/data/releases/streets-tracker-latest.apk"

echo "Built and published APK to $ROOT_DIR/backend/data/releases/streets-tracker-latest.apk"
