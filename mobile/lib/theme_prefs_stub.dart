import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const MethodChannel _prefsChannel = MethodChannel('com.streetstracker/prefs');
const String _themeKey = 'streets_tracker_theme_mode';
final Map<String, String> _prefsCache = <String, String>{};

Future<void> initPrefs() async {
  if (!Platform.isAndroid) return;
  try {
    final map = await _prefsChannel.invokeMapMethod<String, String>('getAll');
    if (map != null) {
      _prefsCache
        ..clear()
        ..addAll(map);
    }
  } catch (_) {}
}

void _persist(String fullKey, String value) {
  _prefsCache[fullKey] = value;
  if (!Platform.isAndroid) return;
  _prefsChannel.invokeMethod<bool>('set', {
    'key': fullKey,
    'value': value,
  }).catchError((_) => null);
}

ThemeMode loadSavedThemeMode() {
  final raw = _prefsCache[_themeKey];
  if (raw == 'dark') return ThemeMode.dark;
  if (raw == 'light') return ThemeMode.light;
  return ThemeMode.system;
}

void saveThemeMode(ThemeMode mode) => _persist(_themeKey, mode.name);

String? loadPref(String key) => _prefsCache['streets_tracker_$key'];

void savePref(String key, String value) => _persist('streets_tracker_$key', value);

void reloadWebApp() {}

void openExternalUrl(String url) {}

void setUrlFragment(String fragment) {}

