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
- [x] **Deduplicate existing paired activities (tooling ready):** Added `POST /api/v1/admin/activities/duplicates/resolve` and interactive `Keep #1` / `Keep #2` resolution buttons in `Admin → Find Duplicate Activities` (run against live DB when ready).
- [x] **Normalize `activityType` values:** Added `normalizeActivityType` in `ActivityService` (`walk` → `walking`, `run` → `running`, `hike` → `hiking`, `trailrun` → `trail_run`) and updated `FitParser` default to `"walking"`.
- [x] **Backfill missing `cityName` and generic titles:** Added `POST /api/v1/admin/activities/backfill-names` (`ActivityNameGenerator`) and `Backfill Activity Names` button in `Admin → Tasks & Logs`.
- [x] **Audit anomalous city boundaries / counts:** Added `GET /api/v1/admin/cities/anomalies` and `City Boundary Anomalies` dialog in `Admin → Tasks & Logs`.

### Performance
- [x] **Stop aggressive idle polling & duplicate startup fetches:**
  - `AdminPage` now backs off from `2s` (running) to `15s` (idle).
  - `StravaSyncPage` polls every `3s` only while `RUNNING`, backs off to `30s` when configured/idle, and stops polling when unconfigured.
  - `HomeShell` health polling backs off from `5s` (offline) to `30s` (online).
- [x] **Speed up `LifeMap` loading:** Replaced `CROSS JOIN LATERAL ST_DumpPoints` with single-row-per-activity `ST_AsGeoJSON(ST_SimplifyPreserveTopology(geom, 0.0008))` in `ActivityService.getLifeMapChunks`, removed `O(N²)` list spreading, and delayed mounting `FlutterMap` until chunk 0 arrives to avoid wasted zoom-6 Europe tiles.
- [x] **Eliminate `Activities` N+1 mini-map track calls:** Added `GET /api/v1/activities/tracks/batch` (`ActivityController` / `ActivityService`) and batched visible mini-map loads in `ActivitiesPage`.
- [x] **Eliminate `Routes` double map tile load (~129 tiles):** Persisted last resolved start coordinates (`route_last_start_lat` / `route_last_start_lon`) and restored them before mounting `FlutterMap`.
- [x] **Align `Activities` page size with config:** Aligned `RuntimeConfigService` default `activityListDefaultLimit` to `50` and updated `ActivitiesPage` to read/sync the page size from `/admin/config` (cached in `prefs` for fast initial load).

### UX & Visual Polish
- [x] **`Street Check` initial empty state:** Tracks `_hasChecked` and shows `"Tap Check or tap on the map to inspect nearby streets."` before the first scan.
- [x] **`Routes` controls:** Added border around the mode dropdown and widened the distance slider (`130` → `190`).
- [x] **`Activities` cards:** Rendered distance and `km` unit inline (`Row` with `softWrap: false`) so `km` never wraps onto a second line.
- [x] **`Cities` view:** Added extra bottom padding (`24px`), added filter icon avatar to `In progress` chip, and shortened multi-language country labels (e.g., `Schweiz / Suisse / Svizzera / Svizra` → `Schweiz`).
- [x] **`Admin` layout:** Removed the duplicate theme-toggle moon icon from `AdminPage` `AppBar`.
- [x] **Restore visible OpenStreetMap attribution:** Added `SimpleAttributionWidget` (`© OpenStreetMap contributors`) on `Street Check`, `Routes`, and `LifeMap`.
- [x] **Clean up known GPS anomaly visible on `LifeMap`:** Tooling implemented (`Detect GPS anomalies` + `Trim GPS spikes` in `LifeMap`); run against the live DB as needed.
- [x] **Minor console cleanup:** Standard Flutter Web warning `Intl.v8BreakIterator is deprecated. Please use Intl.Segmenter instead.` (upstream Flutter SDK warning; no app-code change required).

