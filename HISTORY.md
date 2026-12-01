# HISTORY.md — Requirements & Architecture Changelog

All changes to requirements, scope, or architecture are recorded here chronologically.

---

## 2026-11-29 — Initial Project Specification
- **Origin:** Initial user prompt defining the Streets Tracker application.
- **Key Decisions:**
  - **Domain:** Multi-city walked-street tracking from Strava GPX activities (~6,000 local files initially, Strava API in later phases).
  - **Backend:** Local-first JVM (Kotlin/Java) + Spring Boot + Gradle (Groovy DSL), GraalVM-ready.
  - **Database:** Local PostgreSQL + PostGIS with geometry simplification for disk-optimal storage.
  - **Mobile:** Dart + Flutter app for live GPS street status, segment-level remaining distance, nearby street coverage, and optimal route planning (maximize new coverage, minimize time/repetition, configurable km and start/end points).
  - **Collaboration & Learning:** All repository files in English; automatic doc/history updates on requirement changes; `LEARNING_DART.md` added to support learning Dart/Flutter.

## 2026-11-30 — Overpass API Fallback Mirrors & Phase 2–3 Progress
- Added multi-mirror Overpass API fallback (`overpass.kumi.systems`, `overpass-api.de`, `maps.mail.ru`) in `OsmImportService` for resilience against public endpoint outages.
- Implemented Phase 2 PostGIS map-matching & coverage calculation (`StreetCoverageService`, `StreetController`).
- Implemented Phase 3 initial Flutter mobile UI (`StreetCheckPage`) with live GPS and manual coordinate lookup.

## 2026-11-30 — Browser Activity Management & City Coverage Dashboard
- **Origin:** User requirement update.
- **Added to `SPEC.md` & `PLAN.md`:**
  - View and manage already-imported activities from the browser.
  - Multi-file GPX upload and batch deletion from the browser.
  - City-level street coverage results view based on imported activities.

## 2026-11-30 — Activity Route Preview on OpenStreetMap
- **Origin:** User requirement update.
- **Added:** Clicking an activity in the browser/mobile list opens an OpenStreetMap view (`flutter_map`) displaying its simplified GPS track (`GET /api/v1/activities/{id}/track`).

## 2026-11-30 — Streets Completed Per Activity
- **Origin:** User requirement update.
- **Added:** `GET /api/v1/activities/{id}/streets` and a streets summary panel in `ActivityMapPage` showing which streets were completed (100%) or partially covered during that activity.

## 2026-12-01 — Address Geocoding & City Activities Map
- **Origin:** User requirement update.
- **Added:**
  - `GET /api/v1/geocode?q=...` (Nominatim proxy) and address search field in `StreetCheckPage`.
  - `GET /api/v1/cities/{cityId}/tracks` and `CityMapPage` to display all activities in a selected city on OpenStreetMap.

## 2026-12-01 — Interactive Map Point Picker for Street Check
- **Origin:** User requirement update.
- **Added:** "Pick on Map" button in `StreetCheckPage` opening an interactive `FlutterMap` where tapping any point populates `lat`/`lon` and checks street coverage.

## 2026-12-01 — Street Coverage Map Visualization in Street Check
- **Origin:** User requirement update.
- **Added:** `GET /api/v1/streets/{streetId}/geometry` and an embedded OpenStreetMap view in `StreetCheckPage` highlighting walked segments in green vs. uncovered segments in grey.

## 2026-12-01 — Valhalla HMM Map Matching Integration
- **Origin:** User decision to use Valhalla `/trace_attributes` for accurate street-intent matching.
- **Added:**
  - `valhalla` service in `docker-compose.yml` (port `8002`, persistent `valhalla_tiles` volume).
  - `ValhallaMapMatchingService` calling `/trace_attributes` (`costing: "pedestrian"`, `shape_match: "map_snap"`) to resolve matched OSM `way_id`s.

## 2026-12-01 — Browser-Only Resumable Strava Sync (Walk & Run)
- **Origin:** User requirement update.
- **Added to `SPEC.md` & `PLAN.md`:**
  - Strava sync restricted to browser (`kIsWeb`), filtering only `Walk` and `Run` activities.
  - Resumable/restartable sync state with progress bar (exported vs. remaining), retry button, and auto-sync configuration toggle.

## 2026-12-01 — Strava API Rate Limiting
- **Origin:** User requirement update.
- **Added:** Rate limiter in `StravaSyncService` enforcing Strava's Read Rate Limits (100 requests / 15 minutes, 1,000 requests / day) with automatic pause and clear status message.

## 2026-12-01 — Batch Upload Watched Folder Mode
- **Origin:** User requirement update.
- **Added:** `BatchUploadWatcherService` polling `./batch/upload` every 10 seconds, sorting GPX files chronologically by activity timestamp, importing into PostGIS, and moving processed files to `completed/` or `error/` under the same parent directory.

## 2026-12-01 — Foot-Only Activity Filter (Walk, Run, Hike)
- **Origin:** User requirement update.
- **Added:** `ActivityTypeFilter` allowing only `walk`, `walking`, `run`, `running`, `hike`, `hiking`, `trail_run`, `trailrun`, `virtualrun` across `GpxImportService`, `ActivityService`, `BatchUploadWatcherService`, and `StravaSyncService`. Cycling, swimming, and other non-foot activities are ignored.

## 2026-12-01 — Cross-Platform Backend Requirement
- **Origin:** User requirement update.
- **Added to `SPEC.md`:** Backend must run on any operating system (Windows, Linux, macOS).

## 2026-12-01 — Dynamic & Disk-Optimal Map Data Strategy
- **Origin:** User requirement update (6,000+ activities across many European cities, strict disk space conservation).
- **Changed:** Removed hardcoded `mazowieckie-latest.osm.pbf` from `docker-compose.yml` (now configurable via `VALHALLA_TILE_URLS`). City street networks are fetched on-demand per city into PostGIS, avoiding multi-hundred-MB regional `.osm.pbf` downloads.

## 2026-12-01 — Automatic City Discovery & OSM Import
- **Origin:** User requirement update.
- **Added:** `CityAutoDiscoveryService` (`@Scheduled` every 60s) that detects activities without nearby OSM streets, reverse-geocodes the city via Nominatim, imports its street network automatically, and triggers async coverage recalculation.

## 2026-12-01 — TCX File Format Support
- **Origin:** User requirement update (`4887906232.tcx` sample).
- **Added:** `TcxParser` (handling leading whitespace before `<?xml`, `<Activity Sport="...">`, `<Lap StartTime>`, `<LatitudeDegrees>`/`<LongitudeDegrees>`) integrated into `GpxImportService`, `ActivityService`, `BatchUploadWatcherService`, and Flutter file pickers (`gpx`, `tcx`, `gz`).

## 2026-12-01 — Batch Upload ZIP Support & Per-Run Progress Reset
- **Origin:** User requirement update.
- **Added:** `.zip` archive extraction in `BatchUploadWatcherService` (supporting up to 250MB files, `.gpx`/`.tcx`/`.gz` entries), per-batch progress counter reset at the start of each run, and `zip` support in `BatchUploadPage`.
