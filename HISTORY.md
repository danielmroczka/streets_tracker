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

## 2026-12-07
- Added Overpass mirror health monitoring, effectiveness-based sorting, country-aware filtering (`overpass.osm.ch` restricted to Switzerland/Liechtenstein), and persistent stats in `./data/overpass_mirror_stats.json`.
- Added nightly `@Scheduled(cron = "0 0 3 * * *")` incremental segment import in `CitySegmentImportService`.
- Added Geofabrik PBF Manager (`GeofabrikPbfService`, `AdminController`, `AdminPage`) with sequential download queue, HTTP `Range` pause/resume, speed & ETA reporting, `osmium` import, and manual file deletion.


## 2026-12-13 — UX Polish, Route Optimizer Refinement & Discovery Resilience
- **Cities & Activities UI (`mobile/`):**
  - Updated Cities sorting to default to street-count coverage (`coveredStreets / totalStreets`) with secondary sorting by distance coverage (`coveredLengthM / totalLengthM`) and name, added `In progress` filter, summary card, dual color-coded progress bars, and `Plan route here` quick jump to Routes.
  - Upgraded Activities to Strava-style cards with configurable `Mini-maps` polyline preview, city name lookup (`ST_StartPoint` × `cities.boundary`), and persistent `localStorage` preferences for theme, sort, filter, and mini-maps.
  - Added Dark Mode theme polish, responsive `960px` max-width container in `AdminPage`, `ApiClient` / repository classes, `EmptyStateView`, and Flutter unit tests (`models_test.dart`).
- **Route Optimizer (`RouteOptimizerService.kt`, `RouteController.kt`, `route_planner_page.dart`):**
  - Fixed back-and-forth oscillation and premature stopping via `shortestPathToNearestUncovered` bridging, increased variant diversity (`jitter = 700.0`), boosted street completion bonuses, and added explicit `end` (±5%) vs. open-end (`targetKm`) distance rules.
  - Added intermediate `waypoints`, Nominatim address search & autocomplete, saved start presets, variant comparison chips, map legend, and clicking a street to center & highlight its polyline on the map.
- **Discovery Resilience & Tests (`CityAutoDiscoveryService.kt`, `V5__city_discovery_cells.sql`, `StreetsTrackerApplication.kt`):**
  - Replaced in-memory `attemptedCells` with persistent `city_discovery_cells` tracking and exponential backoff (`2–64 min`), enforced `(name, country)` city uniqueness, added `flyway.repair()` on startup, exposed `/admin/jobs/discovery/errors` & `/retry` in Admin, and added `CityAutoDiscoveryServiceTest` & `BatchUploadWatcherServiceTest`.
- **Route Optimizer Modes & UX (`RouteOptimizerService.kt`, `RouteController.kt`, `route_planner_page.dart`):**
  - Added 3 optimization modes (`complete`, `local`, `no_repeat`), `GET /api/v1/routes/walked-segments` pre-planning layer (`Walked roads` toggle), visible responsive Start/End fields with left-side GPS buttons, quick distance presets (`3–25 km`), and movable/deletable waypoint markers.
- **Autonomous Import Pipeline & Persistent Runtime Config (`RuntimeConfigService.kt`, `DomainEvents.kt`, `StreetCoverageService.kt`, `ActivityService.kt`, `BatchUploadWatcherService.kt`, `ActivityController.kt`):**
  - Persisted `RuntimeConfigDto` to `./data/runtime_config.json` and wired `ActivityController.list` to use `runtimeConfigService.getActivityListDefaultLimit()` immediately without restart.
  - Added `ActivitiesImportedEvent` and `CoverageUpdatedEvent` so newly imported activities automatically trigger incremental segment coverage recalculation (`recalculateForActivityIdsAsync`), immediate city discovery, materialized view refresh, and `RouteOptimizerService` cache invalidation.
  - Added `RuntimeConfigServiceTest`, `ActivityTypeFilterTest`, and `ActivityServiceTest`.
- **Performance Optimizations & Admin Release Notes (`RouteOptimizerService.kt`, `V6__cities_boundary_gist_idx.sql`, `main.dart`, `admin_page.dart`, `release_notes.dart`):**
  - Precomputed `distToTarget` once per route optimization (`computeAllShortestDistances`), replacing hundreds of per-candidate Dijkstra runs with $O(1)$ lookups, and capped `getWalkedSegmentsNear` to 1,500 segments.
  - Added spatial GIST index on `cities(boundary)` (`V6__cities_boundary_gist_idx.sql`) for fast `ST_Intersects` city lookups.
  - Throttled concurrent `ActivitiesPage` mini-map `/track` requests (max 4 in-flight) and added `Release Notes` tab in `AdminPage`.
- **Mobile Install & Self-Update (`AppVersionController.kt`, `AppVersionControllerTest.kt`, `manifest.json`, `AndroidManifest.xml`, `main.dart`, `admin_page.dart`):**
  - Added `/api/v1/app/version` and `/api/v1/app/android/latest.apk` endpoints for version checking and self-hosted Android APK updates (`./data/releases/streets-tracker-latest.apk`).

## 2026-12-31 — Node-Based Coverage Engine, User Isolation Fixes, Mobile UX & Admin Tooling
- **Coverage Engine (`StreetCoverageService.kt`):**
  - Replaced polygon-based `ST_Buffer` / `ST_UnaryUnion` / `ST_Intersection` in `buildCoverageUpsertSql` with a CityStrides-style node-based engine (`ST_LineInterpolatePoint` every ~5 m + true-meter `ST_DWithin(::geography, radius_m)`), eliminating `TopologyException` and scaling recalculation to ~924 seg/s.
  - Added adaptive deferred chunk splitting on `I/O error` and closed connections (`f60c1e1`), live deferred progress reporting in `currentRecalcCity` (`5cb50ae`), lower `ROW_NUMBER()` cap (`25`) and `20s` timeout for multi-segment deferred chunks (`def5cb0`).
  - **Review notes:** `radius_m` currently converts `bufferDeg * 74500.0` clamped to `[10, 50] m`; `covered_geom` stores `ST_Multi(geom)` when `ratio >= 0.99` and `NULL` otherwise; `dwithin_deg` is capped at `ST_Expand(..., 0.0005)` so values above `0.0005` should be kept in sync in future work.
- **Multi-User Isolation (`StreetCoverageService.kt`):**
  - Removed the `if (userId != 1L)` bypass in `getCityCoverageSummaries` (`9b34a0b`) that caused `user_id = 1` to read the mixed `city_coverage_summary` MV (`602` vs `635` in Kraków).
  - Scoped `getCityDetails` (`5b2d509`), `getCurrentStreet`, `getNearbyStreets`, `getAlmostFinishedStreets` (`1c1c2f5`), `getStreetGeometry`, and `getCityStreetGeometry` (`802bf84`) strictly by `user_id`.
- **OSM Walkable Filter (`OsmWalkableFilter.kt`, `OsmWalkableFilterTest.kt`):**
  - Tightened filter to exclude CityStrides-ineligible `service` types (`parking_aisle`, `driveway`, `drive-through`, `alley`, `emergency_access`), restricted `access` (`customers`, `delivery`, `restricted`), and non-street highways (`construction`, `proposed`, `raceway`, `escape`, `bus_guideway`) (`93ebd73`).
- **Admin, Mobile UX & i18n (`mobile/`, `scripts/`):**
  - Added live Valhalla build status & deduplicated queue card with `Clear all` in `AdminPage` (`5c651e2`, `1ea0b22`).
  - Added live meters hint for `Recalc Buffer Degrees` and `Recalc DWithin Degrees` (`5b98d01`).
  - Added `scripts/build_and_upload_apk.sh` for fast local APK builds deployed via `scp` (`8e97f73`).
  - Auto-collapsed `RoutePlannerPage` controls on mobile after calculating routes (`a3f33fa`) and made the bottom summary card collapsible (`4dd2484`).
  - Added `currentCity` and `#currentSegmentId` to the `CitiesPage` recalculation banner (`1c54bdf`).
  - Localized remaining main screen titles, `Calculate`, and `AdminPage` tabs (`48b8149`).
  - Updated PWA `manifest.json` (`Streets Tracker`, standalone, Sky Blue/Slate colors) and Android `AndroidManifest.xml` (`INTERNET`, `REQUEST_INSTALL_PACKAGES`).
  - Added startup update banner in `HomeShell` (Reload on Web / Download APK on Android) and a `Mobile Install & Updates` card in `AdminPage` -> `Release Notes`.
- **Local-Area Concentric Routing & Customizable Map Colors (`RouteOptimizerService.kt`, `RouteOptimizerServiceTest.kt`, `map_colors.dart`, `admin_page.dart`, `route_planner_page.dart`):**
  - Strengthened `local` mode (`dStart * 4.5` penalty + proximity bonus + start-proximity-biased bridging in `shortestPathToNearestUncovered`) so routes finish nearby unfinished streets before expanding outward.
  - Improved `Walked roads` visibility (`#10B981`, `strokeWidth: 4.5`, alpha `0.85`) and added persistent `Map Layer Colors` pickers in `AdminPage` (`New Coverage`, `Repetition`, `Walked Roads`, `Selected Street`) saved via `localStorage`.
- **Strava OAuth2 Auto-Refresh & Free API Key Setup (`V7__strava_oauth_credentials.sql`, `StravaSyncService.kt`, `StravaController.kt`, `strava_sync_page.dart`, `StravaSyncServiceTest.kt`):**
  - Added `client_id`, `client_secret`, `refresh_token`, and `expires_at` to `strava_sync_state` with automatic OAuth token refresh before Strava API calls and `GET /api/v1/strava/oauth/callback` code exchange.
  - Wired `StravaSyncService` to publish `ActivitiesImportedEvent` for synced activities so city discovery and incremental coverage recalculation run automatically.
  - Updated `StravaSyncPage` with `Client ID`, `Client Secret`, `Refresh Token` inputs, status chips, and `Connect with Strava` button.
- **Route Planner Progressive Walked Roads & Polish (`RouteOptimizerService.kt`, `RouteController.kt`, `route_planner_page.dart`, `admin_page.dart`, `main.dart`):**
  - Added paginated KNN-sorted `ST_SimplifyPreserveTopology` SQL query in `getWalkedSegmentsNear` and progressive chunked loading (`250` + `350` batches) in `RoutePlannerPage`.
  - Added mode hover tooltips, distinct user-selected `End` vs. auto-finish markers, centered Admin tabs, clean `#/<tab>` URL persistence on refresh, and zero-warning Kotlin compilation.
- **Documentation & Tooling Files (`.editorconfig`, `RUNBOOK.md`, `docs/adr/0001-local-first-postgis-and-event-driven-coverage.md`, `web_drop_web.dart`):**
  - Added `.editorconfig` (LF endings and consistent Kotlin/Dart indentation), `RUNBOOK.md` (Linux/Docker/PWA/APK operations), ADR `0001`, and browser drag-and-drop `.gpx`/`.tcx` upload on `ActivitiesPage`.
- **UX Requirements Update (`SPEC.md`):**
  - Added explicit UX layout principles: maximize map area on screen, minimize unnecessary empty whitespace, and size edit/input fields only as wide as needed.
- **Responsive Desktop & Mobile Visual Redesign (`main.dart`, `route_planner_page.dart`, `activity_map_page.dart`, `city_map_page.dart`, `lifemap_page.dart`, `strava_sync_page.dart`, `admin_page.dart`):**
  - Replaced the bottom bar + overlapping corner theme FAB with a responsive `HomeShell`: a left `NavigationRail` (with integrated brand icon & Dark/Light Mode toggle) on desktop (`>= 840px`) and a clean 5-tab `NavigationBar` + `More` bottom sheet on mobile (`< 840px`).
  - Refined light/dark Material 3 color schemes, surface layering, hairlines, and card styling across all screens.
  - Added `maxWidth: 1120` centered containers, responsive 2-column desktop card grids, wrapped mobile-safe filter/KPI bars, and overflow fixes in `ActivitiesPage` and `CitiesPage`.
  - Converted `ActivityMapPage` and `CityMapPage` from fixed horizontal rows into responsive side-by-side (`>= 720px`) / stacked (`< 720px`) map-and-panel views with collapsible sidebar toggles and floating map summary pills.
  - Moved Nominatim autocomplete suggestions in `RoutePlannerPage` and `StreetCheckPage` into floating map overlays so maps do not shift while typing, added responsive stacked Start/End inputs on narrow phones, and added arbitrary numeric distance inputs (`m` in `Street Check`, `0.5–50.0 km` in `Routes`).
