class ReleaseNote {
  final String version;
  final String date;
  final String title;
  final List<String> changes;

  const ReleaseNote({
    required this.version,
    required this.date,
    required this.title,
    required this.changes,
  });
}

const List<ReleaseNote> appReleaseNotes = [
  ReleaseNote(
    version: 'v0.9.3',
    date: '2027-01-02',
    title: 'Geofabrik PBF Import (osmium-tool), GPS Drift Bridging, CityStrides Exclusions & Route Optimizer Hardening',
    changes: [
      'Switched backend runtime image to eclipse-temurin:25-jre (Ubuntu) with native osmium-tool for in-container Geofabrik PBF imports across 17 countries.',
      'Added automatic A-to-B GPS drift gap bridging (3x radius, max 120m corridor) and CityStrides-aligned OSM exclusions (tunnel=building_passage, tunnel=yes, expressway=yes, area=yes, agricultural/forestry/employees/destination access, yard/loading_dock/bus/rail service, via_ferrata/ferry).',
      'Always use user-scoped coverage query for userId=1 so Cities list matches CityMapPage exactly.',
      'Hardened Valhalla watcher (flock log rotation, atomic tmp+mv log writes, preserving FAILED status, skipping /workspace bind-mount PBF seed inside watcher).',
      'Route Optimizer: capped return-leg detour penalty (50x→2.5x), tuned no_repeat strategy, eliminated +0% street completions, offset syntheticId namespace, fixed RuralPostmanSolver backtracking/dedup/cancellation, and fixed city_border tooltip.',
      'Admin & UX: extracted AdminSegmentsTab, AdminUsersTab, and AdminReleasesTab into mobile/lib/pages/admin/; added deep-link hash URLs (/#/admin/<tab>, /#/cities/<id>/<tab>), Flutter Web semantics on startup, PBF lastModified & persistent Valhalla build dates, Strava 403 Inactive hint & autofill fix, and Strava/CityStrides CityMapPage/ActivityMapPage actions.',
    ],
  ),
  ReleaseNote(
    version: 'v0.9.2',
    date: '2026-12-30',
    title: 'Routing Connectors (99.9% City Coverage), Interactive City Map & Docker/GHCR Optimization',
    changes: [
      'Added RuralPostmanSolver (RPP/Hierholzer) and OSM routing_connectors table (V17) reaching 99.9% Kraków coverage in complete_city with no jump links.',
      'Route Optimizer UI: displayed city name in complete_city progress badge, compact icon-only Road types bar with hover tooltips, Re-walk (new) segment distinction, and +% gains on Completed streets.',
      'Lowered Walked roads threshold to 10% (0.1), added zoom-adaptive radius/tolerance, and stopped flickering while panning.',
      'Added account-synced favorite cities (V18: user_favorite_cities) via GET/POST/DELETE /api/v1/cities/favorites.',
      'City Map: adaptive track refinement for large cities, click-on-polyline with chronological/nearest picker, anchored compact popup, Start/Finish markers, user_id scoping + ST_Intersects, sharper city boundary, and 60s LRU caches.',
      'LifeMap & Security: faster ST_Simplify chunks, Admin RBAC enforcement in AuthFilter (keeping batch upload available for USERs), and skipped /admin/* polling for non-ADMIN users.',
      'Docker & Docs: Spring Boot layered JAR, gzip_static pre-compression, lazy-init, pub/gradle cache mounts, 127.0.0.1 healthchecks, GHCR build/push script & guide, Tailscale Serve HTTPS/GPS guide, README About & Author, and docs/demo screenshots.',
    ],
  ),
  ReleaseNote(
    version: 'v0.9.1',
    date: '2026-12-26',
    title: 'Multi-User Authentication, Per-User Coverage & Security Hardening',
    changes: [
      'Added multi-user authentication with PBKDF2-HMAC-SHA256 password hashing (310,000 iterations), SHA-256-hashed session tokens, AuthFilter, AuthPage with autofill support, and Admin Users tab with persisted last_login_at.',
      'Scoped activities, Strava sync, street coverage (V12 per-user PK), and duplicate hash checks (V14) per user.',
      'Wired Authorization headers across all frontend pages/actions and added shared auth_http.dart helpers.',
      'Fixed per-user coverage upsert SQL in StreetCoverageService and guarded recalc city-name lookups against transient DB disconnects.',
      'Added dynamic OS-independent BUILD_TIME display via mobile/tool/run_web.dart.',
      'Added per-user MCP tools (list_users, count_user_activities defaulting to userId=1) and refined LocalStrategy heuristic.',
      'Hardened PasswordHasher iteration limits, AuthFilter no-store cache headers, and AdminUsersController request user reuse.',
    ],
  ),
  ReleaseNote(
    version: 'v0.9.0',
    date: '2026-12-23',
    title: 'MCP Server, Sequential Import Pipeline, Valhalla City Border & Duplicate Tools',
    changes: [
      'Added built-in Spring Boot MCP endpoint (POST /mcp, proper 405/400 handling) with 13 read-only, payload-capped tools documented in docs/MCP.md.',
      'Added sequential debounced ImportPipelineService and bounded AppAlertService ring buffer (GET /api/v1/admin/alerts, GET /api/v1/admin/pipeline/status).',
      'Added GET /api/v1/cities/{cityId}/yearly-stats endpoint and get_city_yearly_stats MCP tool.',
      'Added City border (Beta) route mode powered by Valhalla pedestrian routing (break endpoints, 2000 m snap radius, up-front /locate tile check, amber warnings banner, pure shortest-path fallback with 250 m border buffer, through-road snapping, and purple city boundary outline).',
      'Fixed Complete city (Beta) to load 100% of city segments via loadAllSegmentsForCity (no radius/row limit), enforce city_id, display purple city boundary, and raise maxStepsSinceNewWork to 1000.',
      'Fixed Complete radius bridge ping-pong loops, tightened border margins (+25 m / +50 m, >= 50% points inside, < 0.99 threshold), tuned bridge start-bias to cut repetition at large radii, added draggable map resize handle and slider, and hid unused km controls in unlimited modes.',
      'Added mode-specific route optimization progress messages in RoutePlannerPage.',
      'Improved duplicate activity detection (15s sargable BETWEEN window, 5% distance, PostGIS start/Hausdorff check), added Delete All Old / Delete All New / Delete All bulk actions with immediate progress bars, and added DELETE /api/v1/activities/all.',
      'Improved Batch Upload in-progress UI for large ~200 MB ZIP files and format-aware ZIP/GZ (FIT/TCX/GPX) error logging.',
      'Added Geofabrik PBF update checks (HTTP HEAD Last-Modified), Valhalla rebuild-request endpoint, scripts/add_valhalla_country.sh, and Admin PBF Manager Check Updates / Valhalla buttons (shown for downloaded countries only).',
      'Added clickable city map links in City Boundary Anomalies, color-coded Server Logs, explicit feedback for Merge Duplicate Cities and Backfill Activity Names, CartoDB Voyager map tiles with OSM fallback, and collapsible BackendStatusBanner.',
      'Added docs/ROUTE_MODES.md, docs/VALHALLA_COUNTRIES.md, RouteOptimizerModesGoalTest, and ignored *.lock / *.lockfile in .gitignore.',
    ],
  ),
  ReleaseNote(
    version: 'v0.8.0',
    date: '2026-12-20',
    title: 'Phase 7 Audit Fixes, Batch Previews & Cities Timeline',
    changes: [
      'Fixed URL hash routing crash and preserved deep links (#/activities/<id>, #/cities/<id>).',
      'Optimized LifeMap loading with single-row ST_AsGeoJSON chunks, eliminated O(N²) copying, and added GPS anomaly detection.',
      'Eliminated Activities N+1 mini-map requests via GET /api/v1/activities/tracks/batch, normalized activity types, and added Strava-style names for generic TCX/FIT imports.',
      'Added adaptive idle polling backoff across HomeShell, Admin, and Strava; disabled Strava actions when unconfigured; improved Overpass mirror health icons and cleared stale recalculation fields.',
      'Added Cities pinning, inline City Timeline bar, Fit city / Recalculate buttons, distinct Completed/In progress/To do/Activity colors, color legend, and Almost ≥80% filter with sorting.',
      'Added Admin Segments search, sort, filters, coverage progress bars, click-to-open city view, and Geofabrik Slovenia support.',
      'Refactored all 6 Route Optimizer modes with sub-edge tracking (edgeKey), live SSE streaming, parameterized SQL, saved start location, bordered mode dropdown, and visible OSM attribution.',
    ],
  ),
  ReleaseNote(
    version: 'v0.6.0',
    date: '2026-12-13',
    title: 'Autonomous Pipeline, Route Modes & UX Polish',
    changes: [
      'Autonomous incremental coverage recalculation and city discovery triggered automatically on new activity imports.',
      'Persistent runtime configuration saved to ./data/runtime_config.json and applied immediately without server restart.',
      'Route Optimizer: 3 optimization modes (Complete streets, Fill local area, Min repeat), visible Start/End fields with left GPS icons, quick distance presets (3-25 km), movable/deletable waypoints, and Walked roads pre-planning layer.',
      'Route Optimizer: Nominatim address search & autocomplete sorted by distance, variant comparison chips, map legend, and street polyline highlight on click.',
      'Activities & Cities: Strava-style activity cards with city name badges and configurable Mini-maps, street-count default sorting, In progress filter, dual color-coded progress bars, Plan route jump, and persistent Dark Mode.',
      'Persistent city_discovery_cells retry queue with exponential backoff, (name, country) city uniqueness, and Admin discovery errors viewer/retry.',
    ],
  ),
  ReleaseNote(
    version: 'v0.5.0',
    date: '2026-12-07',
    title: 'Decoupled 4-Job Pipeline & Geofabrik PBF Manager',
    changes: [
      'Split pipeline into 4 Admin-managed jobs (Import, City Discovery, Segment Import, Coverage Recalculation) with Pause/Resume/Stop/Restart controls.',
      'Overpass mirror health monitoring, effectiveness sorting, country-aware filtering, and persistent stats.',
      'Geofabrik PBF Manager with sequential download queue, HTTP Range pause/resume, speed & ETA, osmium import, and file deletion.',
    ],
  ),
  ReleaseNote(
    version: 'v0.4.0',
    date: '2026-12-06',
    title: 'Admin Panel, Route Variants & GPX Export',
    changes: [
      'Admin Panel with live task monitoring and runtime parameter controls.',
      'Route Optimizer GPX export, route variants history, color-coded segments, direction arrows, and custom route evaluation.',
      'City Map boundary polygon (ST_ConcaveHull), completed/in-progress streets, and activity filters.',
    ],
  ),
  ReleaseNote(
    version: 'v0.3.0',
    date: '2026-12-05',
    title: 'Route Optimizer & Interactive Street Check',
    changes: [
      'Graph-based route optimizer over PostGIS street_segments and street_coverage.',
      'Address geocoding, interactive map picker, and nearby street coverage radius view.',
    ],
  ),
  ReleaseNote(
    version: 'v0.2.0',
    date: '2026-11-30',
    title: 'Browser Activity & City Coverage Dashboards',
    changes: [
      'Browser-based GPX/TCX/ZIP upload, activity route preview, per-activity completed streets, and city coverage summaries.',
      'Multi-mirror Overpass API fallback and PostGIS linear-referencing map matching.',
    ],
  ),
];
