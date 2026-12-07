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

## 2026-12-05 — Phase 4 Completion: Route Optimizer & GraalVM Evaluation
- **Route Optimizer:**
  - Implemented `RouteOptimizerService` and `GET /api/v1/routes/optimize` in `backend/` using a graph-based orienteering heuristic over PostGIS `street_segments` and `street_coverage` (maximizing unwalked street length, penalizing repetition, supporting loop or point-to-point routes with target km).
  - Added `RoutePlannerPage` in `mobile/` with start/end coordinate inputs, target distance slider, coverage summary, and `flutter_map` route visualization.
- **GraalVM Native Image Evaluation:**
  - Evaluated `org.graalvm.buildtools.native` (`0.10.4`) in `backend/build.gradle`: stack (`spring-boot-starter-jdbc`, Flyway, Jackson) is AOT-compatible, while `springdoc-openapi-starter-webmvc-ui` and `kotlin-reflect` may need reflection hints. Local/CI environments currently use Temurin/HotSpot JDK rather than GraalVM JDK 21, so `nativeCompile` is not yet exercised in CI.

## 2026-12-06 — Admin Panel & Runtime Configuration
- **Origin:** User requirement update.
- **Added to `SPEC.md` & `PLAN.md`:**
  - Admin Panel to monitor active background tasks with **Pause**, **Resume**, and **Stop** controls.
  - Runtime-modifiable configuration parameters (recalculation batch size, worker count, spatial tolerances, default list limits) that take effect immediately without restarting the backend.

## 2026-12-06 — Route Optimizer GPX Export & Street Progress Breakdown
- **Added:**
  - `GET /api/v1/routes/optimize/gpx` endpoint to export the optimized route as a `.gpx` file.
  - Per-route street breakdown (`completedStreets` and `progressedStreets`) in `OptimalRouteDto` and `RoutePlannerPage`.
  - Map-tap start/end selection and compact collapsible UI in `RoutePlannerPage`.

## 2026-12-06 — Route Variants, Direction Arrows, Street Report & Build Optimizations
- **Route Optimizer UX & Features:**
  - Added `variant` parameter and route history navigation (`← / →`, reset on parameter change).
  - Added color-coded route segments (blue = new, red = repetition), direction arrows, and prominent end marker.
  - Added right-side street report (`Completed streets` and `Progressed streets` with `+%` gain) and custom route editing (`POST /api/v1/routes/evaluate`).
  - Named exported GPX files `<city>-<YYYYMMDD-HHmm>.gpx` with direct browser download.
- **Performance & Build:**
  - Added Gradle 9.9.2 wrapper (`gradlew`, `gradlew.bat`) and `backend/gradle.properties` (build cache, configuration cache, parallel builds).
  - Optimized `getCityActivityTracks` using `cities.boundary` spatial intersection and planar `ST_Buffer` in coverage recalculation.

## 2026-12-06 — Street Check Redesign, Cities Pagination/Sorting & Admin Task Details
- **Street Check (`mobile/`):** Enlarged map, moved Nearby Streets to right-side toggle list with green/red geometry rendering, and added configurable search radius (default `500m`).
- **Cities & Activities:** Added sorting (name, coverage %) and `25/50/100` pagination in `CitiesPage`, `ST_Extent` fallback in `getCityActivityTracks`, unlimited `CityAutoDiscoveryService` grid (`0.01°`), and right-side details panel in `ActivityMapPage`.
- **Admin:** Added `batchImport` status and live `currentCity` + `currentSegmentId` tracking during coverage recalculation.

## 2026-12-06 — City Boundary & Street/Activity Panels, Recalculation Resume & GPS Pan
- **City Map (`CityMapPage`):** Added `ST_ConcaveHull` city boundary polygon, right-side `Streets` (100% completed + in-progress %) / `Activities` (date-sorted, single/all filter) panels, and two-stage progressive track loading.
- **Coverage Recalculation:** Added `resume=true` support (`lastCompletedSegmentId`) in `StreetCoverageService` and `StreetController`.
- **GPS Camera Pan:** Added `MapController.move` on GPS location lookup in both `RoutePlannerPage` and `StreetCheckPage`.

