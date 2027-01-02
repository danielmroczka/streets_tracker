import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../app_config.dart';
import '../l10n/app_strings.dart';
import '../services/auth_service.dart';
import '../city_map_page.dart';
import '../models/city_coverage.dart';
import '../theme_prefs_stub.dart' if (dart.library.js_interop) '../theme_prefs_web.dart';
import '../widgets/empty_state.dart';
class CitiesPage extends StatefulWidget {
  final int? initialCityId;
  const CitiesPage({super.key, this.initialCityId});

  @override
  State<CitiesPage> createState() => _CitiesPageState();
}

class _CitiesPageState extends State<CitiesPage> {
  bool _loading = false;
  bool _openedInitialCity = false;
  String? _statusMessage;
  Timer? _retryTimer;
  bool _isError = false;
  double? _recalcProgress;
  Timer? _pollTimer;
  List<CityCoverage> _cities = const [];
  String _sortBy = loadPref('cities_sort_by') ?? 'streets';
  bool _sortAsc = false;
  String _searchQuery = '';
  String? _selectedCountry;
  bool _onlyInProgress = loadPref('cities_in_progress') == 'true';
  bool _showAllCities = loadPref('cities_show_all') == 'true';
  final Set<int> _pinnedIds = (loadPref('cities_pinned_ids') ?? '')
      .split(',')
      .map(int.tryParse)
      .whereType<int>()
      .toSet();