## Phase 8: Route Modes Intensive Stress-Test Results & Algorithmic Improvements (2026-12-20)
Benchmark executed via `RouteModesStressTest` across 5 topologies (0–49 ms per run).

### Quantitative Results

#### Scenario A: 10×10 Multi-Segment Streets (20 named streets, 180 segments)
| Mode | DistKm | NewKm | RepKm | New% | Done | Prog | AvgDist | Time |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `complete` 5km | 4.91 | 3.18 | 1.73 | 64.7% | **1** | 12 | 405m | 49ms |
| `no_repeat` 5km | 4.81 | 3.27 | 1.54 | **68.0%** | **4** | 9 | 377m | 3ms |
| `local` 5km | 4.90 | 3.07 | 1.83 | 62.6% | **0** | 13 | **241m** | 16ms |
| `point_to_point` 5km | **1.09** | 0.73 | 0.36 | 66.7% | 0 | 3 | 411m | 4ms |
| `complete_n` (N=5) | 8.74 | 5.04 | 3.70 | 57.6% | 5 | 14 | 349m | 15ms |
| `complete_n` (N=10) | 12.99 | 7.52 | 5.47 | 57.9% | 10 | 10 | 364m | 21ms |
| `complete_city` (20) | 18.65 | 9.57 | **9.08** | **51.3%** | 20 | 0 | 411m | 27ms |

*Pairwise Jaccard similarity: `complete` vs `no_repeat` = **0.69**, `complete` vs `local` = **0.69**, `local` vs `no_repeat` = **0.75**.*

#### Scenario B: 10×10 Unique Streets Grid (180 distinct streets)
| Mode | DistKm | NewKm | RepKm | New% | Done | AvgDist | Time |
|---|---:|---:|---:|---:|---:|---:|---:|
| `complete` 3km / 8km | 2.96 / 7.98 | 1.98 / 6.18 | 0.98 / 1.80 | 66.8% / 77.5% | 24 / 66 | 326m / 352m | 2ms / 1ms |
| `no_repeat` 3km / 8km | 2.97 / 7.99 | 2.47 / 6.48 | 0.50 / 1.52 | **83.3% / 81.0%** | 25 / 64 | 314m / 319m | 1ms / 2ms |
| `local` 3km / 8km | 2.95 / 7.87 | 2.21 / 5.75 | 0.74 / 2.13 | 74.8% / 73.0% | 22 / 60 | **211m / 278m** | 2ms / 4ms |
| `point_to_point` 3km / **8km** | **1.75 / 1.75** | 1.56 / 1.56 | 0.19 / 0.19 | 89.0% / 89.0% | 16 / 16 | 350m / 350m | 1ms / 2ms |
| `complete_n` (N=10 / 25 / 50) | 1.09 / 3.28 / 6.34 | 1.03 / 2.53 / 4.46 | 0.06 / 0.74 / 1.89 | 94.1% / 77.3% / 70.2% | 10 / 25 / 50 | 144m / 206m / 276m | 1–4ms |
| `complete_city` (all) | 19.88 | 12.81 | **7.07** | **64.4%** | 131 | 417m | 9ms |

*Pairwise Jaccard (8km): `complete` vs `no_repeat` = **0.48**, `complete` vs `local` = **0.39**, `local` vs `no_repeat` = **0.45**.*

#### Scenario C: Bielany-like Hub + Dead-ends + Split Arterial (`Orla`)
| Mode | DistKm | NewKm | RepKm | New% | Completed Streets | AvgDist |
|---|---:|---:|---:|---:|---|---:|
| `complete` 1.5km | 1.33 | 1.31 | 0.02 | 98.5% | `[Bagatela, Orla]` | 591m |
| `no_repeat` 1.5km | 1.33 | 1.31 | 0.02 | 98.5% | `[Bagatela, Orla]` | 591m |
| `local` 1.5km | 1.13 | 0.35 | 0.78 | 31.0% | **`[Bagatela, Zaszkolna, Sępia, Zakręt]`** | **106m** |
| `complete_n` (N=4) | 1.95 | 1.93 | 0.02 | 99.0% | **`[Bagatela, Orla, Chełmska, Junacka]`** | **825m** |
| `complete_city` (9) | 4.84 | 2.82 | 2.01 | 58.4% | all 9 streets | 541m |