- **Expanded Backend & Mobile Test Coverage:**
  - Added unit and MockMvc tests for `GpxImportServiceTest`, `ActivityControllerTest`, `StreetCoverageServiceTest`, `OsmImportServiceTest`, `CitySegmentImportServiceTest`, `AdminControllerTest`, and expanded `ActivityServiceTest` (deduplication, cycling rejection, `.gpx.gz` decompression, tolerance clamping).
  - Added Flutter unit & widget tests in `api_and_repositories_test.dart`, `pages_widget_test.dart`, and `widget_test.dart` covering `ApiClient`, `MapColorsConfig`, `appReleaseNotes`, `EmptyStateView`, `StreetCheckPage`, `RoutePlannerPage`, `AdminPage`, and responsive `NavigationBar` vs. desktop `NavigationRail` layouts.
- **CI Fix, Pre-Commit Guard & Local Route Consistency (`RouteOptimizerService.kt`, `.gitignore`, `.githooks/pre-commit`):**
  - Anchored `/data/` and `/backend/data/` in `.gitignore` so `mobile/lib/data/release_notes.dart` is tracked by Git instead of being silently ignored and breaking CI `flutter analyze`.
  - Added `.githooks/pre-commit` (enforced via `git config core.hooksPath .githooks`) to block commits containing untracked source/test files or failing backend (`./gradlew test`) / mobile (`flutter analyze --no-fatal-infos && flutter test`) checks.
  - Ordered `RouteOptimizerService.loadSegmentsNear` by PostGIS KNN distance to the start coordinate (`ORDER BY ss.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326) LIMIT 12000`) and bounded open-end search radius (`<= 6500 m`) so dense areas around Start are always loaded first, ensuring `15 km` routes in `Fill local area` expand outward from the `5 km` inner core rather than skipping local streets.

## 2026-12-13 — Version 0.1.1 & Dependency Updates
- Bumped project version from `0.1.0-SNAPSHOT` to `0.1.1-SNAPSHOT` in `backend/build.gradle`, `CONTRIBUTING.md`, and `RUNBOOK.md`.
- Upgraded 26 Flutter dependencies in `mobile/pubspec.lock` via `flutter pub upgrade` (including `file_picker` 13.6.3, `flutter_map` 8.4.0, `geolocator` 14.2.0, `http` 1.7.0).
- Verified Gradle wrapper is at `9.9.2`.
- Improved Activities tab & Activity Map UX:
  - Added configurable `activityTrack` color to `MapColorsConfig` (defaulting to red `#EF4444`) and exposed it in Admin -> Map Layer Colors.
  - Added explicit `Loading route...` and `Loading streets...` indicators in `ActivityMapPage` so the map does not appear empty while loading.
  - Added `COALESCE` fallbacks in `ActivityService.listActivities` (`ST_Intersects(c.boundary, a.geom)` and most-matched `activity_street_coverage` city) so `cityName` is populated even when the start point is outside a city boundary or `cities.boundary` is null.
- Improved Street Check tab:
  - Fixed `StreetCoverageService.getNearbyStreets` to aggregate coverage across all segments of each nearby street (instead of only segments within the search radius), eliminating percentage discrepancies between `Current:` and `Nearby Streets`.
  - Filtered `Nearby Streets` to show only incomplete streets (`coveredRatio < 0.99`), sorted by coverage percentage descending.
  - Moved the `Current:` street card inline to the right of the `Check` button on wide screens (`>= 900px`) to save vertical space.
- Improved Route Optimizer:
  - Made `Start` and `End` fields compact (`210px` on wide screens) and placed them in the same `Wrap` row as the mode dropdown, `Waypoint`, and `Edit` controls.
  - Added `Point-to-point (max streets)` (`point_to_point`) mode in both `RoutePlannerPage` and `RouteOptimizerService` to find the shortest point-to-point route while maximizing covered streets.
- Improved `LifeMapPage` to show the map immediately and load/render activity tracks progressively in batches with a live progress indicator.
- Added custom Spring Boot startup banner (`backend/src/main/resources/banner.txt`) displaying `Streets Tracker`.
- Fixed `RouteOptimizerService` Phase 0 waypoint routing so requested waypoints are always reached instead of stopping early at `maxBudgetM`.
- Added favorite/recent addresses persistence (`route_favorite_addresses`) in `RoutePlannerPage`: found addresses are saved automatically, suggested first in the dropdown, and include a remove button.
- Removed redundant raw coordinate input fields (`Start Lat`, `Start Lon`, `End Lat`, `End Lon`) and their toggle from `RoutePlannerPage`.
- Updated `RouteOptimizerService` when an explicit `End` is set: if the minimum required route exceeds the distance limit, the limit is ignored (`minRequiredM * 1.02`); otherwise the remaining budget is utilized to plan a route close to the limit.
- Added drag-and-drop file upload support (`registerWebFileDrop`) to `BatchUploadPage`.
- Fixed `RouteOptimizerService` segment loading radius and ordering when `End` is set so long point-to-point routes always cover both Start and End on the road graph instead of falling back to a straight line.
- Added `Complete N streets` (`complete_n`) mode in `RouteController`, `RouteOptimizerService`, and `RoutePlannerPage`: closes `N` streets from Start while treating km limit and `End` point as non-binding suggestions.
- Started multi-user preparation: added Flyway migration `V8__activities_user_id.sql` (`user_id BIGINT NOT NULL DEFAULT 1` on `activities`) and `userId` field to `ActivityDto` (no login or foreign keys yet).
- Added `Batch Import` as a dedicated 4th tab in `AdminPage` embedding `BatchUploadPage`.
- Moved routing constants (`routeMaxKm`, `routeSegmentLimit`, `completeNMaxKm`) from hardcoded values in `RouteOptimizerService` into `RuntimeConfigService` and exposed them in `AdminPage` -> `Runtime Parameters`.
- Added multi-user-safe `LifeMap` cache keyed by `userId` in `ActivityService` (invalidated on `ActivitiesImportedEvent` and `deleteActivities`).
- Improved `RouteOptimizerService`: excluded already-completed (`>= 99%`) streets from `progressedStreets`, and added `tolerance` parameter to `/routes/walked-segments` for two-stage (coarse -> fine) loading in `RoutePlannerPage`.
- Added multi-user-safe caches: `GeocodeCache` (LRU 500, 24h TTL) in mobile, `segmentGeometryCache` in `RouteOptimizerService`, and `_walkedCacheKey` in `RoutePlannerPage`.
- Fixed `AppVersionController` APK path fallback (`backend/data/releases/streets-tracker-latest.apk`), `WebConfig` LAN CORS (`allowedOriginPatterns("*")`), and `AndroidManifest.xml` location permissions & cleartext HTTP.
- Fixed `complete_n` loop/repetition bug with 20-street grid regression test in `RouteOptimizerServiceTest`, and added infinite-scroll pagination to `ActivitiesPage`.
- Added automatic backend health polling (every 5s) in `HomeShell`: when the backend comes back online, the UI automatically refreshes all tabs and shows a notification.
- Redesigned `LifeMapPage` and `/api/v1/activities/lifemap/chunks`: streams tracks in chunks of 150 directly onto the map, uses `activityTrack` color, removed `Almost Finished` sidebar, and added tap-to-inspect with multi-activity selector and bold track highlight.
- Added web-triggered `Build Android APK` button (`POST /api/v1/app/android/build` & `/status`) and version/build-date label (`apkBuiltAt`) on `Download Android APK` in `AdminPage`.
- Added Start/End markers for selected activities in `LifeMapPage` and unified activity type labels (`normalizeActivityType`: `WALK`, `HIKE`, `RUN`, `TRAIL RUN`) across `LifeMapPage` and `ActivitiesPage`.
- Added Garmin `.fit` / `.fit.gz` binary file support (`FitParser`, `FitParserTest`) across `ActivityService`, `BatchUploadWatcherService`, `GpxImportService`, and `BatchUploadPage`.
- Enabled `.fit` in `ActivitiesPage` file picker & drop overlay, and added a SnackBar notification when duplicate activities are uploaded.
- Sped up `Activities` loading: removed slow `street_segments` `ST_DWithin` fallback in `ActivityService.listActivities` and reduced initial page size to `50` in `ActivitiesPage`.
- Added `.zip` expansion in `ActivityService.uploadFiles`, `server.tomcat.max-part-count: 10000`, and content-based `.gz` format auto-detection (`.gpx`, `.tcx`, `.fit`) across `ActivityService` and `BatchUploadWatcherService`.
- Added `CODING_GUIDELINES.md` with Kotlin (Spring Boot / PostGIS) and Dart/Flutter best practices.
- Fixed GPX timestamp parsing in `GpxParser` to support ISO-8601 timestamps without timezone offset (e.g. `2026-12-06T14:48:12` from `gpx.py`), falling back to `OffsetDateTime` and `LocalDateTime` (UTC).
- Added the same timestamp parsing fallback to `TcxParser` and updated `ActivityService.uploadFiles` and `BatchUploadWatcherService` to automatically replace existing `started_at IS NULL` records when re-uploading the same file hash.
- Updated `BatchUploadWatcherService` to log and record an error when an activity is skipped due to unsupported or missing `<type>` (keeping `ActivityTypeFilter` strict for `null`/unknown types).
- Added cross-format duplicate detection by `started_at` (±2 seconds) in `ActivityService.uploadFiles` and `BatchUploadWatcherService` so uploading the same activity as `.fit` after `.gpx` (or vice versa) is skipped.
- Optimized `StreetCoverageService` recalculation query to use the `activities.geom` GiST index (`act.geom && ST_Expand(seg.geom, 0.0004)`) and lowered chunk `statement_timeout` to 10s so dense cities like Vienna don't stall.
- Updated `Cities` pagination in `mobile/lib/main.dart` to use even page sizes (`20, 30, 50, 100`, default `20`) to align with the 2-column grid.
- Added automatic street coverage recalculation on activity deletion via `ActivitiesDeletedEvent` (`ActivityService.deleteActivities` -> `StreetCoverageService.onActivitiesDeleted`).
- Updated `Routes` UI in `mobile/lib/route_planner_page.dart`: renamed `Optimize` button to `Generate`, disabled km limit input/slider in `Complete N streets` mode, and enforced `End` point requirement in `Point to point` mode.
- Added `Complete city (Beta)` (`complete_city`) route optimization mode in `RouteOptimizerService` and `RoutePlannerPage` (with km limit disabled), plus unit test in `RouteOptimizerServiceTest`, and set default `Complete N streets` target to `10`.
- Prevented `Walked roads` UI freeze in `RoutePlannerPage` by skipping Stage 2 refinement when `> 800` segments are loaded and relaxing Stage 2 `tolerance` from `0.00001` to `0.00005`.
- Raised `targetStreets` cap in `RouteOptimizerService` (`optimizeRoute` & `optimizeFromSegments`) from `100` to `5000` so `complete_n` and `complete_city` can target large street counts (e.g., 1000).
- Renamed `Routes` action button from `Generate` to `Calculate` in `RoutePlannerPage` and updated `pages_widget_test.dart`.
- Fixed `RouteOptimizerService.optimizeRoute` to pass `requestedStreets` (instead of `null`) to `optimizeFromSegments` when `mode == "complete_city"`.
- Strengthened `localRingScore` in `RouteOptimizerService` (`Fill local area` mode) so the route stays strictly in concentric rings around Start before expanding outward.
- Extracted `RouteModeStrategy` pattern into `RouteModeStrategy.kt` (`CompleteStreetsStrategy`, `MinRepeatStrategy`, `FillLocalAreaStrategy`, `PointToPointStrategy`, `CompleteNStreetsStrategy`, `CompleteCityStrategy`) and wired `RouteOptimizerService` to use `RouteModeStrategies.resolve(mode)`.
- Increased `startBias` in `RouteOptimizerService.findBridgeToUncovered` (`0.5` -> `3.0`) and prioritized `minStartDist * 100.0 + d` over up to 80 candidates when `preferCloseToStart` is enabled so `Fill local area` bridges to the closest uncovered streets to Start first.
- Added low-hanging fruit bonuses (`nearCompletionBonus` up to `1200.0` and `shortStreetBonus` up to `750.0`) for `Fill local area` in `RouteOptimizerService` to prioritize finishing nearby short/almost-completed streets.
- Added sequence numbers (`1, 2, 3...`) alongside direction arrows on calculated routes in `RoutePlannerPage`.
- Fixed `RouteOptimizerService` to not penalize uncovered dead-end segments (so streets like `Zaszkolna` and `Wincentego` are completed) and balanced `findBridgeToUncovered` (`minStartDist * 1.5 + d * 2.0`) to prevent ping-ponging across the map.
- Updated `CityMapPage` to render the map immediately without blocking on a full-screen spinner and skip Stage 2 high-precision track refinement when `> 600` tracks are present.
- Unified `CityMapPage` bottom-left street count badge with the `Completed (100%)` count from `/cities/{id}/details`.
- Added `GET /api/v1/cities/{cityId}/incomplete-segments` (`StreetController`, `StreetCoverageService`) and `In progress` / `0% progress` red-street toggle chips in `CityMapPage`.
- Added `unwalkedStreets` (`To do`) to `CityDetailsDto`, `GET /api/v1/cities/{cityId}/street-geometry`, clickable street highlighting (covered in green, missing in red) in `CityMapPage`, and renamed `0% progress` chip to `To do`.
- Changed `StreetCoverageService.getCityDetails` to require `pct >= 100` (instead of `>= 99`) for `Completed (100%)` streets.
- Added `ShallowEtagHeaderFilter` bean in `StreetsTrackerApplication` for automatic `ETag` / `304 Not Modified` HTTP caching across GET endpoints (alongside existing GZIP compression).
- Fixed `CityMapPage` to center the map camera on the loaded city's tracks via `_mapController.move(...)` once tracks finish loading.
- Added a `Filter streets...` search field to `CityMapPage`'s `Streets` sidebar tab to filter `Completed`, `In progress`, and `To do` streets by name.
- Added `coveredKm` and `totalKm` to `CityStreetProgressDto` (`StreetCoverageService.getCityDetails`) and displayed `coveredKm/totalKm km • pct%` in `CityMapPage`.
- Added `All` / `Completed` / `In progress` / `Not started` category filter chips in `CityMapPage`'s `Streets` sidebar.
- Added `completedStreetsInfo` (with `totalKm`) to `CityDetailsDto` and displayed street lengths for `Completed` streets in `CityMapPage`.
- Bumped frontend version to `0.7.0+7` in `mobile/lib/main.dart` and `mobile/pubspec.yaml`.
- Removed redundant null check (`if (bridge == null) break`) in `RouteOptimizerService` to eliminate Kotlin compiler warning.
- Added `backend/gradle.properties` with Gradle build cache, parallel execution, `2g` heap, and Kotlin incremental compilation to speed up backend builds.
- Added `sharedHttpClient` (`mobile/lib/shared_http_client.dart`) and switched `CityMapPage` and `RoutePlannerPage` to reuse persistent HTTP Keep-Alive connections.
- Replaced full-screen `showDateRangePicker` in `ActivitiesPage._pickRange` with a compact dialog featuring quick presets (`Last 7 days`, `Last 30 days`, `This month`, `This year`) and `showDatePicker` buttons with intuitive month/year selection.
- Optimized `StreetCoverageService` `ST_Buffer` query to buffer clipped activity segments individually with `LEAST(quadSegs, 3)` before `ST_Union` instead of `ST_Buffer(ST_Collect(...))`.
- Tightened `Fill local area` initial ring (`localRingM = 200.0`) and outside-ring penalty (`* 150.0`) in `RouteOptimizerService` to prioritize nearby streets (like `Bagatela`, `Zaszkolna`) over long outward roads.
- Renamed `Complete streets` mode to `Max completion` and moved `Complete city (Beta)` to the end of the mode dropdown in `RoutePlannerPage`.
- Added `onPositionChanged` reload for `Walked roads` in `RoutePlannerPage` so panning the map loads walked segments in the new viewport.
- Added `shortestPath(adjacency, startKey, targetKey)` fallback in `RouteOptimizerService` when `traversedEdges` is empty and an explicit `End` is set so `Point-to-point` always draws a route.
- Added comprehensive 6-mode integration test (`all six routing modes satisfy their core invariants on a mixed grid`) in `RouteOptimizerServiceTest`.
- Added deep-link URL support for `#/activities/<id>` in `main.dart` and `ActivitiesPage` (auto-opens `ActivityMapPage` and syncs browser URL).
- Improved `CityMapPage` loading UX by showing a centered loading indicator until the city's tracks arrive, avoiding an initial jump from the default Kraków coordinates.
- Changed `RoutePlannerPage` variant chips (`V1`, `V2`, `V3`...) from a horizontal `ListView` to a `Wrap` so all variants are visible and clickable.
- Updated `CitiesPage` to distinguish backend connection errors (`Backend is unavailable` + `Retry`) from an actually empty database (`No cities imported yet`), and added 4s auto-retry.
- Replaced `RoutePlannerPage` variant chips `Wrap` with a compact `DropdownButtonFormField<int>` so many variants (`V1..V19+`) don't push the street list off-screen.
- Added `GET /api/v1/admin/segments/summary` (`AdminController`) and a new `Segments` tab in `AdminPage` showing cities, street counts, and segment counts.
- Added SSE route streaming endpoint `GET /api/v1/routes/optimize/stream` (`RouteController`) and progressive chunked route rendering in `RoutePlannerPage` for `complete_city` and large `complete_n` requests.

