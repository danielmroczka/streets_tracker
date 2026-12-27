# SPEC.md — Product & Functional Specification

## 1. Vision
Track which streets a user has walked across multiple cities, visualize exact segment-level coverage despite noisy GPS data, and plan optimal walking routes to maximize new street discovery.

## 2. Core Functional Requirements

### 2.1 Activity Ingestion & Storage
- **Batch GPX & TCX Import:** Support importing ~6,000+ local `.gpx` and `.tcx` files (including `.gz` compressed) from Strava export or local folders with deduplication (e.g., by file hash or activity timestamp/ID).
- **Activity Type Filter:** Only walking and running activities (`walk`, `run`, `hike`, `trail_run`) are imported and analyzed; cycling, swimming, and other non-foot activities are ignored across all import channels. Strava GPX numeric `<type>` codes are mapped consistently (`1`=`ride`, `4`=`hike`, `9`=`run`, `10`=`walk`, `53`=`virtualrun`), unknown/missing `FIT` sport codes stay `null` until filtered, and `OTHER`/missing activities are rescued as `"walking"` when they pass the walking heuristic (`<= 50 km`, avg `< 6 km/h` incl. pauses, P95 `< 10 km/h`).
- **Batch Upload Mode (Watched Folder):** Periodically scans a configured `/upload` folder, unpacks `.zip` archives (up to 250MB) containing `.gpx`/`.tcx`/`.fit`/`.gz` files, processes them in chronological order of activity timestamp with bounded virtual-thread parsing (`2/4/8` by heap), preloaded per-user `file_hash` deduplication, live `Processing`/`Added`/`Ignored`/`Duplicated`/`Errors`/`Elapsed`/`Speed` counters (frozen on completion via `batchFinishedAtMs`), capped `recentErrors` (`50`), and `Stop` support, moving finished files to `completed/` or `error/`.
- **Strava API Integration (Browser-Only, Resumable):**
  - Available **only in the browser (Flutter Web)**, hidden on mobile devices.
  - Filters activities to **Walk and Run only** (`Walk`, `Run`).
  - Resumable, restartable batch sync with a live **progress bar** (exported vs. remaining) and **retry** support for failed batches.
  - Enforces Strava API read rate limits (**100 requests / 15 min**, **1,000 requests / day**) by automatically pausing when limits are approached.
  - Configuration option to **automatically sync** new activities as they are recorded, supporting free Strava API keys (`Client ID`, `Client Secret`, `Refresh Token` / OAuth2 callback `/api/v1/strava/oauth/callback`) with automatic 6-hour token refresh and `ActivitiesImportedEvent` emission into the autonomous discovery & coverage pipeline.
- **Disk-Optimal Storage:**
  - Store raw GPX files compressed (e.g., `.gpx.gz`) or discard raw XML after extracting simplified/compressed geometries (`LineString` / `MultiLineString` in PostGIS) while retaining essential metadata (activity ID, timestamp, city, distance).

### 2.2 Street Network & Coverage Calculation
- **Multi-City Support & Auto-Discovery:** Load OpenStreetMap (OSM) street networks per city/region. Automatically detect cities from imported activities (via reverse geocoding), fetch their OSM street networks in the background, and trigger coverage recalculation without manual intervention.
- **Map Matching & Drift Tolerance:**
  - GPS tracks frequently deviate from road centerlines (urban canyons, sidewalks, GPS jitter).
  - Use spatial buffering and/or Hidden Markov Model (HMM) map-matching (e.g., Valhalla / GraphHopper / custom PostGIS snapping) to associate GPS points with actual street segments.
- **Segment-Level Coverage:**
  - Calculate percentage and exact geometry of each street walked (e.g., "72% covered; 140m remaining on the north end") with a consistent **`>= 0.995` street-completion threshold** shared across backend aggregation (`getCityCoverageSummaries`) and UI views (`CityMapPage`, `ActivityMapPage`, `StreetCheckPage`).
  - Handle bidirectional streets and sidewalks uniformly.

### 2.3 Mobile & Web App (Dart + Flutter)
- **Live GPS, Address & Map Street Check:**
  - Determine the current street from live GPS, manually entered coordinates, an address search (geocoding), or by picking a point directly on an interactive OpenStreetMap map.
  - Display:
    - Whether the street is fully covered, partially covered, or uncovered.
    - Which specific sections are covered and how many meters/percentage remain, visualized on an OpenStreetMap map.
- **Nearby Streets Overview:**
  - Show coverage status of adjacent/nearby streets within a configurable radius.
