# PLAN.md — Implementation Roadmap

## Phase 0: Project & Local Infrastructure Setup
- [x] Initialize core documentation (`README.md`, `AGENTS.md`, `SPEC.md`, `ARCHITECTURE.md`, `PLAN.md`, `HISTORY.md`, `LEARNING_DART.md`).
- [x] Set up `docker-compose.yml` for local PostgreSQL + PostGIS.
- [x] Initialize `backend/` (Spring Boot + Kotlin + Gradle Groovy DSL).
- [x] Initialize `mobile/` (Flutter + Dart).

## Phase 1: GPX Ingestion & Street Network Foundation
- [x] Design PostGIS schema (`cities`, `streets`, `street_segments`, `activities`, `street_coverage`).
- [x] Build batch GPX importer for ~6,000+ local `.gpx` files with deduplication and Douglas-Peucker simplification.
- [x] Import OSM street network for a test city (e.g., via `osm2pgsql` or `osmium` / Overpass API).

## Phase 2: Map Matching & Coverage Engine
- [x] Implement PostGIS-based map matching and linear-referencing coverage calculation.
- [x] Expose REST endpoints:
  - `GET /api/v1/streets/current?lat=...&lon=...` (current street + covered/remaining segments)
  - `GET /api/v1/streets/nearby?lat=...&lon=...&radius=...`

## Phase 3: Mobile & Web App (Dart + Flutter)
- [x] Build live GPS (`Geolocator`) and manual coordinate, address, and map-picker input.
- [x] Display current street coverage, remaining distance, and nearby streets on `flutter_map` (with configurable search radius, GPS camera pan, toggle-style multi-select street list, and green/red segment rendering).
- [x] Add browser-based activity management (paginated list, multi-file GPX/TCX/ZIP upload, batch delete, two-stage progressive route map with details) and city-level coverage dashboard (sorting by coverage %/name, 25/50/100 pagination, `ST_ConcaveHull` boundary, 100%/in-progress street list, and city activities filter).

## Phase 4: Optimal Route Planning & Strava API
- [x] Implement route optimizer (maximize new street coverage, minimize repetition, target km, start/end points, map-tap selection, route variants & history, custom waypoint editing, street completion breakdown, color-coded segments + direction arrows, and GPX export).
- [x] Add Strava OAuth2 API sync (Web-only, Walk/Run filter, resumable progress bar + retry + auto-sync config).
- [x] Evaluate GraalVM Native Image compilation for the backend.

## Phase 5: Admin Panel & Runtime Configuration
- [x] Add `RuntimeConfigService` and `AdminController` for live parameter updates without restart and task pause/resume/stop controls.
- [x] Add Flutter `AdminPage` for task management and runtime settings.
- [x] Decouple background pipeline into 4 individually managed jobs (Import with ignored-file log + preview, City Discovery, City Segment Import, Coverage Recalculation) with `Incremental` / `Force All` modes, single-job-type locks, and per-city triggers for Jobs 3 & 4.


### Phase: Overpass Reliability & Geofabrik PBF Lifecycle
- [x] Overpass mirror health tracking, effectiveness sorting, country-aware filtering, and persistent stats (`./data/overpass_mirror_stats.json`).
- [x] Nightly 03:00 cron for incremental `CitySegmentImportService`.
- [x] Geofabrik PBF Manager in Admin with sequential download queue, HTTP `Range` pause/resume, speed + ETA, `osmium` import, and manual delete.

