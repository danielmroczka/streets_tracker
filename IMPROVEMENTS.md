# IMPROVEMENTS.md — Future Performance, Realtime & UX Enhancements

This document tracks prioritized technical and UX improvements for **Streets Tracker**.

---

## 1. Performance (Import, Recalculating, Discovery, Coverage)
- **Materialized View for City Coverage (`getCityCoverageSummaries`):**
  - Replace live `GROUP BY` across 900k+ `street_segments` with a PostgreSQL `MATERIALIZED VIEW city_coverage_summary` refreshed after recalculation/import (`REFRESH MATERIALIZED VIEW CONCURRENTLY`), reducing `Cities` tab load time to `< 5 ms`.
- **Incremental Coverage Recalculation:**
  - Instead of scanning all segments, trigger recalculation only for `street_segments` within `ST_DWithin` of newly imported/deleted activities.
- **Local Geocoding for City Discovery (Photon / Local Nominatim):**
  - Replace public Nominatim (1 req/sec rate limit) with a local Photon or Nominatim container so discovering 1,000+ cities completes in seconds rather than minutes.
- **Parallel Batch GPX/TCX Import:**
  - Parse GPX/TCX/ZIP entries concurrently using Java 21 Virtual Threads and insert via `JdbcTemplate.batchUpdate`.

## 2. Realtime (Activities, Cities, Route Planning, Hunter Mode)
- **Zoom-Adaptive Track Simplification (`CityMapPage`):**
  - Dynamically adjust `tolerance` based on map zoom level or cluster/merge overlapping polylines so cities with hundreds of activities render smoothly on Flutter Web.
- **Route Optimizer Upgrade (`RouteOptimizerService`):**
  - Enhance the greedy + Dijkstra heuristic with 2-opt / Simulated Annealing or integrate the local **Valhalla** instance (`docker-compose.yml`) for turn-by-turn pedestrian routing.
- **Distance-Filtered GPS Stream in Live Hunt:**
  - Replace the fixed `10s` polling timer in `StreetCheckPage` (`Live Hunt`) with `Geolocator.getPositionStream(locationSettings: LocationSettings(distanceFilter: 15))` so API calls only fire when the user actually moves 15+ meters.

## 3. UX & Design
- **Dark Mode:**
  - Add a Light / Dark theme toggle in `AdminPage` or the main `AppBar` (especially useful for outdoor `Live Hunt` mode).
- **Responsive Mobile Layout (`DraggableScrollableSheet`):**
  - On narrow screens (`width < 700`), collapse the right-side panels (`Routes`, `Cities`, `Street Check`, `ActivityMapPage`) into a bottom `DraggableScrollableSheet` so the map keeps full width.
- **Consistent Error & Retry States:**
  - Replace generic spinners/text errors with unified retry cards across all pages.