## 2026-12-06 — Foot-Only Activity Filter in Coverage Recalculation
- **Updated `StreetCoverageService` & `SPEC.md`:** Filtered coverage recalculation to only analyze foot-based activities (`walk`, `walking`, `run`, `running`, `hike`, `hiking`, `trail_run`, `trail run`, `trailrun`, `virtualrun`), ignoring cycling activities.

## 2026-12-07 — Decoupled 4-Job Pipeline Specification
- **Origin:** User requirement clarification.
- **Updated `SPEC.md` & `PLAN.md`:**
  - Split ingestion/processing into 4 decoupled, Admin-managed jobs: (1) GPX/TCX/ZIP Import (with detailed ignored-file log & content preview), (2) Fast City Discovery (`Incremental` / `Force All`), (3) City Street Segment Import (`Incremental` / `Force All` + per-city), and (4) Coverage Recalculation (`Incremental` / `Force All` + per-city).
  - Enforced single-instance lock per job type and full Start/Pause/Resume/Stop/Restart controls with live progress in Admin.

## 2026-12-07 — Overpass Health Monitoring & Geofabrik PBF Manager
- Added Overpass mirror health monitoring, effectiveness-based sorting, country-aware filtering (`overpass.osm.ch` restricted to Switzerland/Liechtenstein), and persistent stats in `./data/overpass_mirror_stats.json`.
- Added nightly `@Scheduled(cron = "0 0 3 * * *")` incremental segment import in `CitySegmentImportService`.
- Added Geofabrik PBF Manager (`GeofabrikPbfService`, `AdminController`, `AdminPage`) with sequential download queue, HTTP `Range` pause/resume, speed & ETA reporting, `osmium` import, and manual file deletion.

## 2026-12-07 — Performance, Algorithms & Codebase Cleanup
- **Project Cleanup:**
  - Removed accidental git tracking of duplicate/derived build artifacts in `backend/bin/` and added `backend/bin/` to `.gitignore`.
  - Removed dead geometry HTTP fetch (`/streets/{id}/geometry`) and unused local variables in `mobile/lib/main.dart`; verified clean `flutter analyze`.
- **Matching Optimization & Valhalla Integration:**
  - Optimized `ActivityService.getActivityStreets(id)`: replaced unindexed spheroid geography buffers with index-accelerated PostGIS GiST bounding box filtering (`act.geom && ST_Expand(seg.geom, 0.0004)`), planar degree filtering (`ST_DWithin`), and clipped track buffering.
  - Added `matchActivityWithValhalla(id)` and `GET /api/v1/activities/{id}/matched-osm-ways` in `ActivityController` using `ValhallaMapMatchingService`.
- **Coverage Recalculation Performance & Automation:**
  - Optimized PostGIS queries in `StreetCoverageService` (`recalculateNearActivityIds`, `recalculateCoverage`, `startRecalculateAsync`) by placing `ST_Expand` on the outer `seg.geom` to enable index scans on `activities(geom)`.
  - Implemented Spring `ActivitiesImportedEvent` published by `ActivityService` and `BatchUploadWatcherService` for automatic, decoupled incremental coverage recalculation upon activity ingestion.
  - Added database migration `V5__coverage_indexes_and_views.sql`: created partial GiST index `idx_activities_foot_geom` for foot activities, `idx_street_coverage_covered_ratio`, and corrected `city_coverage_summary` materialized view to calculate whole-street completion length ratio rather than individual segment threshold.
- **City Detection & Boundary Enhancements:**
  - Updated `CityAutoDiscoveryService` with multi-point track sampling (start point, midpoint, end point) to reliably discover all traversed cities when activities cross municipal boundaries.
  - Expanded Nominatim reverse geocode administrative hierarchy tags (`city`, `town`, `village`, `municipality`, `suburb`, `city_district`, `borough`, `hamlet`, `county`).
  - Improved `StreetCoverageService.backfillCityBoundaryFromNominatim` by scanning up to 5 GeoJSON search results for `Polygon`/`MultiPolygon` features, and added geometry simplification to concave hull fallback.
