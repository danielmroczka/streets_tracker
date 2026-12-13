# ADR 0001: Local-First PostGIS Pipeline & Self-Hosted Updates

## Context
Streets Tracker must process ~6,000+ GPX/TCX activities locally without mandatory cloud services, keep storage compact, support incremental activity imports, and distribute updates to mobile devices without app-store overhead.

## Decisions
1. **PostGIS Simplification & Spatial Indexing:** Activity tracks are simplified with `ST_SimplifyPreserveTopology(..., 0.000025)` on ingestion and indexed via GIST (`activities.geom`, `street_segments.geom`, `cities.boundary`), enabling sub-100ms spatial lookups.
2. **Event-Driven Incremental Pipeline:** `BatchUploadWatcherService`, `ActivityService`, and `StravaSyncService` emit `ActivitiesImportedEvent`, triggering `CityAutoDiscoveryService` and incremental `StreetCoverageService` recalculation only for segments near newly imported activities, followed by `CoverageUpdatedEvent` to invalidate `RouteOptimizerService` caches.
3. **Resilient City Discovery:** Discovery grid cells (`0.01°`) are persisted in PostgreSQL (`city_discovery_cells`) with exponential backoff and `(name, country)` uniqueness instead of volatile in-memory state.
4. **Self-Hosted PWA + Android APK Distribution:** Flutter Web runs as a standalone PWA with update-reload detection, paired with `/api/v1/app/version` and `/api/v1/app/android/latest.apk` for optional native Android self-updates.
