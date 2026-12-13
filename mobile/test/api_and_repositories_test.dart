import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/data/release_notes.dart';
import 'package:streets_tracker_mobile/models/map_colors.dart';
import 'package:streets_tracker_mobile/services/api_client.dart';

void main() {
  group('ApiClient & ApiException', () {
    test('uri normalizes leading slash and omits empty query params', () {
      const client = ApiClient(baseUrl: 'http://localhost:8080/api/v1');

      expect(client.uri('activities').toString(), 'http://localhost:8080/api/v1/activities');
      expect(client.uri('/cities/coverage', {}).toString(), 'http://localhost:8080/api/v1/cities/coverage');
      expect(
        client.uri('/streets/nearby', {'lat': '52.2', 'lon': '21.0'}).toString(),
        'http://localhost:8080/api/v1/streets/nearby?lat=52.2&lon=21.0',
      );
    });

    test('ApiException formats status code when present', () {
      expect(const ApiException('Not found', statusCode: 404).toString(), 'HTTP 404: Not found');
      expect(const ApiException('Timeout').toString(), 'Timeout');
    });
  });

  group('MapColorsConfig', () {
    test('copyWith overrides individual layer colors while preserving defaults', () {
      const base = MapColorsConfig();
      final updated = base.copyWith(walked: Colors.purple, newCoverage: Colors.cyan);

      expect(updated.walked, Colors.purple);
      expect(updated.newCoverage, Colors.cyan);
      expect(updated.repetition, base.repetition);
      expect(updated.selectedStreet, base.selectedStreet);
    });

    test('updateMapColors updates notifier value', () {
      final original = mapColorsNotifier.value;
      addTearDown(() => updateMapColors(original));

      final next = original.copyWith(selectedStreet: Colors.orange);
      updateMapColors(next);
      expect(mapColorsNotifier.value.selectedStreet, Colors.orange);
    });
  });

  group('ReleaseNotes', () {
    test('appReleaseNotes entries are populated with version, date, title, and changes', () {
      expect(appReleaseNotes, isNotEmpty);
      for (final note in appReleaseNotes) {
        expect(note.version, isNotEmpty);
        expect(note.date, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
        expect(note.title, isNotEmpty);
        expect(note.changes, isNotEmpty);
      }
    });
  });
}
