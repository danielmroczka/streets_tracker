# ARCHITECTURE.md — System Architecture

## 1. High-Level Architecture

```
+-----------------------+       REST / JSON       +----------------------------------+
|  Mobile App           | <---------------------> |  Backend (JVM / Spring Boot)     |
|  Dart + Flutter       |                         |  Gradle (Groovy DSL)             |
|  - Live GPS           |                         |  - GPX Importer & Deduplicator   |
|  - Street Status UI   |                         |  - Map Matching & Coverage Calc  |
|  - Route Planner UI   |                         |  - Route Optimizer               |
+-----------------------+                         +----------------+-----------------+
                                                                   |
                                                                   | JDBC / Spatial SQL
                                                                   v
                                                  +----------------+-----------------+
                                                  |  PostgreSQL + PostGIS (Local)    |
                                                  |  - OSM Street Segments           |
                                                  |  - Compressed Activity Tracks    |
                                                  |  - Precomputed Coverage Cache    |
                                                  +----------------------------------+
```

## 2. Technology Choices

### 2.1 Backend: JVM + Spring Boot + Gradle (Groovy DSL)
- **Language:** Kotlin (preferred for null-safety & conciseness alongside Dart) on **Java 25**.
- **Build:** Gradle with Groovy DSL (`build.gradle`), producing a stable artifact name `streets-tracker.jar`.
- **GraalVM Native Image:**
  - Keep dependencies GraalVM-friendly (Spring Boot 3+ AOT, avoid heavy runtime reflection) so the backend can optionally compile to a fast, low-memory native binary.

### 2.2 Database: PostgreSQL + PostGIS (Local)
- **Why PostGIS?**
  - Industry-standard spatial indexing (`GIST`), linear referencing (`ST_LineLocatePoint`, `ST_LineSubstring`), buffering (`ST_Buffer`), and distance queries (`ST_DWithin`).
  - Stores geometries in compact binary WKB format; 6,000 simplified GPX tracks typically occupy only ~50–150 MB.
- **Storage & Query Optimization (`V1..V17`):**
  - Simplify raw GPS tracks using Douglas-Peucker (`ST_SimplifyPreserveTopology`) with a small tolerance (e.g., ~2–3 meters) to cut point count by 60–80% without losing street-matching accuracy.
  - Strip redundant consecutive GPS points (`ST_RemoveRepeatedPoints(geom, 0.00005)`) before simplifying LifeMap payloads and emit 5-decimal GeoJSON (`ST_AsGeoJSON(..., 5)`).
  - Deduplicate `ST_Intersection` in `StreetCoverageService.buildCoverageUpsertSql` via `CROSS JOIN LATERAL` so GEOS computes each segment intersection once.
  - Index coverage joins, Valhalla `osm_way_id` lookups, `external_id`, and per-user activity paging via `V16__performance_indexes.sql`.
  - Store non-countable walkable OSM ways (unnamed streets, roundabouts, `service`, `path`, `track`, `cycleway`, `steps`, `trunk`, `*_link`) in `routing_connectors` (`V17__routing_connectors.sql`) so `RouteOptimizerService` connects isolated city streets along real OSM roads without inflating countable `streets` / `street_coverage`.
  - Preload existing `file_hash` values per batch (`HashSet<String>`), parse files in parallel on heap-adaptive bounded virtual threads (`2/4/8`), and evaluate fuzzy-duplicate SQL via a single `WITH candidate AS (...)` CTE.

### 2.3 Map Matching & Routing
- **Map Matching:**
  - Phase 1: PostGIS spatial snapping + buffer intersection (`ST_DWithin` + heading/continuity check).
  - Phase 2+: Optional local **Valhalla** or **GraphHopper** instance for HMM-based map matching and turn-by-turn routing.