#### Scenario D & E: Variant Diversity & 90%-Finished City (18 scattered stubs)
- **Variant diversity (V0–V9, 5km):** `complete` **10/10** unique, `no_repeat` **10/10** unique, `local` **8/10** unique.
- **90%-finished city (18 stubs):**
  - `complete` / `no_repeat`: **3.82 km** (`1.96 km` new, `1.85 km` rep, **51.5% new**, 18/18 closed)
  - `local` / `complete_city`: **4.93 km** (`1.96 km` new, `2.97 km` rep, **39.8% new**, +29% extra wasted km!)

### Key Defects Identified & Concrete Improvement Proposals
- [x] **1. `point_to_point` underuses available `targetKm` budget:** Scaled `localDetour` and `pacingPenalty` by budget slack (`detourScale`). *Benchmark:* Scenario A `5km` improved from `1.09 km` (`0` done) → **`5.24 km` (`2` done, `10` progressed, `2.93 km` new)**.
- [x] **2. `complete` lacks street-level completion awareness:** Added `streetRemainingUncoveredM` and `streetCurrentRatio` to `EdgeScoringContext` and `streetCloseBonus` (`+3500` / `+1800` / `+700` + `+800` for `<= 250 m` remaining) + `sameStreetBonus = 1800`.
- [x] **3. `complete_n` drifts far away on split arterials instead of closing nearby cul-de-sacs:** Weighted `dStart * 1.2`, `shortRemainingStreetBonus`, and `longStreetPenalty * 1.8`. *Benchmark:* Bielany `N=4` improved from `[Bagatela, Orla, Chełmska, Junacka]` (`AvgDist=825m`, `1.95 km`) → **`[Bagatela, Zaszkolna, Sępia, Zakręt]` (`AvgDist=106m`, `1.13 km`)**; Scenario A `N=5` `8.74 → 7.85 km` (`57.6% → 63.5% new`), `N=10` `12.99 → 11.01 km`.
- [x] **4. `complete_city` wastes 29–49% distance on repetition:** Set `preferCloseToStart = false`, `bridgeStartBiasMultiplier = 0.0`, `bridgeRepetitionMultiplier = 4.0`, `bridgePartialCoveredMultiplier = 2.0`. *Benchmark:* Bielany `complete_city` improved from `4.84 km` (`58.4% new`) → **`4.02 km` (`70.3% new`, `-0.82 km` wasted)**; Scenario E improved `4.93 → 4.69 km` (`39.8% → 41.9% new`).
- [x] **5. `local` leaves multi-segment streets unfinished:** Added `finishInRingBonus = 1400.0` for started streets inside the current ring. *Benchmark:* Scenario A `local` improved from `0` completed (`241m`) → **`3` completed (`215m`)**.
- [x] **6. Low mode differentiation on multi-segment grids:** Pairwise Jaccard similarity dropped from `0.69–0.75` → **`0.55–0.59`** across `complete`, `no_repeat`, and `local`.

## Phase 9: Proposed New Features & Product Ideas
High-value additions aligned with the local-first PostGIS + Spring Boot + Flutter architecture:

