import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/l10n/app_strings.dart';

void main() {
  tearDown(() => appLocaleNotifier.value = 'en');

  test('AppStrings defaults to English', () {
    appLocaleNotifier.value = 'en';
    expect(tr('nav.activities'), 'Activities');
    expect(tr('cities.title'), 'Cities Coverage');
  });

  test('AppStrings switches to Polish when locale is pl', () {
    appLocaleNotifier.value = 'pl';
    expect(tr('nav.activities'), 'Aktywności');
    expect(tr('cities.title'), 'Pokrycie miast');
    expect(tr('action.logout'), 'Wyloguj');
  });

  test('AppStrings normalizes unsupported locales to English and falls back to key', () {
    expect(AppStrings.normalize('PL'), 'pl');
    expect(AppStrings.normalize('de'), 'en');
    expect(AppStrings.normalize(null), 'en');
    expect(tr('missing.key'), 'missing.key');
  });
}
