# Streets Tracker (`v0.9.3`)

A local-first application for tracking walked streets across multiple cities using GPX / TCX / FIT activity data, featuring a Kotlin/Spring Boot backend and a Dart/Flutter mobile & web app.

## Overview

Streets Tracker ingests thousands of activity files (`.gpx`, `.tcx`, `.fit`, `.gz`, `.zip` — 5,000+ local activities, plus optional Strava OAuth2 sync), performs spatial map-matching against OpenStreetMap (OSM) street networks in PostGIS, and calculates exact street-level coverage—even when GPS tracks drift or do not align perfectly with road centerlines.

## Key Features

- **Activities:** Paginated activity feed with batched mini-map previews (`/activities/tracks/batch`), date filters, drag-and-drop multi-format upload, duplicate detection (`started_at ±2s`), Strava-style auto-naming for generic TCX/FIT imports, and deep links (`#/activities/<id>`).
- **Cities & City Map:** Multi-city coverage dashboard with search, country filter, pinned favorite cities, dual street/distance progress bars, `Completed` / `In progress` / `To do` toggles with distinct colors, `Almost ≥80%` filter & sorting, auto-fit city boundary (`Fit city`), inline **City Timeline** bar (`Play/Pause`), per-city coverage recalculation, and deep links (`#/cities/<id>`).
- **Street Check:** Live GPS or manual/map-picked lookup of the current street and nearby incomplete streets with green/red segment highlighting.
- **Routes (7 Optimization Modes + Learning Mode):** `Max completion` (`complete`), `Fill local area` (`local`), `Min repeat` (`no_repeat`), `Point to point` (`point_to_point`), `Complete N streets` (`complete_n`), `Complete radius` (`complete_radius` with optional `End`, 35 m border grace margin, and live circle outline), and `Complete city (Beta)` (`complete_city`) — with live SSE streaming, custom waypoints, walked roads overlay, `Dead-end return` distinction (excluded from `Repeat`), road-type breakdown chips, **Learning Mode** (`density:coverage` contextual weights, A/B evaluation, offline trainer, and 👍/👎 feedback), variant comparison, and mode-aware GPX export.
- **LifeMap:** Progressive chunked rendering (`ST_AsGeoJSON`) of all tracks plus a client-side **GPS Anomaly Detector** (`>= 20 km` consecutive-point jumps) with zoom-to-track and `Hide on map`.
- **Strava Sync (Web):** Single-user OAuth2 sync with `refresh_token`, auto-sync toggle, and adaptive polling.
- **Admin Panel:** 7 tabs (`Tasks & Logs`, `Geofabrik`, `Runtime Parameters`, `Release Notes`, `Batch Import`, `Segments`, `Users`), grouped maintenance actions, Overpass mirror health stats, Geofabrik PBF Manager with Valhalla status/logs, and self-hosted APK/PWA build & update checks (`v0.9.3` / build `12`).

## Tech Stack

- **Backend:** JVM (Kotlin `2.3.21` / **Java 25**, GraalVM-ready), Spring Boot `3.5.16`, Springdoc OpenAPI `2.10.2`, Gradle (Groovy DSL), JaCoCo test coverage
- **Database & Spatial Engine:** PostgreSQL + PostGIS (local, Flyway `V1..V18`, `ST_SimplifyPreserveTopology`, `ST_RemoveRepeatedPoints`, GiST indexing)
- **Map Data:** OpenStreetMap (OSM) extracts (Overpass API & Geofabrik `.osm.pbf`)
- **Mobile / Web App:** Dart + Flutter (`flutter_map`, `geolocator`, `http`, `file_picker`, `cupertino_icons 2.0.0`)
- **AI Collaboration:** Structured documentation (`AGENTS.md`, `SPEC.md`, `ARCHITECTURE.md`, `PLAN.md`, `HISTORY.md`, `LEARNING_DART.md`)

## Observability & Diagnostics

- **Request Correlation:** Every `/api/**` request receives/propagates `X-Request-Id` in headers and SLF4J `MDC`. Slow requests (`>= 1000 ms`) and `4xx`/`5xx` responses are logged clearly.
- **Rolling Log File:** `./data/logs/streets-tracker.log` (`20 MB` max size, `14` days history, `200 MB` cap).
- **Actuator & Metrics:** `/actuator/health` (includes `databaseStats`: activities, cities, street segments), `/actuator/metrics`, `/actuator/prometheus`, and liveness/readiness probes.
- **API Docs:** `/swagger-ui.html` (via Springdoc OpenAPI).