- **Browser-Based Activity & Coverage Management (Flutter Web):**
  - View and manage already-imported activities (list with Strava-style cards, city name badge, configurable `Mini-maps` polyline preview, inspect metadata, view route on OpenStreetMap, see which streets were completed/covered in a given activity, delete).
  - Multi-file GPX upload and batch deletion directly from the browser.
  - View city-level street coverage results and summaries (total cities/streets/km summary card, default sorting by street-count coverage `coveredStreets / totalStreets`, distance coverage `coveredLengthM / totalLengthM`, and name, `In progress` filter, dual color-coded progress bars, persistent filter/sort settings, and `Plan route here` quick jump to Routes), and click any city to view its boundary, all its activities (with single-activity filter) on an OpenStreetMap map, and completed/in-progress streets.
- **Optimal Route Planning:**
  - Generate walking routes based on parameters:
    - Target distance (km) — with explicit `end` targeting ±5% of `targetKm`, and without `end` stopping upon reaching `targetKm` (or earlier if no uncovered streets remain)
    - Start point, optional end point, and optional intermediate `waypoints` (via map tap, GPS, Nominatim address search/autocomplete, or saved start presets)
  - **Optimization goals & modes:** Three selectable optimization modes (with hover tooltips) — `complete` (maximize completed streets), `local` (concentric ring-by-ring completion closest to Start first), and `no_repeat` (minimize repetitions) — with uncovered-street bridging and progressive KNN-sorted `Walked roads` pre-planning overlay (`/routes/walked-segments?limit=...&offset=...`).
  - **Route Output & Export:** Display compact single-row Start and optional End fields (with left-side GPS buttons, distance-sorted Nominatim autocomplete, and visually distinct user-selected `End` vs. auto-calculated finish markers), movable/deletable intermediate `waypoints`, collapsible controls & street report panel (clicking any completed or in-progress street centers and highlights its bordered polyline on the map), side-by-side route variant comparison chips, customizable map layer colors (`New Coverage`, `Repetition`, `Walked Roads`, `Selected Street`) in Admin, and `.gpx` export.
- **UI, Theme & Mobile Installation/Updates:**
  - **UX Layout Principles:** Maximize map area on screen across all map views, minimize unnecessary empty whitespace/padding, and size input/edit fields only as wide as needed (compact inline controls rather than full-width stretched boxes).
  - Persistent Dark/Light Mode and map layer colors (`localStorage` on web), URL tab persistence across browser refresh (`#/routes`, `#/cities`, etc.), responsive navigation shell (`NavigationRail` with integrated theme toggle on desktop `>= 840px` to maximize vertical map height; 5-item `NavigationBar` + `More` sheet on mobile `< 840px`), responsive 2-column desktop / 1-column mobile cards (`ActivitiesPage`, `CitiesPage`) and adaptive split/stacked map sidebars (`RoutePlannerPage`, `StreetCheckPage`, `LifeMapPage`, `ActivityMapPage`, `CityMapPage`), installable PWA (`manifest.json` standalone mode), `GET /api/v1/app/version` & `/api/v1/app/android/latest.apk` self-hosted distribution, in-app update banner (web reload / Android APK download), and `Release Notes` tab in Admin.
- **Admin Panel, Decoupled Background Jobs & Runtime Configuration:**
  - Manage 4 decoupled background jobs from the Admin Panel (Start, Pause, Resume, Stop, Restart, mode selection, single-instance lock per job type, live progress bar + current item):
    1. **GPX/TCX/ZIP Activity Import:** Ingest foot-based activities (`WALK`, `WALKING`, `HIKE`, `HIKING`, `RUN`, `RUNNING`, etc.), ignore duplicates and cycling, and record a detailed, copyable log of ignored files with reasons (and file content preview).
    2. **City Discovery:** Fast discovery of cities from activities into `cities` (`(name, country)` uniqueness) with persistent `city_discovery_cells` tracking, exponential backoff on failures, and Admin error inspection/retry (`/admin/jobs/discovery/errors`, `/retry`).
    3. **City Street Segments Import:** Fetch OSM `streets` and `street_segments` for discovered cities (`Incremental` for cities without segments vs. `Force All`, plus per-city trigger), along with non-countable walkable `routing_connectors` (`Admin → Segments → Import connectors` for existing cities).
    4. **Coverage Recalculation:** Recompute `street_coverage` (`Incremental / Missing` vs. `Force All`, plus per-city trigger).
  - View and modify runtime parameters (batch size, worker count, spatial buffer/distance tolerances, default pagination limits) without restarting the backend server — persisted across restarts in `./data/runtime_config.json` and applied immediately (including `ActivityController` default pagination limit).
  - **Autonomous Incremental Pipeline:** Importing new activities via batch watcher or web upload emits `ActivitiesImportedEvent`, automatically triggering `CityAutoDiscoveryService` and incremental `StreetCoverageService` recalculation only for segments near the newly imported activities, refreshing `city_coverage_summary` and clearing `RouteOptimizerService` segment cache via `CoverageUpdatedEvent`.

