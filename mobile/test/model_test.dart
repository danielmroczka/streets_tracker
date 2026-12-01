import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/models/activity_summary.dart';
import 'package:streets_tracker_mobile/models/city_coverage.dart';
import 'package:streets_tracker_mobile/models/street_coverage.dart';

void main() {
  group('StreetCoverage.fromJson', () {
    test('parses integer and double JSON numbers safely', () {
      final json = {
        'streetId': 42,
        'streetName': 'Marszałkowska',
        'highway': 'primary',
        'totalLengthM': 1000,
        'coveredLengthM': 750.5,
        'remainingLengthM': 249.5,
        'coveredRatio': 0.7505,
        'distanceToUserM': 12,
      };

      final street = StreetCoverage.fromJson(json);

      expect(street.streetId, 42);
      expect(street.streetName, 'Marszałkowska');
      expect(street.totalLengthM, 1000.0);
      expect(street.coveredPercent, 75);
      expect(street.distanceToUserM, 12.0);
    });
  });

  group('ActivitySummary.fromJson', () {
    test('parses activity metadata with nullable fields', () {
      final json = {
        'id': 7,
        'name': 'Afternoon Walk',
        'activityType': 'walking',
        'startedAt': '2026-11-26T12:56:38Z',
        'distanceM': 5432.1,
        'importedAt': '2026-11-30T18:00:00Z',
      };

      final act = ActivitySummary.fromJson(json);

      expect(act.id, 7);
      expect(act.name, 'Afternoon Walk');
      expect(act.distanceM, 5432.1);
      expect(act.startedAt?.year, 2026);
    });
  });

  group('CityCoverage.fromJson', () {
    test('parses city coverage summary', () {
      final json = {
        'cityId': 1,
        'cityName': 'Warszawa',
        'country': 'Poland',
        'totalStreets': 5462,
        'coveredStreets': 120,
        'totalLengthM': 2000000,
        'coveredLengthM': 100000,
        'coveredRatio': 0.05,
      };

      final city = CityCoverage.fromJson(json);

      expect(city.cityName, 'Warszawa');
      expect(city.totalStreets, 5462);
      expect(city.coveredStreets, 120);
      expect(city.coveredPercent, 5);
    });
  });
}