## 2026-12-17 — Dependency & Library Updates
- **Backend (`backend/build.gradle`):**
  - Updated `org.springframework.boot` from `3.5.8` to `3.5.16`.
  - Updated `org.graalvm.buildtools.native` from `0.10.4` to `1.1.21`.
  - Verified with `./gradlew test`.
- **Mobile (`mobile/pubspec.lock`):**
  - Ran `flutter pub upgrade`, updating 12 transitive dependencies within existing constraints.
  - Verified with `flutter analyze` and `flutter test`.

## 2026-12-18 — Codebase Modularization & Refactoring
- **Mobile:**
  - Extracted application configuration and shared `ValueNotifier`s from `mobile/lib/main.dart` into `mobile/lib/app_config.dart`.
  - Extracted `StreetCheckPage`, `ActivitiesPage`, and `CitiesPage` into `mobile/lib/pages/` (`street_check_page.dart`, `activities_page.dart`, `cities_page.dart`), re-exporting them from `main.dart` for backwards compatibility.
  - Added shared `buildOsmTileLayer()` helper in `mobile/lib/widgets/osm_tile_layer.dart`.
  - Verified with `flutter analyze` and `flutter test` (all 17 tests passing).
- **Backend:**
  - Extracted coverage DTOs from `StreetCoverageService.kt` into `StreetCoverageDtos.kt`.
  - Extracted routing DTOs and graph models from `RouteOptimizerService.kt` into `RouteOptimizerModels.kt`.
  - Verified with `./gradlew test`.

## 2026-12-18 — Performance, Memory & Stability Improvements
- **Backend:**
  - Replaced unbounded `ConcurrentHashMap` for `segmentGeometryCache` in `RouteOptimizerService.kt` with a bounded LRU cache (max 50,000 entries) to cap JVM heap usage.
  - Added explicit HikariCP pool limits (`maximum-pool-size: 10`, `minimum-idle: 2`, `connection-timeout: 10000`, `idle-timeout: 300000`, `max-lifetime: 1800000`) in `application.yml` for connection stability.
  - Verified with `./gradlew test`.

## 2026-12-19 — Recalculation Finalizing Status & Route Mode Scoring Differentiation
- **Coverage Recalculation Status (`backend/`, `mobile/`):**
  - Updated `StreetCoverageService` to set `currentRecalcCity` during deferred-chunk retries and summary view refresh.
  - Updated `AdminPage` to show `FINALIZING` chip when `processed >= total` while the job is still running, and clarified segment label as `segment ID #<id>` to avoid confusion with sequential counts.
- **Route Modes Quality (`backend/`):**
  - Separated scoring weights in `RouteOptimizerService` and `RouteModeStrategy` (`no_repeat`: stronger repetition/u-turn/dead-end penalties; `complete`: stronger same-street and near-completion bonuses).
  - Reduced random `jitter` across all modes (`700.0 -> 80.0` for `complete`/`no_repeat`/`point_to_point`; `150.0 -> 40.0` for `local`/`complete_n`/`complete_city`) so scoring weights drive mode behavior consistently.
  - Replaced hardcoded `edgeIsDeadEnd = false` stub in `EdgeScoringContext` with a real property.
  - Verified all routing unit tests pass (`com.streetstracker.routing.*`).

## 2026-12-19 — Comprehensive Refactoring, Performance, Bug & Route Modes Audit
- **Routing Modes & Optimizer (`RouteModeStrategy.kt`, `RouteOptimizerService.kt`, `RouteOptimizerModels.kt`):**
  - Fixed split OSM segment tracking by keying visited edges on `GraphEdge.edgeKey` (`segmentId:minNode:maxNode`) instead of `segmentId` so walking one block of a long street no longer marks remaining unwalked blocks as repetitions or suppresses bridging.
  - Differentiated `Min repeat` from `Max completion` (`freshBonus`, zero near-completion bonus, high repetition/u-turn/dead-end and bridge penalties) and eliminated `Fill local area` bounce loops by applying `localRingScore` and `shortStreetBonus` only to genuinely uncovered edges (`hasNewWork`).
  - Unified `recordEdge(...)` across Phase 0 waypoints, Phase 1 exploration, bridging, and Phase 2 return paths so `completedStreetSet` and `buildResult()` use consistent graph-level street totals and pre-coverage ratios.
  - Wired live `onChunk` streaming (every 50 edges) and cooperative `isCancelled` abort checks directly into `optimizeFromSegments` and `RouteController.optimizeRouteStream`.
  - Removed `!!` from `shortestPathToNearestUncovered`, parameterized `evaluateRoute` SQL (`ST_GeomFromText(?, 4326)`), removed unused variables/imports, fixed `segmentGeometryCache` synchronization (removed redundant `clear()`), and removed the redundant `targetKey != null` check.
  - Passed `mode`, `variant`, `waypoints`, and `targetStreets` to `GET /api/v1/routes/optimize/gpx`.
- **Coverage Service (`StreetCoverageService.kt`):**
  - Extracted shared `FOOT_ACTIVITY_TYPES_SQL` and `buildCoverageUpsertSql(...)` helper, eliminating 4 duplicated SQL blocks.
  - Switched remaining `seg.geom && ST_Expand(act.geom, 0.0004)` predicates to GiST-indexed `act.geom && ST_Expand(seg.geom, 0.0004)` and replaced remaining `ST_Buffer(ST_Collect(...))` calls with `ST_Union(ST_Buffer(..., ?, LEAST(?, 3)))`.
  - Added `ST_CollectionExtract(..., 2)` / `ST_Multi(...)` safety and `refreshCityCoverageSummaryView()` call in `onActivitiesDeleted`.
- **Mobile Frontend (`route_planner_page.dart`, `cities_page.dart`):**
  - Fixed timer leaks: cancelled `_walkedPanDebounce` in `RoutePlannerPage.dispose()` and `_retryTimer` in `CitiesPage.dispose()`.
  - Fixed `Walked roads` pan reloading to preserve visible segments while loading and accumulate chunks without `O(N²)` list spreading.
  - Optimized SSE route streaming to accumulate in local mutable lists with ~120ms UI flush throttling.
  - Raised `targetStreets` UI clamp from `100` to `5000`, removed two stray duplicate `TextField` widgets accidentally placed inside the map `Stack`, and forwarded `mode`/`variant`/`waypoints`/`targetStreets` when exporting GPX.
