import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'activity_map_page.dart';
import 'admin_page.dart';
import 'gpx_downloader_stub.dart' if (dart.library.js_interop) 'gpx_downloader_web.dart';
import 'lifemap_page.dart';
import 'route_planner_page.dart';
import 'city_map_page.dart';
import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';
import 'web_drop_stub.dart' if (dart.library.js_interop) 'web_drop_web.dart';
import 'widgets/empty_state.dart';
import 'models/activity_summary.dart';
import 'models/city_coverage.dart';
import 'models/street_coverage.dart';
import 'strava_sync_page.dart';

const String apiBaseUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://localhost:8080/api/v1',
);

const String appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.6.0',
);

const int appBuildNumber = int.fromEnvironment(
  'BUILD_NUMBER',
  defaultValue: 6,
);

const String appBuildTime = String.fromEnvironment(
  'BUILD_TIME',
  defaultValue: '2026-12-06 11:49',
);

final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier(loadSavedThemeMode());
final ValueNotifier<String?> routeTargetCityNotifier = ValueNotifier(null);
final ValueNotifier<int?> tabIndexNotifier = ValueNotifier(null);

const List<String> _appTabSlugs = [
  'activities',
  'cities',
  'streets',
  'routes',
  'lifemap',
  if (kIsWeb) 'strava',
  'admin',
];

int _resolveInitialTabIndex() {
  final rawUrl = Uri.base.toString();
  final fragment = rawUrl.contains('#')
      ? rawUrl.split('#').last.replaceAll('/', '').trim()
      : '';
  final urlIdx = _appTabSlugs.indexOf(fragment);
  if (urlIdx != -1) return urlIdx;
  final saved = loadPref('active_tab');
  final savedIdx = saved != null ? _appTabSlugs.indexOf(saved) : -1;
  return savedIdx != -1 ? savedIdx : 0;
}

int initialTabIndex = 0;

void main() {
  initialTabIndex = _resolveInitialTabIndex();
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
        home: const SelectionArea(child: HomeShell()),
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
    tabIndexNotifier.addListener(_onTabIndexRequested);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemNavigator.routeInformationUpdated(
        uri: Uri(path: '/${_tabSlugs[_selectedIndex]}'),
      );
      _checkAppUpdate();
      _pollBackendHealth();
    });
    _healthTimer = Timer.periodic(const Duration(seconds: 5), (_) => _pollBackendHealth());
  }

  Future<void> _pollBackendHealth() async {
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/health')).timeout(const Duration(seconds: 3));
      if (!mounted) return;
      if (res.statusCode == 200) {
        if (!_backendOnline) {
          setState(() {
            _backendOnline = true;
            _reconnectEpoch++;
          });
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Backend connected — refreshing...'), duration: Duration(seconds: 2)),
          );
          _checkAppUpdate();
        }
      } else {
        if (_backendOnline && mounted) setState(() => _backendOnline = false);
      }
    } catch (_) {
      if (_backendOnline && mounted) setState(() => _backendOnline = false);
    }
  }

  Future<void> _checkAppUpdate() async {
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/app/version'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final remoteBuild = (data['buildNumber'] as num?)?.toInt() ?? appBuildNumber;
        if (remoteBuild > appBuildNumber) {
          setState(() {
            _availableUpdate = (
              version: data['version']?.toString() ?? '',
              notes: data['releaseNotes']?.toString() ?? '',
              apkAvailable: data['apkAvailable'] == true,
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
    tabIndexNotifier.removeListener(_onTabIndexRequested);
    super.dispose();
  }

  static final _pages = [
    const ActivitiesPage(),
    const CitiesPage(),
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
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Streets Tracker v$appVersion',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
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
        Expanded(child: _pages[_selectedIndex]),
      ],
    );

    return LayoutBuilder(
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
                        label: Text(item.label),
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
                  child: KeyedSubtree(
                    key: ValueKey('shell-$_reconnectEpoch'),
                    child: content,
                  ),
                ),
              ],
            ),
          );
        }

        final mobileSelected = _selectedIndex < 4 ? _selectedIndex : 4;
        return Scaffold(
          body: content,
          bottomNavigationBar: NavigationBar(
            selectedIndex: mobileSelected,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: (index) {
              if (index < 4) {
                _selectTab(index);
              } else {
                _showMobileMoreSheet(context);
              }
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.directions_walk_outlined),
                selectedIcon: Icon(Icons.directions_walk),
                label: 'Activities',
              ),
              NavigationDestination(
                icon: Icon(Icons.location_city_outlined),
                selectedIcon: Icon(Icons.location_city),
                label: 'Cities',
              ),
              NavigationDestination(
                icon: Icon(Icons.my_location_outlined),
                selectedIcon: Icon(Icons.my_location),
                label: 'Street Check',
              ),
              NavigationDestination(
                icon: Icon(Icons.route_outlined),
                selectedIcon: Icon(Icons.route),
                label: 'Routes',
              ),
              NavigationDestination(
                icon: Icon(Icons.apps_outlined),
                selectedIcon: Icon(Icons.apps),
                label: 'More',
              ),
            ],
          ),
        );
      },
    );
  }
}

class StreetCheckPage extends StatefulWidget {
  const StreetCheckPage({super.key});

  @override
  State<StreetCheckPage> createState() => _StreetCheckPageState();
}

class _StreetCheckPageState extends State<StreetCheckPage> {
  final _addressController = TextEditingController();
  final _latController = TextEditingController(text: '52.224522');
  final _lonController = TextEditingController(text: '20.961315');

  bool _loading = false;
  bool _showSidebar = true;
  String? _error;
  StreetCoverage? _currentStreet;
  List<StreetCoverage> _nearbyStreets = const [];
  final _streetMapController = MapController();
  final _radiusController = TextEditingController(text: '500');
  int _radiusM = 500;
  bool _liveHunt = false;

  void _applyRadiusText({bool triggerCheck = true}) {
    final parsed = int.tryParse(_radiusController.text.trim());
    if (parsed == null) return;
    final clamped = parsed.clamp(50, 20000);
    if (clamped.toString() != _radiusController.text.trim()) {
      _radiusController.text = clamped.toString();
    }
    if (_radiusM != clamped) {
      setState(() => _radiusM = clamped);
    }
    if (triggerCheck) {
      _checkStreets();
    }
  }
  StreamSubscription<Position>? _liveHuntSub;
  Timer? _addressTimer;
  List<({String label, double lat, double lon})> _addressSuggestions = [];
  final Set<int> _selectedStreetIds = {};
  final Map<int, ({List<List<LatLng>> segments, List<List<LatLng>> covered})> _streetGeoms = {};