## Phase 6: UX Polish, Route Optimizer Refinement & Discovery Resilience
- [x] Cities coverage sorting by street coverage (default) and distance coverage, dual color-coded progress bars, summary card, `In progress` filter, and `Plan route here` jump.
- [x] Route Optimizer: Nominatim address search/autocomplete, saved start presets, visible Start/End fields with left-side GPS icons, quick distance presets (`3–25 km`), 3 optimization modes (`complete`, `local`, `no_repeat`), movable/deletable `waypoints`, `Walked roads` pre-planning layer, ±5% explicit-end vs. exact-target open-end rules, uncovered-street bridging, variant comparison chips, map legend, and street polyline highlight on click.
- [x] Activities Strava-style cards with city name lookup and configurable `Mini-maps` preview, persistent Dark Mode & filter preferences, and desktop `960px` max-width Admin layout.
- [x] Persistent `city_discovery_cells` (`V5` + `@PostConstruct`) with exponential backoff, `(name, country)` city uniqueness, Flyway auto-repair, and Admin discovery error viewer/retry.
- [x] Persistent `RuntimeConfigService` (`./data/runtime_config.json`) applied immediately without restart (including `ActivityController` default limit), autonomous event-driven incremental coverage recalculation & discovery after imports, and unit tests for `RuntimeConfigService`, `ActivityTypeFilter`, and `ActivityService`.
- [x] Mobile install & self-update: PWA manifest polish + web reload banner, `AppVersionController` (`/api/v1/app/version` & `/api/v1/app/android/latest.apk`), Android `REQUEST_INSTALL_PACKAGES` permission, and Admin `Release Notes` + APK download card.
- [x] Strava OAuth2 free-key workflow: Flyway `V7` (`client_id`, `client_secret`, `refresh_token`, `expires_at`), automatic token refresh, `/api/v1/strava/oauth/callback` code exchange, `ActivitiesImportedEvent` trigger on synced activities, and `StravaSyncPage` UI with `Connect with Strava`.
- [x] Route Planner & Admin UX refinements: progressive KNN-sorted `Walked roads` loading, concentric `local` mode, mode hover tooltips, distinct user-End vs. auto-finish markers, customizable `Map Layer Colors` in Admin, centered Admin tabs, and browser refresh tab persistence.
- [x] Route Optimizer `point_to_point` & `complete_n` modes, Admin `Batch Import` tab with drag & drop, multi-user `activities.user_id` preparation, and multi-user-safe caches.
- [x] Route Optimizer `Generate` button, `complete_city` (Beta) mode, disabled km limit for `complete_n`/`complete_city`, `End` required for `point_to_point`, automatic coverage recalculation on activity deletion, and cross-format duplicate detection by `started_at`.
- [x] Refactor `RouteOptimizerService` routing modes into Strategy pattern (`RouteModeStrategy` per mode).

## Phase 7: Live App Audit Findings (`http://localhost:3000/`, 2026-12-20)
Read-only audit performed via Chrome DevTools against `http://localhost:3000/` (backend `http://inspiron:8080/api/v1/*`, viewport `1440×900`, `5370` activities, `557` cities).

> **Note:** Interactive CanvasKit clicks inside the canvas (`Calculate`, modals, cards, Admin sub-tabs) were limited by Flutter Web CanvasKit semantics/accessibility activation, so findings come from cold loads, hash navigation tests, screenshots, console logs, and full network/JSON inspection.

### Critical & High-Priority Bugs
- [x] **Fix uncaught exception on in-place URL hash navigation:** Added `onGenerateRoute` and `onUnknownRoute` in `mobile/lib/main.dart` to parse `/activities/<id>`, `/cities/<id>`, and top-level tab slugs safely without throwing.
- [x] **Verify/fix detail deep-link routes:** `HomeShell.initState` now preserves detail paths (`/activities/<id>`, `/cities/<id>`) instead of overwriting them on startup.
- [x] **Align frontend & backend version badges:** Aligned `AppVersionController`, `app_config.dart`, `pubspec.yaml`, and `release_notes.dart` to `0.8.0` / `buildNumber: 8`.
- [x] **Fix Overpass mirror health icons in Admin:** Mirrors with 0 successes + failures now show red `error_outline`; high failure rate or cooldown shows amber `warning_amber_rounded`.
- [x] **Clear stale recalculation status fields:** `StreetCoverageService.startRecalculateAsync` now clears `currentRecalcCity` and `currentRecalcSegmentId` in `finally`.
- [x] **Add missing Geofabrik URL for `Slovenija`:** Added `europe/slovenia` (`slovenia`, `slovenija`) mapping to `GeofabrikPbfService`.
- [x] **Disable `Start` / `Restart` buttons in `Strava` when unconfigured:** Both buttons now check `_canSync` (`_hasToken || (_hasClientCredentials && _hasRefreshToken)`).