- **Tests & Docs (`RouteOptimizerServiceTest.kt`, `HISTORY.md`):**
  - Added regression tests covering `local` bounce prevention, `no_repeat` vs `complete` divergence, split OSM segment coverage accounting, pre-partially-covered street completion, live `onChunk` / `isCancelled`, and parameterized `evaluateRoute` SQL.
  - Removed an accidental duplicate history block in `HISTORY.md`.
- **Admin Segments Tab (`mobile/lib/admin_page.dart`):**
  - Added search by city/country, sorting (`Segments`, `Streets`, `Coverage %`, `Missing`, `Name` with asc/desc toggle), quick filter chips (`All`, `With missing`, `Complete`, `Empty`), per-city coverage % with progress bar, aggregate summary stats, and per-city async coverage recalculation button.
- **Documentation (`SPEC.md`, `ARCHITECTURE.md`):**
  - Documented all 6 Route Optimizer modes (`Calculate` action), `RouteModeStrategy` architecture, `edgeKey` sub-edge tracking, 3-phase routing/bridging flow, and live SSE streaming.
- **City Map Loading Status (`mobile/lib/city_map_page.dart`):**
  - Added live loading stage label under the spinner (`_loadingStage`) and a top-right background-task pill showing active background fetches (`Refining tracks`, `Loading incomplete streets`, `Loading city details & streets`).
  - Added `Completed` toggle chip (`_showCompleted`, enabled by default) next to `In progress` and `To do` so users can hide completed/walked tracks on the city map for clearer analysis.
  - Distinguished `In progress` (`Colors.amber.shade700`) from `To do` (`Colors.red.shade700`) on the city map and its filter chips.
  - Auto-fitted the city map camera to the loaded city boundary (`CameraFit.bounds` with `24px` padding) once `/details` completes.
  - Changed selected activity color in `CityMapPage` to `Colors.purpleAccent`, added `distanceKm` to `CityActivitySummaryDto` and displayed start time (`YYYY-MM-DD HH:mm`) + distance in the `Activities` tab, and renamed the deselect action to `Clear All`.
  - Added deep-link URL support for `#/cities/<id>` in `main.dart` and `CitiesPage` (matching `#/activities/<id>`).
  - Added City Timeline (`GET /api/v1/cities/{cityId}/timeline`, `CityTimelinePointDto`, and `_CityTimelineSheet` in `CityMapPage`) with interactive date slider, Play/Pause animation, daily vs cumulative activities/distance, and progress bar.
  - Added `Fit city`, `Recalculate`, color legend pill, `Almost ≥80%` filter chip, and `In progress` street sorting (`%`, `Left km`, `Name`) in `CityMapPage`, plus pinned favorite cities persisted in `prefs` in `CitiesPage`.
- **LifeMap GPS Anomaly Detector (`mobile/lib/lifemap_page.dart`):**
  - Added a `Detect GPS anomalies` action in `LifeMapPage` scanning loaded tracks for consecutive-point jumps `>= 20 km`, listing offending activities sorted by max jump with zoom-to-track, `Open activity`, and a `Hide on map` toggle.
- **Strava-style Activity Names (`backend/src/main/kotlin/com/streetstracker/gpx/`):**
  - Added `ActivityNameGenerator` (used by `TcxParser` and `FitParser`) to generate `Morning/Afternoon/Evening/Night Walk/Hike/Run/Trail Run` when an activity has only a generic name (e.g. `TCX Walking`, `FIT Activity`, blank), while preserving custom user names.
- **Live App Audit (`PLAN.md`):**
  - Audited `http://localhost:3000/` in Chrome across all 7 top-level tabs (`Street Check`, `Activities`, `Cities`, `Routes`, `LifeMap`, `Strava`, `Admin`) and recorded prioritized bug, data-quality, performance, and UX findings in `PLAN.md` (Phase 7).
- **Phase 7 Audit Fixes (`backend/`, `mobile/`):**
  - Fixed hash routing crash (`onGenerateRoute` / `onUnknownRoute`) and preserved detail deep-link paths (`/activities/<id>`, `/cities/<id>`) in `main.dart`.
  - Aligned `AppVersionController` defaults to `0.7.0` / `7`; cleared stale `currentRecalcCity` / `currentRecalcSegmentId` in `StreetCoverageService.finally`; added `europe/slovenia` to `GeofabrikPbfService`; updated Overpass mirror health icons based on failure rate.
  - Added adaptive polling backoff in `HomeShell`, `AdminPage`, and `StravaSyncPage`, and disabled `Strava` `Start`/`Restart` buttons when unconfigured.
  - Replaced `LifeMap` `ST_DumpPoints` lateral query with single-row `ST_AsGeoJSON(ST_SimplifyPreserveTopology(..., 0.0008))`, eliminated `O(N²)` list spreading, and delayed `FlutterMap` mount until chunk 0 arrives.
  - Added `GET /api/v1/activities/tracks/batch`, batched `ActivitiesPage` mini-map loads (removing 24 N+1 requests), normalized `activityType`, and fixed `km` unit wrapping.
  - Saved/restored last `Start` coordinates before mounting `FlutterMap` in `RoutePlannerPage`, bordered the mode dropdown, widened the distance slider, clarified `StreetCheckPage` initial empty state, shortened multi-language country names & added filter avatar/padding in `CitiesPage`, removed duplicate moon icon in `AdminPage`, and added visible `© OpenStreetMap contributors` attribution on `Street Check`, `Routes`, and `LifeMap`.
- **Release `v0.8.0` (build `8`):**
  - Bumped version across `mobile/pubspec.yaml`, `mobile/lib/app_config.dart`, `backend/src/main/kotlin/com/streetstracker/api/AppVersionController.kt`, and added `v0.8.0` entry to `mobile/lib/data/release_notes.dart`.
- **Dependency Upgrades, Security & Cleanup (`backend/`, `mobile/`):**
  - Upgraded Kotlin plugins from `2.3.0` to `2.3.21` and `springdoc-openapi-starter-webmvc-ui` from `2.8.4` to `2.10.2` in `backend/build.gradle`.
  - Upgraded `cupertino_icons` from `^1.0.8` to `^2.0.0` in `mobile/pubspec.yaml`.
  - Removed the last forbidden `!!` in `GeofabrikPbfService.startDownload` and parameterized `ST_SimplifyPreserveTopology(ss.geom, ?)` in `RouteOptimizerService.getWalkedSegmentsNear`.
  - Removed ~216 lines of dead `_CityTimelineSheet` code from `mobile/lib/city_map_page.dart`.
- **Logging & Monitoring (`backend/`):**
  - Added `RequestLoggingFilter` (`X-Request-Id` propagation, SLF4J MDC `requestId`, slow-request `>= 1000 ms` warnings, and 4xx/5xx logging).
  - Added `GlobalExceptionHandler` (`@RestControllerAdvice`) returning structured `ApiErrorResponse` JSON (`400`/`404`/`500`) and quietly ignoring expected SSE client disconnects.
  - Added `DatabaseStatsHealthIndicator` (`/actuator/health` reporting activity, city, and street segment counts), enabled Actuator liveness/readiness probes & `application=streets-tracker` metric tag, and configured rolling log files (`./data/logs/streets-tracker.log`, 10 MB × 7 days, 100 MB cap) with `[%X{requestId:-}]` pattern in `application.yml`.
  - Added `ObservabilityTest` unit tests and removed unused `LoggerFactory` import from `StreetCoverageDtos.kt`.
- **Route Modes Intensive Stress Test (`RouteModesStressTest.kt`, `PLAN.md`):**
  - Added 5-scenario quantitative benchmark covering all 6 routing modes (`complete`, `no_repeat`, `local`, `point_to_point`, `complete_n`, `complete_city`), variant diversity (V0–V9), pairwise Jaccard similarity, Bielany-like split-arterial topology, and 90%-finished city stubs; recorded full results and 6 root-cause algorithmic improvement proposals in `PLAN.md` (Phase 8).
- **Documentation Sync (`README.md`, `ARCHITECTURE.md`):**
  - Expanded `README.md` (`v0.8.0`) with full feature overview, upgraded tech stack versions, observability/diagnostics section, `CODING_GUIDELINES.md` link, and quick test commands.
  - Updated `ARCHITECTURE.md` with the current state-management approach and new observability layer (`RequestLoggingFilter`, `GlobalExceptionHandler`, `DatabaseStatsHealthIndicator`, rolling logs).
- **Roadmap Expansion (`PLAN.md`):**
  - Added Phase 9 with proposed new features covering route planning & live alerts, historical coverage snapshots & gamification, duplicate merger / log viewer / GPS spike trimmer maintenance tools, and CI/offline/ADR enhancements.
- **Phase 8 & Phase 9 Implementation (`backend/`, `mobile/`, `.github/`, `docs/`):**
  - Implemented all 6 Phase 8 Route Mode improvements (`RouteModeStrategy.kt`, `RouteOptimizerService.kt`) verified by `RouteModesStressTest`: `point_to_point` budget-slack scaling (`1.09 → 5.24 km`), street-level completion bonuses for `complete`, `finishInRingBonus` for `local` (`0 → 3` completed), nearby cul-de-sac priority for `complete_n` (Bielany `N=4`: `825m → 106m`), global nearest-uncovered chaining for `complete_city` (Bielany `4.84 → 4.02 km`, `58.4% → 70.3% new`), and sharper mode separation (Jaccard `0.69–0.75 → 0.55–0.59`).
  - Added `.github/workflows/ci.yml`, `docs/adr/0002-route-optimizer-strategies.md`, Flyway `V9__saved_routes_and_snapshots.sql` (`saved_routes` + `city_coverage_snapshots` auto-upsert), Admin log viewer (`GET /api/v1/admin/logs` + modal), Admin duplicate activity scanner (`GET /api/v1/admin/activities/duplicates` + dialog), GPS spike trimmer (`POST /api/v1/activities/{id}/trim-spikes` + `LifeMap` button), and one-click `Loop` button in `RoutePlannerPage`.
  - Added `GET/POST/DELETE /api/v1/routes/saved`, `POST /api/v1/admin/activities/backfill-names`, `GET /api/v1/admin/cities/anomalies`, `GET /api/v1/admin/stats/overview` (streaks, year-in-review, country summary) with dialogs in `AdminPage`, `Heatmap` overlay on `CityMapPage`, `Almost done` / `Completed` banner alerts & `OfflineStreetCache` in `StreetCheckPage`, and `docs/strava-free-sync.md`.
- **New Tests (`backend/`, `mobile/`):**
  - Added tests for `saved_routes` endpoints in `RouteControllerTest.kt` and `trimActivitySpikes` in `ActivityServiceTest.kt`.
  - Added `mobile/test/new_features_test.dart` covering `OfflineStreetCache`, `CityMapPage` actions, `LifeMapPage` anomaly button, and `StravaSyncPage` disabled unconfigured buttons.
- **Remaining TODOs Completed (`backend/`, `mobile/`, `PLAN.md`):**
  - Added `POST /api/v1/admin/activities/duplicates/resolve` in `AdminController` (with `400`/`404` validation and coverage-safe deletion via `ActivityService.deleteActivities`) and interactive `Keep #1` / `Keep #2` buttons in `AdminPage`'s Duplicate Activities dialog.
  - Aligned `RuntimeConfigService` default `activityListDefaultLimit` to `50` and updated `ActivitiesPage` to read and background-sync the page size from `/admin/config` (cached in `prefs`).
  - Added `RoadTypeBreakdownDto` (`streets.highway` distribution by length) plus optional `elevationGainM`/`elevationLossM` fields in `OptimalRouteDto` / `RouteOptimizerService` and rendered road-type chips (and elevation when present) in `RoutePlannerPage`'s report card.
  - Added `AdminControllerTest.kt` covering `/logs`, `/activities/duplicates`, `/activities/duplicates/resolve`, `/activities/backfill-names`, `/cities/anomalies`, and `/stats/overview` (including streak calculation), plus a `buildRoadTypeBreakdown` test in `RouteControllerTest.kt`.
- **Documentation (`CONTRIBUTING.md`):**
  - Expanded section 3 (`Running Automated Tests & Verification`) with full-suite, backend-only (including single test class, `RouteModesStressTest`, `--no-build-cache --no-daemon`, and stale AOT troubleshooting), frontend-only (`flutter analyze`, `flutter test`), pre-commit hook, and GitHub Actions CI details.
