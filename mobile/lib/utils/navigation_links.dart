import 'package:latlong2/latlong.dart';

/// Builds turn-by-turn navigation deep links for Mapy.com (Mapy.cz) and Google Maps
/// by evenly sampling waypoints along a planned route polyline.
class NavigationLinks {
  const NavigationLinks._();

  /// Evenly samples up to [maxPoints] distinct points from [route]
  /// (always preserving start and end, and removing consecutive points closer than [minGapM] meters).
  static List<LatLng> sampleWaypoints(
    List<LatLng> route, {
    int maxPoints = 10,
    double minGapM = 15.0,
  }) {
    if (route.isEmpty) return const [];
    final dist = const Distance();
    final deduped = <LatLng>[route.first];
    for (var i = 1; i < route.length; i++) {
      if (dist.as(LengthUnit.Meter, deduped.last, route[i]) >= minGapM) {
        deduped.add(route[i]);
      }
    }
    if (deduped.length == 1 && route.length >= 2) {
      deduped.add(route.last);
    }
    if (deduped.length <= maxPoints || maxPoints < 2) return deduped;
    final result = <LatLng>[];
    final step = (deduped.length - 1) / (maxPoints - 1);
    for (var i = 0; i < maxPoints; i++) {
      final idx = (i * step).round().clamp(0, deduped.length - 1);
      final pt = deduped[idx];
      if (result.isEmpty || dist.as(LengthUnit.Meter, result.last, pt) >= minGapM) {
        result.add(pt);
      }
    }
    if (result.last != deduped.last &&
        dist.as(LengthUnit.Meter, result.last, deduped.last) >= minGapM) {
      result.add(deduped.last);
    }
    return result;
  }

  static String _fmt(double v) => v.toStringAsFixed(6);

  /// Official Mapy.com (formerly Mapy.cz) route planner URL with walking mode.
  /// `/fnc/v1/route` accepts up to 15 intermediate waypoints (17 points including start and end).
  static Uri? buildMapyComUrl(List<LatLng> route, {int maxWaypoints = 17}) {
    if (route.length < 2) return null;
    final pts = sampleWaypoints(route, maxPoints: maxWaypoints);
    final start = pts.first;
    final end = pts.last;
    final mid = pts.length > 2 ? pts.sublist(1, pts.length - 1) : const <LatLng>[];

    final params = <String, String>{
      'start': '${_fmt(start.longitude)},${_fmt(start.latitude)}',
      'end': '${_fmt(end.longitude)},${_fmt(end.latitude)}',
      'routeType': 'foot_fast',
      if (mid.isNotEmpty)
        'waypoints': mid.map((p) => '${_fmt(p.longitude)},${_fmt(p.latitude)}').join(';'),
    };
    return Uri.https('mapy.com', '/fnc/v1/route', params);
  }

  /// Splits a long route into sequential Mapy.com URLs (each <= 17 points: start + 15 via-points + end).
  static List<Uri> buildMapyComChunks(List<LatLng> route, {int pointsPerChunk = 17, double minGapM = 35.0}) {
    final deduped = _dedupe(route, minGapM: minGapM);
    if (deduped.length < 2) return const [];
    final chunks = <Uri>[];
    var startIdx = 0;
    while (startIdx < deduped.length - 1) {
      final endIdx = (startIdx + pointsPerChunk - 1).clamp(0, deduped.length - 1);
      final slice = deduped.sublist(startIdx, endIdx + 1);
      final uri = buildMapyComUrl(slice, maxWaypoints: pointsPerChunk);
      if (uri != null) chunks.add(uri);
      if (endIdx >= deduped.length - 1) break;
      startIdx = endIdx;
    }
    return chunks;
  }

  /// Splits a long route into sequential Google Maps URLs (each <= 11 points: origin + 9 via-points + destination).
  static List<Uri> buildGoogleMapsChunks(List<LatLng> route, {int pointsPerChunk = 11, double minGapM = 35.0}) {
    final deduped = _dedupe(route, minGapM: minGapM);
    if (deduped.length < 2) return const [];
    final chunks = <Uri>[];
    var startIdx = 0;
    while (startIdx < deduped.length - 1) {
      final endIdx = (startIdx + pointsPerChunk - 1).clamp(0, deduped.length - 1);
      final slice = deduped.sublist(startIdx, endIdx + 1);
      final uri = buildGoogleMapsUrl(slice, maxIntermediateWaypoints: pointsPerChunk - 2);
      if (uri != null) chunks.add(uri);
      if (endIdx >= deduped.length - 1) break;
      startIdx = endIdx;
    }
    return chunks;
  }

  static List<LatLng> _dedupe(List<LatLng> route, {double minGapM = 15.0}) {
    if (route.isEmpty) return const [];
    const dist = Distance();
    final deduped = <LatLng>[route.first];
    for (var i = 1; i < route.length; i++) {
      if (dist.as(LengthUnit.Meter, deduped.last, route[i]) >= minGapM) {
        deduped.add(route[i]);
      }
    }
    if (deduped.length == 1 && route.length >= 2) {
      deduped.add(route.last);
    }
    return deduped;
  }

  /// Official Google Maps Directions URL with walking travel mode.
  /// Note: Google Maps limits URL waypoints to ~9 intermediate points on mobile/web.
  static Uri? buildGoogleMapsUrl(List<LatLng> route, {int maxIntermediateWaypoints = 9}) {
    if (route.length < 2) return null;
    final pts = sampleWaypoints(route, maxPoints: maxIntermediateWaypoints + 2);
    final origin = pts.first;
    final dest = pts.last;
    final mid = pts.length > 2 ? pts.sublist(1, pts.length - 1) : const <LatLng>[];

    final params = <String, String>{
      'api': '1',
      'travelmode': 'walking',
      'origin': '${_fmt(origin.latitude)},${_fmt(origin.longitude)}',
      'destination': '${_fmt(dest.latitude)},${_fmt(dest.longitude)}',
      if (mid.isNotEmpty)
        'waypoints': mid.map((p) => '${_fmt(p.latitude)},${_fmt(p.longitude)}').join('|'),
    };
    return Uri.https('www.google.com', '/maps/dir/', params);
  }
}