### Data Quality & Cleanup
- [ ] **Deduplicate existing paired activities:** Existing paired records in the live DB still need user review / one-time merge (new imports are checked by `started_at ±2s`).
- [x] **Normalize `activityType` values:** Added `normalizeActivityType` in `ActivityService` (`walk` → `walking`, `run` → `running`, `hike` → `hiking`, `trailrun` → `trail_run`) and updated `FitParser` default to `"walking"`.
- [ ] **Backfill missing `cityName` and generic titles:** One-time DB backfill for existing historical rows (new TCX/FIT imports already use `ActivityNameGenerator`).
- [ ] **Audit anomalous city boundaries / counts:** Review `Bergamo, Italia` (`5852.4 km`) and tiny entries (`Aggsbach`, `Annaberg`) in the live database.

### Performance
- [x] **Stop aggressive idle polling & duplicate startup fetches:**
  - `AdminPage` now backs off from `2s` (running) to `15s` (idle).
  - `StravaSyncPage` polls every `3s` only while `RUNNING`, backs off to `30s` when configured/idle, and stops polling when unconfigured.
  - `HomeShell` health polling backs off from `5s` (offline) to `30s` (online).
- [x] **Speed up `LifeMap` loading:** Replaced `CROSS JOIN LATERAL ST_DumpPoints` with single-row-per-activity `ST_AsGeoJSON(ST_SimplifyPreserveTopology(geom, 0.0008))` in `ActivityService.getLifeMapChunks`, removed `O(N²)` list spreading, and delayed mounting `FlutterMap` until chunk 0 arrives to avoid wasted zoom-6 Europe tiles.
- [x] **Eliminate `Activities` N+1 mini-map track calls:** Added `GET /api/v1/activities/tracks/batch` (`ActivityController` / `ActivityService`) and batched visible mini-map loads in `ActivitiesPage`.
- [x] **Eliminate `Routes` double map tile load (~129 tiles):** Persisted last resolved start coordinates (`route_last_start_lat` / `route_last_start_lon`) and restored them before mounting `FlutterMap`.
- [ ] **Align `Activities` page size with config:** Frontend currently requests `limit=50` intentionally for faster initial render; `/admin/config` retains `activityListDefaultLimit: 200` as server fallback.

### UX & Visual Polish
- [x] **`Street Check` initial empty state:** Tracks `_hasChecked` and shows `"Tap Check or tap on the map to inspect nearby streets."` before the first scan.
- [x] **`Routes` controls:** Added border around the mode dropdown and widened the distance slider (`130` → `190`).
- [x] **`Activities` cards:** Rendered distance and `km` unit inline (`Row` with `softWrap: false`) so `km` never wraps onto a second line.
- [x] **`Cities` view:** Added extra bottom padding (`24px`), added filter icon avatar to `In progress` chip, and shortened multi-language country labels (e.g., `Schweiz / Suisse / Svizzera / Svizra` → `Schweiz`).
- [x] **`Admin` layout:** Removed the duplicate theme-toggle moon icon from `AdminPage` `AppBar`.
- [x] **Restore visible OpenStreetMap attribution:** Added `SimpleAttributionWidget` (`© OpenStreetMap contributors`) on `Street Check`, `Routes`, and `LifeMap`.
- [ ] **Clean up known GPS anomaly visible on `LifeMap`:** Use the new `Detect GPS anomalies` button in `LifeMap` to inspect/delete the offending activity in the live DB.
- [ ] **Minor console cleanup:** Standard Flutter Web warning `Intl.v8BreakIterator is deprecated. Please use Intl.Segmenter instead.` (tracks Flutter SDK upgrade).
