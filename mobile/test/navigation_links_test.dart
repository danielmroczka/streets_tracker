import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:streets_tracker_mobile/utils/navigation_links.dart';

void main() {
  final sampleRoute = List<LatLng>.generate(
    25,
    (i) => LatLng(50.0 + i * 0.001, 19.9 + i * 0.001),
  );

  test('sampleWaypoints preserves start and end and caps length', () {
    final sampled = NavigationLinks.sampleWaypoints(sampleRoute, maxPoints: 5);
    expect(sampled.length, 5);
    expect(sampled.first, sampleRoute.first);
    expect(sampled.last, sampleRoute.last);
  });

  test('buildMapyComUrl generates valid Mapy.com route URL with lon,lat order', () {
    final uri = NavigationLinks.buildMapyComUrl(sampleRoute, maxWaypoints: 5);
    expect(uri, isNotNull);
    expect(uri!.host, 'mapy.com');
    expect(uri.path, '/fnc/v1/route');
    expect(uri.queryParameters['routeType'], 'foot_fast');
    expect(uri.queryParameters['start'], '19.900000,50.000000');
    expect(uri.queryParameters['end'], '19.924000,50.024000');
    expect(uri.queryParameters['waypoints']?.split(';').length, 3);
  });

  test('buildGoogleMapsUrl generates valid Google Maps directions URL with lat,lon order', () {
    final uri = NavigationLinks.buildGoogleMapsUrl(sampleRoute, maxIntermediateWaypoints: 4);
    expect(uri, isNotNull);
    expect(uri!.host, 'www.google.com');
    expect(uri.path, '/maps/dir/');
    expect(uri.queryParameters['travelmode'], 'walking');
    expect(uri.queryParameters['origin'], '50.000000,19.900000');
    expect(uri.queryParameters['destination'], '50.024000,19.924000');
    expect(uri.queryParameters['waypoints']?.split('|').length, 4);
  });

  test('builders return null for routes with fewer than 2 points', () {
    expect(NavigationLinks.buildMapyComUrl(const [LatLng(50, 19)]), isNull);
    expect(NavigationLinks.buildGoogleMapsUrl(const []), isNull);
  });
}
