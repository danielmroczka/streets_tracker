# Overpass Reliability & Geofabrik PBF Improvements

This document summarizes the improvements implemented to handle Overpass API instability, automate incremental street-segment imports, and provide manual local `.osm.pbf` lifecycle management.

---

## 1. Overpass Mirrors Health Monitoring

### Reason
Public Overpass API mirrors frequently return HTTP 429/500/504, HTML error pages, or time out during batch city discovery and street imports. Without visibility into mirror health, it was difficult to tell which mirrors were working and which were in cooldown.

### Solution
- **Backend ([OsmImportService.kt](../backend/src/main/kotlin/com/streetstracker/osm/OsmImportService.kt)):**
  - Added `MirrorHealthDto` (`url`, `successes`, `failures`, `consecutiveFails`, `inCooldown`) and `getMirrorHealth()` exposing live per-mirror statistics for all 10 configured Overpass endpoints.
- **API ([AdminController.kt](../backend/src/main/kotlin/com/streetstracker/api/AdminController.kt)):**
  - Added `overpassMirrors: List<MirrorHealthDto>` to `AdminTasksDto` returned by `GET /api/v1/admin/tasks`.
- **Frontend ([admin_page.dart](../mobile/lib/admin_page.dart)):**
  - Added the **Overpass Mirrors Health** card in the **Tasks & Logs** tab showing `OK: X / Err: Y` counters and a status icon (`check_circle` / `pause_circle` when in cooldown) for each mirror.

---

## 2. Nightly Incremental Segment Import Cron

### Reason
Newly discovered cities or incomplete street-segment imports previously required manual triggering from the Admin panel. Running an automated incremental pass during off-peak hours keeps street data up to date without manual intervention.

### Solution
- **Backend ([CitySegmentImportService.kt](../backend/src/main/kotlin/com/streetstracker/osm/CitySegmentImportService.kt)):**
  - Added `nightlyIncrementalImport()` annotated with `@Scheduled(cron = "0 0 3 * * *")` (03:00 daily).
  - Triggers `start("incremental")` automatically if no segment import job is currently running.

---

## 3. Geofabrik PBF Manager (Manual Lifecycle)

### Reason
- When Overpass API mirrors fail for a country with many cities, a local Geofabrik `.osm.pbf` extract provides a reliable offline source.
- However, country `.osm.pbf` files are large (often 1–4 GB), so downloading them automatically for every country would waste disk space when only a few cities are tracked.
- Additionally, `cities.country` stores native/local country names from Nominatim/OSM (e.g. `Polska`, `Deutschland`, `Česko`, `Österreich`, `Schweiz / Suisse / Svizzera / Svizra`), and Geofabrik's download URLs issue `301` (`https` -> `http`) followed by `307` redirects.

### Solution
- **Backend ([GeofabrikPbfService.kt](../backend/src/main/kotlin/com/streetstracker/osm/GeofabrikPbfService.kt)):**
  - Queries `SELECT DISTINCT country FROM cities` to list only countries currently present in the database.
  - Maps both English and native/local country names to Geofabrik URLs using `buildMap` and a concise `add(path, vararg aliases)` helper.
  - Uses `HttpClient.Redirect.ALWAYS` so `https` -> `http` `301` and `307` redirects from Geofabrik are followed automatically.
  - Streams downloads to a `.tmp` file with MB progress updates and atomically renames to `.osm.pbf` on completion.
  - Provides `startImport(country)` (runs `osmium export` to scan named `highway` ways) and `deletePbf(country)` to remove the file from disk on demand.
- **API ([AdminController.kt](../backend/src/main/kotlin/com/streetstracker/api/AdminController.kt)):**
  - Added `pbfCountries` to `GET /api/v1/admin/tasks` and dedicated endpoints:
    - `GET /api/v1/admin/pbf`
    - `POST /api/v1/admin/pbf/download?country=...`
    - `POST /api/v1/admin/pbf/import?country=...`
    - `DELETE /api/v1/admin/pbf?country=...`
- **Frontend ([admin_page.dart](../mobile/lib/admin_page.dart)):**
  - Added the **Geofabrik PBF Manager** card in **Tasks & Logs** with file size, status/progress, and manual **Download PBF**, **Import from PBF**, and **Delete PBF** buttons per country.