- **Dead-End Return Segment Distinction (`backend/`, `mobile/`):**
  - Added `isDeadEndReturn: Boolean = false` to `RouteSegmentDto` and leaf-peeling `findDeadEndEdgeKeys(...)` in `RouteOptimizerService` so unvisited cul-de-sac return paths (including multi-segment dead-ends) are marked `isDeadEndReturn = true` with `isRepetition = false`.
  - Updated `RoutePlannerPage` to render dead-end return segments in a distinct amber color (`Colors.orangeAccent.shade200`, `3.5px`) and added `Dead-end return` to the map legend.
- **Android APK / File Download (`mobile/`):**
  - Added a lightweight `MethodChannel('com.streetstracker/launcher')` handler in `MainActivity.kt` (`Intent.ACTION_VIEW`) and updated `gpx_downloader_stub.dart` so tapping `Download Android APK` (or GPX export) on Android opens the download URL in the system browser instead of only copying it to the clipboard.
- **Roadmap (`PLAN.md`):**
  - Added a future evaluation item for `Fill local area` (`local`) scoring: scaling `finishInRingBonus` by `streetRemainingUncoveredM` and benchmarking it in `RouteModesStressTest` against long out-and-back arterials.
- **Complete Radius Mode (`backend/`, `mobile/`):**
  - Added `CompleteRadiusStrategy` (`mode = complete_radius`) with optional `radiusMeters` (`100–5000 m`, default `500 m`) in `RouteModeStrategy`, `RouteOptimizerService`, and `RouteController` (`/optimize`, `/optimize/stream`, `/optimize/gpx`). Ignores `End` and km limits, treating border segments outside the radius strictly as connectors.
  - Added `Complete radius` mode option, `Radius (m)` input, disabled km limit, SSE streaming, and a live `CircleLayer` area outline around `Start` in `RoutePlannerPage`.
- **Lighthouse Baseline Fixes (`backend/`, `mobile/`):**
  - Added `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Cross-Origin-Opener-Policy: same-origin`, and `Referrer-Policy: strict-origin-when-cross-origin` headers in `RequestLoggingFilter.kt`.
  - Added `mobile/web/robots.txt` (fixes invalid `robots.txt` fallback across all 7 routes, SEO `91 → 100`), updated `index.html` description/referrer meta tags, and stopped `_initCurrentLocation()` in `RoutePlannerPage` from calling `Geolocator.requestPermission()` automatically on page load.
- **Route Learning Mode MVP (`backend/`, `mobile/`):**
  - Added `RouteLearningService` persisting online contextual weights (`newRewardMultiplier`, `repetitionMultiplier`, `completionBonusMultiplier`, `proximityMultiplier`) per `(mode, densityBucket)` (`rural` / `town` / `city`) to `./data/route_learning.json`.
  - Integrated optional `learningMode` into `RouteModeStrategy`, `RouteOptimizerService`, and `RouteController` (`/optimize`, `/optimize/stream`, `/optimize/gpx`) plus `GET /api/v1/routes/learning/stats` and `DELETE /api/v1/routes/learning/reset`.
  - Added `Learn` toggle chip and learned-profiles dialog in `RoutePlannerPage`, plus `RouteLearningServiceTest.kt`.
- **`complete_radius` Boundary Coverage Fix (`backend/`):**
  - Changed `RouteOptimizerService` radius filtering from midpoint-only to any-vertex matching with a `+35 m` border grace margin (and `+350 m` connector search buffer) so streets entering/exiting the circle (e.g., border streets and `Rędzina`) are included and completed smoothly instead of being dropped.
- **Separate `deadEndReturnKm` in Route Report (`backend/`, `mobile/`):**
  - Added `deadEndReturnKm: Double = 0.0` to `OptimalRouteDto` and excluded unvisited dead-end return edges from `repetitionKm` in `RouteOptimizerService.buildResult(...)`.
  - Displayed `Dead-end: X.XX km` alongside `Repeat` in the `RoutePlannerPage` summary panel whenever `deadEndReturnKm > 0`.
- **Optional End Point in `complete_radius` (`backend/`, `mobile/`):**
  - Enabled optional `endLat`/`endLon` routing in `Complete radius` mode (in `RouteOptimizerService` and `RoutePlannerPage`).
- **Learning Mode Improvements (`backend/`):**
  - Added mode-aware reward scoring (`computeScore`) excluding unavoidable `deadEndReturnKm`, adaptive exploration decay (`0.20 → 0.12 → 0.05` by sample count), and `POST /api/v1/routes/learning/feedback` for explicit thumbs-up/down reinforcement.
  - Added rich context buckets (`density:coverage`, e.g., `town:mid`), same-point A/B baseline comparison in `RouteOptimizerService`, offline trainer test (`RouteLearningOfflineTrainerTest.kt`), and 👍/👎 feedback buttons in `RoutePlannerPage`.
- **Single-Command Docker Compose Deployment (`docker-compose.yml`, `backend/Dockerfile`, `mobile/Dockerfile`, `mobile/nginx.conf`):**
  - Added multi-stage Dockerfiles for `backend` (Spring Boot JAR) and `frontend` (Flutter Web built with same-origin `API_URL=/api/v1` behind nginx with SSE-safe `/api/` proxying to `http://backend:8080/api/`), plus Postgres healthcheck and `depends_on` ordering so `docker compose up -d --build` starts the entire stack in one command.
- **Performance Fix for `/api/v1/routes/walked-segments` (`RouteOptimizerService.kt`, `route_planner_page.dart`):**
  - Added `ss.geom && ST_MakeEnvelope(...)` geometry GiST index pre-filter before `::geography` distance check and replaced `ST_SimplifyPreserveTopology` with `ST_Simplify` to eliminate 1–2s slow queries.
  - Switched `RoutePlannerPage._loadWalkedSegments` to a single-pass `tolerance: 0.00008` load with coarser `cacheKey` (`~110m`) so panning across dense areas stops cancelling in-flight loads and rendering stale segments.
- **Fix Infinite Dead-End Bridge Loop (`RouteOptimizerService.kt`):**
  - Stopped the main routing loop immediately when `shortestPathToNearestUncovered` returns a bridge containing no unvisited uncovered edges (`coveredRatio < 0.9`), preventing routes in `complete_radius`/`complete_city` from bouncing up to the 150 km safety cap (`147.93 km`).
- **Pre-Public Release Review & Cleanup:**
  - Removed stray unrelated `summary_task1.md` file from the repository root, added MIT `LICENSE`, and updated `README.md` with the 7 routing modes (including `Complete radius` and `Learning Mode`), `Dead-end return` reporting, and one-command `docker compose up -d --build` instructions.
- **Durable Route Learning Persistence (`V10`, `RouteLearningService.kt`):**
  - Added atomic `.tmp` → `.json` writes with automatic `.bak` backup recovery and PostgreSQL backup table (`V10__route_learning_profiles.sql`) so learned weights survive accidental file deletion or corruption.
- **Stop Multi-Step Bridge Cycles (`RouteOptimizerService.kt`):**
  - Replaced single-previous `lastBridgeKey` check with `seenBridgeKeys` set plus a `stepsSinceNewWork >= 40` circuit breaker so A→B→A→B cycles in `complete_radius`/`complete_city` can never inflate routes to ~150 km.
- **Observability & Performance Profiling (`application.yml`, `monitoring/prometheus.yml`):**
  - Enabled Micrometer HTTP latency histograms, `p50`/`p95`/`p99` percentiles, and SLO buckets (`50ms`–`5s`), increased rolling log retention (`20MB` × `14d`, `200MB` cap), and updated Prometheus to scrape `backend:8080` every `10s`.
- **Prevent Long Outbound Tails in `complete_radius` (`RouteOptimizerService.kt`):**
  - Kept segments touching `radius + 35 m` as targets only when their midpoint stays within `radius + 100 m`, preventing long arterials like `Obrony Tyńca` from pulling the route far outside the chosen circle.
- **Roadmap (`PLAN.md`):**
  - Added a TODO item for adding app screenshots and an optional short demo video/GIF to `README.md` for the public GitHub showcase.
- **Docker Image Size Optimization (`backend/`, `mobile/`):**
  - Added `backend/.dockerignore` and `mobile/.dockerignore` to shrink build contexts, switched backend Dockerfile to `eclipse-temurin:21-jdk-alpine` / `eclipse-temurin:21-jre-alpine` with container-aware JVM memory flags (`-XX:MaxRAMPercentage=75.0`), and limited frontend build context copies to `lib/`, `web/`, and `analysis_options.yaml`.
  - Switched `backend/Dockerfile` builder stage to `gradle:jdk21-alpine` (avoids needing gitignored `gradle-wrapper.jar`).
- **Documentation Sync (`RUNBOOK.md`, `ARCHITECTURE.md`):**
  - Fixed leading typo (`jesli`) in `RUNBOOK.md`, documented one-command `docker compose up -d --build` deployment and `route_learning_profiles` (`V10`) durability, and updated `ARCHITECTURE.md` with Prometheus `p50`/`p95`/`p99` latency histograms, `20MB × 14d` log retention, and `RouteLearningService`.
- **Docker Build Speed & `jlink` Runtime Optimization (`backend/Dockerfile`):**
  - Added a dedicated `gradle dependencies --no-daemon` cache layer before `COPY src ./src` and built a minimal stripped `jlink` JRE on `alpine:3.20` (replaces full `eclipse-temurin:21-jre-alpine`, cutting final image size significantly).
  - Added Docker Compose clean-machine prerequisites checklist to `RUNBOOK.md`.
- **Grafana Idle Optimization (`docker-compose.yml`):**
  - Disabled Grafana analytics, update checks, news feed, and unified/legacy alerting engines (and set `GF_LOG_LEVEL=warn`) to reduce idle CPU, RAM, and thread/PID count.
  - Moved `grafana` to optional Compose profile `monitoring` (`docker compose --profile monitoring up -d grafana`) so default `docker compose up -d` skips it.
  - Added `healthcheck` probes to `backend` (`/actuator/health/readiness`) and `frontend` (`/`), `depends_on: condition: service_healthy`, and `mem_limit` caps (`postgres: 1g`, `backend: 1g`, `frontend: 128m`, `prometheus: 512m`).

## 2026-12-20
- **Batch Upload Drag-and-Drop (`mobile/lib/web_drop_web.dart`):**
  - Allowed `.fit`, `.zip`, and `.gz` (including `.fit.gz`, `.gpx.gz`, `.tcx.gz`) in the web drag-and-drop filter so dropped FIT files are no longer silently ignored; aligned with the file picker, drop overlay label, and `BatchUploadWatcherService`.
- **Diagnostics (`CityAutoDiscoveryService.kt`, `OsmImportService.kt`):**
  - Included exception class name, message, and cause class/message (plus stack trace for auto-discovery failures) instead of bare `ex.message` / `"Unknown error"` when Nominatim or Overpass requests fail.
- **Backend Container DNS Fix (`backend/Dockerfile`, `docker-compose.yml`):**
  - Switched runtime stage from custom `jlink` on `alpine:3.20` to `eclipse-temurin:21-jre-alpine` (keeping `-Djava.net.preferIPv4Stack=true`) and added explicit upstream DNS servers (`1.1.1.1`, `8.8.8.8`) to the `backend` service after diagnosing 5s timeouts / `No answer` responses on `127.0.0.11` causing `UnresolvedAddressException` for Nominatim/Overpass.

## 2026-12-21 — Batch Upload In-Progress Feedback for Large ZIP Packages
- **Origin:** User request (uploading a large ~200 MB ZIP file appeared stalled or failed after submission).
- **Changes (`mobile/lib/batch_upload_page.dart`):**
  - Added `_uploading`, `_uploadingFileCount`, `_uploadingTotalBytes`, and `_uploadError` state fields.
  - Switched `LinearProgressIndicator` to indeterminate mode while uploading or running with zero counted items.
  - Added explicit in-progress status rows with a `CircularProgressIndicator` during upload (showing file count and size in MB), during processing (`Processing in progress...`), and when files are queued (`pending > 0`).
  - Disabled action buttons (`Add Files to /upload`, `Run Now`, `Retry Errors`, `Clear All Files`) while an upload is active and surfaced HTTP/network upload errors explicitly instead of failing silently.