  Future<void> _fetchStreetGeometry(int streetId) async {
    if (_streetGeoms.containsKey(streetId)) return;
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/streets/$streetId/geometry'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        List<List<LatLng>> parseList(String key) =>
            (data[key] as List<dynamic>? ?? [])
                .map((seg) => (seg as List<dynamic>)
                    .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                    .toList())
                .where((seg) => seg.length >= 2)
                .toList();
        setState(() {
          _streetGeoms[streetId] = (
            segments: parseList('segments'),
            covered: parseList('coveredSegments'),
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _loadAllNearbyGeometries(List<int> ids) async {
    const batchSize = 6;
    for (int i = 0; i < ids.length; i += batchSize) {
      if (!mounted) return;
      final chunk = ids.sublist(i, (i + batchSize).clamp(0, ids.length));
      await Future.wait(chunk.map(_fetchStreetGeometry));
    }
  }

  Future<void> _toggleStreetSelection(int streetId) async {
    setState(() {
      if (_selectedStreetIds.contains(streetId)) {
        _selectedStreetIds.remove(streetId);
      } else {
        _selectedStreetIds.add(streetId);
      }
    });
    if (_selectedStreetIds.contains(streetId)) {
      await _fetchStreetGeometry(streetId);
    }
  }

  void _onAddressChanged(String value) {
    _addressTimer?.cancel();
    final q = value.trim();
    if (q.length < 3) {
      if (_addressSuggestions.isNotEmpty) {
        setState(() => _addressSuggestions = []);
      }
      return;
    }
    _addressTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': q,
          'format': 'json',
          'limit': '5',
        });
        final res = await http.get(
          uri,
          headers: {'User-Agent': 'com.streetstracker.mobile'},
        );
        if (res.statusCode == 200 && mounted) {
          final list = jsonDecode(res.body) as List<dynamic>;
          final refPoint = _streetMapController.camera.center;
          const dist = Distance();
          final parsed = list
              .map((e) => (
                    label: (e['display_name'] ?? '').toString(),
                    lat: double.parse(e['lat'].toString()),
                    lon: double.parse(e['lon'].toString()),
                  ))
              .toList();
          parsed.sort((a, b) {
            final da = dist.as(LengthUnit.Meter, refPoint, LatLng(a.lat, a.lon));
            final db = dist.as(LengthUnit.Meter, refPoint, LatLng(b.lat, b.lon));
            return da.compareTo(db);
          });
          setState(() => _addressSuggestions = parsed);
        }
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _liveHuntSub?.cancel();
    _addressTimer?.cancel();
    _addressController.dispose();
    _latController.dispose();
    _lonController.dispose();
    _radiusController.dispose();
    super.dispose();
  }

  Future<void> _searchAddress() async {
    final query = _addressController.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/geocode?q=${Uri.encodeQueryComponent(query)}'),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final lat = (data['lat'] as num).toDouble();
        final lon = (data['lon'] as num).toDouble();
        _latController.text = lat.toStringAsFixed(6);
        _lonController.text = lon.toStringAsFixed(6);
        _addressSuggestions = [];
        _streetMapController.move(LatLng(lat, lon), 15);
        await _checkStreets();
      } else {
        setState(() {
          _error = 'Address not found';
          _loading = false;
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Geocode error: $e';
        _loading = false;
      });
    }
  }

  Future<void> _useLiveGps() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception('Location permission denied');
      }
      final pos = await Geolocator.getCurrentPosition();
      _latController.text = pos.latitude.toStringAsFixed(6);
      _lonController.text = pos.longitude.toStringAsFixed(6);
      _addressController.text = 'GPS (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)})';
      _addressSuggestions = [];
      _streetMapController.move(LatLng(pos.latitude, pos.longitude), 15);
      await _checkStreets();
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _checkStreets() async {
    final lat = double.tryParse(_latController.text.trim());
    final lon = double.tryParse(_lonController.text.trim());
    if (lat == null || lon == null) {
      setState(() => _error = 'Invalid coordinates');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final responses = await Future.wait([
        http.get(Uri.parse('$apiBaseUrl/streets/current?lat=$lat&lon=$lon')),
        http.get(Uri.parse('$apiBaseUrl/streets/nearby?lat=$lat&lon=$lon&radius=$_radiusM')),
      ]);

      StreetCoverage? current;
      if (responses[0].statusCode == 200) {
        current = StreetCoverage.fromJson(
          jsonDecode(responses[0].body) as Map<String, dynamic>,
        );
        final geomRes = await http.get(
          Uri.parse('$apiBaseUrl/streets/${current.streetId}/geometry'),
        );
        if (geomRes.statusCode == 200) {
          jsonDecode(geomRes.body);
          // Geometry is loaded per-street in _streetGeoms when toggled on the map.
        }
      }

      List<StreetCoverage> nearby = const [];
      if (responses[1].statusCode == 200) {
        final list = jsonDecode(responses[1].body) as List<dynamic>;
        nearby = list
            .map((e) => StreetCoverage.fromJson(e as Map<String, dynamic>))
            .toList();
      }

      final allIds = <int>[
        if (current != null) current.streetId,
        ...nearby.map((s) => s.streetId),
      ];
      setState(() {
        _currentStreet = current;
        _nearbyStreets = nearby;
        _selectedStreetIds
          ..clear()
          ..addAll(allIds);
        _loading = false;
      });
      _loadAllNearbyGeometries(allIds);
    } catch (e) {
      setState(() {
        _error = 'Backend error: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Street Check'),
        actions: [
          IconButton(
            icon: Icon(_showSidebar ? Icons.view_sidebar : Icons.view_sidebar_outlined),
            tooltip: _showSidebar ? 'Hide Nearby Streets' : 'Show Nearby Streets',
            onPressed: () => setState(() => _showSidebar = !_showSidebar),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: colorScheme.surfaceContainerLow,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: TextField(
                          controller: _addressController,
                          style: const TextStyle(fontSize: 13),
                          decoration: InputDecoration(
                            labelText: 'Address or tap map',
                            hintText: 'Type address (e.g. Marszałkowska 1)...',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            prefixIcon: IconButton(
                              icon: const Icon(Icons.my_location, size: 18),
                              tooltip: 'Use current GPS',
                              onPressed: _loading ? null : _useLiveGps,
                            ),
                            suffixIcon: _addressController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close, size: 16),
                                    tooltip: 'Clear address',
                                    onPressed: () => setState(() {
                                      _addressController.clear();
                                      _addressSuggestions = [];
                                    }),
                                  )
                                : null,
                          ),
                          textInputAction: TextInputAction.search,
                          onChanged: _onAddressChanged,
                          onSubmitted: (_) => _loading ? null : _searchAddress(),
                        ),
                      ),
                      SizedBox(
                        width: 88,
                        child: Focus(
                          onFocusChange: (hasFocus) {
                            if (!hasFocus) _applyRadiusText(triggerCheck: true);
                          },
                          child: TextField(
                            controller: _radiusController,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              suffixText: 'm',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (v) {
                              final parsed = int.tryParse(v.trim());
                              if (parsed != null && parsed >= 50 && parsed <= 20000) {
                                setState(() => _radiusM = parsed);
                              }
                            },
                            onSubmitted: (_) => _applyRadiusText(triggerCheck: true),
                          ),
                        ),
                      ),
                      FilterChip(
                        label: const Text('Live Hunt'),
                        visualDensity: VisualDensity.compact,
                        selected: _liveHunt,
                        onSelected: (enabled) {
                          _liveHuntSub?.cancel();
                          setState(() => _liveHunt = enabled);
                          if (enabled) {
                            _useLiveGps();
                            _liveHuntSub = Geolocator.getPositionStream(
                              locationSettings: const LocationSettings(distanceFilter: 15),
                            ).listen((pos) {
                              if (!mounted) return;
                              _latController.text = pos.latitude.toStringAsFixed(6);
                              _lonController.text = pos.longitude.toStringAsFixed(6);
                              _addressController.text =
                                  'GPS (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)})';
                              _streetMapController.move(LatLng(pos.latitude, pos.longitude), 15);
                              _checkStreets();
                            });
                          }
                        },
                      ),
                      FilledButton.icon(
                        onPressed: _loading ? null : _checkStreets,
                        icon: const Icon(Icons.search, size: 17),
                        label: const Text('Check'),
                      ),
                      if (_currentStreet != null && MediaQuery.sizeOf(context).width >= 900)
                        Flexible(
                          child: _buildCurrentStreetCard(context, colorScheme),
                        ),
                    ],
                  ),
                ),
                if (_loading) const LinearProgressIndicator(minHeight: 2),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                    child: Text(_error!, style: TextStyle(color: colorScheme.error, fontSize: 12)),
                  ),
                if (_currentStreet != null && MediaQuery.sizeOf(context).width < 900)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _buildCurrentStreetCard(context, colorScheme),
                    ),
                  ),
                const Divider(height: 1),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 720;
                final mapWidget = Stack(
                  children: [
                    FlutterMap(
                      mapController: _streetMapController,
                      options: MapOptions(
                        initialCenter: LatLng(
                          double.tryParse(_latController.text) ?? 52.2297,
                          double.tryParse(_lonController.text) ?? 21.0122,
                        ),
                        initialZoom: 15,
                        onTap: (_, point) {
                          setState(() {
                            _latController.text = point.latitude.toStringAsFixed(5);
                            _lonController.text = point.longitude.toStringAsFixed(5);
                            _addressController.text =
                                '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
                            _addressSuggestions = [];
                          });
                          _checkStreets();
                        },
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.streetstracker.mobile',
                        ),
                        PolylineLayer(
                          polylines: [
                            for (final id in _selectedStreetIds)
                              if (_streetGeoms[id] != null) ...[
                                for (final seg in _streetGeoms[id]!.segments)
                                  Polyline(points: seg, strokeWidth: 5.0, color: Colors.redAccent),
                                for (final cov in _streetGeoms[id]!.covered)
                                  Polyline(points: cov, strokeWidth: 5.5, color: Colors.green),
                              ],
                          ],
                        ),
                        if (double.tryParse(_latController.text) != null &&
                            double.tryParse(_lonController.text) != null)
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: LatLng(
                                  double.parse(_latController.text),
                                  double.parse(_lonController.text),
                                ),
                                width: 32,
                                height: 32,
                                child: const Icon(Icons.my_location, color: Colors.blueAccent, size: 28),
                              ),
                            ],
                          ),
                      ],
                    ),
                    if (_addressSuggestions.isNotEmpty)
                      Positioned(
                        top: 10,
                        left: 10,
                        right: 10,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(10),
                            color: colorScheme.surface,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 380, maxHeight: 170),
                              child: ListView.separated(
                                shrinkWrap: true,
                                itemCount: _addressSuggestions.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final item = _addressSuggestions[index];
                                  return ListTile(
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: const Icon(Icons.place, size: 16),
                                    title: Text(
                                      item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    onTap: () {
                                      _addressController.text = item.label.split(',').first;
                                      _latController.text = item.lat.toStringAsFixed(6);
                                      _lonController.text = item.lon.toStringAsFixed(6);
                                      setState(() => _addressSuggestions = []);
                                      _streetMapController.move(LatLng(item.lat, item.lon), 15);
                                      _checkStreets();
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(width: 14, height: 4, child: ColoredBox(color: Colors.green)),
                            SizedBox(width: 6),
                            Text('Covered', style: TextStyle(color: Colors.white, fontSize: 11)),
                            SizedBox(width: 10),
                            SizedBox(width: 14, height: 4, child: ColoredBox(color: Colors.redAccent)),
                            SizedBox(width: 6),
                            Text('Remaining', style: TextStyle(color: Colors.white, fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
                if (!_showSidebar) return mapWidget;
                final sidebar = Card(
                  margin: EdgeInsets.only(
                    left: isWide ? 8 : 10,
                    right: 10,
                    top: isWide ? 8 : 6,
                    bottom: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Nearby Streets (${_visibleNearbyStreets.length})',
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            if (_selectedStreetIds.isNotEmpty)
                              TextButton(
                                onPressed: () => setState(() => _selectedStreetIds.clear()),
                                child: const Text('Clear'),
                              )
                            else if (_visibleNearbyStreets.isNotEmpty)
                              TextButton(
                                onPressed: () {
                                  final allIds = <int>[
                                    if (_currentStreet != null) _currentStreet!.streetId,
                                    ..._visibleNearbyStreets.map((s) => s.streetId),
                                  ];
                                  setState(() => _selectedStreetIds.addAll(allIds));
                                  _loadAllNearbyGeometries(allIds);
                                },
                                child: const Text('Select all'),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: _visibleNearbyStreets.isEmpty
                            ? const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text(
                                    'No incomplete nearby streets.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                itemCount: _visibleNearbyStreets.length,
                                itemBuilder: (context, index) {
                                  final s = _visibleNearbyStreets[index];
                                  final isSelected = _selectedStreetIds.contains(s.streetId);
                                  return ListTile(
                                    dense: true,
                                    selected: isSelected,
                                    selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.4),
                                    onTap: () => _toggleStreetSelection(s.streetId),
                                    leading: Icon(
                                      isSelected ? Icons.visibility : Icons.visibility_off_outlined,
                                      size: 18,
                                      color: isSelected ? colorScheme.primary : null,
                                    ),
                                    title: Text(
                                      s.streetName,
                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${s.coveredPercent}% • ${s.remainingLengthM.round()}m left',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        const SizedBox(height: 3),
                                        LinearProgressIndicator(
                                          value: s.coveredRatio,
                                          minHeight: 3,
                                          borderRadius: BorderRadius.circular(3),
                                          color: coverageColor(s.coveredRatio),
                                        ),
                                      ],
                                    ),
                                    trailing: Text(
                                      '${s.distanceToUserM?.round() ?? 0}m',
                                      style: Theme.of(context).textTheme.labelSmall,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                );
                if (isWide) {
                  return Row(
                    children: [
                      Expanded(child: mapWidget),
                      SizedBox(width: 310, child: sidebar),
                    ],
                  );
                }
                return Column(
                  children: [
                    Expanded(flex: 6, child: mapWidget),
                    Expanded(flex: 4, child: sidebar),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
  List<StreetCoverage> get _visibleNearbyStreets {
    final incomplete = _nearbyStreets.where((s) => s.coveredRatio < 0.99).toList();
    incomplete.sort((a, b) => b.coveredRatio.compareTo(a.coveredRatio));
    return incomplete;
  }

  Widget _buildCurrentStreetCard(BuildContext context, ColorScheme colorScheme) {
    final current = _currentStreet!;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Current: ${current.streetName} (${current.coveredPercent}%)',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: current.coveredRatio,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(4),
                    color: coverageColor(current.coveredRatio),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '${current.coveredLengthM.round()}m / ${current.totalLengthM.round()}m\n${current.remainingLengthM.round()}m left',
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class ActivitiesPage extends StatefulWidget {
  const ActivitiesPage({super.key});

  @override
  State<ActivitiesPage> createState() => _ActivitiesPageState();
}

class _ActivitiesPageState extends State<ActivitiesPage> {
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _statusMessage;
  bool _isError = false;
  Timer? _statusTimer;
  List<ActivitySummary> _activities = const [];
  int? _totalCount;
  final Set<int> _selectedIds = {};
  DateTime? _filterFrom;
  DateTime? _filterTo;
  String? _filterLabel;
  bool _showMiniMaps = loadPref('show_mini_maps') == 'true';
  bool _isDraggingFiles = false;
  VoidCallback? _unregisterDrop;
  final Map<int, List<LatLng>> _trackCache = {};
  final Set<int> _loadingTracks = {};

  Future<void> _ensureTrackLoaded(int activityId) async {
    if (_trackCache.containsKey(activityId) ||
        _loadingTracks.contains(activityId) ||
        _loadingTracks.length >= 4) {
      return;
    }
    _loadingTracks.add(activityId);
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/activities/$activityId/track'));
      if (res.statusCode == 200 && mounted) {
        final list = jsonDecode(res.body) as List<dynamic>;
        final pts = list
            .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
            .toList();
        setState(() {
          _trackCache[activityId] = pts;
        });
      }
    } catch (_) {
    } finally {
      _loadingTracks.remove(activityId);
    }
  }

  IconData _activityIcon(String? type) {
    final t = (type ?? '').toLowerCase();
    if (t.contains('run')) return Icons.directions_run;
    if (t.contains('walk') || t.contains('hike')) return Icons.directions_walk;
    if (t.contains('ride') || t.contains('cycl') || t.contains('bike')) return Icons.directions_bike;
    return Icons.route;
  }

  @override
  void initState() {
    super.initState();
    _loadActivities();
    _unregisterDrop = registerWebFileDrop(
      onDraggingChanged: (dragging) {
        if (mounted && _isDraggingFiles != dragging) {
          setState(() => _isDraggingFiles = dragging);
        }
      },
      onFilesDropped: (files) {
        if (mounted) {
          _uploadRawFiles(files);
        }
      },
    );
  }

  @override
  void dispose() {
    _unregisterDrop?.call();
    _statusTimer?.cancel();
    super.dispose();
  }

  void _showStatus(String message, {bool isError = false}) {
    _statusTimer?.cancel();
    setState(() {
      _statusMessage = message;
      _isError = isError;
    });
    _statusTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) {
        setState(() => _statusMessage = null);
      }
    });
  }

  Future<void> _loadActivities() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final qp = <String, String>{'limit': '50'};
      if (_filterFrom != null) qp['from'] = _fmtDate(_filterFrom!);
      if (_filterTo != null) qp['to'] = _fmtDate(_filterTo!);
      final uri = Uri.parse('$apiBaseUrl/activities').replace(queryParameters: qp);
      final responses = await Future.wait([
        http.get(uri),
        http.get(Uri.parse('$apiBaseUrl/activities/count')),
      ]);
      final res = responses[0];
      final countRes = responses[1];
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List<dynamic>;
        int? totalCount;
        if (countRes.statusCode == 200) {
          final countJson = jsonDecode(countRes.body) as Map<String, dynamic>;
          totalCount = (countJson['count'] as num?)?.toInt();
        }
        setState(() {
          _activities = list
              .map((e) => ActivitySummary.fromJson(e as Map<String, dynamic>))
              .toList();
          _totalCount = totalCount;
          _hasMore = list.isNotEmpty && (totalCount == null || _activities.length < totalCount);
          _selectedIds.clear();
        });
      }
    } catch (e) {
      setState(() => _statusMessage = 'Error loading activities: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadMoreActivities() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final qp = <String, String>{'limit': '50', 'offset': _activities.length.toString()};
      if (_filterFrom != null) qp['from'] = _fmtDate(_filterFrom!);
      if (_filterTo != null) qp['to'] = _fmtDate(_filterTo!);
      final uri = Uri.parse('$apiBaseUrl/activities').replace(queryParameters: qp);
      final res = await http.get(uri);
      if (res.statusCode == 200 && mounted) {
        final list = jsonDecode(res.body) as List<dynamic>;
        final more = list.map((e) => ActivitySummary.fromJson(e as Map<String, dynamic>)).toList();
        setState(() {
          _activities = [..._activities, ...more];
          _hasMore = more.isNotEmpty && (_totalCount == null || _activities.length < _totalCount!);
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _filterFrom ?? DateTime.now(),
      firstDate: DateTime(2005),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked == null) return;
    setState(() {
      _filterFrom = picked;
      _filterTo = picked;
      _filterLabel = _fmtDate(picked);
    });
    await _loadActivities();
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2005),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: (_filterFrom != null && _filterTo != null)
          ? DateTimeRange(start: _filterFrom!, end: _filterTo!)
          : null,
    );
    if (picked == null) return;
    setState(() {
      _filterFrom = picked.start;
      _filterTo = picked.end;
      _filterLabel = '${_fmtDate(picked.start)} → ${_fmtDate(picked.end)}';
    });
    await _loadActivities();
  }

  Future<void> _pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _filterFrom ?? DateTime.now(),
      firstDate: DateTime(2005),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      helpText: 'Select any day in the target month',
    );
    if (picked == null) return;
    final first = DateTime(picked.year, picked.month, 1);
    final last = DateTime(picked.year, picked.month + 1, 0);
    setState(() {
      _filterFrom = first;
      _filterTo = last;
      _filterLabel = '${picked.year}-${picked.month.toString().padLeft(2, '0')}';
    });
    await _loadActivities();
  }

  Future<void> _clearDateFilter() async {
    setState(() {
      _filterFrom = null;
      _filterTo = null;
      _filterLabel = null;
    });
    await _loadActivities();
  }

  Future<void> _uploadGpxFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gpx', 'tcx', 'fit', 'gz', 'zip'],
    );
    if (files.isEmpty) return;
    final raw = <({String name, Uint8List bytes})>[];
    for (final f in files) {
      raw.add((name: f.name, bytes: await f.readAsBytes()));
    }
    await _uploadRawFiles(raw);
  }

  Future<void> _uploadRawFiles(List<({String name, Uint8List bytes})> files) async {
    if (files.isEmpty) return;

    setState(() {
      _loading = true;
      _statusMessage = 'Uploading ${files.length} file(s)...';
    });

    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$apiBaseUrl/activities/upload'),
      );
      for (final file in files) {
        request.files.add(http.MultipartFile.fromBytes(
          'files',
          file.bytes,
          filename: file.name,
        ));
      }
      final streamed = await request.send();
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200) {
        final summary = jsonDecode(body) as Map<String, dynamic>;
        final imported = (summary['imported'] as num?)?.toInt() ?? 0;
        final dups = (summary['skippedDuplicates'] as num?)?.toInt() ?? 0;
        final invalid = (summary['skippedInvalid'] as num?)?.toInt() ?? 0;
        _showStatus(
          'Imported: $imported, Duplicates: $dups, Invalid: $invalid',
        );
        if (dups > 0 && mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text('Already uploaded (duplicate): $dups file(s)'),
              duration: const Duration(seconds: 4),
            ),
          );
        }
        await _loadActivities();
      } else if (streamed.statusCode == 409) {
        _showStatus(
          'Warning: All selected files were already uploaded (duplicates).',
          isError: true,
        );
      } else {
        _showStatus('Upload failed (${streamed.statusCode})', isError: true);
      }
    } catch (e) {
      setState(() => _statusMessage = 'Upload error: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty) return;
    setState(() => _loading = true);
    try {
      final res = await http.delete(
        Uri.parse('$apiBaseUrl/activities'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'ids': _selectedIds.toList()}),
      );
      if (res.statusCode == 200) {
        await _loadActivities();
      }
    } catch (e) {
      setState(() => _statusMessage = 'Delete error: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Widget _buildActivityCard(BuildContext context, ActivitySummary act) {
    final checked = _selectedIds.contains(act.id);
    final km = ((act.distanceM ?? 0) / 1000).toStringAsFixed(2);
    if (_showMiniMaps) {
      _ensureTrackLoaded(act.id);
    }
    final trackPts = _trackCache[act.id];
    final colorScheme = Theme.of(context).colorScheme;
    final dateStr = act.startedAt?.toLocal().toString().split('.').first ?? '';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ActivityMapPage(
                activity: act,
                apiBaseUrl: apiBaseUrl,
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Checkbox(
                value: checked,
                visualDensity: VisualDensity.compact,
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedIds.add(act.id);
                    } else {
                      _selectedIds.remove(act.id);
                    }
                  });
                },
              ),
              if (_showMiniMaps) ...[
                Container(
                  width: 68,
                  height: 50,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: trackPts != null && trackPts.length >= 2
                      ? CustomPaint(painter: _MiniTrackPainter(trackPts))
                      : const Center(
                          child: Icon(Icons.route, size: 18, color: Colors.grey),
                        ),
                ),
                const SizedBox(width: 10),
              ] else ...[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(_activityIcon(act.activityType), size: 20, color: colorScheme.primary),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      act.name ?? 'Activity #${act.id}',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${normalizeActivityType(act.activityType)}${dateStr.isNotEmpty ? ' • $dateStr' : ''}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (act.cityName != null ||
                        act.newCoverageKm != null ||
                        act.completedStreets != null) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (act.cityName != null)
                            _statPill(
                              context,
                              act.cityName!,
                              colorScheme.secondaryContainer,
                              colorScheme.onSecondaryContainer,
                            ),
                          if (act.newCoverageKm != null)
                            _statPill(
                              context,
                              '+${act.newCoverageKm!.toStringAsFixed(2)} km new',
                              Colors.teal.withValues(alpha: 0.16),
                              Theme.of(context).brightness == Brightness.dark ? Colors.tealAccent : Colors.teal.shade800,
                            ),
                          if (act.completedStreets != null)
                            _statPill(
                              context,
                              '+${act.completedStreets} streets',
                              Colors.green.withValues(alpha: 0.16),
                              Theme.of(context).brightness == Brightness.dark ? Colors.greenAccent : Colors.green.shade800,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    km,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                    ),
                  ),
                  Text('km', style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10)),
                ],
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statPill(BuildContext context, String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: fg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('Activities (${_totalCount ?? _activities.length})'),
        actions: [
          if (_selectedIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text('Delete (${_selectedIds.length})'),
                onPressed: _loading ? null : _deleteSelected,
              ),
            ),
          IconButton(
            icon: const Icon(Icons.upload_file),
            tooltip: 'Upload GPX/TCX files',
            onPressed: _loading ? null : _uploadGpxFiles,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadActivities,
          ),
        ],
      ),
      body: Stack(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                children: [
                  if (_loading) const LinearProgressIndicator(minHeight: 2),
                  if (_statusMessage != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      decoration: BoxDecoration(
                        color: _isError
                            ? colorScheme.errorContainer
                            : colorScheme.primaryContainer.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          color: _isError ? colorScheme.onErrorContainer : colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ActionChip(
                            avatar: const Icon(Icons.today, size: 16),
                            label: const Text('Day'),
                            onPressed: _loading ? null : _pickDay,
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.date_range, size: 16),
                            label: const Text('Range'),
                            onPressed: _loading ? null : _pickRange,
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.calendar_month, size: 16),
                            label: const Text('Month'),
                            onPressed: _loading ? null : _pickMonth,
                          ),
                          if (_filterLabel != null)
                            Chip(
                              label: Text(_filterLabel!),
                              onDeleted: _loading ? null : _clearDateFilter,
                            ),
                          FilterChip(
                            avatar: const Icon(Icons.map_outlined, size: 16),
                            label: const Text('Mini-maps'),
                            selected: _showMiniMaps,
                            onSelected: (v) {
                              setState(() => _showMiniMaps = v);
                              savePref('show_mini_maps', v.toString());
                            },
                          ),
                          if (kIsWeb)
                            Text(
                              'Tip: drop .gpx / .tcx anywhere to upload',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: _activities.isEmpty && !_loading
                        ? EmptyStateView(
                            icon: Icons.directions_walk_outlined,
                            title: 'No activities yet',
                            subtitle: 'Upload .gpx or .tcx files, drop them here, or connect Strava Sync.',
                            actionLabel: 'Upload GPX / TCX',
                            onAction: _uploadGpxFiles,
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final twoCol = constraints.maxWidth >= 860;
                              if (!twoCol) {
                                return ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 16),
                                  itemCount: _activities.length + (_hasMore ? 1 : 0),
                                  itemBuilder: (context, index) {
                                    if (index >= _activities.length) {
                                      _loadMoreActivities();
                                      return const Padding(
                                        padding: EdgeInsets.all(16),
                                        child: Center(child: CircularProgressIndicator()),
                                      );
                                    }
                                    if (index >= _activities.length - 4) _loadMoreActivities();
                                    return _buildActivityCard(context, _activities[index]);
                                  },
                                );
                              }
                              final rowCount = (_activities.length / 2).ceil();
                              return ListView.builder(
                                padding: const EdgeInsets.fromLTRB(6, 0, 6, 16),
                                itemCount: rowCount + (_hasMore ? 1 : 0),
                                itemBuilder: (context, rowIdx) {
                                  if (rowIdx >= rowCount) {
                                    _loadMoreActivities();
                                    return const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Center(child: CircularProgressIndicator()),
                                    );
                                  }
                                  if (rowIdx >= rowCount - 2) _loadMoreActivities();
                                  final first = rowIdx * 2;
                                  final second = first + 1;
                                  return IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(child: _buildActivityCard(context, _activities[first])),
                                        Expanded(
                                          child: second < _activities.length
                                              ? _buildActivityCard(context, _activities[second])
                                              : const SizedBox.shrink(),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
          if (_isDraggingFiles)
            Positioned.fill(
              child: Container(
                color: colorScheme.primary.withValues(alpha: 0.18),
                child: Center(
                  child: Card(
                    elevation: 6,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.cloud_upload_outlined, size: 48, color: colorScheme.primary),
                          const SizedBox(height: 10),
                          const Text(
                            'Drop .gpx, .tcx, or .fit files to upload',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniTrackPainter extends CustomPainter {
  final List<LatLng> points;

  _MiniTrackPainter(this.points);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    double minLat = points.first.latitude, maxLat = points.first.latitude;
    double minLon = points.first.longitude, maxLon = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    final latSpan = (maxLat - minLat).abs() < 1e-6 ? 1e-6 : (maxLat - minLat);
    final lonSpan = (maxLon - minLon).abs() < 1e-6 ? 1e-6 : (maxLon - minLon);
    const pad = 6.0;
    final w = size.width - pad * 2;
    final h = size.height - pad * 2;

    final paint = Paint()
      ..color = Colors.blueAccent
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    Offset toOffset(LatLng pt) => Offset(
          pad + ((pt.longitude - minLon) / lonSpan) * w,
          pad + (1.0 - (pt.latitude - minLat) / latSpan) * h,
        );

    var prev = toOffset(points.first);
    for (int i = 1; i < points.length; i++) {
      final curr = toOffset(points[i]);
      canvas.drawLine(prev, curr, paint);
      prev = curr;
    }
  }

  @override
  bool shouldRepaint(covariant _MiniTrackPainter oldDelegate) => oldDelegate.points != points;
}

class CitiesPage extends StatefulWidget {
  const CitiesPage({super.key});

  @override
  State<CitiesPage> createState() => _CitiesPageState();
}

class _CitiesPageState extends State<CitiesPage> {
  bool _loading = false;
  String? _statusMessage;
  final bool _isError = false;
  double? _recalcProgress;
  Timer? _pollTimer;
  List<CityCoverage> _cities = const [];
  String _sortBy = loadPref('cities_sort_by') ?? 'streets';
  bool _sortAsc = false;
  String _searchQuery = '';
  String? _selectedCountry;
  bool _onlyInProgress = loadPref('cities_in_progress') == 'true';
  final _citySearchCtrl = TextEditingController();
  int _pageSize = 20;
  int _currentPage = 0;

  List<String> get _availableCountries {
    final set = _cities.map((c) => c.country).whereType<String>().where((c) => c.isNotEmpty).toSet().toList();
    set.sort();
    return set;
  }

  String _countryFlag(String? country) {
    final c = (country ?? '').toLowerCase();
    if (c.contains('polska') || c.contains('poland')) return '🇵🇱 ';
    if (c.contains('österreich') || c.contains('austria')) return '🇦🇹 ';
    if (c.contains('deutschland') || c.contains('germany')) return '🇩🇪 ';
    if (c.contains('schweiz') || c.contains('suisse') || c.contains('svizzera') || c.contains('switzerland')) return '🇨🇭 ';
    if (c.contains('italia') || c.contains('italy')) return '🇮🇹 ';
    if (c.contains('česko') || c.contains('czech')) return '🇨🇿 ';
    if (c.contains('slovensko') || c.contains('slovakia')) return '🇸🇰 ';
    if (c.contains('france')) return '🇫🇷 ';
    if (c.contains('españa') || c.contains('spain')) return '🇪🇸 ';
    if (c.contains('portugal')) return '🇵🇹 ';
    if (c.contains('united kingdom') || c.contains('uk')) return '🇬🇧 ';
    if (c.contains('united states') || c.contains('usa')) return '🇺🇸 ';
    if (c.contains('nederland') || c.contains('netherlands')) return '🇳🇱 ';
    if (c.contains('belg')) return '🇧🇪 ';
    if (c.contains('sverige') || c.contains('sweden')) return '🇸🇪 ';
    if (c.contains('norge') || c.contains('norway')) return '🇳🇴 ';
    if (c.contains('danmark') || c.contains('denmark')) return '🇩🇰 ';
    if (c.contains('hrvatska') || c.contains('croatia')) return '🇭🇷 ';
    if (c.contains('slovenija') || c.contains('slovenia')) return '🇸🇮 ';
    if (c.contains('magyarország') || c.contains('hungary')) return '🇭🇺 ';
    if (c.contains('românia') || c.contains('romania')) return '🇷🇴 ';
    if (c.contains('liechtenstein')) return '🇱🇮 ';
    if (c.contains('ireland') || c.contains('éire')) return '🇮🇪 ';
    if (c.contains('greece') || c.contains('ελλάδα') || c.contains('ellada')) return '🇬🇷 ';
    if (c.contains('türkiye') || c.contains('turkey')) return '🇹🇷 ';
    if (c.contains('suomi') || c.contains('finland')) return '🇫🇮 ';
    if (c.contains('ísl') || c.contains('iceland')) return '🇮🇸 ';
    if (c.contains('luxembourg') || c.contains('lëtzebuerg')) return '🇱🇺 ';
    if (c.contains('andorra')) return '🇦🇩 ';
    if (c.contains('monaco')) return '🇲🇨 ';
    if (c.contains('san marino')) return '🇸🇲 ';
    if (c.contains('malta')) return '🇲🇹 ';
    if (c.contains('cyprus') || c.contains('κύπρος')) return '🇨🇾 ';
    if (c.contains('lietuva') || c.contains('lithuania')) return '🇱🇹 ';
    if (c.contains('latvija') || c.contains('latvia')) return '🇱🇻 ';
    if (c.contains('eesti') || c.contains('estonia')) return '🇪🇪 ';
    if (c.contains('българия') || c.contains('bulgaria')) return '🇧🇬 ';
    if (c.contains('србија') || c.contains('serbia')) return '🇷🇸 ';
    if (c.contains('crna gora') || c.contains('montenegro')) return '🇲🇪 ';
    if (c.contains('bosna') || c.contains('bosnia')) return '🇧🇦 ';
    if (c.contains('shqipëria') || c.contains('albania')) return '🇦🇱 ';
    if (c.contains('makedonija') || c.contains('macedonia')) return '🇲🇰 ';
    if (c.contains('україна') || c.contains('ukraine')) return '🇺🇦 ';
    if (c.contains('canada')) return '🇨🇦 ';
    if (c.contains('australia')) return '🇦🇺 ';
    if (c.contains('new zealand')) return '🇳🇿 ';
    if (c.contains('japan') || c.contains('日本')) return '🇯🇵 ';
    return c.isEmpty ? '' : '🌍 ';
  }

  List<CityCoverage> get _sortedCities {
    final q = _searchQuery.trim().toLowerCase();
    final copy = _cities.where((c) {
      if (_selectedCountry != null && c.country != _selectedCountry) return false;
      if (_onlyInProgress && (c.coveredStreets <= 0 || c.coveredStreets >= c.totalStreets)) {
        return false;
      }
      if (q.isEmpty) return true;
      return c.cityName.toLowerCase().contains(q) ||
          (c.country?.toLowerCase().contains(q) ?? false);
    }).toList();
    copy.sort((a, b) {
      int cmp;
      if (_sortBy == 'streets') {
        cmp = a.streetCoverageRatio.compareTo(b.streetCoverageRatio);
      } else if (_sortBy == 'km') {
        cmp = a.lengthCoverageRatio.compareTo(b.lengthCoverageRatio);
      } else {
        cmp = a.cityName.toLowerCase().compareTo(b.cityName.toLowerCase());
      }
      return _sortAsc ? cmp : -cmp;
    });
    return copy;
  }

  @override
  void initState() {
    super.initState();
    _loadCities();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _citySearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCities() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/cities/coverage'));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _cities = list
              .map((e) => CityCoverage.fromJson(e as Map<String, dynamic>))
              .toList();
        });
      }
    } catch (e) {
      setState(() => _statusMessage = 'Error loading cities: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _discoverCities() async {
    setState(() {
      _loading = true;
      _recalcProgress = null;
      _statusMessage = 'Starting city discovery...';
    });
    try {
      await http.post(Uri.parse('$apiBaseUrl/cities/discover'));
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
        try {
          final res = await http.get(Uri.parse('$apiBaseUrl/cities/discover/status'));
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final running = data['running'] == true;
            final total = (data['totalCandidates'] as num?)?.toInt() ?? 0;
            final processed = (data['processedCandidates'] as num?)?.toInt() ?? 0;
            final imported = (data['importedCities'] as num?)?.toInt() ?? 0;
            final currentCity = data['currentCity'] as String?;
            if (!mounted) return;
            setState(() {
              _recalcProgress = total > 0 ? processed / total : null;
              _statusMessage = running
                  ? 'Discovering: $processed / $total • Added: $imported${currentCity != null ? ' • Current: $currentCity' : ''}'
                  : 'Discovery finished! Added $imported new cities.';
            });
            if (!running) {
              _pollTimer?.cancel();
              setState(() => _loading = false);
              await _loadCities();
            }
          }
        } catch (_) {}
      });
    } catch (e) {
      setState(() {
        _statusMessage = 'Discovery error: $e';
        _loading = false;
      });
    }
  }

  Future<void> _stopRecalculate() async {
    await http.post(Uri.parse('$apiBaseUrl/coverage/stop'));
    _pollTimer?.cancel();
    if (mounted) {
      setState(() {
        _loading = false;
        _statusMessage = 'Recalculation stopped.';
      });
    }
  }

  Future<void> _recalculate({int? cityId}) async {
    setState(() {
      _loading = true;
      _recalcProgress = null;
      _statusMessage = 'Starting coverage recalculation...';
    });
    try {
      final url = cityId != null
          ? '$apiBaseUrl/coverage/recalculate?cityId=$cityId'
          : '$apiBaseUrl/coverage/recalculate';
      await http.post(Uri.parse(url));
      _pollTimer?.cancel();
      final recalcStartedAt = DateTime.now();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
        try {
          final res = await http.get(Uri.parse('$apiBaseUrl/coverage/status'));
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final running = data['running'] == true;
            final total = (data['totalSegments'] as num?)?.toInt() ?? 0;
            final processed = (data['processedSegments'] as num?)?.toInt() ?? 0;
            final updated = (data['updatedSegments'] as num?)?.toInt() ?? 0;
            if (!mounted) return;
            setState(() {
              _recalcProgress = total > 0 ? processed / total : null;
              if (!running) {
                _statusMessage = 'Done! Updated $updated of $total segments.';
              } else if (processed == 0) {
                final elapsedSec = DateTime.now().difference(recalcStartedAt).inSeconds;
                _statusMessage =
                    'Matching GPS tracks to street segments ($total total, ${elapsedSec}s elapsed, calculating ETA...)';
              } else {
                final elapsedSec =
                    DateTime.now().difference(recalcStartedAt).inMilliseconds / 1000.0;
                final rate = elapsedSec > 0 ? processed / elapsedSec : 0.0;
                final remainingSec = rate > 0 ? ((total - processed) / rate).round() : 0;
                final etaText = remainingSec >= 60
                    ? '${remainingSec ~/ 60}m ${remainingSec % 60}s'
                    : '${remainingSec}s';
                final pct = total > 0 ? (processed * 100 / total).toStringAsFixed(1) : '0.0';
                _statusMessage =
                    'Matching GPS tracks: $processed/$total ($pct%, $updated updated) • ${rate.toStringAsFixed(0)} seg/s • ETA ~$etaText';
              }
            });
            if (!running) {
              _pollTimer?.cancel();
              setState(() => _loading = false);
              await _loadCities();
            }
          }
        } catch (_) {}
      });
    } catch (e) {
      setState(() {
        _statusMessage = 'Recalculate error: $e';
        _loading = false;
      });
    }
  }

  Widget _buildCityCard(BuildContext context, CityCoverage c) {
    final totalKm = (c.totalLengthM / 1000).toStringAsFixed(1);
    final coveredKm = (c.coveredLengthM / 1000).toStringAsFixed(1);
    final streetColor = coverageColor(c.streetCoverageRatio);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CityMapPage(
                city: c,
                apiBaseUrl: apiBaseUrl,
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_countryFlag(c.country)}${c.cityName}${c.country != null ? ', ${c.country}' : ''}',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.download_for_offline_outlined, size: 20),
                    tooltip: 'Import OSM segments for this city',
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      await http.post(
                        Uri.parse('$apiBaseUrl/admin/jobs/segments/start?mode=force&cityId=${c.cityId}'),
                      );
                      if (mounted) {
                        setState(() => _statusMessage = 'Segment import started for ${c.cityName}');
                      }
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.route, size: 20),
                    tooltip: 'Plan route here',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final query = c.country != null ? '${c.cityName}, ${c.country}' : c.cityName;
                      routeTargetCityNotifier.value = query;
                      tabIndexNotifier.value = 3;
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.calculate_outlined, size: 20),
                    tooltip: 'Recalculate this city',
                    visualDensity: VisualDensity.compact,
                    onPressed: _loading ? null : () => _recalculate(cityId: c.cityId),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(
                      'Streets',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: c.streetCoverageRatio.clamp(0.0, 1.0),
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(4),
                      color: streetColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 40,
                    child: Text(
                      '${(c.streetCoverageRatio * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: streetColor,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(
                      'Dist',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: c.lengthCoverageRatio.clamp(0.0, 1.0),
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(4),
                      color: Colors.teal,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 40,
                    child: Text(
                      '${(c.lengthCoverageRatio * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${c.coveredStreets} / ${c.totalStreets} streets • $coveredKm / $totalKm km',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiChip(BuildContext context, IconData icon, String label, String value) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: colorScheme.primary),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cities Coverage'),
        actions: [
          if (_loading)
            IconButton(
              icon: const Icon(Icons.stop_circle_outlined, color: Colors.red),
              tooltip: 'Stop recalculation',
              onPressed: _stopRecalculate,
            ),
          IconButton(
            icon: const Icon(Icons.travel_explore),
            tooltip: 'Discover cities from activities',
            onPressed: _loading ? null : _discoverCities,
          ),
          IconButton(
            icon: const Icon(Icons.calculate),
            tooltip: 'Recalculate all cities',
            onPressed: _loading ? null : () => _recalculate(),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadCities,
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            children: [
              if (_loading) LinearProgressIndicator(value: _recalcProgress, minHeight: 2),
              if (_statusMessage != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  decoration: BoxDecoration(
                    color: _isError
                        ? colorScheme.errorContainer
                        : colorScheme.primaryContainer.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      color: _isError ? colorScheme.onErrorContainer : colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                  ),
                ),
              if (_cities.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 210,
                          child: TextField(
                            controller: _citySearchCtrl,
                            decoration: InputDecoration(
                              hintText: 'Filter cities...',
                              prefixIcon: const Icon(Icons.search, size: 18),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 16),
                                      onPressed: () => setState(() {
                                        _citySearchCtrl.clear();
                                        _searchQuery = '';
                                        _currentPage = 0;
                                      }),
                                    )
                                  : null,
                            ),
                            onChanged: (v) => setState(() {
                              _searchQuery = v;
                              _currentPage = 0;
                            }),
                          ),
                        ),
                        DropdownButton<String?>(
                          value: _availableCountries.contains(_selectedCountry) ? _selectedCountry : null,
                          hint: const Text('All countries'),
                          isDense: true,
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All countries'),
                            ),
                            for (final country in _availableCountries)
                              DropdownMenuItem<String?>(
                                value: country,
                                child: Text('${_countryFlag(country)}$country'),
                              ),
                          ],
                          onChanged: (v) => setState(() {
                            _selectedCountry = v;
                            _currentPage = 0;
                          }),
                        ),
                        ChoiceChip(
                          label: Text('Streets ${_sortBy == 'streets' ? (_sortAsc ? '↑' : '↓') : ''}'),
                          selected: _sortBy == 'streets',
                          onSelected: (_) => setState(() {
                            if (_sortBy == 'streets') {
                              _sortAsc = !_sortAsc;
                            } else {
                              _sortBy = 'streets';
                              _sortAsc = false;
                            }
                            savePref('cities_sort_by', _sortBy);
                            _currentPage = 0;
                          }),
                        ),
                        ChoiceChip(
                          label: Text('Distance ${_sortBy == 'km' ? (_sortAsc ? '↑' : '↓') : ''}'),
                          selected: _sortBy == 'km',
                          onSelected: (_) => setState(() {
                            if (_sortBy == 'km') {
                              _sortAsc = !_sortAsc;
                            } else {
                              _sortBy = 'km';
                              _sortAsc = false;
                            }
                            savePref('cities_sort_by', _sortBy);
                            _currentPage = 0;
                          }),
                        ),
                        ChoiceChip(
                          label: Text('Name ${_sortBy == 'name' ? (_sortAsc ? '↑' : '↓') : ''}'),
                          selected: _sortBy == 'name',
                          onSelected: (_) => setState(() {
                            if (_sortBy == 'name') {
                              _sortAsc = !_sortAsc;
                            } else {
                              _sortBy = 'name';
                              _sortAsc = true;
                            }
                            _currentPage = 0;
                          }),
                        ),
                        FilterChip(
                          label: const Text('In progress'),
                          selected: _onlyInProgress,
                          onSelected: (v) {
                            setState(() {
                              _onlyInProgress = v;
                              _currentPage = 0;
                            });
                            savePref('cities_in_progress', v.toString());
                          },
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Per page: ', style: Theme.of(context).textTheme.bodySmall),
                            DropdownButton<int>(
                              value: _pageSize,
                              isDense: true,
                              items: const [20, 30, 50, 100]
                                  .map((v) => DropdownMenuItem(value: v, child: Text('$v')))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() {
                                    _pageSize = v;
                                    _currentPage = 0;
                                  });
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: _cities.isEmpty && !_loading
                    ? EmptyStateView(
                        icon: Icons.location_city_outlined,
                        title: 'No cities imported yet',
                        subtitle: 'Upload activities or tap Discover cities to auto-detect cities from your tracks.',
                        actionLabel: 'Discover cities',
                        onAction: _discoverCities,
                      )
                    : Builder(
                        builder: (context) {
                          final sorted = _sortedCities;
                          final totalPages = (sorted.length / _pageSize).ceil().clamp(1, 9999);
                          final page = _currentPage.clamp(0, totalPages - 1);
                          final start = page * _pageSize;
                          final end = (start + _pageSize).clamp(0, sorted.length);
                          final pageItems = sorted.sublist(start, end);
                          final sumCoveredStreets = sorted.fold<int>(0, (acc, c) => acc + c.coveredStreets);
                          final sumTotalStreets = sorted.fold<int>(0, (acc, c) => acc + c.totalStreets);
                          final sumCoveredKm = sorted.fold<double>(0, (acc, c) => acc + c.coveredLengthM / 1000.0);
                          final sumTotalKm = sorted.fold<double>(0, (acc, c) => acc + c.totalLengthM / 1000.0);
                          return Column(
                            children: [
                              Card(
                                margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: Wrap(
                                      spacing: 24,
                                      runSpacing: 10,
                                      alignment: WrapAlignment.spaceBetween,
                                      children: [
                                        _kpiChip(context, Icons.location_city, 'Cities', '${sorted.length}'),
                                        _kpiChip(
                                          context,
                                          Icons.signpost_outlined,
                                          'Streets Covered',
                                          '$sumCoveredStreets / $sumTotalStreets',
                                        ),
                                        _kpiChip(
                                          context,
                                          Icons.straighten,
                                          'Distance Covered',
                                          '${sumCoveredKm.toStringAsFixed(1)} / ${sumTotalKm.toStringAsFixed(1)} km',
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final twoCol = constraints.maxWidth >= 900;
                                    if (!twoCol) {
                                      return ListView.builder(
                                        padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                                        itemCount: pageItems.length,
                                        itemBuilder: (context, index) => _buildCityCard(context, pageItems[index]),
                                      );
                                    }
                                    final rowCount = (pageItems.length / 2).ceil();
                                    return ListView.builder(
                                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                                      itemCount: rowCount,
                                      itemBuilder: (context, rowIdx) {
                                        final first = rowIdx * 2;
                                        final second = first + 1;
                                        return IntrinsicHeight(
                                          child: Row(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              Expanded(child: _buildCityCard(context, pageItems[first])),
                                              Expanded(
                                                child: second < pageItems.length
                                                    ? _buildCityCard(context, pageItems[second])
                                                    : const SizedBox.shrink(),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                              if (totalPages > 1)
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.chevron_left),
                                        onPressed: page > 0 ? () => setState(() => _currentPage = page - 1) : null,
                                      ),
                                      Text('Page ${page + 1} / $totalPages (${sorted.length} cities)'),
                                      IconButton(
                                        icon: const Icon(Icons.chevron_right),
                                        onPressed: page < totalPages - 1 ? () => setState(() => _currentPage = page + 1) : null,
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
