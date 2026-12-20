import 'dart:convert';

import '../models/street_coverage.dart';
import '../theme_prefs_stub.dart' if (dart.library.js_interop) '../theme_prefs_web.dart';

/// Lightweight local cache for recently inspected streets to support weak-signal / offline viewing.
class OfflineStreetCache {
  static const _prefKey = 'offline_nearby_streets_v1';

  static void save(List<StreetCoverage> streets) {
    final encoded = jsonEncode(
      streets
          .take(100)
          .map((s) => {
                'streetId': s.streetId,
                'streetName': s.streetName,
                'highway': s.highway,
                'totalLengthM': s.totalLengthM,
                'coveredLengthM': s.coveredLengthM,
                'remainingLengthM': s.remainingLengthM,
                'coveredRatio': s.coveredRatio,
                'distanceToUserM': s.distanceToUserM,
              })
          .toList(),
    );
    savePref(_prefKey, encoded);
  }

  static List<StreetCoverage> load() {
    final raw = loadPref(_prefKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => StreetCoverage.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return const [];
    }
  }
}
