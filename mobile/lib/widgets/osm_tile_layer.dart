import 'package:flutter_map/flutter_map.dart';

/// Shared OpenStreetMap [TileLayer] configuration used across map views.
///
/// Uses CartoDB Voyager raster tiles (fast, CORS-friendly, higher rate limits)
/// with the official OpenStreetMap tile server as a fallback when a tile fails.
TileLayer buildOsmTileLayer({int maxZoom = 19}) {
  return TileLayer(
    urlTemplate: 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
    subdomains: const ['a', 'b', 'c', 'd'],
    fallbackUrl: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'com.streetstracker.mobile',
    maxZoom: maxZoom.toDouble(),
    maxNativeZoom: maxZoom,
    evictErrorTileStrategy: EvictErrorTileStrategy.notVisibleRespectMargin,
  );
}