## 2026-12-22 — Built-in Spring Boot MCP Endpoint (MVP)
- **Origin:** User request to implement an MCP MVP inside the Spring Boot backend (Option B).
- **Changes:**
  - Added `backend/src/main/kotlin/com/streetstracker/mcp/McpController.kt` exposing a lightweight, GraalVM-friendly JSON-RPC 2.0 Streamable HTTP endpoint at `POST /mcp` (`initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call`).
  - Added `backend/src/main/kotlin/com/streetstracker/mcp/McpToolService.kt` with 6 read-only MVP tools: `get_city_coverage`, `count_activities`, `list_recent_activities`, `get_activity_streets`, `get_nearby_streets`, and `get_batch_upload_status`.
  - Added unit tests in `backend/src/test/kotlin/com/streetstracker/mcp/McpControllerTest.kt`.
  - Zero new external dependencies required (uses existing Spring Web + Jackson).

## 2026-12-22 — MCP Documentation
- Added [docs/MCP.md](docs/MCP.md) documenting the built-in Spring Boot MCP endpoint (`POST /mcp`), all 6 read-only tools, payload caps/performance notes, Antigravity `mcp_config.json` setup, and PowerShell verification examples.

## 2026-12-23 — Post-Import Pipeline, Alerts, Duplicate Detection, Map Tiles & Complete-Radius Routing
- Added sequential debounced `ImportPipelineService` and bounded `AppAlertService` ring buffer (`GET /api/v1/admin/alerts`, `GET /api/v1/admin/pipeline/status`, plus MCP tools `get_recent_alerts` and `get_pipeline_status`).
- Expanded MCP server (`docs/MCP.md`) to 13 read-only tools with bounded payloads and payload-size metadata.
- Switched shared map tile layer to CartoDB Voyager with OpenStreetMap fallback (`mobile/lib/widgets/osm_tile_layer.dart`).
- Improved duplicate activity detection (`<= 15s` sargable `BETWEEN` range, `<= 5%` distance, `ST_StartPoint <= 100 m`, `ST_HausdorffDistance <= 0.001`), added bulk delete actions (`Delete All Old` / `Delete All New` / `Delete All`) with immediate progress bars, added `DELETE /api/v1/activities/all`, and ignored `*.lock` / `*.lockfile`.
- Fixed `BatchUploadWatcherService` format-aware parse errors and per-entry ZIP/GZ extraction error logging.
- Fixed `RouteOptimizerService` bridge ping-pong loop (appending the target uncovered edge to returned bridges), tightened `complete_radius` border margins (`+25 m` / `+50 m` with `>= 50%` points inside and `< 0.99` completion threshold), reduced bridge start-bias (`minStartDist * 0.25 + d * 3.0`) to cut repetition at large radii, added draggable radius resize handle + slider, and hid unused distance controls in unlimited modes.
- Added clickable city map links in `City Boundary Anomalies`, color-coded `Server Logs`, and explicit progress/error feedback for `Merge Duplicate Cities` and `Backfill Activity Names`.

## 2026-12-23 — City Boundary Enforcement, Mode Goal Tests & City Border (Beta) Mode
- Enforced `s.city_id = ?` inside `RouteOptimizerService.loadSegmentsNear` for `complete_city` so routes stay inside the start point's city instead of leaking into neighboring cities.
- Added `RouteOptimizerModesGoalTest` covering `complete_n`, `complete_radius`, `complete_city`, `complete`, `nearest`, `max_new`, and `city_border`.
- Added the `city_border` (**City border (Beta)**) MVP route mode at the end of the Routes dropdown, rotating the city's exterior boundary ring (`ST_ExteriorRing`) to start near the selected Start point.

## 2026-12-23 — Release v0.9.0
- Aligned backend (`backend/build.gradle`) and frontend (`mobile/pubspec.yaml`, `mobile/lib/data/release_notes.dart`) versions to **`0.9.0`**.
- Updated release documentation and tagged `v0.9.0` on GitHub.

## 2026-12-25 — Multi-User Authentication & Admin User Management
- Added `V10__users_and_auth.sql` with `users` and `user_sessions` tables (random-salted `PBKDF2-HMAC-SHA256` password hashes with 310,000 iterations; opaque bearer session tokens stored as SHA-256 hashes with 30-day TTL).
- Added `PasswordHasher.kt`, `AuthService.kt`, `AuthController.kt`, and `AdminUsersController` (`/api/v1/auth/{register,login,logout,me}` and admin-only `/api/v1/admin/users` CRUD). First registered user is bootstrapped as `ADMIN`.
- Added Flutter `AuthState` (`mobile/lib/services/auth_service.dart`) and `AuthPage` (`mobile/lib/pages/auth_page.dart`) for sign-in and account creation.
- Added `AuthFilter.kt` to enforce `401 Unauthorized` on all `/api/v1/` endpoints except public auth, health, and app version routes.
- Added `V12__street_coverage_per_user.sql` making `street_coverage` per-user (`(user_id, segment_id)`) and ensuring `user id = 1` always holds the `ADMIN` role.
- Scoped activities list/count/upload/LifeMap, city coverage summaries, and Admin Segments summary by authenticated `user_id`; added browser `AutofillGroup` support on `AuthPage`.
- Added `docker-compose.native.yml` override, optimized JVM and GraalVM Dockerfiles (non-root user, healthcheck `wget`, Gradle dependency caching), and added Flutter/Dart rules to `AGENTS.md`.
- Added `AuthFilterTest.kt` unit tests covering public allowlist, 401 rejection, and valid bearer token forwarding.

## 2026-12-26 — Per-User Coverage SQL Fix, Complete Auth Headers Audit, Dynamic Build Time & Security Hardening
- **Per-user coverage recalculation (`StreetCoverageService.kt`):**
  - Updated `buildCoverageUpsertSql` to group by `act.user_id` and upsert on `ON CONFLICT (user_id, segment_id)` (matching `V12__street_coverage_per_user.sql`), resolving `bad SQL grammar` errors on every recalc chunk.
  - Wrapped the cosmetic `currentRecalcCity` lookup in `runCatching { ... }.getOrNull()` so transient Postgres I/O disconnects no longer abort the entire recalculation job.
- **Auth header coverage across Flutter Web/mobile:**
  - Wired `AuthState.authHeaders()` into `cities_page.dart` (`/cities/discover`, `/cities/discover/status`, `/coverage/recalculate`, `/coverage/status`, `/coverage/stop`), `admin_page.dart` (all remaining button actions), `route_planner_page.dart` (`/routes/optimize`, `/routes/optimize/stream`, `/routes/learning/*`, `/routes/evaluate`, `/routes/cities-near`, walked roads overlay), `city_map_page.dart` (tracks & `/cities/{id}/timeline`), `street_check_page.dart`, and `ApiClient.getJson()`.
  - Added shared `mobile/lib/services/auth_http.dart` helpers (`authGet`, `authPost`, `authPut`, `authPatch`, `authDelete`).
- **Dynamic OS-independent `BUILD_TIME` (`mobile/lib/main.dart`, `mobile/lib/app_config.dart`, `mobile/tool/run_web.dart`):**
  - Displayed `appBuildTime` under `v$appVersion` in the bottom-left `NavigationRail` using `FittedBox(fit: BoxFit.scaleDown)` with tooltip.
  - Replaced hardcoded timestamp default with `'dev'` and added cross-platform `dart run tool/run_web.dart` launcher injecting `BUILD_TIME` automatically.
- **Users `last_login_at`, Strava isolation & Route heuristic:**
  - Added `V15__users_last_login_at.sql` and updated `AuthService.kt` + `AdminPage` (`Users` tab) to persist and display `Last login` timestamps.
  - Scoped `StravaSyncService.kt` `file_hash` duplicate checks and inserts by `user_id`.
  - Scaled `finishInRingBonus` in `LocalStrategy` (`RouteModeStrategy.kt`) by `streetRemainingUncoveredM` and closed remaining `PLAN.md` items.
- **Security hardening:**
  - Capped `PasswordHasher.verify()` iterations (`MAX_ITERATIONS = 2_000_000`), added `Cache-Control: no-store` / `Pragma: no-cache` on `AuthFilter` `401` responses, and reused `AuthRequestHelper.currentUser(request)` inside `AdminUsersController.requireAdmin`.

## 2026-12-26 — Release v0.9.1, Batch Import Overhaul, Per-User MCP Tools & Coverage Consistency
- **Release `v0.9.1` (build `10`):**
  - Bumped versions across `backend/build.gradle`, `AppVersionController.kt`, `mobile/pubspec.yaml`, `mobile/lib/app_config.dart`, and added `v0.9.1` notes to `mobile/lib/data/release_notes.dart`.
  - Configured stable `archiveFileName = 'streets-tracker.jar'` for `bootJar` in `backend/build.gradle`.
  - Documented GitHub Flow branching/release workflow in `AGENTS.md`.
- **MCP per-user tools (`McpToolService.kt`, `ActivityService.kt`):**
  - Added `list_users` and `count_user_activities` (supports `username`/`userId` defaulting to `userId = 1`, plus optional `year` or `from`/`to` date range).
- **Batch Import performance, controls & diagnostics (`BatchUploadWatcherService.kt`, `ImportController.kt`, `batch_upload_page.dart`):**
  - Added parallel file parsing on bounded virtual threads (`Semaphore(8)`), chronological sorting, and per-user `HashSet<String>` preload of existing `file_hash` values.
  - Added `OTHER`/missing activity heuristic (`< 25 km`, avg speed `< 6 km/h` incl. pauses) with `WARN` logging, `endedAt` extraction in both `GpxParser.kt` and `TcxParser.kt`, and detailed rejection diagnostics (`distance`, `elapsed`, `avgSpeed`).
  - Added live status counters (`Processing`, `Added`, `Ignored`, `Duplicated`), `Elapsed` + `Speed (act/s)`, and `Stop` button (`POST /api/v1/batch-upload/stop`).
- **Consistency, Observability, Auth & UI polish:**
  - Fixed `getCityCoverageSummaries` in `StreetCoverageService.kt` to aggregate coverage per street before counting `covered_streets` (`>= 0.995`), matching `CityMapPage`.
  - Wired HTTP `401` and `5xx` recording into `AppAlertService` inside `RequestLoggingFilter.kt`.
  - Grouped **Admin → Tasks & Logs** actions into **Data Maintenance**, **Diagnostics & Statistics**, and **Danger Zone** cards; cleaned up APK button label.
  - Cached `auth_user` on `login()`/`register()` and kept the session active across transient backend restarts/`5xx` in `auth_service.dart`.
  - Enabled JaCoCo in `backend/build.gradle` and added unit tests in `ActivityTypeFilterTest.kt` and `mobile/test/auth_service_test.dart`.

## 2026-12-26 — Full Audit & Phase 1 (P0 Quick Wins)
- **Live & Codebase Audit:** Completed full read-only audit across `http://localhost:3000/`, live MCP status, backend Kotlin/PostGIS, Route Optimizer/Valhalla, and Flutter/Dart (`mobile/lib/`).
- **Backend P0 Fixes:**
  - `BatchUploadWatcherService.kt` & `ActivityService.kt`: inserted `resolvedType` (`"walking"` for rescued `OTHER`/missing) instead of raw `parsed.activityType`, guarded `avgKmh` log when `elapsedSec == 0`, used cached `batchUserId` consistently, tracked `batchProcessing` around each candidate, froze `batchFinishedAtMs` in `finally`, added newly inserted hashes to `existingHashes`, incremented `batchDuplicated` for exact-hash duplicates, and capped `recentErrors` at `MAX_RECENT_ERRORS = 50`.
  - `GpxParser.kt`: mapped Strava numeric `<type>` codes (`1`=`ride`, `4`=`hike`, `9`=`run`, `10`=`walk`, `53`=`virtualrun`), validated finite lat/lon bounds, and closed `XMLStreamReader` in `finally`.
  - `ActivityTypeFilter.kt`: guarded `sqrt(a)` and `sqrt(1.0 - a)` with `.coerceAtLeast(0.0)`.
  - Added unit tests in `GpxParserTest.kt` and `BatchUploadWatcherServiceTest.kt`.
