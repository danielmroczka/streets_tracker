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
