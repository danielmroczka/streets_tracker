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
- Bumped project version to `0.1.2-SNAPSHOT` in `backend/build.gradle`, `CONTRIBUTING.md`, and `RUNBOOK.md`.
- Added budget-pacing penalty to `point_to_point` mode in `RouteOptimizerService` so detours are spread evenly along the corridor from Start to End instead of burning budget early.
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
- Bumped project version to `0.1.2-SNAPSHOT` in `backend/build.gradle`, `CONTRIBUTING.md`, and `RUNBOOK.md`.
- Added budget-pacing penalty to `point_to_point` mode in `RouteOptimizerService` so detours are spread evenly along the corridor from Start to End instead of burning budget early.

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