- **Frontend P0 Fixes:**
  - Wired `AuthState.authHeaders()` into the remaining unauthenticated endpoints across `activity_map_page.dart`, `admin_page.dart`, `lifemap_page.dart`, `strava_sync_page.dart`, `pages/activities_page.dart`, `pages/cities_page.dart`, `pages/street_check_page.dart`, and `services/api_client.dart`; removed the redundant discarded `/streets/{id}/geometry` call in `street_check_page.dart`.
  - Fixed `_openLogsDialog` infinite loop (`startedLoad` guard + `ctx.mounted`), `_triggerApkBuild` status check & bounded error exit, `_schedulePoll` `.startsWith('running')` / lowercase PBF status checks, `_SegmentsTab` `coveredStreets` ratio, and `_openCityAnomaliesDialog` `coveredLengthM` in `admin_page.dart`.
  - Fixed `CitiesPage._isError` mutability + error handling on segment import, `BatchUploadPage` `total` including `_processing`, `ActivitiesPage` deferred `_loadMoreActivities()` via `addPostFrameCallback`, and `ActivityMapPage` `mounted` guard.
  - Fixed `RoutePlannerPage`: stopped `_onAddressChanged` from aborting optimization, enabled mode-specific loading messages, cleared `_routeSegments` on Edit tap, flattened `FlutterMap.children` radius layers with `cos(lat)` scaling, removed nullable force-unwraps on distance summary, and keyed `DropdownButtonFormField` for variant history sync.

## 2026-12-26 — Performance Optimization (Import, Discovery, Coverage, Routes, LifeMap) & Frontend UX Polish
- **Activity Import & LifeMap (`ActivityService.kt`, `BatchUploadWatcherService.kt`):**
  - Preloaded `existingHashes` once per `uploadFiles()` batch (adding newly inserted hashes immediately) to replace per-file `SELECT COUNT(*)` duplicate lookups.
  - Replaced 4 repeated `ST_GeomFromText(?, 4326)` parses in fuzzy-duplicate SQL with a single `WITH candidate AS (...)` CTE in both `ActivityService.kt` and `BatchUploadWatcherService.kt`.
  - Added `ST_RemoveRepeatedPoints(geom, 0.00005)` before `ST_SimplifyPreserveTopology` and precision `5` on `ST_AsGeoJSON` in `getLifeMapChunks` / `getLifeMapTracks`, cutting chunk payload bloat without visual quality loss.
- **City Discovery (`CityAutoDiscoveryService.kt`):**
  - Reused a single `RestClient` with `5s` connect / `10s` read timeouts instead of creating one per cell.
  - Preloaded `city_discovery_cells` once per run to avoid N per-cell DB round-trips, pre-filtered `act.geom IS NOT NULL` via CTE, fixed `Locale.ROOT` formatting on cell keys, fixed failure logging to use per-cell `resolvedCityForCell` instead of stale `currentCity`, and corrected KDoc (`~1.1km`).
- **Coverage & Database Indexes (`StreetCoverageService.kt`, `V16__performance_indexes.sql`):**
  - Deduplicated `ST_CollectionExtract(ST_Intersection(...), 2)` in `buildCoverageUpsertSql` using `CROSS JOIN LATERAL` so GEOS intersection runs once per segment instead of twice.
  - Added `V16__performance_indexes.sql` (`street_coverage(segment_id)`, partial `street_segments(osm_way_id)`, partial `activities(external_id)`, and `activities(user_id, started_at DESC NULLS LAST, id DESC)`).
- **Route Optimizer & Valhalla (`RouteOptimizerService.kt`, `ValhallaMapMatchingService.kt`):**
  - Added GIST bounding-box pre-filter (`ss.geom && ST_MakeEnvelope(...)`) before `ST_DWithin(ss.geom::geography, ...)` in `loadSegmentsNear` and capped `ST_AsGeoJSON(ss.geom, 6)`.
  - Replaced unbounded `segmentCache` (`ConcurrentHashMap`) with a bounded LRU cache (`64` entries).
  - Reused a single `RestClient` with `5s` connect / `30s` read timeouts in `ValhallaMapMatchingService` and fixed `decodePolyline6` bounds checking.
- **Frontend UX & Polling Polish (`mobile/lib/`):**
  - Consolidated `/health` polling via `ValueNotifier<bool>` shared between `HomeShell` and `BackendStatusBanner`.
  - Parallelized `AdminPage._loadTasks()` with `Future.wait`, added status `Chip` to `City Auto-Discovery`, and expanded `Overpass Mirrors Health` card to full width.
  - Replaced O(N²) `_completedStreetsInfo.any/firstWhere` lookups inside `CityMapPage.build()` with a `Map<String, double>`.
  - Added thousand-separator formatting (`_fmtInt`, `_fmtKm`) in `CitiesPage`, full upload format list in `ActivitiesPage`, color-coded status chips and secret visibility toggle in `StravaSyncPage`, `SingleChildScrollView` + password visibility toggle in `AuthPage`, `targetPlaceNotifier` clearing + `cos(lat)` arrow bearings + bounded legend in `RoutePlannerPage`, and updated stale doc comment in `osm_tile_layer.dart`.

## 2026-12-26 — Code Cleanup
- **Backend (`Kotlin`):**
  - Removed unused `ConcurrentHashMap` import from `RouteOptimizerService.kt` and unused `ActivitiesImportedEvent` import + redundant FQN from `CityAutoDiscoveryService.kt`.
  - Cleaned up `RouteController.kt`: imported `DeleteMapping`/`PathVariable` instead of FQNs and returned `404 Not Found` from `DELETE /api/v1/routes/saved/{id}` when no row was deleted.
- **Frontend (`Flutter / Dart`):**
  - Reused shared `buildOsmTileLayer()` helper in `activity_map_page.dart` (fixes inconsistent `userAgentPackageName`).
  - Disposed all 4 `MapController` instances (`city_map_page.dart`, `lifemap_page.dart`, `route_planner_page.dart`, `pages/street_check_page.dart`).

## 2026-12-26 — Behavioral Consistency Fixes
- **Backend:**
  - `AuthService.findUserByToken`: returned `lastLoginAt`, `activitiesCount`, and `storageBytes` consistently with `listUsers()` (previously `GET /api/v1/auth/me` returned nulls/zeros).
  - `ActivityService.countActivities`: filtered date ranges using `COALESCE(started_at, imported_at)` matching `listActivities()`.
  - `ActivityService.uploadFiles`: reported `expanded.size` in `ImportSummary` (counting extracted ZIP entries instead of raw archive count).
  - `AdminController.mergeDuplicateCities`: grouped by `(LOWER(name), LOWER(COALESCE(country, '')))` so distinct cities sharing a name across countries are never merged.
  - `FitParser.kt`: preserved missing/unknown sport codes as `null` (so `ActivityTypeFilter` applies consistently across GPX/TCX/FIT) and populated `endedAt`.
- **Frontend:**
  - `AuthState.logout()`: cleared cached `auth_user` alongside `auth_token`.
  - Unified street-completion threshold to `0.995` in `activity_map_page.dart` and `pages/street_check_page.dart` (matching backend `getCityCoverageSummaries`).
  - `StreetCheckPage`: aligned radius drag clamp (`50..20000`) with text input, applied `cos(lat)` + `pow(2, zoom)` drag scaling, and wrapped banner text in `Flexible`.
  - `main.dart`: added `/#/street-check` alias for `'streets'`, wrapped `onGenerateRoute` / `onUnknownRoute` in `SelectionArea`, and honored pre-set `tabIndexNotifier.value` in `HomeShell.initState()`.

## 2026-12-26 — Project Documentation Sync
- Updated `README.md`, `RUNBOOK.md`, `ARCHITECTURE.md`, `SPEC.md`, `PLAN.md`, and `LEARNING_DART.md` to reflect `v0.9.1`, Java 25, stable `streets-tracker.jar`, `V16__performance_indexes.sql`, 6 Admin tabs, unified `0.995` completion threshold, Strava numeric GPX `<type>` codes, Phase 10 audit fixes/optimizations/backlog, and Dart lifecycle/notifier patterns.

## 2026-12-27 — Complete City Progress Indicator in Route Optimizer
- **Backend (`RouteOptimizerModels.kt`, `RouteOptimizerService.kt`):** Added optional `cityTotalStreets`, `cityCompletedBefore`, `cityCompletedAfter`, `cityProgressBeforePct`, and `cityProgressAfterPct` fields to `OptimalRouteDto`, computed for `complete_city` using the unified `>= 0.995` street-completion threshold.
- **Frontend (`mobile/lib/route_planner_page.dart`):** Displayed a top-right `City: X% → Y% (before → after / total)` badge above `Walked roads` in `complete_city` mode (green when projected progress is `>= 99.95%`, amber warning otherwise).

## 2026-12-27 — Route Planner Memory & Render Performance Improvements
- Merged consecutive route segments sharing the same `(isRepetition, isDeadEndReturn)` style via `_mergeRouteSegments(...)` so CanvasKit renders dramatically fewer `Polyline` objects on large `complete_city` / `complete_radius` routes with identical visuals.
- Capped `_routeHistory` to `_maxRouteHistory = 5` entries to stop unbounded retention of multi-MB JSON payloads in browser RAM.
- Increased SSE chunk flush cadence from `120 ms` to `250 ms` and stopped quadratic full-list copying of `streamedPoints` during live route streaming.

## 2026-12-27 — Fix `complete_city` Stopping Below 100%
- **Root causes fixed:**
  - `CompleteCityStrategy` (`RouteModeStrategy.kt`): disabled `distToStartPenaltyMultiplier` (`0.0`, previously `1.2 × dStart` pushed distant uncovered streets negative across large cities like Kraków), raised `newWorkCoveredThreshold` to `0.995`, and returned `false` from `isGoalReached(...)` so it never aborts early before all city streets are visited.
  - `RouteOptimizerService.kt`: aligned `cityIncompleteCount`, `recordEdge`, and `buildResult` pre-covered checks to `0.995` (preventing `[0.99, 0.995)` streets from falling through the crack); scaled `maxSteps` to `maxOf(5000, segments.size * 6)` and `maxStepsSinceNewWork` to `5000`; stopped `seenBridgeKeys` from prematurely terminating `complete_city`; and added `jumpToNearestDisconnectedUncovered()` to bridge disconnected OSM street islands with a straight-line connector and warning so projected coverage reaches **100%**.
- **Test:** Added `complete_city reaches 100 percent across disconnected islands and near-done streets` in `RouteOptimizerServiceTest.kt`.

## 2026-12-27 — Scope All Route Optimizer Coverage Joins by `user_id`
- **Root cause:** After fixing `complete_city` islands/penalties, live Kraków still stopped at `80.3% (2242 / 2791)` despite connecting all 69 disconnected islands. All 5 `street_coverage` joins in `RouteOptimizerService.kt` lacked `AND sc.user_id = ?`, causing rows from both `daniel` (`id=1`) and `strava` (`id=3`) to duplicate `GraphSegment` lengths and halve computed street completion ratios.
- **Fix (`RouteOptimizerService.kt`, `RouteController.kt`):** Passed `AuthRequestHelper.currentUser(request)?.id ?: 1L` through `/optimize`, `/optimize/stream`, `/optimize/gpx`, `/walked-segments`, and `/evaluate`; added `AND sc.user_id = ?` to `cityIncompleteCount`, `getWalkedSegmentsNear`, `evaluateRoute`, `loadAllSegmentsForCity`, and `loadSegmentsNear`; included `u:$userId` in `segmentCache` keys; and logged a diagnostic warning with sample missing street names if `complete_city` ever finishes below `100%`.

## 2026-12-27 — Route Disconnected `complete_city` Islands via Valhalla Pedestrian Paths
- Live Kraków jumped to **`99.6% (589 → 2781 / 2791)`** after fixing `user_id` scoping, with 65 disconnected street islands previously drawn as straight-line red connectors over rivers/fields.
- Updated `jumpToNearestDisconnectedUncovered()` in `RouteOptimizerService.kt` to route disconnected island jumps via `ValhallaMapMatchingService.routePedestrian(...)` (with lazy tile availability check and honest straight-line fallback warning only when Valhalla is unavailable).
- Added unit test verifying Valhalla intermediate pedestrian path points are used when bridging disconnected islands.

