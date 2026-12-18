import 'package:flutter_map/flutter_map.dart';

/// Shared OpenStreetMap [TileLayer] configuration used across map views.
TileLayer buildOsmTileLayer({int maxZoom = 19}) {
  return TileLayer(
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'com.streetstracker.mobile',
    maxZoom: maxZoom.toDouble(),
  );
}
