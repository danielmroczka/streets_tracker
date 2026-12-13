import 'package:flutter/material.dart';

import '../theme_prefs_stub.dart' if (dart.library.js_interop) '../theme_prefs_web.dart';

class MapColorsConfig {
  final Color newCoverage;
  final Color repetition;
  final Color walked;
  final Color selectedStreet;
  final Color activityTrack;

  const MapColorsConfig({
    this.newCoverage = const Color(0xFF3B82F6),
    this.repetition = const Color(0xFFEF4444),
    this.walked = const Color(0xFF10B981),
    this.selectedStreet = const Color(0xFFFACC15),
    this.activityTrack = const Color(0xFFEF4444),
  });

  MapColorsConfig copyWith({
    Color? newCoverage,
    Color? repetition,
    Color? walked,
    Color? selectedStreet,
    Color? activityTrack,
  }) {
    return MapColorsConfig(
      newCoverage: newCoverage ?? this.newCoverage,
      repetition: repetition ?? this.repetition,
      walked: walked ?? this.walked,
      selectedStreet: selectedStreet ?? this.selectedStreet,
      activityTrack: activityTrack ?? this.activityTrack,
    );
  }
}

Color _loadColor(String key, Color fallback) {
  final raw = loadPref(key);
  if (raw == null) return fallback;
  final parsed = int.tryParse(raw);
  return parsed != null ? Color(parsed) : fallback;
}

final ValueNotifier<MapColorsConfig> mapColorsNotifier = ValueNotifier(
  MapColorsConfig(
    newCoverage: _loadColor('color_new_coverage', const Color(0xFF3B82F6)),
    repetition: _loadColor('color_repetition', const Color(0xFFEF4444)),
    walked: _loadColor('color_walked', const Color(0xFF10B981)),
    selectedStreet: _loadColor('color_selected_street', const Color(0xFFFACC15)),
    activityTrack: _loadColor('color_activity_track', const Color(0xFFEF4444)),
  ),
);

void updateMapColors(MapColorsConfig next) {
  mapColorsNotifier.value = next;
  savePref('color_new_coverage', next.newCoverage.toARGB32().toString());
  savePref('color_repetition', next.repetition.toARGB32().toString());
  savePref('color_walked', next.walked.toARGB32().toString());
  savePref('color_selected_street', next.selectedStreet.toARGB32().toString());
  savePref('color_activity_track', next.activityTrack.toARGB32().toString());
}
