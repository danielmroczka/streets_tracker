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
      'auth.sign_in_subtitle': 'Sign in to continue',
      'auth.register_subtitle': 'Create a new account',
      'auth.switch_to_login': 'Already have an account? Sign in',
      'auth.switch_to_register': 'Need an account? Create one',
      'auth.show_password': 'Show password',
      'auth.hide_password': 'Hide password',
      'auth.username': 'Username',
      'auth.password': 'Password',
      'activities.title': 'Activities',
      'activities.empty_title': 'No activities yet',
      'activities.empty_subtitle':
          'Upload .gpx, .tcx, .fit, .gz, or .zip files, drop them here, or connect Strava Sync.',
      'cities.title': 'Cities Coverage',
      'cities.filter': 'Filter cities...',
      'cities.all_countries': 'All countries',
      'cities.in_progress': 'In progress',
      'cities.show_all': 'Show all',
      'cities.plan_route': 'Plan route here',
      'cities.recalculate_city': 'Recalculate this city',
      'routes.title': 'Route Optimizer',
      'routes.calculate': 'Calculate',
      'routes.start': 'Start',
      'routes.end_optional': 'End (optional)',
      'street_check.title': 'Street Check',
      'lifemap.title': 'LifeMap',
      'strava.title': 'Strava Sync',
      'admin.title': 'Admin Panel',
      'admin.tab_tasks': 'Tasks & Logs',
      'admin.tab_params': 'Runtime Parameters',
      'admin.tab_releases': 'Release Notes',
      'admin.tab_batch': 'Batch Import',
      'admin.tab_segments': 'Segments',
      'admin.tab_users': 'Users',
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
      'auth.sign_in_subtitle': 'Zaloguj się, aby kontynuować',
      'auth.register_subtitle': 'Utwórz nowe konto',
      'auth.switch_to_login': 'Masz już konto? Zaloguj się',
      'auth.switch_to_register': 'Nie masz konta? Utwórz je',
      'auth.show_password': 'Pokaż hasło',
      'auth.hide_password': 'Ukryj hasło',
      'auth.username': 'Nazwa użytkownika',
      'auth.password': 'Hasło',
      'activities.title': 'Aktywności',
      'activities.empty_title': 'Brak aktywności',
      'activities.empty_subtitle':
          'Wgraj pliki .gpx, .tcx, .fit, .gz lub .zip, upuść je tutaj albo połącz Strava Sync.',
      'cities.title': 'Pokrycie miast',
      'cities.filter': 'Filtruj miasta...',
      'cities.all_countries': 'Wszystkie kraje',
      'cities.in_progress': 'W trakcie',
      'cities.show_all': 'Pokaż wszystkie',
      'cities.plan_route': 'Zaplanuj trasę tutaj',
      'cities.recalculate_city': 'Przelicz to miasto',
      'routes.title': 'Planer tras',
      'routes.calculate': 'Oblicz',
      'routes.start': 'Start',
      'routes.end_optional': 'Koniec (opcjonalnie)',
      'street_check.title': 'Ulice',
      'lifemap.title': 'LifeMap',
      'strava.title': 'Synchronizacja Strava',
      'admin.title': 'Panel admina',
      'admin.tab_tasks': 'Zadania i logi',
      'admin.tab_params': 'Parametry',
      'admin.tab_releases': 'Wydania',
      'admin.tab_batch': 'Import wsadowy',
      'admin.tab_segments': 'Segmenty',
      'admin.tab_users': 'Użytkownicy',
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
