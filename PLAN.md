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
- [ ] Refactor `RouteOptimizerService` routing modes into Strategy pattern (`RouteModeStrategy` per mode).
