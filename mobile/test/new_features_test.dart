import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/city_map_page.dart';
import 'package:streets_tracker_mobile/lifemap_page.dart';
import 'package:streets_tracker_mobile/models/city_coverage.dart';
import 'package:streets_tracker_mobile/services/street_cache.dart';
import 'package:streets_tracker_mobile/strava_sync_page.dart';

void main() {
  test('OfflineStreetCache returns empty list safely when unpopulated', () {
    expect(OfflineStreetCache.load(), isEmpty);
  });

  testWidgets('CityMapPage renders Fit city, Recalculate, and Timeline actions', (tester) async {
    const city = CityCoverage(
      cityId: 1,
      cityName: 'Kraków',
      country: 'Polska',
      totalStreets: 100,
      coveredStreets: 40,
      totalLengthM: 10000,
      coveredLengthM: 4000,
      coveredRatio: 0.4,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: CityMapPage(city: city, apiBaseUrl: 'http://127.0.0.1:1/api/v1'),
      ),
    );
    expect(find.byIcon(Icons.fit_screen), findsOneWidget);
    expect(find.byIcon(Icons.sync), findsOneWidget);
    expect(find.byIcon(Icons.timeline), findsOneWidget);
  });

  testWidgets('LifeMapPage renders GPS anomaly detector and refresh buttons', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LifeMapPage(apiBaseUrl: 'http://127.0.0.1:1/api/v1'),
      ),
    );
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(find.byIcon(Icons.refresh), findsOneWidget);
  });

  testWidgets('StravaSyncPage disables Start and Restart when unconfigured', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: StravaSyncPage(apiBaseUrl: 'http://127.0.0.1:1/api/v1'),
      ),
    );
    await tester.pump();

    final startButton = tester.widget<ElevatedButton>(
      find.ancestor(of: find.text('Start'), matching: find.byType(ElevatedButton)),
    );
    final restartButton = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text('Restart'), matching: find.byType(OutlinedButton)),
    );
    expect(startButton.onPressed, isNull);
    expect(restartButton.onPressed, isNull);
  });
}
