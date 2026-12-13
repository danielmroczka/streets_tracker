import 'dart:js_interop';

import 'package:flutter/material.dart';

@JS('localStorage.getItem')
external String? _getItem(String key);

@JS('localStorage.setItem')
external void _setItem(String key, String value);

@JS('window.location.reload')
external void _windowReload();

const _themeKey = 'streets_tracker_theme_mode';

ThemeMode loadSavedThemeMode() {
  final raw = _getItem(_themeKey);
  if (raw == 'dark') return ThemeMode.dark;
  if (raw == 'light') return ThemeMode.light;
  return ThemeMode.system;
}

void saveThemeMode(ThemeMode mode) {
  _setItem(_themeKey, mode.name);
}

String? loadPref(String key) => _getItem('streets_tracker_$key');

void savePref(String key, String value) => _setItem('streets_tracker_$key', value);

void reloadWebApp() => _windowReload();

