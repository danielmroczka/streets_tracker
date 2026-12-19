#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOBILE_DIR="$ROOT_DIR/mobile"
BACKEND_DIR="$ROOT_DIR/backend"
STATIC_DIR="$BACKEND_DIR/src/main/resources/static"

echo "1. Building Flutter Web (release) with API_URL=/api/v1..."
cd "$MOBILE_DIR"
BUILD_TIME="$(date '+%Y-%m-%d %H:%M')"
flutter build web --release --dart-define=API_URL=/api/v1 --dart-define=BUILD_TIME="$BUILD_TIME"

echo "2. Copying web build into backend static resources..."
rm -rf "$STATIC_DIR"
mkdir -p "$STATIC_DIR"
cp -R "$MOBILE_DIR/build/web/." "$STATIC_DIR/"

echo "3. Building Spring Boot fat JAR..."
cd "$BACKEND_DIR"
if [ -x "./gradlew" ]; then
  ./gradlew bootJar
else
  gradle bootJar
fi

JAR_FILE="$(ls -t "$BACKEND_DIR/build/libs/"*.jar | grep -v -- '-plain\.jar$' | head -n 1)"
echo ""
echo "Done! Package ready:"
echo "  $JAR_FILE"
echo ""
echo "Run anywhere with:"
echo "  java -jar \"$JAR_FILE\""