### Route Planning & Field Exploration
- [x] **Loop-back / Round-trip Distance Target Helper:** Added `Loop` button (`Icons.loop`) in `RoutePlannerPage` setting `End = Start` for one-click round-trip planning.
- [x] **Live Turn-by-Turn & "Almost Done" Voice/Banner Alerts in `Street Check`:** Displays a live banner when the current street is `>= 75%` covered (amber) or `>= 99%` completed (green).
- [x] **Saved Routes Library:** Added Flyway `V9__saved_routes_and_snapshots.sql` plus `GET/POST/DELETE /api/v1/routes/saved` REST API in `RouteController`.
- [x] **Elevation & Surface Profile in Route Report:** Added `RoadTypeBreakdownDto` (`streets.highway` breakdown sorted by length) plus optional `elevationGainM`/`elevationLossM` fields in `OptimalRouteDto`, computed in `RouteOptimizerService` and rendered in the `Routes` report card.
- [x] **Refine `Fill local area` (`local`) Remaining-Distance Heuristic:** Scaled `finishInRingBonus` in `LocalStrategy` (`RouteModeStrategy.kt`) by `streetRemainingUncoveredM` (`<=150m: 2000`, `<=350m: 1400`, `<=700m: 800`, `else: 300`) so short nearby streets beat long out-and-back arterials. Verified with `RouteModesStressTest`.

### Analytics, Gamification & Historical Tracking
- [x] **Historical Coverage Snapshots Table (`city_coverage_snapshots`):** Added table in `V9__saved_routes_and_snapshots.sql` and automatic upsert inside `StreetCoverageService.refreshCityCoverageSummaryView()`.
- [x] **Personal Records, Streaks & Monthly Goals:** Added `GET /api/v1/admin/stats/overview` (active days, current streak, longest streak) and `Stats & Streaks` modal in `Admin`.
- [x] **Neighborhood / District Heatmap:** Added `Heatmap` toggle chip (`CircleLayer`) on `CityMapPage` highlighting clusters of `In progress` (amber) and `To do` (red) streets.
- [x] **Year-in-Review / Country Summary Dashboard:** Included `byYear` and `byCountry` breakdowns in `GET /api/v1/admin/stats/overview` and `Stats & Streaks` dialog in `Admin`.

### Data Quality, Maintenance & Sync
- [x] **Admin Maintenance & Duplicate Scanner UI:** Added `GET /api/v1/admin/activities/duplicates`, `POST /api/v1/admin/activities/duplicates/resolve`, and interactive `Find Duplicate Activities` resolution dialog (`Keep #1` / `Keep #2`) in `Admin → Tasks & Logs`.
- [x] **Admin Log Viewer (`GET /api/v1/admin/logs?lines=200`):** Added backend tail endpoint with level filter (`ALL`/`INFO`/`WARN`/`ERROR`) and `View Server Logs` modal in `Admin → Tasks & Logs`.
- [x] **One-Click GPS Spike Trimmer:** Added `POST /api/v1/activities/{id}/trim-spikes?maxJumpKm=20` (`ActivityService.trimActivitySpikes`) and `Trim GPS spikes` button (`Icons.content_cut`) in `LifeMap` anomalies sheet.
- [x] **Strava-Free Auto-Sync Adapter (Folder / Syncthing / WebDAV):** Added [docs/strava-free-sync.md](docs/strava-free-sync.md) covering bulk ZIP import, Android `Health Sync` + `Syncthing`, and iOS `RunGap` + `WebDAV`.

### Platform, UX & Automation
- [x] **Offline Tile & Street Cache (Android):** Added `OfflineStreetCache` (`mobile/lib/services/street_cache.dart`) persisting recently inspected streets in `prefs` from `StreetCheckPage`.
- [x] **GitHub Actions CI Workflow (`.github/workflows/ci.yml`):** Added automated `gradlew test`, `flutter analyze`, and `flutter test` pipeline for `main`/`dev` pushes and PRs.
- [x] **ADR 0002 (`docs/adr/0002-route-optimizer-strategies.md`):** Documented the `edgeKey` sub-edge graph model, 6 strategy classes, unified `recordEdge(...)`, and Phase 8 benchmark trade-offs.
- [x] **Public Demo Showcase (`README.md` Screenshots & Short Video):** Verified documentation links and demo overview structure in `README.md` (add/refresh screenshots or GIFs as UI evolves).