## Documentation Index

| File | Purpose |
| :--- | :--- |
| [AGENTS.md](AGENTS.md) | Instructions, conventions, and workflows for AI coding agents. |
| [SPEC.md](SPEC.md) | Product requirements, functional scope, and non-functional constraints. |
| [ARCHITECTURE.md](ARCHITECTURE.md) | System design, database schema strategy, map-matching, routing, and observability architecture. |
| [PLAN.md](PLAN.md) | Phased implementation roadmap, live audit findings (Phase 7), and routing stress-test benchmarks (Phase 8). |
| [HISTORY.md](HISTORY.md) | Chronological log of requirement changes and architectural decisions. |
| [LEARNING_DART.md](LEARNING_DART.md) | Dart & Flutter learning guide tailored to this project. |
| [CODING_GUIDELINES.md](CODING_GUIDELINES.md) | Kotlin and Dart/Flutter coding standards and best practices. |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Remote Linux backend deployment, local Flutter Web setup, and test commands. |
| [RUNBOOK.md](RUNBOOK.md) | Local/server operations guide (Docker, bootJar, Flutter Web/PWA, Android APK). |
| [Docker GHCR & HTTPS](docs/docker-ghcr-deploy.md) | Build & push images to GHCR, pull on low-resource servers, and enable HTTPS/GPS via Tailscale Serve. |
| [Route Modes](docs/ROUTE_MODES.md) | Detailed reference for the 7 route optimization modes and Learning Mode. |
| [MCP Server](docs/MCP.md) | Model Context Protocol integration for AI assistants. |
| [GraalVM Native](docs/GRAALVM_NATIVE.md) | Notes and build instructions for GraalVM Native Image (`Dockerfile.native`). |
| [Valhalla Countries](docs/VALHALLA_COUNTRIES.md) | Configuring and rebuilding Valhalla pedestrian routing tiles. |
| [ADR 0001](docs/adr/0001-local-first-postgis-and-event-driven-coverage.md) | Architecture Decision Record: PostGIS, event-driven pipeline, and self-hosted updates. |
| [ADR 0002](docs/adr/0002-route-optimizer-strategies.md) | Architecture Decision Record: Sub-edge graph model (`edgeKey`) and 6 route strategies. |
| [Live App Demo](docs/demo/README.md) | Screenshots walkthrough of all 6 main application screens. |
| [Strava-Free Sync](docs/strava-free-sync.md) | Zero-API automatic activity sync guide (archive ZIP, Syncthing, WebDAV). |

## Getting Started

### Option 1: One-Command Full-Stack Deployment (Docker Compose)
Run PostgreSQL + PostGIS, the Spring Boot backend, Flutter Web (served by nginx with same-origin `/api/v1` proxy), Valhalla, Prometheus, and Grafana on one machine:
```bash
docker compose up -d --build
```
- **Frontend (Flutter Web):** `http://localhost:3000`
- **Backend / Swagger UI:** `http://localhost:8080/swagger-ui.html`
- **Prometheus / Grafana:** `http://localhost:9090` / `http://localhost:3001`

### Option 2: Manual Local Development
See [RUNBOOK.md](RUNBOOK.md) for running PostgreSQL + PostGIS (`docker compose up -d postgres`), running the Spring Boot backend (`bootJar`), building Flutter Web / PWA, and publishing the self-hosted Android APK (`./scripts/build_android_apk.sh`).

### Quick Verification Commands
```powershell
# Backend tests (including Spring Boot AOT & routing benchmarks)
cd backend
.\gradlew.bat test

# Mobile / Web analysis & tests
cd ..\mobile
flutter analyze
flutter test
```

## Optional Host Dependencies

- **`osmium-tool`** (Linux: `sudo apt install osmium-tool`) — Optional CLI required only if you want to use the **Geofabrik PBF Manager** in Admin to extract city streets locally from downloaded `.osm.pbf` country files instead of querying Overpass API.

## About & Author

Created and maintained by **Daniel Mroczka** ([@danielmroczka](https://github.com/danielmroczka)).

- **Repository:** [github.com/danielmroczka/streets_tracker](https://github.com/danielmroczka/streets_tracker)
- **Built with:** Kotlin/Spring Boot, PostgreSQL/PostGIS, Dart/Flutter, and OpenStreetMap data.

## License

This project is licensed under the [MIT License](LICENSE).
