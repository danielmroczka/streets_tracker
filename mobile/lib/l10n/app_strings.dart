import 'package:flutter/foundation.dart';

/// Active UI language code (`'en'` by default, or `'pl'`).
final ValueNotifier<String> appLocaleNotifier = ValueNotifier<String>('en');

/// Lightweight, zero-codegen localization helper for English (default) and Polish.
class AppStrings {
  const AppStrings._();

  static const Map<String, Map<String, String>> _translations = {
    'en': {
      'nav.activities': 'Activities',
      'nav.cities': 'Cities',
      'nav.street_check': 'Street Check',
      'nav.routes': 'Routes',
      'nav.lifemap': 'LifeMap',
      'nav.strava': 'Strava',
      'nav.admin': 'Admin',
      'nav.more': 'More',
      'action.logout': 'Log out',
      'action.switch_theme': 'Toggle theme',
      'action.switch_language': 'Switch language (EN/PL)',
      'action.refresh': 'Refresh',
      'action.upload': 'Upload activity files',
      'action.save': 'Save',
      'action.cancel': 'Cancel',
      'action.retry': 'Retry',
      'auth.sign_in': 'Sign in',
      'auth.register': 'Create account',
      'auth.username': 'Username',
      'auth.password': 'Password',
      'activities.empty_title': 'No activities yet',
      'activities.empty_subtitle':
          'Upload .gpx, .tcx, .fit, .gz, or .zip files, drop them here, or connect Strava Sync.',
      'cities.title': 'Cities Coverage',
      'cities.filter': 'Filter cities...',
      'routes.title': 'Route Optimizer',
      'strava.title': 'Strava Sync',
      'admin.title': 'Admin Panel',
      'common.backend_unreachable': 'Backend unreachable',
    },
    'pl': {
      'nav.activities': 'Aktywności',
      'nav.cities': 'Miasta',
      'nav.street_check': 'Ulice',
      'nav.routes': 'Trasy',
      'nav.lifemap': 'LifeMap',
      'nav.strava': 'Strava',
      'nav.admin': 'Admin',
      'nav.more': 'Więcej',
      'action.logout': 'Wyloguj',
      'action.switch_theme': 'Zmień motyw',
      'action.switch_language': 'Zmień język (EN/PL)',
      'action.refresh': 'Odśwież',
      'action.upload': 'Wgraj pliki aktywności',
      'action.save': 'Zapisz',
      'action.cancel': 'Anuluj',
      'action.retry': 'Ponów',
      'auth.sign_in': 'Zaloguj się',
      'auth.register': 'Utwórz konto',
      'auth.username': 'Nazwa użytkownika',
      'auth.password': 'Hasło',
      'activities.empty_title': 'Brak aktywności',
      'activities.empty_subtitle':
          'Wgraj pliki .gpx, .tcx, .fit, .gz lub .zip, upuść je tutaj albo połącz Strava Sync.',
      'cities.title': 'Pokrycie miast',
      'cities.filter': 'Filtruj miasta...',
      'routes.title': 'Planer tras',
      'strava.title': 'Synchronizacja Strava',
      'admin.title': 'Panel admina',
      'common.backend_unreachable': 'Brak połączenia z backendem',
    },
  };

  static String normalize(String? code) =>
      code?.trim().toLowerCase() == 'pl' ? 'pl' : 'en';

  static String tr(String key, {String? locale}) {
    final active = normalize(locale ?? appLocaleNotifier.value);
    return _translations[active]?[key] ?? _translations['en']?[key] ?? key;
  }
}

/// Top-level convenience shortcut for translated strings.
String tr(String key, {String? locale}) => AppStrings.tr(key, locale: locale);
