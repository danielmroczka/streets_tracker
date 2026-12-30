# RUNBOOK.md — Operations & Deployment Guide

## 0. One-Command Full-Stack Deployment (Docker / Podman Compose)

### Prerequisites (Clean Machine)
- **Git** (`git clone git@github.com:danielmroczka/streets_tracker.git && cd streets_tracker && git checkout dev`)
- **Docker + Docker Compose** (or **Podman + `docker-compose`**; on Linux with rootless Podman run once: `systemctl --user enable --now podman.socket && sudo loginctl enable-linger $USER`)
- **Free ports:** `3000` (frontend), `8080` (backend), `5432` (PostgreSQL), `8002` (Valhalla), `9090` (Prometheus), `3001` (Grafana)
- **Internet access** for the first build (base images, Gradle/Maven, Flutter packages)
- **Resources:** ~4–8 GB RAM and ~5–8 GB free disk space
- *No local Java, Gradle, Flutter, or PostgreSQL installation is required when deploying via Compose.*

Start PostgreSQL + PostGIS, backend (`gradle:jdk25-alpine` → `eclipse-temurin:25-jre-alpine`), frontend (Flutter Web behind `nginx:alpine` with gzip, caching, and same-origin `/api/v1` proxy), Valhalla, Prometheus, and Grafana:
```bash
docker compose up -d --build
```
> **Low-resource servers:** Prebuild and push images to GHCR from a faster machine using `./scripts/build_and_push_ghcr.sh`, then run `docker compose pull backend frontend && docker compose up -d postgres backend frontend`. See [docs/docker-ghcr-deploy.md](docs/docker-ghcr-deploy.md) for full instructions and Tailscale Serve HTTPS setup (required for browser GPS).
- **Frontend:** `http://localhost:3000`
- **Backend / Swagger UI:** `http://localhost:8080/swagger-ui.html`
- **Prometheus:** `http://localhost:9090` | **Grafana (optional profile):** `docker compose --profile monitoring up -d grafana` → `http://localhost:3001` (`admin` / `admin`)

## 1. Local Infrastructure (PostgreSQL + PostGIS only)
Start the database container:
```bash
docker compose up -d postgres
```

## 2. Backend (Spring Boot)
Build and run the backend JAR:
```bash
cd backend
./gradlew bootJar
java -jar build/libs/streets-tracker.jar
```
- **Java Version:** Local Gradle builds and tests target **Java 25**.
- **Database Migrations:** Flyway applies `V1..V18` automatically on startup (including `V16__performance_indexes.sql`, `V17__routing_connectors.sql`, and `V18__user_favorite_cities.sql`). After upgrading existing cities, run **Admin → Segments → Import connectors** (or `POST /api/v1/admin/cities/{cityId}/import-connectors`) so `complete_city` traverses real OSM connecting ways instead of skipping disconnected islands.
- **Runtime Configuration:** Persisted in `backend/data/runtime_config.json`; edits via Admin Panel apply immediately without restart.
- **Overpass Mirror Health:** Persisted in `backend/data/overpass_mirror_stats.json`.
- **Route Learning Weights:** Stored atomically in `backend/data/route_learning.json` (with `.bak` fallback) and mirrored to PostgreSQL table `route_learning_profiles` (`V10`).
- **City Discovery Failures:** Tracked in `city_discovery_cells` with exponential backoff (`2-64 min`); inspect and retry via Admin Panel (`/api/v1/admin/jobs/discovery/errors`).
- **Batch Upload Folder:** Drop `.gpx`, `.tcx`, `.gz`, or `.zip` files into `backend/batch/upload/` (or drag & drop in the browser `Activities` tab).

## 3. Frontend (Flutter Web / PWA & Android APK)
Run Flutter Web for local/LAN usage (injecting dynamic `BUILD_TIME` automatically):
```bash
cd mobile
dart run tool/run_web.dart
# or build a static release bundle:
flutter build web --release --dart-define=API_URL=http://<SERVER_IP>:8080/api/v1
```
Build & publish the slimmed self-hosted Android APK (`arm64`, obfuscated, surfaced in `Admin -> Release Notes`):
```bash
./scripts/build_android_apk.sh 0.9.1 10 http://<SERVER_IP>:8080/api/v1
```
The script copies `app-release.apk` to `backend/data/releases/streets-tracker-latest.apk`, making it downloadable from `/api/v1/app/android/latest.apk`.

## 4. Verification & Git Pre-Commit Hook
- Backend tests: `cd backend && ./gradlew test`
- Flutter analysis & tests: `cd mobile && flutter analyze --no-fatal-infos && flutter test`
- **Chrome Remote Debugging:** Open `chrome://inspect/#remote-debugging` in Chrome to inspect and debug running Flutter Web / Android WebView sessions.
- Enable the shared pre-commit hook (blocks commits with backend/mobile build errors, failing tests, or untracked source files):
  ```bash
  git config core.hooksPath .githooks
  ```
