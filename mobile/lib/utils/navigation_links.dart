import 'package:latlong2/latlong.dart';

/// Builds turn-by-turn navigation deep links for Mapy.com (Mapy.cz) and Google Maps
/// by evenly sampling waypoints along a planned route polyline.
class NavigationLinks {
  const NavigationLinks._();

  /// Evenly samples up to [maxPoints] points from [route] (always preserving start and end).
  static List<LatLng> sampleWaypoints(List<LatLng> route, {int maxPoints = 10}) {
    if (route.length <= maxPoints || maxPoints < 2) return List<LatLng>.of(route);
    final result = <LatLng>[];
    final step = (route.length - 1) / (maxPoints - 1);
    for (var i = 0; i < maxPoints; i++) {
      final idx = (i * step).round().clamp(0, route.length - 1);
      result.add(route[idx]);
    }
    return result;
  }

  static String _fmt(double v) => v.toStringAsFixed(6);

  /// Official Mapy.com (formerly Mapy.cz) route planner URL with walking mode.
  static Uri? buildMapyComUrl(List<LatLng> route, {int maxWaypoints = 15}) {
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