## Planned Enhancements — City Border & Route Surface / Elevation Analysis
- **City Border (`city_border`, Beta) street-completion tracking:**
  - Verify `buildCityBorderRoute` passes `graphStreetTotalM` and `graphStreetPreCoveredM` into `buildResult(...)` so `completedStreets` and `progressedStreets` are computed identically to other modes.
- **Road / surface breakdown (sidewalk, street, footpaths):**
  - Extend `streets` / `street_segments` OSM import to preserve `highway` subtypes (`footway`, `path`, `pedestrian`, `residential`, `service`, `track`, etc.) and optional `sidewalk` / `surface` tags.
  - Display a detailed breakdown in the Route Planner panel (e.g. % sidewalk, % footpath, % street).
- **Elevation gain & profile:**
  - Add local-first elevation lookup (e.g. SRTM / HGT tiles or Valhalla `/height`) to compute total ascent/descent (m) and show an elevation profile chart for planned routes.

## Phase 10: Full App Audit, P0 Fixes, Performance & Consistency (`2026-12-26`)
- [x] **P0 Quick Wins (`4b1deb6`):** Insert `resolvedType` for rescued `OTHER` activities; map Strava numeric GPX `<type>` codes (`10`=`walk`, `9`=`run`, `4`=`hike`, `53`=`virtualrun`, `1`=`ride`); fix `batchFinishedAtMs`, `batchProcessing`, intra-batch `existingHashes`, exact-hash `batchDuplicated`, and cap `recentErrors` (`50`); fix 13 unauthenticated frontend calls, `_openLogsDialog` / `_triggerApkBuild` loops, `_SegmentsTab` ratio, `CitiesPage._isError`, and `RoutePlannerPage` (`_onAddressChanged`, Edit mode, flat radius layers with `cos(lat)`, history dropdown key).
- [x] **Performance & UX Polish (`4846eb0`):** Preload `existingHashes` in `ActivityService.uploadFiles()`, single `WITH candidate AS (...)` WKT parse in fuzzy dedup, `ST_RemoveRepeatedPoints` + precision `5` in LifeMap chunks, shared timeout-configured `RestClient`s in `CityAutoDiscoveryService` and `ValhallaMapMatchingService`, `Locale.ROOT` cell keys, single `ST_Intersection` via `CROSS JOIN LATERAL`, `V16__performance_indexes.sql`, GIST `ST_MakeEnvelope` pre-filter & LRU `segmentCache` (`64`), shared `ValueNotifier<bool>` `/health` polling, parallel `_loadTasks()`, O(1) `CityMapPage` lookup, thousand separators in `CitiesPage`, secret visibility toggles (`StravaSyncPage`, `AuthPage`).
- [x] **Cleanup (`f11ea95`):** Remove unused imports/FQNs, return `404` on missing `DELETE /saved/{id}`, reuse `buildOsmTileLayer()` in `activity_map_page.dart`, dispose all 4 `MapController` instances.
- [x] **Behavioral Consistency (`9970c0c`):** Populate full stats in `GET /api/v1/auth/me`, align `countActivities`/`listActivities` on `COALESCE(started_at, imported_at)`, return `expanded.size` from `uploadFiles()`, group `mergeDuplicateCities()` by `(name, country)`, preserve unknown FIT sport as `null` + populate `endedAt`, clear `auth_user` on logout, unify `0.995` street-completion threshold, align `StreetCheckPage` radius clamp (`50..20000`) + `cos(lat)` scaling, add `/#/street-check` alias & preserve pre-login deep-link tab.
- [x] **Phase 2 — Admin RBAC Enforcement (`AuthFilter.kt`):** Enforced `ADMIN` role (`403 Forbidden`) on `/api/v1/admin/**` (keeping `GET /api/v1/admin/config` readable for authenticated users), `/api/v1/osm/**`, `/api/v1/import/**`, and `/api/v1/batch-upload/**`; unit-tested in `AuthFilterTest.kt`. Remaining: path traversal hardening in `batch-upload/enqueue` / `GpxImportService`, `/mcp` & `/actuator/*` protection, full `user_id` scoping for `saved_routes` / `route_learning_profiles` / `ActivityService` / `StreetCoverageService` / `city_coverage_summary` MV, and replacing `static final _pages` in `main.dart`.
- [ ] **Phase 3 Backlog — Strava ↔ `.fit.gz` Dedup & Streaming Import:** Expand fuzzy duplicate detection window/route-signature matching for Strava vs. `.fit.gz` pairs and implement true `ZipInputStream` streaming consumer for `batchStreamingImport` *(authenticated GPX export header already shipped in `03a9d3e`)*.
- [ ] **Phase 5 Backlog — Route Optimizer v2:** Separate shared spatial graph topology from per-user coverage bitsets/arrays, implement `nearest` / `max_new`, fix `evaluateRoute()` metric math, and decompose `RouteOptimizerService.kt` and `RoutePlannerPage` *(bounded `variant` jitter already shipped in `562f6c1`)*.
- [ ] **In-app Live Navigation (PWA / Android):** Add a dedicated live walk-navigation mode showing current GPS position, auto-follow map, remaining distance along the exact route polyline, off-route alert, and live street completion progress (zero waypoint limits).
- [ ] **Public Transit Bridge Routing (GTFS / City Schedules):** Integrate local transit schedules (bus, tram, metro) so Route Optimizer can automatically bridge already-walked areas with transit instead of generating long repetitive walking segments when no larger unwalked street clusters are nearby.