- **Optimal Route Planning (`RouteOptimizerService` + `RouteModeStrategy`):**
  - Models the OSM street network as an undirected graph split at intersections into sub-edges uniquely identified by `GraphEdge.edgeKey` (`segmentId:minNode:maxNode`), preventing partial traversals of a long OSM segment from marking its remaining unwalked blocks as repetitions.
  - Uses the **Strategy** pattern (`RouteModeStrategy.kt`) with 6 implementations: `CompleteStreetsStrategy` (`complete`), `MinRepeatStrategy` (`no_repeat`), `FillLocalAreaStrategy` (`local`), `PointToPointStrategy` (`point_to_point`), `CompleteNStreetsStrategy` (`complete_n`), and `CompleteCityStrategy` (`complete_city`).
  - Runs in three phases using a unified `recordEdge(...)` helper so street completion accounting matches graph-level totals across all phases:
    - **Phase 0:** Traverse requested intermediate waypoints in order.
    - **Phase 1:** Greedy edge selection scored by the active strategy; when no positive-scoring edge is available, Dijkstra bridging (`shortestPathToNearestUncovered`) routes to the next uncovered edge using strategy-specific repetition/start-bias multipliers.
    - **Phase 2:** Route back to `End` when an explicit destination is provided (with a shortest-path fallback if Phase 1 yielded no edges).
  - Uses GIST bounding-box pre-filtering (`ss.geom && ST_MakeEnvelope(...)`) before `ST_DWithin(ss.geom::geography, ...)` and a bounded LRU `segmentCache` (`64` entries) in `RouteOptimizerService`, plus shared timeout-configured `RestClient` instances in `ValhallaMapMatchingService` (`5s`/`30s`) and `CityAutoDiscoveryService` (`5s`/`10s`).
  - Supports live SSE streaming via `GET /api/v1/routes/optimize/stream` (`onChunk` every 50 segments + cooperative `isCancelled` abort on client disconnect), custom route re-evaluation (`POST /api/v1/routes/evaluate` with parameterized WKT), and mode-aware GPX export (`GET /api/v1/routes/optimize/gpx`).

### 2.4 Mobile: Dart + Flutter
- **State Management:** `ValueNotifier` + local widget state (including a shared `ValueNotifier<bool>` backend-health signal between `HomeShell` and `BackendStatusBanner` to avoid duplicate `/health` polling).
- **Location:** `geolocator` package for live GPS streams.
- **Maps:** `flutter_map` (shared `buildOsmTileLayer()` with explicit `userAgentPackageName` and visible `SimpleAttributionLayer`, works locally without proprietary API keys; all `MapController`s disposed cleanly).

### 2.5 Observability & Error Handling
- **`RequestLoggingFilter`:** Propagates/generates `X-Request-Id` into SLF4J `MDC` (`requestId`), logs `/api/**` method, path, status, and latency, and flags slow requests (`>= 1000 ms`).
- **`GlobalExceptionHandler`:** `@RestControllerAdvice` returning structured JSON `ApiErrorResponse` (`400` / `404` / `500`) and suppressing noisy SSE client-disconnect errors.
- **`DatabaseStatsHealthIndicator`:** Exposes live `activities`, `cities`, and `streetSegments` counts under `/actuator/health`.
- **Logging & Metrics:** Console + rolling file output (`./data/logs/streets-tracker.log`, 20 MB × 14 days, 200 MB cap) and Micrometer/Prometheus metrics tagged with `application: streets-tracker`, including `p50`/`p95`/`p99` HTTP latency histograms and SLO buckets (`50ms`–`5s`), scraped every `10s` from `backend:8080`.
- **Route Learning & Persistence (`RouteLearningService`):** Online contextual weight learner per `(mode, density:coverage)` bucket (`rural`/`town`/`city` × `fresh`/`mid`/`late`) with A/B evaluation, mode-aware reward scoring (excluding `deadEndReturnKm`), atomic `.tmp` → `.json` writes with `.bak` recovery, and PostgreSQL durability (`V10__route_learning_profiles.sql`).
