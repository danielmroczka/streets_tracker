# RUNBOOK.md — Operations & Deployment Guide

## 0. One-Command Full-Stack Deployment (Docker / Podman Compose)
Start PostgreSQL + PostGIS, backend (`gradle:jdk21-alpine` → `eclipse-temurin:21-jre-alpine`), frontend (Flutter Web behind `nginx:alpine` with same-origin `/api/v1` proxy), Valhalla, Prometheus, and Grafana:
```bash
docker compose up -d --build
```
- **Frontend:** `http://localhost:3000`
- **Backend / Swagger UI:** `http://localhost:8080/swagger-ui.html`
- **Prometheus:** `http://localhost:9090` | **Grafana:** `http://localhost:3001` (`admin` / `admin`)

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
java -jar build/libs/streets-tracker-0.1.2-SNAPSHOT.jar
```
- **Runtime Configuration:** Persisted in `backend/data/runtime_config.json`; edits via Admin Panel apply immediately without restart.
- **Overpass Mirror Health:** Persisted in `backend/data/overpass_mirror_stats.json`.
- **Route Learning Weights:** Stored atomically in `backend/data/route_learning.json` (with `.bak` fallback) and mirrored to PostgreSQL table `route_learning_profiles` (`V10`).
- **City Discovery Failures:** Tracked in `city_discovery_cells` with exponential backoff (`2-64 min`); inspect and retry via Admin Panel (`/api/v1/admin/jobs/discovery/errors`).
- **Batch Upload Folder:** Drop `.gpx`, `.tcx`, `.gz`, or `.zip` files into `backend/batch/upload/` (or drag & drop in the browser `Activities` tab).

## 3. Frontend (Flutter Web / PWA & Android APK)
Run Flutter Web for local/LAN usage:
```bash
cd mobile
flutter build web --release --dart-define=API_URL=http://<SERVER_IP>:8080/api/v1
```
Build & publish the self-hosted Android APK (also surfaced in `Admin -> Release Notes`):
```bash
./scripts/build_android_apk.sh 0.6.0 6 http://<SERVER_IP>:8080/api/v1
```
The script copies `app-release.apk` to `backend/data/releases/streets-tracker-latest.apk`, making it downloadable from `/api/v1/app/android/latest.apk`.

## 4. Verification & Git Pre-Commit Hook
- Backend tests: `cd backend && ./gradlew test`
- Flutter analysis & tests: `cd mobile && flutter analyze --no-fatal-infos && flutter test`
- Enable the shared pre-commit hook (blocks commits with backend/mobile build errors, failing tests, or untracked source files):
  ```bash
  git config core.hooksPath .githooks
  ```
