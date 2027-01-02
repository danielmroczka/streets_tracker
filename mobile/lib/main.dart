import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:http/http.dart' as http;
import 'admin_page.dart';
import 'app_config.dart';
import 'l10n/app_strings.dart';
import 'gpx_downloader_stub.dart' if (dart.library.js_interop) 'gpx_downloader_web.dart';
import 'lifemap_page.dart';
import 'pages/activities_page.dart';
import 'pages/auth_page.dart';
import 'pages/cities_page.dart';
import 'pages/stats_page.dart';
import 'pages/street_check_page.dart';
import 'route_planner_page.dart';
import 'services/auth_service.dart';
import 'strava_sync_page.dart';
import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';
import 'widgets/backend_status_banner.dart';

export 'app_config.dart';
export 'pages/activities_page.dart';
export 'pages/cities_page.dart';
export 'pages/street_check_page.dart';
const List<String> _appTabSlugs = [
  'activities',
  'cities',
  'streets',
  'routes',
  'lifemap',
  if (kIsWeb) 'strava',
  'admin',
];

int? initialActivityId;
int? initialCityId;

int _resolveInitialTabIndex() {
  final rawUrl = Uri.base.toString();
  final fragment = rawUrl.contains('#') ? rawUrl.split('#').last.trim() : '';
  final segments = fragment.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isNotEmpty) {
    if (segments[0] == 'activities' && segments.length >= 2) {
      initialActivityId = int.tryParse(segments[1]);
    }
    if (segments[0] == 'cities' && segments.length >= 2) {
      initialCityId = int.tryParse(segments[1]);
    }
    final urlIdx = _appTabSlugs.indexOf(segments[0]);
    if (urlIdx != -1) return urlIdx;
  }
  final saved = loadPref('active_tab');
  final savedIdx = saved != null ? _appTabSlugs.indexOf(saved) : -1;
  return savedIdx != -1 ? savedIdx : 0;
}

int initialTabIndex = 0;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    SemanticsBinding.instance.ensureSemantics();
  }
  await initPrefs();
  themeModeNotifier.value = loadSavedThemeMode();
  initialTabIndex = _resolveInitialTabIndex();
  await AuthState.restoreSession();
  runApp(const StreetsTrackerApp());
}

