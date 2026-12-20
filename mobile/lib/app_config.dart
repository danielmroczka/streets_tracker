import 'package:flutter/material.dart';
import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';

const String apiBaseUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://localhost:8080/api/v1',
);

const String appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.8.0',
);

const int appBuildNumber = int.fromEnvironment(
  'BUILD_NUMBER',
  defaultValue: 8,
);

const String appBuildTime = String.fromEnvironment(
  'BUILD_TIME',
  defaultValue: '2026-12-20 09:34',
);

final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier(loadSavedThemeMode());
final ValueNotifier<String?> routeTargetCityNotifier = ValueNotifier(null);
final ValueNotifier<int?> tabIndexNotifier = ValueNotifier(null);