## 3. Non-Functional Requirements
- **Local-First & Cross-Platform:** Backend, database, and map data run locally without mandatory cloud dependencies, and the backend must run on any OS (Windows, Linux, macOS).
- **Performance:** Fast spatial queries (<100ms for current street + nearby streets lookup) even with 6,000+ activities.
- **Evolvability:** Requirements will evolve; all changes must be tracked in `HISTORY.md`.


### Overpass Mirror Health & Geofabrik PBF Manager (Admin)
- **Overpass Mirror Health**:
  - Tracks per-mirror `successes`, `failures`, `consecutiveFails`, and `inCooldown`, persisted to `./data/overpass_mirror_stats.json` across restarts.
  - Filters regional mirrors (e.g. `overpass.osm.ch` for Switzerland/Liechtenstein only) and orders fallback attempts by effectiveness.
- **Nightly Incremental Segment Import**:
  - `@Scheduled(cron = "0 0 3 * * *")` triggers incremental `CitySegmentImportService` when idle.
- **Geofabrik PBF Manager**:
  - Lists countries present in `cities` (with native/local name aliases), file sizes, and download/import status.
  - Supports manual **Download**, **Pause**, **Resume** (HTTP `Range`), **Import** (`osmium export`), and **Delete** per country.
  - Downloads are queued sequentially (max 1 active download at a time) with 1 MB buffered I/O, atomic `.tmp` -> `.osm.pbf` rename, live MB/s speed, and ETA.
### Route Optimizer Modes (`Calculate` action)
All 6 modes operate on the local OSM street graph split at intersections into sub-edges (`edgeKey = segmentId:minNode:maxNode`), so traversing one block of a long street never marks its remaining unwalked blocks as repetitions:
- **`complete` — Max completion:** Maximizes covered/completed street length within `targetKm`. Strongly rewards new distance (`3.0x`), staying on the same street (`+1200`), and finishing almost-completed streets (`nearCompletionBonus`: `+1500` for 50–99%, `+700` for 20–50%).
- **`no_repeat` — Min repeat:** Maximizes new coverage with minimal repetition. Rewards fresh streets (`+600` for `< 10%` coverage), disables `nearCompletionBonus`, and strongly penalizes repetition (`80x`), partial repetition (`25x`), immediate U-turns (`40x`), dead ends (`20x`), and bridging over repeated/covered edges (`100x` / `30x`).
- **`local` — Fill local area:** Expands outward from `Start` in concentric rings (`localRingM = 200 m`). Applies ring-proximity and short-street bonuses (`< 300 m`) only to genuinely uncovered edges (`hasNewWork`), avoiding bounce loops on already-covered inner streets and expanding the ring via start-biased bridging when the current ring is exhausted.
- **`point_to_point` — Point to point:** Plans a route from `Start` to a required `End` within `targetKm`, balancing new coverage with `localDetour` and `pacingPenalty` so detours are distributed evenly along the corridor. Falls back to the shortest path (`Start -> End`) if the greedy loop yields no edges.
- **`complete_n` — Complete N streets:** Closes `N` streets from `Start` (default `10`, UI range `1–5000`; km limit disabled and capped internally by `completeNMaxKm`). Prefers nearby, shorter streets and counts completion consistently across waypoints, exploration, bridging, and return legs using graph-level street totals (`>= 90%` after the route, excluding already-completed `>= 99%` streets).
- **`complete_city` — Complete city (Beta):** Uses the `complete_n` strategy with `N` queried dynamically as the count of incomplete streets in the current city around `Start` (bounded by `routeSegmentLimit` from `Runtime Parameters`, default `12000`). Uses SSE streaming (`/api/v1/routes/optimize/stream`) to render chunks live in the UI.
- Automatic street coverage recalculation on activity deletion (`ActivitiesDeletedEvent`) and cross-format duplicate detection by `started_at` (±2s).
- `Cities` even pagination (`20, 30, 50, 100`, default `20`) aligned with the 2-column grid.
- **Authentication & Consistent User Stats:** `/api/v1/auth/me` returns live `lastLoginAt`, `activitiesCount`, and `storageBytes` matching `Admin → Users`; `logout()` clears both `auth_token` and cached `auth_user`; activity date filters use `COALESCE(started_at, imported_at)` identically across `count` and `list`; `/#/street-check` aliases `/#/streets`.