## 2026-12-27 — Forbid Straight-Line Fallback Links in `complete_city`
- Removed the straight-line fallback connector from `jumpToNearestDisconnectedUncovered()` in `RouteOptimizerService.kt`: disconnected street islands are now bridged **exclusively** via real Valhalla pedestrian paths; when Valhalla is unavailable, routing stops cleanly without drawing unwalkable lines and emits an honest warning.
- Updated `RouteOptimizerServiceTest.kt` to enforce that no straight-line jump is emitted without Valhalla.

## 2026-12-27 — Literature-Backed Route Optimizer Upgrades (All 7+1 Modes)
- **Rural Postman Problem (`RuralPostmanSolver.kt`):** Added a Frederickson (1979) / Edmonds–Johnson (1973) inspired solver connecting required components via Prim-like shortest-path MST, balancing odd-degree vertices with greedy min-weight matching + 2-opt pair swaps (open trail when no explicit `End` is given), and building an `O(|E|)` Hierholzer Eulerian trail with street-name continuity (Winter 2002). Activated for `complete_city`, `complete_radius`, and as a strictly-shorter upgrade for `complete_n` (real graph edges only; Valhalla exclusively for disconnected islands).
- **Arc Orienteering Problem (`RouteModeStrategy.kt`):** Added marginal-gain-per-cost terms (`complete`, `no_repeat`; Khuller et al. 1999 / Souffriau et al. 2011) and s–t AOP `QualityRatio` (`point_to_point`; Vansteenwegen et al. 2011).
- **Strategy & Geometry Fixes (`RouteOptimizerService.kt`):** Bounded `variant` `jitterScale` to `3.5×` (was `31×`), added dynamic `localRingM` expansion for `local`, and selected the largest polygon by `ST_Area` for `MultiPolygon` city boundaries in `city_border` / `loadCityBoundary`.
- **Benchmarks (`RouteModesStressTest`):** Bielany `complete_city` `4.84 → 3.82 km` (`58.4% → 74.0% new`); Scenario A `complete_city` `18.64 → 17.00 km` (`-18% repeat`); Scenario B `complete_city` `19.42 → 17.92 km` (`-22.8% repeat`); Scenario E `complete_city` `4.69 → 4.14 km` (`-20.1% repeat`); Scenario B `p2p 8km` `1.75 → 8.73 km` (`+47` streets).
- **Tests:** Added `RuralPostmanSolverTest.kt`.

## 2026-12-27 — Remove All Disconnected-Island Jump Connectors in `complete_city`
- Removed all 65 disconnected-island connector jumps (both Valhalla pedestrian jumps and straight-line fallbacks) from both the `RuralPostmanSolver` fast path and greedy fallback loop in `RouteOptimizerService.kt`.
- `complete_city` now stays strictly inside the connected `street_segments` graph reachable from `Start`, with zero synthetic/jump lines and a clear warning listing how many unreachable island streets were skipped.
- Updated `RouteOptimizerServiceTest.kt` to enforce no jump connectors even when Valhalla is available.

## 2026-12-27 — Visual Road-Type Breakdown Bar & Legend in Route Optimizer
- Upgraded `_roadTypeBreakdown` in `mobile/lib/route_planner_page.dart` from plain gray pills to a color-coded proportional stacked bar plus tinted legend badges showing capitalized road type labels, bold `%`, `km` distance, tooltips, and an aggregated `Other` bucket summing to `100%`.

## 2026-12-27 — Add OSM `routing_connectors` Table to Eliminate Disconnected Street Islands
- **Root cause:** `OsmImportService` and `GeofabrikPbfService` only imported named ways across 8 highway types, dropping unnamed streets/roundabouts/footways plus `service`, `path`, `track`, `cycleway`, `steps`, `trunk`, and `*_link` ways. That stranded ~67 Kraków streets as disconnected islands in `complete_city` (`97.7%`, `2728 / 2791`) with no real connecting road in the graph.
- **Database (`V17__routing_connectors.sql`):** Added `routing_connectors` (`city_id`, `osm_way_id`, `highway`, `geom`, `length_m`) with GIST and idempotent unique `(city_id, osm_way_id)` indexes. Countable `streets`, `street_segments`, and `street_coverage` remain untouched so city street totals do not inflate.
- **Import (`GeofabrikPbfService.kt`, `OsmImportService.kt`):** Added `importCityConnectorsFromPbf(...)` and `importCityConnectors(...)` (using expanded bbox + Overpass 60s timeout fallback, skipping `access=no` / `foot=no` and already-countable named main-class ways), called automatically during new city imports and exposed on demand.
- **Routing (`RouteOptimizerService.kt`):** Loaded `routing_connectors` in `loadAllSegmentsForCity` and bounded `loadSegmentsNear` using negative IDs (`-rc.id`), blank `streetName`, and `coveredRatio = 1.0` so connectors are strictly traversal-only real OSM roads (zero jump links, zero effect on street counts). Updated the `complete_city` warning to distinguish missing connector imports (`Admin → Segments → Import connectors`) from genuinely isolated OSM ways.
- **Admin API & UI (`AdminController.kt`, `mobile/lib/admin_page.dart`):** Added `POST /api/v1/admin/cities/{cityId}/import-connectors`, updated `mergeDuplicateCities()` and `segmentsSummary()` (`connectorCount`), and added an `Import connectors` button and count in `Admin → Segments`.
- **Tests:** Added unit tests in `RouteOptimizerServiceTest.kt` and `AdminControllerTest.kt`.

## 2026-12-27 — Show Skipped Street Names & Fix `Other` Distance in Road Types Breakdown
- After importing `routing_connectors`, Kraków jumped from `97.7% (2728 / 2791, 67 skipped)` to **`99.9% (589 → 2788 / 2791, 2 skipped)`** with zero jump links.
- **`RouteOptimizerService.kt`:** Appended the names of skipped unreachable streets (up to 10) to the `complete_city` warning so the remaining isolated OSM streets are immediately identifiable.
- **`mobile/lib/route_planner_page.dart`:** Fixed the `Other` km calculation in `_buildRoadTypeBreakdown` to use `max(extraKm, totalDistanceKm - sumKm)` so `Other` km matches its `%` share even when the backend caps `roadTypeBreakdown` at the top 8 classes.

## 2026-12-29 — Adaptive Track Refinement for Large Cities in `CityMapPage`
- Removed the `_tracks.length <= 600` cutoff in `mobile/lib/city_map_page.dart` that left large cities like Kraków (`1,413` activities) permanently stuck on the coarse `tolerance=0.0005` (~55 m) preview.
- Stage 2 background refinement now runs for all city sizes with adaptive tolerance (`0.00008` ≤ 600, `0.00015` ≤ 2,500, `0.00025` > 2,500 activities) and a `60s` timeout.

## 2026-12-29 — Phase 2 RBAC Enforcement (`AuthFilter`)
- Enforced `ADMIN` role (`403 Forbidden`) in `AuthFilter.kt` for `/api/v1/admin/**` (keeping `GET /api/v1/admin/config` accessible to authenticated users for default page size), `/api/v1/osm/**`, `/api/v1/import/**`, and `/api/v1/batch-upload/**`.
- Added unit test in `AuthFilterTest.kt` verifying `403` for regular `USER`s and `200` on `GET /api/v1/admin/config`.
- Updated `PLAN.md` to reflect completed sub-items (`03a9d3e`, `562f6c1`, `c11f76d`, RBAC).

## 2026-12-30 — Account-Synced Favorite Cities (`user_favorite_cities`)
- Added Flyway migration `V18__user_favorite_cities.sql` (`user_id`, `city_id`, `created_at`).
- Added `getFavoriteCityIds`, `addFavoriteCity`, and `removeFavoriteCity` in `StreetCoverageService.kt` and exposed `GET /api/v1/cities/favorites`, `POST /api/v1/cities/{cityId}/favorite`, and `DELETE /api/v1/cities/{cityId}/favorite` in `StreetController.kt`.
- Updated `mobile/lib/pages/cities_page.dart` to load favorite cities from the backend on init and persist pin/unpin actions server-side (keeping `localStorage`/`prefs` as an offline cache with rollback on failure).

## 2026-12-30 — Activity Popup & Start/Finish Markers on `CityMapPage`
- Selecting an activity in `CityMapPage` now zooms the map to fit the full track, renders green Start (`Icons.play_arrow`) and red Finish (`Icons.flag`) markers in a flat `MarkerLayer`, and displays a floating popup card with the activity name, date, distance, and close button.
- Added zoom-aware polyline hit-testing in `MapOptions.onTap` (`_handleMapTap`) so clicking directly on any visible activity line on the map selects it and shows the popup and Start/Finish markers.

## 2027-01-01 — Backend Log Analysis Fixes (`osmium-tool` & `/api/v1/cities/coverage`)
- **Docker Images (`backend/Dockerfile`, `backend/Dockerfile.native`):** Installed `osmium-tool` in both the Alpine JVM and Debian native runtime images to fix `Cannot run program "osmium"` failures during Geofabrik PBF imports.
- **Coverage Summary Performance (`StreetCoverageService.kt`):** Replaced the hardcoded `if (true)` bypass in `getCityCoverageSummaries` with `if (userId != 1L)` so the default user reads from the `city_coverage_summary` materialized view (and its in-memory cache) instead of recomputing the full multi-table join on every cache miss (previously 2.8–4.4 s even on `304 Not Modified`).
- **Tests:** Added unit tests in `StreetCoverageServiceTest.kt` verifying both the default-user materialized view path and the non-default-user per-user query path.

## 2027-01-01 — PBF Import (`osmium-tool`), Valhalla Control Hardening, i18n, Deep-Link URLs & City/Activity UX
- **Backend / Docker:**
  - Switched backend runtime image from Alpine to `eclipse-temurin:25-jre` (Ubuntu) and installed `osmium-tool` via `apt-get` (`cb48b70`), enabling in-container Geofabrik PBF imports across all 17 countries.
  - Added automatic exclusion of `tunnel=building_passage` in `OsmWalkableFilter` with unit test coverage (`8fc29b7`), preventing building gates/archways from counting as missing streets.
- **Valhalla Watcher & Ops:**
  - Rotated `valhalla_rebuild.log` (last 500 lines) safely under `flock` with `trap cleanup EXIT` for temporary files (`20ff7ea`).
  - Captured last 60 lines of live container logs (`282d654`).
  - Auto-reset stale `IN_PROGRESS` status (preserving `FAILED` so real errors remain visible) when `streets_tracker_valhalla` is healthy and queue is empty (`b49957b`, `312eefe`).
  - Skipped invalid `/workspace/backend/data/pbf` bind-mount seed inside the watcher container unless `HOST_PBF_DIR` is set (`f650d14`).
- **Frontend / Flutter Web:**
  - Enabled Flutter Web semantics tree automatically on startup (`SemanticsBinding.instance.ensureSemantics()`, `732798c`).
  - Added deep-link hash URL support for Admin tabs (`/#/admin/<tasks|geofabrik|params|releases|batch|segments|users>`, `ac68e08`) and CityMapPage panel tabs (`/#/cities/<id>/<streets|activities>`, `7d63cef`).
  - Expanded PL/EN localization (`app_strings.dart`) for Admin Tasks & Logs, Geofabrik, and Valhalla Build Status (`378cded`, `cbb90d0`).
  - Aligned Valhalla status card to `960px`, fixed button/spinner overlap, removed duplicate `FAILED` hint, clarified empty-log failure message, and visibly displayed last Valhalla build date in Geofabrik country rows (`f43f1df`, `b72dd76`, `a7d1eb3`, `c775313`).
  - Wired `StatsPage` into the mobile **More** menu (`20ff7ea`).
  - Added Strava/CityStrides-inspired features: `+$closedCount completed • +$progressedCount progressed` summary on `ActivityMapPage`, `Next best street` selector, per-street `Exclude` button, and `Copy to-do streets list` button on `CityMapPage` (`c721544`, `93ca1e9`).
