import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/models/activity_summary.dart';
import 'package:streets_tracker_mobile/models/city_coverage.dart';
import 'package:streets_tracker_mobile/widgets/empty_state.dart';

void main() {
  group('CityCoverage', () {
    test('computes streetCoverageRatio and lengthCoverageRatio safely', () {
      const city = CityCoverage(
        cityId: 1,
        cityName: 'Warsaw',
        totalStreets: 100,
        coveredStreets: 25,
        totalLengthM: 10000,
        coveredLengthM: 4000,
        coveredRatio: 0.4,
      );
      expect(city.streetCoverageRatio, closeTo(0.25, 1e-6));
      expect(city.lengthCoverageRatio, closeTo(0.40, 1e-6));
      expect(city.coveredPercent, 40);

      const empty = CityCoverage(
        cityId: 2,
        cityName: 'Empty',
        totalStreets: 0,
        coveredStreets: 0,
        totalLengthM: 0,
        coveredLengthM: 0,
        coveredRatio: 0,
      );
      expect(empty.streetCoverageRatio, 0.0);
      expect(empty.lengthCoverageRatio, 0.0);
    });
  });

  group('ActivitySummary', () {
    test('parses optional cityName and coverage badges', () {
      final act = ActivitySummary.fromJson({
        'id': 42,
        'name': 'Morning Run',
        'activityType': 'Run',
        'distanceM': 5200,
        'importedAt': '2026-12-12T10:00:00Z',
        'cityName': 'Warsaw',
        'newCoverageKm': 1.45,
        'completedStreets': 3,
      });
      expect(act.id, 42);
      expect(act.cityName, 'Warsaw');
      expect(act.newCoverageKm, 1.45);
      expect(act.completedStreets, 3);
    });
  });

  group('coverageColor', () {
    test('returns green >= 80%, blue >= 30%, amber < 30%', () {
      expect(coverageColor(0.85), Colors.green);
      expect(coverageColor(0.50), Colors.blueAccent);
      expect(coverageColor(0.10), Colors.amber.shade700);
    });
  });
}