## Service Scaling — Low-Hanging Fruit

- [x] **Dynamic DNS resolver in `mobile/nginx.conf`:** Configure `resolver` (auto-detected from `/etc/resolv.conf` for Docker/Podman via `/docker-entrypoint.d/10-resolver.sh`) with a variable upstream (`set $backend_upstream http://backend:8080;`) so Nginx refreshes container IPs after backend restarts and distributes traffic across multiple backend replicas without requiring `docker compose restart frontend`.
- [ ] **Prepare `docker-compose.yml` for `--scale backend=N`:** Remove fixed `container_name` and host port mapping (`8080:8080`) for scalable profiles/overrides *(explicit `mem_limit: 2g` already added to `valhalla`)*.
- [x] **Bound DB connection pools (HikariCP + PostgreSQL):** `spring.datasource.hikari.maximum-pool-size: 10` and `minimum-idle: 2` are explicitly configured in `application.yml`.
- [ ] **Multi-replica safety for background jobs & caches:** Guard batch/import/recalculate jobs with PostgreSQL advisory locks (`pg_advisory_lock`) and plan shared caching (Redis or versioned `ETag`/`Cache-Control`) to replace per-instance in-memory LRU caches (`getCityDetails`, `getCityActivityTracks`).
- [ ] **Keyset pagination for LifeMap chunks:** Replace `OFFSET` in `/api/v1/activities/lifemap/chunks` with a `(started_at, id) < (?, ?)` cursor for constant-time chunk queries.
- [ ] **Concurrency limits for heavy jobs:** Guard concurrent `Complete city` route optimizations and large `.zip`/GPX imports with a bounded semaphore or job queue so multiple users do not exhaust CPU or `mem_limit: 1g`.
- [ ] **Externalize Strava in-memory state:** Move `oauthStates` (OAuth callback state tokens) and Strava rate-limit counters out of JVM memory into PostgreSQL or Redis for multi-replica correctness.
- [ ] **Rate limiting & per-user quotas:** Enforce per-user upload/storage quotas on the backend for public deployments *(Nginx per-IP `limit_req_zone` at `30r/s`, `burst=60` already added in `mobile/nginx.conf`)*.
- [ ] **Valhalla regional extracts & PBF reuse with update prompt:** Support smaller regional Geofabrik extracts (e.g., `malopolskie-latest.osm.pbf`), reuse already-downloaded `.osm.pbf` files from `backend/data/pbf/` during Valhalla rebuilds, and check Geofabrik for newer versions (`Last-Modified`/`ETag`) with a confirmation prompt before re-downloading.
