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

  test('sampleWaypoints removes consecutive duplicate points so Mapy.com accepts the route', () {
    const dupRoute = [
      LatLng(50.040373, 19.824759),
      LatLng(50.040373, 19.824759),
      LatLng(50.040380, 19.824760),
      LatLng(50.041000, 19.826000),
      LatLng(50.042000, 19.828000),
    ];
    final sampled = NavigationLinks.sampleWaypoints(dupRoute, maxPoints: 10);
    expect(sampled.length, 3);
    expect(sampled.first, dupRoute.first);
    expect(sampled.last, dupRoute.last);
  });

  test('buildMapyComChunks and buildGoogleMapsChunks split long routes with overlapping seams', () {
    final longRoute = List<LatLng>.generate(
      40,
      (i) => LatLng(50.0 + i * 0.001, 19.9 + i * 0.001),
    );
    final mapyChunks = NavigationLinks.buildMapyComChunks(longRoute, pointsPerChunk: 17);
    final googleChunks = NavigationLinks.buildGoogleMapsChunks(longRoute, pointsPerChunk: 11);

    expect(mapyChunks.length, greaterThanOrEqualTo(3));
    expect(googleChunks.length, greaterThanOrEqualTo(4));
    expect(mapyChunks.first.queryParameters['end'], mapyChunks[1].queryParameters['start']);
    expect(googleChunks.first.queryParameters['destination'], googleChunks[1].queryParameters['origin']);
  });

  test('builders return null for routes with fewer than 2 points', () {
    expect(NavigationLinks.buildMapyComUrl(const [LatLng(50, 19)]), isNull);
    expect(NavigationLinks.buildGoogleMapsUrl(const []), isNull);
  });
}