class StreetsTrackerApp extends StatelessWidget {
  const StreetsTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final darkScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF38BDF8),
      brightness: Brightness.dark,
      surface: const Color(0xFF0F172A),
    );
    final lightScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0284C7),
      brightness: Brightness.light,
      surface: const Color(0xFFF8FAFC),
    );
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, mode, _) => MaterialApp(
        title: 'Streets Tracker',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        onGenerateRoute: (settings) {
          final name = settings.name ?? '';
          final segments = name.split('/').where((s) => s.isNotEmpty).toList();
          if (segments.isNotEmpty) {
            final normalizedSlug = segments[0] == 'street-check' ? 'streets' : segments[0];
            final idx = _appTabSlugs.indexOf(normalizedSlug);
            if (idx != -1) {
              if (normalizedSlug == 'activities' && segments.length >= 2) {
                initialActivityId = int.tryParse(segments[1]);
              } else if (normalizedSlug == 'cities' && segments.length >= 2) {
                initialCityId = int.tryParse(segments[1]);
              }
              WidgetsBinding.instance.addPostFrameCallback((_) {
                tabIndexNotifier.value = idx;
              });
            }
          }
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => const SelectionArea(child: HomeShell()),
          );
        },
        onUnknownRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const SelectionArea(child: HomeShell()),
        ),
        darkTheme: ThemeData(
          colorScheme: darkScheme,
          brightness: Brightness.dark,
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xFF0B1120),
          dividerTheme: DividerThemeData(
            color: Colors.white.withValues(alpha: 0.08),
            thickness: 1,
          ),
          cardTheme: CardThemeData(
            elevation: 0,
            color: const Color(0xFF151F32),
            margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            ),
            isDense: true,
            filled: true,
            fillColor: const Color(0xFF1E293B),
          ),
          appBarTheme: AppBarTheme(
            centerTitle: false,
            elevation: 0,
            backgroundColor: const Color(0xFF0F172A),
            scrolledUnderElevation: 1,
            shape: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          navigationBarTheme: NavigationBarThemeData(
            height: 64,
            backgroundColor: const Color(0xFF0F172A),
            indicatorColor: darkScheme.primary.withValues(alpha: 0.22),
            labelTextStyle: WidgetStateProperty.all(
              const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
          navigationRailTheme: NavigationRailThemeData(
            backgroundColor: const Color(0xFF0F172A),
            indicatorColor: darkScheme.primary.withValues(alpha: 0.22),
            selectedIconTheme: IconThemeData(color: darkScheme.primary),
            selectedLabelTextStyle: TextStyle(
              color: darkScheme.primary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelTextStyle: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 11,
            ),
          ),
        ),
        theme: ThemeData(
          colorScheme: lightScheme,
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xFFF1F5F9),
          dividerTheme: const DividerThemeData(
            color: Color(0xFFE2E8F0),
            thickness: 1,
          ),
          cardTheme: CardThemeData(
            elevation: 0,
            color: Colors.white,
            margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            isDense: true,
            filled: true,
            fillColor: Colors.white,
          ),
          appBarTheme: const AppBarTheme(
            centerTitle: false,
            elevation: 0,
            backgroundColor: Colors.white,
            foregroundColor: Color(0xFF0F172A),
            scrolledUnderElevation: 1,
            shape: Border(
              bottom: BorderSide(color: Color(0xFFE2E8F0)),
            ),
          ),
          navigationBarTheme: NavigationBarThemeData(
            height: 64,
            backgroundColor: Colors.white,
            indicatorColor: lightScheme.primary.withValues(alpha: 0.14),
            labelTextStyle: WidgetStateProperty.all(
              const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
          navigationRailTheme: NavigationRailThemeData(
            backgroundColor: Colors.white,
            indicatorColor: lightScheme.primary.withValues(alpha: 0.14),
            selectedIconTheme: IconThemeData(color: lightScheme.primary),
            selectedLabelTextStyle: TextStyle(
              color: lightScheme.primary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelTextStyle: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 11,
            ),
          ),
        ),
        // Routes handled exclusively via onGenerateRoute to prevent double-mounting HomeShell
        builder: (context, child) => ValueListenableBuilder<AuthUser?>(
          valueListenable: AuthState.currentUser,
          builder: (_, user, _) => user == null
              ? const AuthPage()
              : (child ?? const SizedBox.shrink()),
        ),
      ),
    );
  }
}

class _NavDestination {
  final String slug;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  const _NavDestination({
    required this.slug,
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = initialTabIndex;
  ({String version, String notes, bool apkAvailable, String apkUrl})? _availableUpdate;
  Timer? _healthTimer;
  bool _backendOnline = true;
  final ValueNotifier<bool> _backendOnlineNotifier = ValueNotifier<bool>(true);
  int _reconnectEpoch = 0;

  static const _tabSlugs = _appTabSlugs;

  static const List<_NavDestination> _navItems = [
    _NavDestination(
      slug: 'activities',
      label: 'Activities',
      icon: Icons.directions_walk_outlined,
      selectedIcon: Icons.directions_walk,
    ),
    _NavDestination(
      slug: 'cities',
      label: 'Cities',
      icon: Icons.location_city_outlined,
      selectedIcon: Icons.location_city,
    ),
    _NavDestination(
      slug: 'streets',
      label: 'Street Check',
      icon: Icons.my_location_outlined,
      selectedIcon: Icons.my_location,
    ),
    _NavDestination(
      slug: 'routes',
      label: 'Routes',
      icon: Icons.route_outlined,
      selectedIcon: Icons.route,
    ),
    _NavDestination(
      slug: 'lifemap',
      label: 'LifeMap',
      icon: Icons.public_outlined,
      selectedIcon: Icons.public,
    ),
    if (kIsWeb)
      _NavDestination(
        slug: 'strava',
        label: 'Strava',
        icon: Icons.sync_outlined,
        selectedIcon: Icons.sync,
      ),
    _NavDestination(
      slug: 'admin',
      label: 'Admin',
      icon: Icons.admin_panel_settings_outlined,
      selectedIcon: Icons.admin_panel_settings,
    ),
  ];

  @override
  void initState() {
    super.initState();
    final pendingTab = tabIndexNotifier.value;
    if (pendingTab != null && pendingTab >= 0 && pendingTab < _tabSlugs.length) {
      _selectedIndex = pendingTab;
      tabIndexNotifier.value = null;
    }
    tabIndexNotifier.addListener(_onTabIndexRequested);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rawUrl = Uri.base.toString();
      final fragment = rawUrl.contains('#') ? rawUrl.split('#').last.trim() : '';
      final currentSlug = _tabSlugs[_selectedIndex];
      final hasSubRoute = fragment.startsWith('/$currentSlug/') && fragment.length > currentSlug.length + 2;
      final hasDetailRoute = hasSubRoute ||
          (currentSlug == 'activities' && initialActivityId != null) ||
          (currentSlug == 'cities' && initialCityId != null);
      if (!hasDetailRoute) {
        SystemNavigator.routeInformationUpdated(
          uri: Uri(path: '/$currentSlug'),
        );
      }
      _checkAppUpdate();
      _pollBackendHealth();
    });
    _scheduleHealthPoll();
  }

