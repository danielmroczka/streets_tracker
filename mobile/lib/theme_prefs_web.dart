import 'dart:js_interop';

import 'package:flutter/material.dart';

@JS('localStorage.getItem')
external String? _getItem(String key);

@JS('localStorage.setItem')
external void _setItem(String key, String value);

@JS('window.location.reload')
external void _windowReload();

@JS('window.open')
external void _windowOpenTab(String url, String target);

@JS('window.history.replaceState')
external void _historyReplaceState(JSAny? data, String title, String url);

const _themeKey = 'streets_tracker_theme_mode';

Future<void> initPrefs() async {}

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

void openExternalUrl(String url) => _windowOpenTab(url, '_blank');

void setUrlFragment(String fragment) {
  final normalized = fragment.startsWith('/') ? fragment : '/$fragment';
  _historyReplaceState(null, '', '#$normalized');
}

