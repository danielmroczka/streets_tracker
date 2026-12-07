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
- **Language:** Kotlin (preferred for null-safety & conciseness alongside Dart) or Java 21.
- **Build:** Gradle with Groovy DSL (`build.gradle`).
- **GraalVM Native Image:**
  - Keep dependencies GraalVM-friendly (Spring Boot 3+ AOT, avoid heavy runtime reflection) so the backend can optionally compile to a fast, low-memory native binary.

### 2.2 Database: PostgreSQL + PostGIS (Local)
- **Why PostGIS?**
  - Industry-standard spatial indexing (`GiST`), linear referencing (`ST_LineLocatePoint`, `ST_LineSubstring`), buffering (`ST_Buffer`), bounding box index acceleration (`&&` + `ST_Expand`), and distance queries (`ST_DWithin`).
  - Stores geometries in compact binary WKB format; 6,000 simplified GPX tracks typically occupy only ~50–150 MB.
- **Indexing & Materialized Views (`V5`):**
  - Partial GiST index `idx_activities_foot_geom` on `activities(geom)` restricted to foot activity types.
  - Coverage ratio index `idx_street_coverage_covered_ratio` on `street_coverage(covered_ratio)`.
  - Materialized view `city_coverage_summary` recomputed on aggregated street lengths (`street_cov_len / street_len >= 0.99`) for mathematically accurate city completion percentages.
- **Storage Optimization:**
  - Simplify raw GPS tracks using Douglas-Peucker (`ST_SimplifyPreserveTopology`) with a small tolerance (e.g., ~2–3 meters) to cut point count by 60–80% without losing street-matching accuracy.

### 2.3 Map Matching, Event-Driven Coverage & Routing
- **Map Matching:**
  - Fast PostGIS spatial clipping: index-accelerated bounding box intersection (`act.geom && ST_Expand(seg.geom, 0.0004)`), planar degree filter (`ST_DWithin(seg.geom, act.geom, 0.0003)`), and clipped track buffering.
  - HMM-based Map Matching: Integrated `ValhallaMapMatchingService` calling local Valhalla `/trace_attributes` with graceful offline fallback. Exposes matched OSM ways via `GET /api/v1/activities/{id}/matched-osm-ways`.
- **Event-Driven Asynchronous Ingestion:**
  - `ActivityService` and `BatchUploadWatcherService` publish `ActivitiesImportedEvent` upon successful ingestion.
  - `StreetCoverageService` listens via `@EventListener` to trigger incremental, localized coverage recalculation asynchronously without blocking file upload threads.
- **Optimal Route Planning (Chinese Postman / Orienteering Variant):**
  - Model street network as a weighted graph where:
    - Unwalked edges have high reward / low traversal cost, with bonuses for continuing/completing partially walked streets.
    - Already-walked edges have a strong repetition penalty (10x on return leg).
  - Solve for a bounded-length path/loop matching target km, start/end points, and variant seed, with custom waypoint re-evaluation and GPX export.

### 2.4 Mobile: Dart + Flutter
- **State Management:** Riverpod (compile-safe, testable, idiomatic Dart).
- **Location:** `geolocator` package for live GPS streams.
- **Maps:** `flutter_map` (OpenStreetMap tiles, works offline/locally without proprietary API keys).