  void _scheduleHealthPoll() {
    _healthTimer?.cancel();
    final interval = _backendOnline ? const Duration(seconds: 30) : const Duration(seconds: 5);
    _healthTimer = Timer.periodic(interval, (_) => _pollBackendHealth());
  }

  Future<void> _pollBackendHealth() async {
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/health')).timeout(const Duration(seconds: 3));
      if (!mounted) return;
      if (res.statusCode == 200) {
        if (!_backendOnline) {
          _backendOnlineNotifier.value = true;
          setState(() {
            _backendOnline = true;
            _reconnectEpoch++;
          });
          _scheduleHealthPoll();
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Backend connected — refreshing...'), duration: Duration(seconds: 2)),
          );
          _checkAppUpdate();
        }
      } else {
        if (_backendOnline && mounted) {
          _backendOnlineNotifier.value = false;
          setState(() => _backendOnline = false);
          _scheduleHealthPoll();
        }
      }
    } catch (_) {
      if (_backendOnline && mounted) {
        _backendOnlineNotifier.value = false;
        setState(() => _backendOnline = false);
        _scheduleHealthPoll();
      }
    }
  }

  Future<void> _checkAppUpdate() async {
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/app/version'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final remoteBuild = (data['buildNumber'] as num?)?.toInt() ?? appBuildNumber;
        final apkAvailable = data['apkAvailable'] == true;
        final remoteApkBuiltAt = DateTime.tryParse(data['apkBuiltAt']?.toString() ?? '');
        final localBuiltAt = DateTime.tryParse(appBuildTime.replaceFirst(' ', 'T'));
        final hasNewerApk = apkAvailable &&
            remoteApkBuiltAt != null &&
            localBuiltAt != null &&
            remoteApkBuiltAt.isAfter(localBuiltAt.add(const Duration(minutes: 2)));
        if (remoteBuild > appBuildNumber || hasNewerApk) {
          setState(() {
            _availableUpdate = (
              version: data['version']?.toString() ?? '',
              notes: data['releaseNotes']?.toString() ?? '',
              apkAvailable: apkAvailable,
              apkUrl: '$apiBaseUrl/app/android/latest.apk',
            );
          });
        }
      }
    } catch (_) {}
  }

  void _selectTab(int index) {
    if (index < 0 || index >= _pages.length) return;
    setState(() => _selectedIndex = index);
    savePref('active_tab', _tabSlugs[index]);
    SystemNavigator.routeInformationUpdated(
      uri: Uri(path: '/${_tabSlugs[index]}'),
    );
  }

  void _onTabIndexRequested() {
    final idx = tabIndexNotifier.value;
    if (idx != null && idx >= 0 && idx < _pages.length) {
      _selectTab(idx);
      tabIndexNotifier.value = null;
    }
  }

  @override
  void dispose() {
    _healthTimer?.cancel();
    _backendOnlineNotifier.dispose();
    tabIndexNotifier.removeListener(_onTabIndexRequested);
    super.dispose();
  }

  late final List<Widget> _pages = [
    ActivitiesPage(initialActivityId: initialActivityId),
    CitiesPage(initialCityId: initialCityId),
    const StreetCheckPage(),
    RoutePlannerPage(
      apiBaseUrl: apiBaseUrl,
      targetPlaceNotifier: routeTargetCityNotifier,
    ),
    const LifeMapPage(apiBaseUrl: apiBaseUrl),
    if (kIsWeb) const StravaSyncPage(apiBaseUrl: apiBaseUrl),
    const AdminPage(apiBaseUrl: apiBaseUrl),
  ];

  void _showMobileMoreSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 4; i < _navItems.length; i++)
              ListTile(
                leading: Icon(
                  _selectedIndex == i ? _navItems[i].selectedIcon : _navItems[i].icon,
                  color: _selectedIndex == i ? Theme.of(context).colorScheme.primary : null,
                ),
                title: Text(
                  _navItems[i].label,
                  style: TextStyle(
                    fontWeight: _selectedIndex == i ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                selected: _selectedIndex == i,
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _selectTab(i);
                },
              ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.bar_chart_outlined),
              title: const Text('Stats / Report'),
              onTap: () {
                Navigator.pop(sheetCtx);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const StatsPage(apiBaseUrl: apiBaseUrl),
                  ),
                );
              },
            ),
            const Divider(height: 1),
            ValueListenableBuilder<ThemeMode>(
              valueListenable: themeModeNotifier,
              builder: (_, mode, _) {
                final isDark = mode == ThemeMode.dark;
                return SwitchListTile(
                  secondary: Icon(isDark ? Icons.dark_mode : Icons.light_mode),
                  title: const Text('Dark Mode'),
                  value: isDark,
                  onChanged: (val) {
                    final next = val ? ThemeMode.dark : ThemeMode.light;
                    themeModeNotifier.value = next;
                    saveThemeMode(next);
                  },
                );
              },
            ),
            ValueListenableBuilder<String>(
              valueListenable: appLocaleNotifier,
              builder: (_, locale, _) {
                final next = locale == 'pl' ? 'en' : 'pl';
                return ListTile(
                  leading: const Icon(Icons.language),
                  title: Text(locale == 'pl' ? 'Język: Polski' : 'Language: English'),
                  trailing: Text(
                    locale.toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onTap: () => AuthState.updatePreferredLanguage(next),
                );
              },
            ),
            ValueListenableBuilder<AuthUser?>(
              valueListenable: AuthState.currentUser,
              builder: (_, user, _) {
                if (user == null) return const SizedBox.shrink();
                return ListTile(
                  leading: Icon(
                    user.isAdmin ? Icons.admin_panel_settings : Icons.person_outline,
                  ),
                  title: Text(user.username),
                  subtitle: Text(user.role),
                  trailing: IconButton(
                    tooltip: 'Sign out',
                    icon: const Icon(Icons.logout),
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      AuthState.logout();
                    },
                  ),
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Streets Tracker v$appVersion ($appBuildTime)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _navLabelKey(String slug) => switch (slug) {
        'activities' => 'nav.activities',
        'cities' => 'nav.cities',
        'streets' => 'nav.street_check',
        'routes' => 'nav.routes',
        'lifemap' => 'nav.lifemap',
        'strava' => 'nav.strava',
        'admin' => 'nav.admin',
        _ => slug,
      };

  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(
      key: ValueKey('shell-$_reconnectEpoch'),
      child: Column(
      children: [
        if (_availableUpdate != null)
          MaterialBanner(
            content: Text(
              'Update available (${_availableUpdate!.version}): ${_availableUpdate!.notes}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            leading: const Icon(Icons.system_update),
            actions: [
              TextButton(
                onPressed: () => setState(() => _availableUpdate = null),
                child: const Text('Later'),
              ),
              FilledButton(
                onPressed: () {
                  if (kIsWeb) {
                    reloadWebApp();
                  } else if (_availableUpdate!.apkAvailable) {
                    downloadGpxUrl(_availableUpdate!.apkUrl);
                  }
                },
                child: Text(kIsWeb ? 'Reload' : 'Download APK'),
              ),
            ],
          ),
        BackendStatusBanner(
          apiBaseUrl: apiBaseUrl,
          onlineListenable: _backendOnlineNotifier,
        ),
        Expanded(child: _pages[_selectedIndex]),
      ],
    ),
    );

    return ValueListenableBuilder<String>(
      valueListenable: appLocaleNotifier,
      builder: (context, locale, _) => LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 840;
        if (isDesktop) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: _selectTab,
                  labelType: NavigationRailLabelType.all,
                  minWidth: 84,
                  leading: Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 14),
                    child: Tooltip(
                      message: 'Streets Tracker v$appVersion',
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.explore,
                          color: Theme.of(context).colorScheme.primary,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                  destinations: [
                    for (final item in _navItems)
                      NavigationRailDestination(
                        icon: Icon(item.icon),
                        selectedIcon: Icon(item.selectedIcon),
                        label: Text(tr(_navLabelKey(item.slug), locale: locale)),
                      ),
                  ],
                  trailing: Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ValueListenableBuilder<ThemeMode>(
                          valueListenable: themeModeNotifier,
                          builder: (_, mode, _) {
                            final isDark = mode == ThemeMode.dark;
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: Icon(isDark ? Icons.light_mode : Icons.dark_mode),
                                  tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                                  onPressed: () {
                                    final next = isDark ? ThemeMode.light : ThemeMode.dark;
                                    themeModeNotifier.value = next;
                                    saveThemeMode(next);
                                  },
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'v$appVersion',
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10),
                                ),
                                Tooltip(
                                  message: 'Build: $appBuildTime',
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        appBuildTime,
                                        maxLines: 1,
                                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                              fontSize: 8,
                                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                                ValueListenableBuilder<AuthUser?>(
                                  valueListenable: AuthState.currentUser,
                                  builder: (context, user, _) {
                                    if (user == null) return const SizedBox.shrink();
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const SizedBox(height: 6),
                                        Tooltip(
                                          message: 'Signed in as ${user.username}',
                                          child: Text(
                                            user.username,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10),
                                          ),
                                        ),
                                        ValueListenableBuilder<String>(
                                          valueListenable: appLocaleNotifier,
                                          builder: (_, locale, _) {
                                            final next = locale == 'pl' ? 'en' : 'pl';
                                            return TextButton(
                                              style: TextButton.styleFrom(
                                                minimumSize: const Size(40, 26),
                                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                              ),
                                              onPressed: () => AuthState.updatePreferredLanguage(next),
                                              child: Text(
                                                locale.toUpperCase(),
                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                              ),
                                            );
                                          },
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.logout, size: 18),
                                          tooltip: tr('action.logout', locale: locale),
                                          onPressed: AuthState.logout,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 1),
                Expanded(
                  child: content,
                ),
              ],
            ),
          );
        }

        final mobileSelected = _selectedIndex < 4 ? _selectedIndex : 4;
        return Scaffold(
          body: content,
          bottomNavigationBar: NavigationBar(
            height: 60,
            selectedIndex: mobileSelected,
            labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
            onDestinationSelected: (index) {
              if (index < 4) {
                _selectTab(index);
              } else {
                _showMobileMoreSheet(context);
              }
            },
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.directions_walk_outlined),
                selectedIcon: const Icon(Icons.directions_walk),
                label: tr('nav.activities', locale: locale),
              ),
              NavigationDestination(
                icon: const Icon(Icons.location_city_outlined),
                selectedIcon: const Icon(Icons.location_city),
                label: tr('nav.cities', locale: locale),
              ),
              NavigationDestination(
                icon: const Icon(Icons.my_location_outlined),
                selectedIcon: const Icon(Icons.my_location),
                label: tr('nav.street_check', locale: locale),
              ),
              NavigationDestination(
                icon: const Icon(Icons.route_outlined),
                selectedIcon: const Icon(Icons.route),
                label: tr('nav.routes', locale: locale),
              ),
              NavigationDestination(
                icon: const Icon(Icons.apps_outlined),
                selectedIcon: const Icon(Icons.apps),
                label: tr('nav.more', locale: locale),
              ),
            ],
          ),
        );
      },
      ),
    );
  }
}