  Future<void> _loadFavoriteCities() async {
    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/cities/favorites'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted || res.statusCode != 200) return;
      final ids = (jsonDecode(res.body) as List<dynamic>)
          .map((e) => (e as num).toInt())
          .toSet();
      setState(() {
        _pinnedIds
          ..clear()
          ..addAll(ids);
      });
      savePref('cities_pinned_ids', _pinnedIds.join(','));
    } catch (_) {}
  }

  Future<void> _togglePin(int cityId) async {
    final wasPinned = _pinnedIds.contains(cityId);
    setState(() {
      if (wasPinned) {
        _pinnedIds.remove(cityId);
      } else {
        _pinnedIds.add(cityId);
      }
    });
    savePref('cities_pinned_ids', _pinnedIds.join(','));
    try {
      final uri = Uri.parse('$apiBaseUrl/cities/$cityId/favorite');
      final res = wasPinned
          ? await http.delete(uri, headers: AuthState.authHeaders())
          : await http.post(uri, headers: AuthState.authHeaders());
      if (!mounted || (res.statusCode >= 200 && res.statusCode < 300)) return;
      setState(() {
        if (wasPinned) {
          _pinnedIds.add(cityId);
        } else {
          _pinnedIds.remove(cityId);
        }
      });
      savePref('cities_pinned_ids', _pinnedIds.join(','));
    } catch (_) {}
  }
  final _citySearchCtrl = TextEditingController();
  int _pageSize = 20;
  int _currentPage = 0;

  List<String> get _availableCountries {
    final set = _cities.map((c) => c.country).whereType<String>().where((c) => c.isNotEmpty).toSet().toList();
    set.sort();
    return set;
  }

  String _shortCountryName(String country) {
    if (country.contains(' / ')) {
      return country.split(' / ').first.trim();
    }
    return country;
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
      if (!_showAllCities && c.coveredStreets <= 0 && c.coveredLengthM <= 0) {
        return false;
      }
      if (_selectedCountry != null && c.country != _selectedCountry) return false;
      if (_onlyInProgress && (c.coveredStreets <= 0 || c.coveredStreets >= c.totalStreets)) {
        return false;
      }
      if (q.isEmpty) return true;
      return c.cityName.toLowerCase().contains(q) ||
          (c.country?.toLowerCase().contains(q) ?? false);
    }).toList();
    copy.sort((a, b) {
      final aPinned = _pinnedIds.contains(a.cityId);
      final bPinned = _pinnedIds.contains(b.cityId);
      if (aPinned != bPinned) return aPinned ? -1 : 1;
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
    _loadFavoriteCities();
    _resumeRecalcPollingIfRunning();
  }

  Future<void> _resumeRecalcPollingIfRunning() async {
    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/coverage/status'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted || res.statusCode != 200) return;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['running'] == true) {
        _startRecalcPolling();
      }
    } catch (_) {}
  }

  void _startRecalcPolling() {
    _pollTimer?.cancel();
    final recalcStartedAt = DateTime.now();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      try {
        final res = await http.get(
          Uri.parse('$apiBaseUrl/coverage/status'),
          headers: AuthState.authHeaders(),
        );
        if (res.statusCode == 200) {
          _retryTimer?.cancel();
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final running = data['running'] == true;
          final total = (data['totalSegments'] as num?)?.toInt() ?? 0;
          final processed = (data['processedSegments'] as num?)?.toInt() ?? 0;
          final updated = (data['updatedSegments'] as num?)?.toInt() ?? 0;
          final currentCity = data['currentCity']?.toString().trim();
          final currentSegmentId = (data['currentSegmentId'] as num?)?.toInt();
          final locationSuffix = [
            if (currentCity != null && currentCity.isNotEmpty) currentCity,
            if (currentSegmentId != null) '#$currentSegmentId',
          ].join(' ');
          final locTag = locationSuffix.isNotEmpty ? ' • $locationSuffix' : '';
          if (!mounted) return;
          setState(() {
            _recalcProgress = total > 0 ? processed / total : null;
            if (!running) {
              _statusMessage = 'Done! Updated $updated of $total segments.';
            } else if (processed == 0) {
              final elapsedSec = DateTime.now().difference(recalcStartedAt).inSeconds;
              _statusMessage =
                  'Matching GPS tracks to street segments ($total total, ${elapsedSec}s elapsed, calculating ETA...)$locTag';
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
                  'Matching GPS tracks: $processed/$total ($pct%, $updated updated) • ${rate.toStringAsFixed(0)} seg/s • ETA ~$etaText$locTag';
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
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _retryTimer?.cancel();
    _citySearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCities() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/cities/coverage'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200) {
        _retryTimer?.cancel();
        final list = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _cities = list
              .map((e) => CityCoverage.fromJson(e as Map<String, dynamic>))
              .toList();
        });
        if (!_openedInitialCity && widget.initialCityId != null) {
          _openedInitialCity = true;
          final id = widget.initialCityId!;
          final match = _cities.where((c) => c.cityId == id).firstOrNull;
          final target = match ??
              CityCoverage(
                cityId: id,
                cityName: 'City #$id',
                country: null,
                totalStreets: 0,
                coveredStreets: 0,
                totalLengthM: 0,
                coveredLengthM: 0,
                coveredRatio: 0,
              );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CityMapPage(
                  city: target,
                  apiBaseUrl: apiBaseUrl,
                ),
              ),
            );
          });
        }
      }
    } catch (e) {
      setState(() => _statusMessage = 'Error loading cities: $e');
      _retryTimer?.cancel();
      _retryTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) _loadCities();
      });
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
      await http.post(
        Uri.parse('$apiBaseUrl/cities/discover'),
        headers: AuthState.authHeaders(),
      );
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
        try {
          final res = await http.get(
            Uri.parse('$apiBaseUrl/cities/discover/status'),
            headers: AuthState.authHeaders(),
          );
          if (res.statusCode == 200) {
        _retryTimer?.cancel();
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
    await http.post(
      Uri.parse('$apiBaseUrl/coverage/stop'),
      headers: AuthState.authHeaders(),
    );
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
      await http.post(Uri.parse(url), headers: AuthState.authHeaders());
      _startRecalcPolling();
    } catch (e) {
      setState(() {
        _statusMessage = 'Recalculate error: $e';
        _loading = false;
      });
    }
  }

  String _fmtInt(int value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  String _fmtKm(double km) {
    final parts = km.toStringAsFixed(1).split('.');
    return '${_fmtInt(int.tryParse(parts[0]) ?? 0)}.${parts[1]}';
  }

  Widget _buildCityCard(BuildContext context, CityCoverage c) {
    final totalKm = _fmtKm(c.totalLengthM / 1000);
    final coveredKm = _fmtKm(c.coveredLengthM / 1000);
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
          ).then((_) {
            if (mounted && tabIndexNotifier.value == null) {
              setUrlFragment('/cities');
            }
          });
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            '${_countryFlag(c.country)}${c.cityName}${c.country != null ? ', ${c.country == 'Schweiz / Suisse / Svizzera / Svizra' ? 'Switzerland' : c.country == 'Éire / Ireland' ? 'Ireland' : c.country}' : ''}',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (c.totalStreets > 0 && c.streetCoverageRatio >= 0.25) ...[
                          const SizedBox(width: 6),
                          Builder(builder: (_) {
                            final pct = c.streetCoverageRatio * 100;
                            final (label, color) = pct >= 100
                                ? ('100%', Colors.amber)
                                : pct >= 90
                                    ? ('90%', Colors.greenAccent)
                                    : pct >= 75
                                        ? ('75%', Colors.lightBlueAccent)
                                        : pct >= 50
                                            ? ('50%', Colors.purpleAccent)
                                            : ('25%', Colors.orangeAccent);
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: color.withValues(alpha: 0.5)),
                              ),
                              child: Text(
                                label,
                                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: color),
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      _pinnedIds.contains(c.cityId) ? Icons.star : Icons.star_border,
                      size: 20,
                      color: _pinnedIds.contains(c.cityId) ? Colors.amber : null,
                    ),
                    tooltip: _pinnedIds.contains(c.cityId) ? 'Unpin city' : 'Pin city to top',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _togglePin(c.cityId),
                  ),
                  IconButton(
                    icon: const Icon(Icons.download_for_offline_outlined, size: 20),
                    tooltip: 'Import OSM segments for this city',
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      try {
                        final res = await http.post(
                          Uri.parse('$apiBaseUrl/admin/jobs/segments/start?mode=force&cityId=${c.cityId}'),
                          headers: AuthState.authHeaders(),
                        );
                        if (!mounted) return;
                        setState(() {
                          if (res.statusCode >= 200 && res.statusCode < 300) {
                            _isError = false;
                            _statusMessage = 'Segment import started for ${c.cityName}';
                          } else {
                            _isError = true;
                            _statusMessage = 'Segment import failed (HTTP ${res.statusCode})';
                          }
                        });
                      } catch (e) {
                        if (!mounted) return;
                        setState(() {
                          _isError = true;
                          _statusMessage = 'Segment import error: $e';
                        });
                      }
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.route, size: 20),
                    tooltip: tr('cities.plan_route'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final query = c.country != null ? '${c.cityName}, ${c.country}' : c.cityName;
                      routeTargetCityNotifier.value = query;
                      Navigator.of(context).popUntil((route) => route.isFirst);
                      tabIndexNotifier.value = 3;
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.calculate_outlined, size: 20),
                    tooltip: tr('cities.recalculate_city'),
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
        title: Text(tr('cities.title')),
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
            tooltip: tr('action.refresh'),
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
                          hint: Text(tr('cities.all_countries')),
                          isDense: true,
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(tr('cities.all_countries')),
                            ),
                            for (final country in _availableCountries)
                              DropdownMenuItem<String?>(
                                value: country,
                                child: Text('${_countryFlag(country)}${_shortCountryName(country)}'),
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
                          avatar: const Icon(Icons.filter_list, size: 15),
                          label: Text(tr('cities.in_progress')),
                          selected: _onlyInProgress,
                          onSelected: (v) {
                            setState(() {
                              _onlyInProgress = v;
                              _currentPage = 0;
                            });
                            savePref('cities_in_progress', v.toString());
                          },
                        ),
                        FilterChip(
                          avatar: const Icon(Icons.public, size: 15),
                          label: Text(tr('cities.show_all')),
                          selected: _showAllCities,
                          onSelected: (v) {
                            setState(() {
                              _showAllCities = v;
                              _currentPage = 0;
                            });
                            savePref('cities_show_all', v.toString());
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
                    ? ((_statusMessage != null && _statusMessage!.startsWith('Error'))
                        ? EmptyStateView(
                            icon: Icons.cloud_off,
                            title: 'Backend is unavailable',
                            subtitle: 'Waiting for backend to start...',
                            actionLabel: 'Retry',
                            onAction: _loadCities,
                          )
                        : EmptyStateView(
                            icon: Icons.location_city_outlined,
                            title: 'No cities imported yet',
                            subtitle: 'Upload activities or tap Discover cities to auto-detect cities from your tracks.',
                            actionLabel: 'Discover cities',
                            onAction: _discoverCities,
                          ))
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
                              if (!(_loading && _cities.isEmpty))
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
                                        _kpiChip(context, Icons.location_city, 'Cities', _fmtInt(sorted.length)),
                                        _kpiChip(
                                          context,
                                          Icons.signpost_outlined,
                                          'Streets Covered',
                                          '${_fmtInt(sumCoveredStreets)} / ${_fmtInt(sumTotalStreets)}',
                                        ),
                                        _kpiChip(
                                          context,
                                          Icons.straighten,
                                          'Distance Covered',
                                          '${_fmtKm(sumCoveredKm)} / ${_fmtKm(sumTotalKm)} km',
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
                                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 24),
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
