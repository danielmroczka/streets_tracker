import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'l10n/app_strings.dart';
import 'package:http/http.dart' as http;

import 'batch_upload_page.dart';
import 'pages/admin/admin_releases_tab.dart';
import 'pages/admin/admin_segments_tab.dart';
import 'pages/admin/admin_users_tab.dart';
import 'city_map_page.dart';
import 'main.dart' show appBuildTime, appVersion;
import 'models/city_coverage.dart';
import 'services/auth_service.dart';
import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';
import 'models/map_colors.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key, required this.apiBaseUrl});

  final String apiBaseUrl;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  Timer? _pollTimer;
  bool _loading = true;
  String? _statusMessage;
  final Map<String, String> _valhallaRebuiltDates = {};
  Map<String, dynamic> _valhallaStatus = const {'state': 'IDLE', 'queuedCount': 0};
  List<Map<String, dynamic>> _valhallaQueue = const [];
  String _valhallaLogs = '';
  String _pbfFilter = 'all';

  // Task state
  bool _recalcRunning = false;
  bool _recalcPaused = false;
  int _recalcProcessed = 0;
  int _recalcTotal = 0;
  int _recalcUpdated = 0;
  String? _recalcCurrentCity;
  int? _recalcCurrentSegmentId;
  String _cityDiscoveryStatus = 'idle';
  List<({String cellKey, int attemptCount, String? lastError, String? cityName})> _discoveryErrors = [];
  bool _apkAvailable = false;
  String? _remoteAppVersion;
  String? _apkBuiltAt;
  bool _apkBuilding = false;
  String? _apkBuildError;

  bool _segRunning = false;
  bool _segPaused = false;
  int _segProcessed = 0;
  int _segTotal = 0;
  int _segSucceeded = 0;
  String? _segCurrentCity;
  List<({String filename, String reason, String preview})> _ignoredLog = const [];
  List<({String url, int successes, int failures, bool inCooldown})> _mirrors = const [];
  List<({String country, String? geofabrikUrl, String? fileName, bool downloaded, int? fileSizeBytes, String? lastModified, String status, String? progressMessage})> _pbfCountries = const [];
  Set<String> _outdatedPbfCountries = {};

  // Config controllers
  final _batchSizeCtrl = TextEditingController(text: '50');
  final _workersCtrl = TextEditingController(text: '2');
  final _bufferDegCtrl = TextEditingController(text: '0.00028');
  final _dWithinDegCtrl = TextEditingController(text: '0.0003');
  final _quadSegsCtrl = TextEditingController(text: '2');
  final _activityLimitCtrl = TextEditingController(text: '200');
  final _routeMaxKmCtrl = TextEditingController(text: '50.0');
  final _routeSegmentLimitCtrl = TextEditingController(text: '12000');
  final _completeNMaxKmCtrl = TextEditingController(text: '150.0');
  final _approxBoundaryConcavityCtrl = TextEditingController(text: '0.75');
  bool _batchStreamingImport = false;

  @override
  void initState() {
    super.initState();
    final savedDates = loadPref('valhalla_rebuilt_dates');
    if (savedDates != null && savedDates.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedDates) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v != null) _valhallaRebuiltDates[k] = v.toString();
        });
      } catch (_) {}
    }
    _loadAll();
    _schedulePoll();
  }

  String _sanitizeValhallaLogs(String raw) {
    if (raw.isEmpty) return '';
    final out = <String>[];
    final curlMeterRe = RegExp(r'^\s*\d+\s+\d+[kMG]?\s+\d+\s+\d+[kMG]?\s+\d+\s+\d+\s+');
    for (final chunk in raw.split('\n')) {
      final cleaned = chunk.replaceAll(RegExp(r'\x1b\[[0-9;]*m|\[[0-9;]+m'), '');
      final parts = cleaned.split('\r').where((s) => s.trim().isNotEmpty).toList();
      if (parts.isEmpty) continue;
      final line = parts.last;
      if (curlMeterRe.hasMatch(line) && out.isNotEmpty && curlMeterRe.hasMatch(out.last)) {
        out[out.length - 1] = line;
      } else {
        out.add(line);
      }
    }
    return out.join('\n');
  }

  String _formatDateTimeShort(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return raw.replaceFirst('T', ' ').split('.').first;
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $h:$min';
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    final valhallaState = _valhallaStatus['state']?.toString();
    final valhallaActive = valhallaState == 'RUNNING' || valhallaState == 'IN_PROGRESS';
    final anyRunning = _recalcRunning ||
        _segRunning ||
        valhallaActive ||
        _cityDiscoveryStatus.toLowerCase().startsWith('running') ||
        _apkBuilding ||
        _pbfCountries.any((c) {
          final st = c.status.toLowerCase();
          return st == 'downloading' || st == 'importing' || st == 'queued';
        });
    final interval = anyRunning ? const Duration(seconds: 5) : const Duration(seconds: 30);
    _pollTimer = Timer(interval, () async {
      if (!mounted) return;
      await _loadTasks();
      if (mounted) _schedulePoll();
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _batchSizeCtrl.dispose();
    _workersCtrl.dispose();
    _bufferDegCtrl.dispose();
    _dWithinDegCtrl.dispose();
    _quadSegsCtrl.dispose();
    _activityLimitCtrl.dispose();
    _routeMaxKmCtrl.dispose();
    _routeSegmentLimitCtrl.dispose();
    _completeNMaxKmCtrl.dispose();
    _approxBoundaryConcavityCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadTasks(), _loadConfig(), _loadImportLog(), _loadAppVersion()]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadAppVersion() async {
    try {
      final res = await http.get(Uri.parse('${widget.apiBaseUrl}/app/version'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _apkAvailable = data['apkAvailable'] == true;
          _remoteAppVersion = data['version']?.toString();
          _apkBuiltAt = data['apkBuiltAt']?.toString();
        });
      }
    } catch (_) {}
  }

  Future<void> _loadImportLog() async {
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/admin/import-log'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200 && mounted) {
        final raw = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _ignoredLog = raw
              .map((e) => (
                    filename: e['filename'].toString(),
                    reason: e['reason'].toString(),
                    preview: e['preview']?.toString() ?? '',
                  ))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _triggerApkBuild() async {
    setState(() {
      _apkBuilding = true;
      _apkBuildError = null;
    });
    try {
      final startRes = await http.post(
        Uri.parse('${widget.apiBaseUrl}/app/android/build?apiUrl=${Uri.encodeQueryComponent(widget.apiBaseUrl)}'),
        headers: AuthState.authHeaders(),
      );
      if (startRes.statusCode < 200 || startRes.statusCode >= 300) {
        if (mounted) {
          setState(() {
            _apkBuilding = false;
            _apkBuildError = 'Build start rejected (HTTP ${startRes.statusCode})';
          });
        }
        return;
      }
      int consecutiveErrors = 0;
      while (mounted) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!mounted) return;
        final res = await http.get(
          Uri.parse('${widget.apiBaseUrl}/app/android/build/status'),
          headers: AuthState.authHeaders(),
        );
        if (!mounted) return;
        if (res.statusCode == 200) {
          consecutiveErrors = 0;
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final running = data['running'] == true;
          final err = data['lastError']?.toString();
          if (!running) {
            setState(() {
              _apkBuilding = false;
              _apkBuildError = err;
            });
            await _loadAppVersion();
            return;
          }
        } else {
          consecutiveErrors++;
          if (consecutiveErrors >= 3) {
            setState(() {
              _apkBuilding = false;
              _apkBuildError = 'Build status check failed (HTTP ${res.statusCode})';
            });
            return;
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _apkBuilding = false;
          _apkBuildError = 'Build failed: $e';
        });
      }
    }
  }

  Future<void> _loadValhallaStatusAndQueue() async {
    try {
      final results = await Future.wait([
        http.get(
          Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-status'),
          headers: AuthState.authHeaders(),
        ),
        http.get(
          Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-queue'),
          headers: AuthState.authHeaders(),
        ),
        http.get(
          Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-logs'),
          headers: AuthState.authHeaders(),
        ),
        http.get(
          Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-rebuilt-dates'),
          headers: AuthState.authHeaders(),
        ),
      ]);
      final statusRes = results[0];
      final queueRes = results[1];
      final logsRes = results[2];
      final datesRes = results[3];
      if (!mounted) return;
      setState(() {
        if (datesRes.statusCode == 200) {
          final serverDates = jsonDecode(datesRes.body) as Map<String, dynamic>;
          _valhallaRebuiltDates.clear();
          serverDates.forEach((k, v) {
            if (v != null && v.toString().isNotEmpty) {
              _valhallaRebuiltDates[k] = v.toString();
            }
          });
          savePref('valhalla_rebuilt_dates', jsonEncode(_valhallaRebuiltDates));
        }
        if (statusRes.statusCode == 200) {
          _valhallaStatus = (jsonDecode(statusRes.body) as Map<String, dynamic>);
          final st = _valhallaStatus['state']?.toString();
          final stCountry = _valhallaStatus['country']?.toString();
          final stUpdated = _valhallaStatus['updatedAt']?.toString();
          if (st == 'COMPLETED' && stCountry != null && stCountry.isNotEmpty && stUpdated != null) {
            _valhallaRebuiltDates[stCountry] = stUpdated;
            savePref('valhalla_rebuilt_dates', jsonEncode(_valhallaRebuiltDates));
          }
        }
        if (queueRes.statusCode == 200) {
          _valhallaQueue = (jsonDecode(queueRes.body) as List<dynamic>).cast<Map<String, dynamic>>();
        }
        if (logsRes.statusCode == 200) {
          final rawLogs = (jsonDecode(logsRes.body) as Map<String, dynamic>)['logs']?.toString() ?? '';
          final nextLogs = _sanitizeValhallaLogs(rawLogs);
          final isRunning = _valhallaStatus['state'] == 'RUNNING' || _valhallaStatus['state'] == 'IN_PROGRESS';
          if (nextLogs.trim().isNotEmpty || !isRunning) {
            _valhallaLogs = nextLogs;
          }
        }
      });
    } catch (_) {
      // Ignore transient polling errors
    }
  }

  Future<void> _removeFromValhallaQueue(String country) async {
    try {
      final res = await http.delete(
        Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-queue?country=${Uri.encodeQueryComponent(country)}'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() => _statusMessage = 'Removed $country from Valhalla build queue.');
        await _loadValhallaStatusAndQueue();
      } else {
        setState(() => _statusMessage = 'Failed to remove $country from queue (HTTP ${res.statusCode}).');
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Error removing $country from queue: $e');
    }
  }

  Future<void> _loadTasks() async {
    final user = AuthState.currentUser.value;
    if (user != null && user.role.toUpperCase() != 'ADMIN') {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
      return;
    }
    try {
      final responses = await Future.wait([
        http.get(
          Uri.parse('${widget.apiBaseUrl}/admin/tasks'),
          headers: AuthState.authHeaders(),
        ),
        http.get(
          Uri.parse('${widget.apiBaseUrl}/admin/jobs/discovery/errors'),
          headers: AuthState.authHeaders(),
        ),
      ]);
      final res = responses[0];
      final errRes = responses[1];
      final parsedErrors = errRes.statusCode == 200
          ? (jsonDecode(errRes.body) as List<dynamic>)
              .map((e) => (
                    cellKey: e['cellKey'].toString(),
                    attemptCount: (e['attemptCount'] as num?)?.toInt() ?? 0,
                    lastError: e['lastError'] as String?,
                    cityName: e['cityName'] as String?,
                  ))
              .toList()
          : _discoveryErrors;
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final recalc = data['recalculation'] as Map<String, dynamic>? ?? {};
        final discovery = data['cityDiscovery'] as Map<String, dynamic>? ?? {};
        final seg = data['segmentImport'] as Map<String, dynamic>? ?? {};
        setState(() {
          _segRunning = seg['running'] == true;
          _segPaused = seg['paused'] == true;
          _segProcessed = (seg['processed'] as num?)?.toInt() ?? 0;
          _segTotal = (seg['total'] as num?)?.toInt() ?? 0;
          _segSucceeded = (seg['succeeded'] as num?)?.toInt() ?? 0;
          _segCurrentCity = seg['currentItem'] as String?;
          final rawMirrors = data['overpassMirrors'] as List<dynamic>? ?? [];
          _mirrors = rawMirrors
              .map((m) => (
                    url: m['url'].toString(),
                    successes: (m['successes'] as num?)?.toInt() ?? 0,
                    failures: (m['failures'] as num?)?.toInt() ?? 0,
                    inCooldown: m['inCooldown'] == true,
                  ))
              .toList();
          final rawPbf = data['pbfCountries'] as List<dynamic>? ?? [];
          _pbfCountries = rawPbf
              .map((p) => (
                    country: p['country'].toString(),
                    geofabrikUrl: p['geofabrikUrl'] as String?,
                    fileName: p['fileName'] as String?,
                    downloaded: p['downloaded'] == true,
                    fileSizeBytes: (p['fileSizeBytes'] as num?)?.toInt(),
                    lastModified: p['lastModified'] as String?,
                    status: p['status']?.toString() ?? 'idle',
                    progressMessage: p['progressMessage'] as String?,
                  ))
              .toList();
          _recalcRunning = recalc['running'] == true;
          _recalcPaused = data['recalculationPaused'] == true;
          _recalcProcessed = (recalc['processedSegments'] as num?)?.toInt() ?? 0;
          _recalcTotal = (recalc['totalSegments'] as num?)?.toInt() ?? 0;
          _recalcUpdated = (recalc['updatedSegments'] as num?)?.toInt() ?? 0;
          _recalcCurrentCity = data['currentCity'] as String?;
          _recalcCurrentSegmentId = (data['currentSegmentId'] as num?)?.toInt();
          _discoveryErrors = parsedErrors;
          _cityDiscoveryStatus = discovery['running'] == true
              ? 'Running (${discovery['importedCities'] ?? 0} imported)'
              : 'Idle';
        });
        unawaited(_loadValhallaStatusAndQueue());
      }
    } catch (_) {}
  }

  Future<void> _loadConfig() async {
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/admin/config'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200 && mounted) {
        final cfg = jsonDecode(res.body) as Map<String, dynamic>;
        _batchSizeCtrl.text = '${cfg['recalcBatchSize'] ?? 50}';
        _workersCtrl.text = '${cfg['recalcWorkers'] ?? 2}';
        _bufferDegCtrl.text = '${cfg['recalcBufferDeg'] ?? 0.00028}';
        _dWithinDegCtrl.text = '${cfg['recalcDWithinDeg'] ?? 0.0003}';
        _quadSegsCtrl.text = '${cfg['recalcQuadSegs'] ?? 2}';
        _activityLimitCtrl.text = '${cfg['activityListDefaultLimit'] ?? 200}';
        _routeMaxKmCtrl.text = '${cfg['routeMaxKm'] ?? 50.0}';
        _routeSegmentLimitCtrl.text = '${cfg['routeSegmentLimit'] ?? 12000}';
        _completeNMaxKmCtrl.text = '${cfg['completeNMaxKm'] ?? 150.0}';
        _approxBoundaryConcavityCtrl.text = '${cfg['approxBoundaryConcavity'] ?? 0.75}';
        _batchStreamingImport = cfg['batchStreamingImport'] as bool? ?? false;
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Failed to load config: $e');
    }
  }

  Future<void> _saveConfig() async {
    try {
      final body = jsonEncode({
        'recalcBatchSize': int.tryParse(_batchSizeCtrl.text.trim()) ?? 50,
        'recalcWorkers': int.tryParse(_workersCtrl.text.trim()) ?? 2,
        'recalcBufferDeg': double.tryParse(_bufferDegCtrl.text.trim()) ?? 0.00028,
        'recalcDWithinDeg': double.tryParse(_dWithinDegCtrl.text.trim()) ?? 0.0003,
        'recalcQuadSegs': int.tryParse(_quadSegsCtrl.text.trim()) ?? 2,
        'activityListDefaultLimit': int.tryParse(_activityLimitCtrl.text.trim()) ?? 200,
        'routeMaxKm': double.tryParse(_routeMaxKmCtrl.text.trim()) ?? 50.0,
        'routeSegmentLimit': int.tryParse(_routeSegmentLimitCtrl.text.trim()) ?? 12000,
        'completeNMaxKm': double.tryParse(_completeNMaxKmCtrl.text.trim()) ?? 150.0,
        'approxBoundaryConcavity': double.tryParse(_approxBoundaryConcavityCtrl.text.trim()) ?? 0.75,
        'batchStreamingImport': _batchStreamingImport,
      });
      final res = await http.put(
        Uri.parse('${widget.apiBaseUrl}/admin/config'),
        headers: {'Content-Type': 'application/json', ...AuthState.authHeaders()},
        body: body,
      );
      if (res.statusCode == 200 && mounted) {
        setState(() => _statusMessage = 'Configuration saved (applied immediately).');
      } else if (mounted) {
        setState(() => _statusMessage = 'Save failed (${res.statusCode})');
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Error saving config: $e');
    }
  }

  Future<void> _controlRecalc(String action) async {
    try {
      await http.post(
        Uri.parse('${widget.apiBaseUrl}/admin/tasks/recalculate/$action'),
        headers: AuthState.authHeaders(),
      );
      await _loadTasks();
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Action failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _recalcTotal > 0 ? _recalcProcessed / _recalcTotal : null;

    final isAdmin = AuthState.currentUser.value?.isAdmin == true ||
        AuthState.currentUser.value?.id == 1;
    const adminTabSlugs = ['tasks', 'geofabrik', 'params', 'releases', 'batch', 'segments', 'users'];
    final rawUrl = Uri.base.toString();
    final fragment = rawUrl.contains('#') ? rawUrl.split('#').last.trim() : '';
    final urlParts = fragment.split('/').where((s) => s.isNotEmpty).toList();
    final requestedTab = urlParts.length >= 2 && urlParts[0] == 'admin'
        ? adminTabSlugs.indexOf(urlParts[1])
        : -1;
    final tabCount = isAdmin ? 7 : 6;
    final initialAdminTab = (requestedTab >= 0 && requestedTab < tabCount) ? requestedTab : 0;

    return DefaultTabController(
      length: tabCount,
      initialIndex: initialAdminTab,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('admin.title')),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            onTap: (index) {
              if (index >= 0 && index < adminTabSlugs.length) {
                setUrlFragment('/admin/${adminTabSlugs[index]}');
              }
            },
            tabs: [
              Tab(icon: const Icon(Icons.task_alt), text: tr('admin.tab_tasks')),
              const Tab(icon: Icon(Icons.public), text: 'Geofabrik'),
              Tab(icon: const Icon(Icons.tune), text: tr('admin.tab_params')),
              Tab(icon: const Icon(Icons.new_releases_outlined), text: tr('admin.tab_releases')),
              Tab(icon: const Icon(Icons.upload_file), text: tr('admin.tab_batch')),
              Tab(icon: const Icon(Icons.timeline), text: tr('admin.tab_segments')),
              if (isAdmin) Tab(icon: const Icon(Icons.manage_accounts_outlined), text: tr('admin.tab_users')),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _loadAll,
              tooltip: 'Refresh',
            ),
          ],
        ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: TabBarView(
                      children: [
                        // Tab 1..3 + Tab 4: Batch Import
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                if (_statusMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(color: Theme.of(context).colorScheme.primary),
                    ),
                  ),
                Text(
                  tr('admin.background_tasks'),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              tr('admin.coverage_recalc'),
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Chip(
                              label: Text(
                                _recalcRunning
                                    ? (_recalcPaused
                                        ? 'PAUSED'
                                        : (_recalcTotal > 0 && _recalcProcessed >= _recalcTotal
                                            ? 'FINALIZING'
                                            : 'RUNNING'))
                                    : 'IDLE',
                              ),
                            ),
                          ],
                        ),
                        if (_recalcRunning || _recalcTotal > 0) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: progress),
                          const SizedBox(height: 6),
                          Text('$_recalcProcessed / $_recalcTotal segments ($_recalcUpdated updated)'),
                          if (_recalcRunning && (_recalcCurrentCity != null || _recalcCurrentSegmentId != null))
                            Text(
                              _recalcTotal > 0 && _recalcProcessed >= _recalcTotal
                                  ? 'Finalizing: ${_recalcCurrentCity ?? 'refreshing summary...'}'
                                  : 'Analyzing: ${_recalcCurrentCity ?? 'Unknown'} (segment ID #${_recalcCurrentSegmentId ?? '-'})',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (!_recalcRunning) ...[
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  await http.post(
                                    Uri.parse('${widget.apiBaseUrl}/coverage/recalculate?onlyMissing=true'),
                                    headers: AuthState.authHeaders(),
                                  );
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.playlist_add_check),
                                label: Text(tr('admin.recalc_missing')),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await http.post(
                                    Uri.parse('${widget.apiBaseUrl}/coverage/recalculate?onlyMissing=false'),
                                    headers: AuthState.authHeaders(),
                                  );
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.refresh),
                                label: Text(tr('admin.force_all')),
                              ),
                            ],
                            if (_recalcRunning && !_recalcPaused)
                              OutlinedButton.icon(
                                onPressed: () => _controlRecalc('pause'),
                                icon: const Icon(Icons.pause),
                                label: const Text('Pause'),
                              ),
                            if (_recalcRunning && _recalcPaused)
                              FilledButton.icon(
                                onPressed: () => _controlRecalc('resume'),
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Resume'),
                              ),
                            if (_recalcRunning)
                              OutlinedButton.icon(
                                onPressed: () => _controlRecalc('stop'),
                                icon: const Icon(Icons.stop),
                                label: const Text('Stop'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr('admin.city_auto_discovery'),
                                    style: TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(_cityDiscoveryStatus, style: Theme.of(context).textTheme.bodySmall),
                                ],
                              ),
                            ),
                            if (_discoveryErrors.isNotEmpty) ...[
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  await http.post(Uri.parse('${widget.apiBaseUrl}/admin/jobs/discovery/retry'), headers: AuthState.authHeaders());
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.refresh, size: 16),
                                label: Text('Retry Failed (${_discoveryErrors.length})'),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Chip(
                              label: Text(
                                _cityDiscoveryStatus.toLowerCase().startsWith('running')
                                    ? 'RUNNING'
                                    : (_cityDiscoveryStatus.toLowerCase().contains('paused') ? 'PAUSED' : 'IDLE'),
                              ),
                            ),
                          ],
                        ),
                        if (_discoveryErrors.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          for (final err in _discoveryErrors.take(5))
                            Text(
                              '• ${err.cityName ?? err.cellKey} (attempts: ${err.attemptCount}): ${err.lastError ?? 'Unknown error'}',
                              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              tr('admin.segments_import'),
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Chip(
                              label: Text(
                                _segRunning
                                    ? (_segPaused ? 'PAUSED' : 'RUNNING')
                                    : 'IDLE',
                              ),
                            ),
                          ],
                        ),
                        if (_segRunning || _segTotal > 0) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: _segTotal > 0 ? _segProcessed / _segTotal : null,
                          ),
                          const SizedBox(height: 6),
                          Text('$_segProcessed / $_segTotal cities ($_segSucceeded imported)'),
                          if (_segRunning && _segCurrentCity != null)
                            Text(
                              'Fetching OSM segments: $_segCurrentCity',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (!_segRunning) ...[
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  await http.post(Uri.parse('${widget.apiBaseUrl}/admin/jobs/segments/start?mode=incremental'), headers: AuthState.authHeaders());
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.playlist_add),
                                label: Text(tr('admin.incremental')),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await http.post(Uri.parse('${widget.apiBaseUrl}/admin/jobs/segments/start?mode=force'), headers: AuthState.authHeaders());
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.refresh),
                                label: Text(tr('admin.force_all')),
                              ),
                            ],
                            if (_segRunning && !_segPaused)
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await http.post(Uri.parse('${widget.apiBaseUrl}/admin/jobs/segments/pause'), headers: AuthState.authHeaders());
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.pause),
                                label: const Text('Pause'),
                              ),
                            if (_segRunning && _segPaused)
                              FilledButton.icon(
                                onPressed: () async {
                                  await http.post(Uri.parse('${widget.apiBaseUrl}/admin/jobs/segments/resume'), headers: AuthState.authHeaders());
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Resume'),
                              ),
                            if (_segRunning)
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await http.post(Uri.parse('${widget.apiBaseUrl}/admin/jobs/segments/stop'), headers: AuthState.authHeaders());
                                  await _loadTasks();
                                },
                                icon: const Icon(Icons.stop),
                                label: const Text('Stop'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('admin.data_maintenance'),
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                setState(() => _statusMessage = 'Merging duplicate cities... Please wait.');
                                try {
                                  final res = await http.post(Uri.parse('${widget.apiBaseUrl}/admin/cities/merge-duplicates'), headers: AuthState.authHeaders());
                                  if (!mounted) return;
                                  if (res.statusCode == 200) {
                                    final data = jsonDecode(res.body) as Map<String, dynamic>;
                                    setState(() => _statusMessage = 'Merged ${data['merged'] ?? 0} duplicate cities.');
                                  } else {
                                    setState(() => _statusMessage = 'Merge duplicate cities failed (HTTP ${res.statusCode}).');
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    setState(() => _statusMessage = 'Error merging duplicate cities: $e');
                                  }
                                }
                              },
                              icon: const Icon(Icons.merge_type),
                              label: Text(tr('admin.merge_duplicates')),
                            ),
                            OutlinedButton.icon(
                              onPressed: _openDuplicateActivitiesDialog,
                              icon: const Icon(Icons.find_replace),
                              label: Text(tr('admin.find_duplicates')),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                setState(() => _statusMessage = 'Backfilling generic activity names... Please wait.');
                                try {
                                  final res = await http.post(
                                    Uri.parse('${widget.apiBaseUrl}/admin/activities/backfill-names'),
                                    headers: AuthState.authHeaders(),
                                  );
                                  if (!mounted) return;
                                  if (res.statusCode == 200) {
                                    final data = jsonDecode(res.body) as Map<String, dynamic>;
                                    setState(() => _statusMessage = 'Updated ${data['updated'] ?? 0} / ${data['scanned'] ?? 0} generic activity names.');
                                  } else {
                                    setState(() => _statusMessage = 'Backfill activity names failed (HTTP ${res.statusCode}).');
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    setState(() => _statusMessage = 'Error backfilling activity names: $e');
                                  }
                                }
                              },
                              icon: const Icon(Icons.auto_fix_high),
                              label: Text(tr('admin.backfill_names')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('admin.diagnostics'),
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _openLogsDialog,
                              icon: const Icon(Icons.article_outlined),
                              label: Text(tr('admin.view_logs')),
                            ),
                            OutlinedButton.icon(
                              onPressed: _openCityAnomaliesDialog,
                              icon: const Icon(Icons.warning_amber_outlined),
                              label: Text(tr('admin.boundary_anomalies')),
                            ),
                            OutlinedButton.icon(
                              onPressed: _openStatsOverviewDialog,
                              icon: const Icon(Icons.bar_chart),
                              label: Text(tr('admin.stats_streaks')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.red.withValues(alpha: 0.35)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.dangerous_outlined, color: Colors.red, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('admin.danger_zone'),
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red,
                                ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _confirmDeleteAllActivities,
                          icon: const Icon(Icons.delete_forever, color: Colors.red),
                          label: Text(tr('admin.delete_all_activities'), style: const TextStyle(color: Colors.red)),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_mirrors.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    tr('admin.overpass_health'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Card(
                    child: Column(
                      children: [
                        for (final m in _mirrors)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              (m.successes == 0 && m.failures > 0)
                                  ? Icons.error_outline
                                  : (m.inCooldown || (m.failures > 0 && m.failures >= m.successes))
                                      ? Icons.warning_amber_rounded
                                      : Icons.check_circle,
                              color: (m.successes == 0 && m.failures > 0)
                                  ? Colors.redAccent
                                  : (m.inCooldown || (m.failures > 0 && m.failures >= m.successes))
                                      ? Colors.orange
                                      : Colors.green,
                              size: 18,
                            ),
                            title: Text(m.url, style: const TextStyle(fontSize: 12)),
                            trailing: Text(
                              'OK: ${m.successes} / Err: ${m.failures}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                if (_pbfCountries.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        const Text(
                          'Geofabrik PBF Manager',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.update, size: 16),
                          label: const Text('Check Updates'),
                          onPressed: () async {
                            setState(() => _statusMessage = 'Checking Geofabrik for PBF updates...');
                            try {
                              final res = await http.post(Uri.parse('${widget.apiBaseUrl}/admin/pbf/check-updates'), headers: AuthState.authHeaders());
                              if (!mounted) return;
                              if (res.statusCode == 200) {
                                final list = (jsonDecode(res.body) as List<dynamic>).cast<Map<String, dynamic>>();
                                final outdated = list.where((e) => e['updateAvailable'] == true).map((e) => e['country'].toString()).toSet();
                                setState(() {
                                  _outdatedPbfCountries = outdated;
                                  _statusMessage = outdated.isEmpty
                                      ? 'All downloaded PBF files are up to date.'
                                      : '${outdated.length} PBF update(s) available — see highlighted countries below.';
                                });
                                await _loadTasks();
                              } else {
                                setState(() => _statusMessage = 'PBF update check failed (HTTP ${res.statusCode}).');
                              }
                            } catch (e) {
                              if (mounted) setState(() => _statusMessage = 'Error checking PBF updates: $e');
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1160),
                      child: Card(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.route, size: 18),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      tr('pbf.valhalla_status'),
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: ((_valhallaStatus['state'] == 'RUNNING' || _valhallaStatus['state'] == 'IN_PROGRESS')
                                              ? Colors.blue
                                              : _valhallaStatus['state'] == 'FAILED'
                                                  ? Colors.red
                                                  : _valhallaStatus['state'] == 'COMPLETED'
                                                      ? Colors.green
                                                      : Colors.grey)
                                          .withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${_valhallaStatus['state'] ?? 'IDLE'}',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  if (_valhallaStatus['state'] == 'RUNNING' ||
                                  _valhallaStatus['state'] == 'IN_PROGRESS' ||
                                  (_valhallaLogs.toLowerCase().contains('valhalla_build_tiles') &&
                                      _valhallaStatus['state'] != 'COMPLETED') ||
                                  _valhallaLogs.toLowerCase().contains('couldn\'t find usable tiles')) ...[
                                    const SizedBox(width: 8),
                                    const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    ),
                                  ],
                                  const Spacer(),
                                  if (_valhallaStatus['state'] == 'RUNNING' ||
                                      _valhallaStatus['state'] == 'IN_PROGRESS' ||
                                      _valhallaStatus['state'] == 'FAILED' ||
                                      _valhallaStatus['state'] == 'COMPLETED')
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        foregroundColor: (_valhallaStatus['state'] == 'RUNNING' || _valhallaStatus['state'] == 'IN_PROGRESS')
                                            ? Colors.redAccent
                                            : Colors.white70,
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        minimumSize: Size.zero,
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: Icon(
                                        (_valhallaStatus['state'] == 'RUNNING' || _valhallaStatus['state'] == 'IN_PROGRESS')
                                            ? Icons.stop_circle_outlined
                                            : Icons.close,
                                        size: 16,
                                      ),
                                      label: Text(
                                        (_valhallaStatus['state'] == 'RUNNING' || _valhallaStatus['state'] == 'IN_PROGRESS')
                                            ? tr('pbf.stop')
                                            : tr('pbf.clear_status'),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      onPressed: () async {
                                        try {
                                          final res = await http.post(
                                            Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-stop'),
                                            headers: AuthState.authHeaders(),
                                          );
                                          if (!mounted) return;
                                          setState(() {
                                            _statusMessage = res.statusCode == 200
                                                ? 'Stop requested for Valhalla build.'
                                                : 'Failed to stop Valhalla (HTTP ${res.statusCode}).';
                                          });
                                          await _loadValhallaStatusAndQueue();
                                        } catch (e) {
                                          if (mounted) setState(() => _statusMessage = 'Error stopping Valhalla: $e');
                                        }
                                      },
                                    ),
                                  IconButton(
                                    icon: const Icon(Icons.refresh, size: 18),
                                    tooltip: 'Refresh Valhalla status & queue',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _loadValhallaStatusAndQueue,
                                  ),
                                ],
                              ),
                              if ((_valhallaStatus['activeUrls'] is List) && (_valhallaStatus['activeUrls'] as List).isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'Active extracts:',
                                      style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11, color: Colors.white60),
                                    ),
                                    for (final u in (_valhallaStatus['activeUrls'] as List))
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: Colors.lightBlueAccent.withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: Colors.lightBlueAccent.withValues(alpha: 0.4)),
                                        ),
                                        child: Text(
                                          u.toString().split('/').last.replaceAll('-latest.osm.pbf', ''),
                                          style: const TextStyle(fontSize: 10.5, color: Colors.lightBlueAccent),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                              if ((_valhallaStatus['country']?.toString().isNotEmpty ?? false) ||
                                  (_valhallaStatus['message']?.toString().isNotEmpty ?? false) ||
                                  (_valhallaStatus['error']?.toString().isNotEmpty ?? false)) ...[
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    if (_valhallaStatus['country'] != null) 'Country: ${_valhallaStatus['country']}',
                                    if (_valhallaStatus['message'] != null) '${_valhallaStatus['message']}',
                                    if (_valhallaStatus['error'] != null) 'Error: ${_valhallaStatus['error']}',
                                  ].join(' — '),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                              if (_valhallaStatus['startedAt'] != null || _valhallaStatus['updatedAt'] != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if (_valhallaStatus['startedAt'] != null)
                                      'Started: ${_formatDateTimeShort(_valhallaStatus['startedAt'].toString())}',
                                    if (_valhallaStatus['updatedAt'] != null)
                                      'Updated: ${_formatDateTimeShort(_valhallaStatus['updatedAt'].toString())}',
                                    if (_valhallaStatus['queuedCount'] != null) 'Queued: ${_valhallaStatus['queuedCount']}',
                                  ].join(' • '),
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11, color: Colors.white60),
                                ),
                              ],
                              if (_valhallaStatus['state'] == 'FAILED' && _valhallaStatus['error'] == null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  _valhallaLogs.trim().isNotEmpty
                                      ? (_valhallaStatus['exitCode'] != null
                                          ? 'Build failed (exit code ${_valhallaStatus['exitCode']}). Check the log below for details.'
                                          : 'Build failed. Check the log below for details.')
                                      : (_valhallaStatus['exitCode'] != null
                                          ? 'Build failed (exit code ${_valhallaStatus['exitCode']}). Check valhalla_rebuild.log or click "Clear status" to dismiss.'
                                          : 'Build failed. Check valhalla_rebuild.log or click "Clear status" to dismiss.'),
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.redAccent),
                                ),
                              ],
                              if ((_valhallaStatus['state'] == null || _valhallaStatus['state'] == 'IDLE') &&
                                  _valhallaQueue.isEmpty &&
                                  _valhallaLogs.trim().isEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'No active Valhalla build. Click "Valhalla" on any downloaded country to start.',
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white60),
                                ),
                              ],
                              if (_valhallaStatus['state'] == 'RUNNING' ||
                                  _valhallaStatus['state'] == 'IN_PROGRESS' ||
                                  (_valhallaLogs.toLowerCase().contains('valhalla_build_tiles') &&
                                      _valhallaStatus['state'] != 'COMPLETED') ||
                                  _valhallaLogs.toLowerCase().contains('couldn\'t find usable tiles')) ...[
                                const SizedBox(height: 8),
                                Builder(builder: (_) {
                                  final logLower = _valhallaLogs.toLowerCase();
                                  final isCrashLoop = logLower.contains('couldn\'t find usable tiles') || logLower.contains('critical:');
                                  double pct = 0.08;
                                  String stage = 'Downloading / preparing PBF';
                                  if (isCrashLoop) {
                                    pct = 0.0;
                                    stage = 'Tile loading failed (crash loop — click Stop & rebuild volume)';
                                  } else if (logLower.contains('hierarchybuilder') || logLower.contains('creating shortcuts')) {
                                    pct = 0.92;
                                    stage = 'Building hierarchy & shortcuts';
                                  } else if (logLower.contains('enhancing local graph')) {
                                    pct = 0.80;
                                    stage = 'Enhancing graph';
                                  } else if (logLower.contains('building ') && logLower.contains(' tiles')) {
                                    pct = 0.65;
                                    stage = 'Building routing tiles';
                                  } else if (logLower.contains('parsing nodes')) {
                                    pct = 0.50;
                                    stage = 'Parsing OSM nodes';
                                  } else if (logLower.contains('parsing relations') || logLower.contains('turn restrictions')) {
                                    pct = 0.35;
                                    stage = 'Parsing relations';
                                  } else if (logLower.contains('parsing ways')) {
                                    pct = 0.20;
                                    stage = 'Parsing OSM ways';
                                  }
                                  final tsRaw = (_valhallaStatus['startedAt'] ?? _valhallaStatus['updatedAt'])?.toString();
                                  final startedDt = tsRaw != null ? DateTime.tryParse(tsRaw) : null;
                                  final elapsedMin = startedDt != null
                                      ? DateTime.now().toUtc().difference(startedDt.toUtc()).inMinutes.clamp(0, 999)
                                      : null;
                                  final etaMin = (elapsedMin != null && pct > 0.1 && elapsedMin > 0)
                                      ? ((elapsedMin / pct) - elapsedMin).round().clamp(1, 999)
                                      : null;
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      LinearProgressIndicator(value: pct, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                                      const SizedBox(height: 4),
                                      Text(
                                        [
                                          isCrashLoop ? 'Stage: $stage' : 'Stage: $stage (~${(pct * 100).round()}%)',
                                          if (elapsedMin != null)
                                            elapsedMin >= 60
                                                ? 'Elapsed: ${elapsedMin ~/ 60}h ${elapsedMin % 60}m${elapsedMin >= 180 ? " (may be stuck)" : ""}'
                                                : 'Elapsed: ${elapsedMin}m',
                                          if (!isCrashLoop && etaMin != null) 'ETA: ~${etaMin}m',
                                        ].join(' • '),
                                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                          fontSize: 11,
                                          color: isCrashLoop ? Colors.redAccent : Colors.lightBlueAccent,
                                        ),
                                      ),
                                    ],
                                  );
                                }),
                              ],
                              if (_valhallaLogs.trim().isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Container(
                                  width: double.infinity,
                                  constraints: const BoxConstraints(maxHeight: 160),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: SingleChildScrollView(
                                    reverse: true,
                                    child: SelectableText.rich(
                                      TextSpan(
                                        style: const TextStyle(fontFamily: 'monospace', fontSize: 10.5, height: 1.45),
                                        children: _valhallaLogs.split('\n').map((clean) {
                                          final color = clean.contains('[ERROR]') || clean.contains('FAILED') || clean.contains('CRITICAL')
                                              ? Colors.redAccent
                                              : clean.contains('[WARN]') || clean.contains('WARNING:')
                                                  ? Colors.amberAccent
                                                  : clean.contains('[INFO]') || clean.startsWith('INFO:')
                                                      ? Colors.greenAccent
                                                      : Colors.white70;
                                          return TextSpan(text: '$clean\n', style: TextStyle(color: color));
                                        }).toList(),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              if (_valhallaQueue.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Text('Queued (${_valhallaQueue.length}):', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    const Spacer(),
                                    TextButton.icon(
                                      icon: const Icon(Icons.delete_sweep, size: 16),
                                      label: Text(tr('pbf.clear_all'), style: const TextStyle(fontSize: 12)),
                                      onPressed: () async {
                                        final countries = _valhallaQueue
                                            .map((q) => q['country']?.toString() ?? '')
                                            .where((c) => c.isNotEmpty)
                                            .toSet();
                                        for (final c in countries) {
                                          try {
                                            await http.delete(
                                              Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-queue?country=${Uri.encodeQueryComponent(c)}'),
                                              headers: AuthState.authHeaders(),
                                            );
                                          } catch (_) {}
                                        }
                                        if (!mounted) return;
                                        setState(() => _statusMessage = 'Cleared Valhalla build queue.');
                                        await _loadValhallaStatusAndQueue();
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Builder(
                                  builder: (_) {
                                    final counts = <String, int>{};
                                    for (final q in _valhallaQueue) {
                                      final c = q['country']?.toString() ?? '?';
                                      counts[c] = (counts[c] ?? 0) + 1;
                                    }
                                    return Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final entry in counts.entries)
                                          InputChip(
                                            label: Text(entry.value > 1 ? '${entry.key} (×${entry.value})' : entry.key),
                                            onDeleted: () => _removeFromValhallaQueue(entry.key),
                                            deleteIcon: const Icon(Icons.close, size: 16),
                                          ),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: Text('${tr('pbf.all')} (${_pbfCountries.length})'),
                        selected: _pbfFilter == 'all',
                        onSelected: (_) => setState(() => _pbfFilter = 'all'),
                      ),
                      ChoiceChip(
                        label: Text('${tr('pbf.downloaded')} (${_pbfCountries.where((p) => p.downloaded).length})'),
                        selected: _pbfFilter == 'downloaded',
                        onSelected: (_) => setState(() => _pbfFilter = 'downloaded'),
                      ),
                      ChoiceChip(
                        label: Text('${tr('pbf.needs_update')} (${_pbfCountries.where((p) => _outdatedPbfCountries.contains(p.country) || p.status == 'update_available' || (p.progressMessage?.toLowerCase().contains('update available') ?? false)).length})'),
                        selected: _pbfFilter == 'updates',
                        onSelected: (_) => setState(() => _pbfFilter = 'updates'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1160),
                      child: Card(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                          final isNarrow = constraints.maxWidth < 640;
                          return Column(
                          children: [
                            for (final entry in _pbfCountries.where((p) {
                              if (_pbfFilter == 'downloaded') return p.downloaded;
                              if (_pbfFilter == 'updates') {
                                return _outdatedPbfCountries.contains(p.country) ||
                                    p.status == 'update_available' ||
                                    (p.progressMessage?.toLowerCase().contains('update available') ?? false);
                              }
                              return true;
                            }).toList().asMap().entries) ...[
                              if (entry.key > 0) const Divider(height: 1),
                              Builder(builder: (_) {
                                final p = entry.value;
                                final hasUpdate = _outdatedPbfCountries.contains(p.country) ||
                                    p.status == 'update_available' ||
                                    (p.progressMessage?.toLowerCase().contains('update available') ?? false);
                                final isScanned = p.downloaded && (p.progressMessage?.startsWith('PBF scan complete') ?? false);
                                final titleWidget = Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    Text(p.country, style: const TextStyle(fontWeight: FontWeight.w600)),
                                    if (hasUpdate)
                                      InkWell(
                                        borderRadius: BorderRadius.circular(10),
                                        onTap: () async {
                                          setState(() => _statusMessage = 'Updating PBF for ${p.country}...');
                                          try {
                                            final res = await http.post(
                                              Uri.parse('${widget.apiBaseUrl}/admin/pbf/download?country=${Uri.encodeQueryComponent(p.country)}'),
                                              headers: AuthState.authHeaders(),
                                            );
                                            if (!mounted) return;
                                            if (res.statusCode == 200) {
                                              setState(() {
                                                _outdatedPbfCountries.remove(p.country);
                                                _statusMessage = 'Started PBF update for ${p.country}.';
                                              });
                                              await _loadTasks();
                                            } else {
                                              setState(() => _statusMessage = 'PBF update failed for ${p.country} (HTTP ${res.statusCode}).');
                                            }
                                          } catch (e) {
                                            if (mounted) setState(() => _statusMessage = 'Error updating PBF: $e');
                                          }
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.orange.withValues(alpha: 0.2),
                                            border: Border.all(color: Colors.orange),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: const Text(
                                            'UPDATE AVAILABLE ↻',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.orange,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                                final subtitleWidget = Text(
                                  p.geofabrikUrl == null
                                      ? 'No Geofabrik mapping'
                                      : [
                                          if (p.downloaded && p.fileSizeBytes != null)
                                            p.fileSizeBytes! >= 1024 * 1024 * 1024
                                                ? '${(p.fileSizeBytes! / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB'
                                                : '${(p.fileSizeBytes! / (1024 * 1024)).toStringAsFixed(1)} MB'
                                          else
                                            'Not downloaded',
                                          if (p.downloaded && p.lastModified != null)
                                            'PBF: ${_formatDateTimeShort(p.lastModified!)}',
                                          if (p.downloaded && _valhallaRebuiltDates[p.country] != null)
                                            'Valhalla: ${_formatDateTimeShort(_valhallaRebuiltDates[p.country]!)}',
                                          if (isScanned)
                                            'Scanned & ready'
                                          else if (p.progressMessage != null)
                                            p.progressMessage!.replaceAll(' (ready for local import)', ''),
                                        ].join(' • '),
                                  style: const TextStyle(fontSize: 12),
                                );
                                final actionsWidget = p.geofabrikUrl == null
                                    ? null
                                    : Wrap(
                                        spacing: 4,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          if (_outdatedPbfCountries.contains(p.country))
                                            IconButton(
                                              tooltip: 'Update PBF',
                                              icon: const Icon(Icons.system_update_alt, size: 20, color: Colors.orange),
                                              onPressed: () async {
                                                await http.post(
                                                  Uri.parse('${widget.apiBaseUrl}/admin/pbf/download?country=${Uri.encodeQueryComponent(p.country)}'),
                                                  headers: AuthState.authHeaders(),
                                                );
                                                setState(() => _outdatedPbfCountries.remove(p.country));
                                                await _loadTasks();
                                              },
                                            ),
                                          if (!p.downloaded && (p.status == 'idle' || p.status == 'error'))
                                            IconButton(
                                              tooltip: 'Download PBF',
                                              icon: const Icon(Icons.download, size: 20),
                                              onPressed: () async {
                                                await http.post(Uri.parse('${widget.apiBaseUrl}/admin/pbf/download?country=${Uri.encodeQueryComponent(p.country)}'), headers: AuthState.authHeaders());
                                                await _loadTasks();
                                              },
                                            ),
                                          if (!p.downloaded && p.status == 'paused')
                                            IconButton(
                                              tooltip: 'Resume PBF Download',
                                              icon: const Icon(Icons.play_arrow, size: 20, color: Colors.green),
                                              onPressed: () async {
                                                await http.post(Uri.parse('${widget.apiBaseUrl}/admin/pbf/resume?country=${Uri.encodeQueryComponent(p.country)}'), headers: AuthState.authHeaders());
                                                await _loadTasks();
                                              },
                                            ),
                                          if (p.status == 'downloading' || p.status == 'queued')
                                            IconButton(
                                              tooltip: 'Pause PBF Download',
                                              icon: const Icon(Icons.pause, size: 20, color: Colors.orange),
                                              onPressed: () async {
                                                await http.post(Uri.parse('${widget.apiBaseUrl}/admin/pbf/pause?country=${Uri.encodeQueryComponent(p.country)}'), headers: AuthState.authHeaders());
                                                await _loadTasks();
                                              },
                                            ),
                                          if (isScanned)
                                            const Tooltip(
                                              message: 'PBF scanned & ready for local import',
                                              child: Padding(
                                                padding: EdgeInsets.symmetric(horizontal: 6),
                                                child: Icon(Icons.check_circle, size: 20, color: Colors.green),
                                              ),
                                            ),
                                          if (p.downloaded && (p.status == 'idle' || p.status == 'error') && !isScanned)
                                            IconButton(
                                              tooltip: 'Import from PBF',
                                              icon: const Icon(Icons.publish, size: 20),
                                              onPressed: () async {
                                                await http.post(Uri.parse('${widget.apiBaseUrl}/admin/pbf/import?country=${Uri.encodeQueryComponent(p.country)}'), headers: AuthState.authHeaders());
                                                await _loadTasks();
                                              },
                                            ),
                                          if (p.downloaded && p.geofabrikUrl != null)
                                            Tooltip(
                                              message: _valhallaRebuiltDates[p.country] != null
                                                  ? 'Add / rebuild in Valhalla (last built: ${_formatDateTimeShort(_valhallaRebuiltDates[p.country]!)})'
                                                  : 'Add / rebuild in Valhalla',
                                              child: OutlinedButton.icon(
                                                style: OutlinedButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                  minimumSize: Size.zero,
                                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                  side: BorderSide(
                                                    color: _valhallaRebuiltDates[p.country] != null
                                                        ? Colors.greenAccent.withValues(alpha: 0.6)
                                                        : Colors.lightBlueAccent.withValues(alpha: 0.6),
                                                  ),
                                                ),
                                                icon: Icon(
                                                  Icons.alt_route,
                                                  size: 16,
                                                  color: _valhallaRebuiltDates[p.country] != null
                                                      ? Colors.greenAccent
                                                      : Colors.lightBlueAccent,
                                                ),
                                                label: Text(
                                                  'Valhalla',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: _valhallaRebuiltDates[p.country] != null
                                                        ? Colors.greenAccent
                                                        : Colors.lightBlueAccent,
                                                  ),
                                                ),
                                                onPressed: () async {
                                                  setState(() => _statusMessage = 'Queueing Valhalla rebuild for ${p.country}...');
                                                  try {
                                                    final res = await http.post(
                                                      Uri.parse('${widget.apiBaseUrl}/admin/pbf/valhalla-rebuild?country=${Uri.encodeQueryComponent(p.country)}'),
                                                      headers: AuthState.authHeaders(),
                                                    );
                                                    if (!mounted) return;
                                                    if (res.statusCode == 200) {
                                                      setState(() {
                                                        _statusMessage = 'Queued Valhalla rebuild for ${p.country}.';
                                                      });
                                                      await _loadValhallaStatusAndQueue();
                                                    } else {
                                                      setState(() => _statusMessage = 'Valhalla rebuild request failed (HTTP ${res.statusCode}).');
                                                    }
                                                  } catch (e) {
                                                    if (mounted) setState(() => _statusMessage = 'Error requesting Valhalla rebuild: $e');
                                                  }
                                                },
                                              ),
                                            ),
                                          if (p.downloaded && p.status != 'downloading' && p.status != 'importing' && p.status != 'queued')
                                            IconButton(
                                              tooltip: 'Delete PBF',
                                              icon: const Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
                                              onPressed: () async {
                                                await http.delete(Uri.parse('${widget.apiBaseUrl}/admin/pbf?country=${Uri.encodeQueryComponent(p.country)}'), headers: AuthState.authHeaders());
                                                await _loadTasks();
                                              },
                                            ),
                                          if (p.status == 'downloading' || p.status == 'importing')
                                            const Padding(
                                              padding: EdgeInsets.only(left: 8),
                                              child: SizedBox(
                                                width: 18,
                                                height: 18,
                                                child: CircularProgressIndicator(strokeWidth: 2),
                                              ),
                                            ),
                                        ],
                                      );
                                if (isNarrow) {
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        titleWidget,
                                        const SizedBox(height: 3),
                                        subtitleWidget,
                                        if (actionsWidget != null) ...[
                                          const SizedBox(height: 6),
                                          actionsWidget,
                                        ],
                                      ],
                                    ),
                                  );
                                }
                                return ListTile(
                                  dense: true,
                                  title: titleWidget,
                                  subtitle: subtitleWidget,
                                  trailing: actionsWidget,
                                );
                              }),
                            ],
                          ],
                        );
                        },
                        ),
                      ),
                    ),
                  ),
                ],
                if (_ignoredLog.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Ignored Import Files (${_ignoredLog.length})',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      TextButton(
                        onPressed: () async {
                          await http.delete(
                            Uri.parse('${widget.apiBaseUrl}/admin/import-log'),
                            headers: AuthState.authHeaders(),
                          );
                          await _loadImportLog();
                        },
                        child: const Text('Clear Log'),
                      ),
                    ],
                  ),
                  Card(
                    child: Column(
                      children: [
                        for (final entry in _ignoredLog.take(25))
                          ListTile(
                            dense: true,
                            title: Text(entry.filename, style: const TextStyle(fontSize: 13)),
                            subtitle: Text(entry.reason, style: const TextStyle(fontSize: 12)),
                            trailing: const Icon(Icons.visibility_outlined, size: 18),
                            onTap: () {
                              showDialog(
                                context: context,
                                builder: (_) => AlertDialog(
                                  title: Text(entry.filename),
                                  content: SizedBox(
                                    width: 560,
                                    height: 360,
                                    child: SingleChildScrollView(
                                      child: SelectableText(
                                        entry.preview.isEmpty ? '(empty)' : entry.preview,
                                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                                      ),
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.of(context).pop(),
                                      child: const Text('Close'),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'Runtime Parameters (No Restart Needed)',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 12),
                _numField(_batchSizeCtrl, 'Recalc Batch Size (10 - 1000)'),
                _numField(_workersCtrl, 'Recalc Parallel Workers (1 - 8)'),
                _numField(_bufferDegCtrl, 'Recalc Buffer Degrees (e.g. 0.00035 ≈ 26m E–W @ 48°N)'),
                Builder(builder: (_) {
                  final d = double.tryParse(_bufferDegCtrl.text.trim()) ?? 0.0;
                  final ns = (d * 111320).round();
                  final ew = (d * 74500).round();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8, left: 4),
                    child: Text(
                      '≈ $ns m N–S / $ew m E–W at 48°N (Europe). Tip: 0.00035 ≈ 26 m E–W (CityStrides uses 25 m).',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                }),
                _numField(_dWithinDegCtrl, 'Recalc DWithin Degrees (e.g. 0.0004)'),
                Builder(builder: (_) {
                  final d = double.tryParse(_dWithinDegCtrl.text.trim()) ?? 0.0;
                  final ns = (d * 111320).round();
                  final ew = (d * 74500).round();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8, left: 4),
                    child: Text(
                      '≈ $ns m N–S / $ew m E–W at 48°N (keep ≥ Recalc Buffer Degrees).',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                }),
                _numField(_quadSegsCtrl, 'Recalc Buffer Quad Segs (1 - 8)'),
                _numField(_activityLimitCtrl, 'Default Activity List Limit (20 - 1000)'),
                _numField(_routeMaxKmCtrl, 'Route Max Distance km (5 - 200)'),
                _numField(_routeSegmentLimitCtrl, 'Route Graph Segment Limit (2000 - 50000)'),
                _numField(_completeNMaxKmCtrl, 'Complete-N Mode Safety Cap km (10 - 500)'),
                _numField(_approxBoundaryConcavityCtrl, 'Approx. City Boundary Concavity (0.5 tight - 1.0 convex)'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Streaming ZIP Import'),
                  subtitle: const Text('Unzip and process entries on the fly to save disk/RAM'),
                  value: _batchStreamingImport,
                  onChanged: (v) => setState(() => _batchStreamingImport = v),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _saveConfig,
                  icon: const Icon(Icons.save),
                  label: const Text('Save Runtime Parameters'),
                ),
                const SizedBox(height: 20),
                ValueListenableBuilder<MapColorsConfig>(
                  valueListenable: mapColorsNotifier,
                  builder: (context, colors, _) {
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Map Layer Colors',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                ),
                                TextButton(
                                  onPressed: () => updateMapColors(const MapColorsConfig()),
                                  child: const Text('Reset defaults'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _colorPickerRow(
                              'New Coverage',
                              colors.newCoverage,
                              const [
                                Color(0xFF3B82F6),
                                Color(0xFF0284C7),
                                Color(0xFF6366F1),
                                Color(0xFF06B6D4),
                                Color(0xFF8B5CF6),
                                Color(0xFF2563EB),
                              ],
                              (c) => updateMapColors(colors.copyWith(newCoverage: c)),
                            ),
                            _colorPickerRow(
                              'Repetition',
                              colors.repetition,
                              const [
                                Color(0xFFEF4444),
                                Color(0xFFF97316),
                                Color(0xFFEC4899),
                                Color(0xFF94A3B8),
                                Color(0xFFDC2626),
                                Color(0xFFE11D48),
                              ],
                              (c) => updateMapColors(colors.copyWith(repetition: c)),
                            ),
                            _colorPickerRow(
                              'Walked Roads',
                              colors.walked,
                              const [
                                Color(0xFF10B981),
                                Color(0xFF22C55E),
                                Color(0xFF14B8A6),
                                Color(0xFFA855F7),
                                Color(0xFF0EA5E9),
                                Color(0xFF84CC16),
                              ],
                              (c) => updateMapColors(colors.copyWith(walked: c)),
                            ),
                            _colorPickerRow(
                              'Activity Track',
                              colors.activityTrack,
                              const [
                                Color(0xFFEF4444),
                                Color(0xFFDC2626),
                                Color(0xFFF97316),
                                Color(0xFF3B82F6),
                                Color(0xFF10B981),
                                Color(0xFFA855F7),
                              ],
                              (c) => updateMapColors(colors.copyWith(activityTrack: c)),
                            ),
                            _colorPickerRow(
                              'Selected Street',
                              colors.selectedStreet,
                              const [
                                Color(0xFFFACC15),
                                Color(0xFFF59E0B),
                                Color(0xFFFB7185),
                                Color(0xFF2DD4BF),
                                Color(0xFFE879F9),
                                Color(0xFFFFFFFF),
                              ],
                              (c) => updateMapColors(colors.copyWith(selectedStreet: c)),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    'App Version: $appVersion  •  Build: $appBuildTime',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            AdminReleasesTab(
              apiBaseUrl: widget.apiBaseUrl,
              apkAvailable: _apkAvailable,
              apkBuilding: _apkBuilding,
              apkBuiltAt: _apkBuiltAt,
              remoteAppVersion: _remoteAppVersion,
              apkBuildError: _apkBuildError,
              onBuildApk: _triggerApkBuild,
              onCheckUpdates: _loadAppVersion,
            ),
            BatchUploadPage(apiBaseUrl: widget.apiBaseUrl, embedded: true),
            AdminSegmentsTab(apiBaseUrl: widget.apiBaseUrl),
            if (isAdmin) AdminUsersTab(apiBaseUrl: widget.apiBaseUrl),
          ],
        ),
                ),
              ),
      ),
    );
  }

  Future<void> _openLogsDialog() async {
    String selectedLevel = 'ALL';
    List<String> logLines = const [];
    bool loading = true;
    bool startedLoad = false;

    Future<void> fetch(String level, BuildContext ctx, StateSetter setDlg) async {
      if (!ctx.mounted) return;
      setDlg(() => loading = true);
      try {
        final uri = Uri.parse('${widget.apiBaseUrl}/admin/logs').replace(
          queryParameters: {'lines': '200', 'level': level},
        );
        final res = await http.get(uri, headers: AuthState.authHeaders());
        if (!ctx.mounted) return;
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final lines = (data['lines'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
          setDlg(() {
            logLines = lines;
            loading = false;
          });
          return;
        }
      } catch (_) {}
      if (ctx.mounted) {
        setDlg(() => loading = false);
      }
    }

    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          if (!startedLoad) {
            startedLoad = true;
            Future.microtask(() {
              if (ctx.mounted) fetch(selectedLevel, ctx, setDlg);
            });
          }
          return AlertDialog(
            title: Row(
              children: [
                const Expanded(child: Text('Server Logs')),
                DropdownButton<String>(
                  value: selectedLevel,
                  isDense: true,
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('ALL')),
                    DropdownMenuItem(value: 'INFO', child: Text('INFO')),
                    DropdownMenuItem(value: 'WARN', child: Text('WARN')),
                    DropdownMenuItem(value: 'ERROR', child: Text('ERROR')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      selectedLevel = v;
                      fetch(v, ctx, setDlg);
                    }
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: () => fetch(selectedLevel, ctx, setDlg),
                ),
              ],
            ),
            content: SizedBox(
              width: 780,
              height: 440,
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : logLines.isEmpty
                      ? const Center(child: Text('No log entries found.'))
                      : SingleChildScrollView(
                          child: SelectableText.rich(
                            TextSpan(
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                              children: logLines.map((line) {
                                final upper = line.toUpperCase();
                                final color = upper.contains(' ERROR ') || upper.startsWith('ERROR')
                                    ? Colors.redAccent
                                    : upper.contains(' WARN ') || upper.startsWith('WARN')
                                        ? Colors.amber
                                        : upper.contains(' INFO ') || upper.startsWith('INFO')
                                            ? Colors.lightBlueAccent
                                            : upper.contains(' DEBUG ') || upper.startsWith('DEBUG')
                                                ? Colors.grey
                                                : null;
                                return TextSpan(
                                  text: '$line\n',
                                  style: color != null ? TextStyle(color: color) : null,
                                );
                              }).toList(),
                            ),
                          ),
                        ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmDeleteAllActivities() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete All Activities?'),
        content: const Text(
          'This will permanently delete ALL imported activities and reset street coverage to 0%. This action cannot be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete All'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _statusMessage = 'Deleting all activities... Please wait.');
    try {
      final res = await http.delete(
        Uri.parse('${widget.apiBaseUrl}/activities/all'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() => _statusMessage = 'Deleted ${data['deleted'] ?? 0} activity(ies) and reset street coverage.');
      } else {
        setState(() => _statusMessage = 'Failed to delete all activities (HTTP ${res.statusCode}).');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Error deleting all activities: $e');
      }
    }
  }

  Future<void> _openDuplicateActivitiesDialog() async {
    var pairs = <Map<String, dynamic>>[];
    bool loading = true;
    bool startedLoad = false;
    bool resolving = false;
    String? status = 'Searching for duplicate activity pairs... Please wait.';
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (!startedLoad) {
            startedLoad = true;
            http.get(Uri.parse('${widget.apiBaseUrl}/admin/activities/duplicates'), headers: AuthState.authHeaders()).then((res) {
              if (!ctx.mounted) return;
              if (res.statusCode == 200) {
                setDialogState(() {
                  pairs = (jsonDecode(res.body) as List<dynamic>).cast<Map<String, dynamic>>();
                  loading = false;
                  status = null;
                });
              } else {
                setDialogState(() {
                  loading = false;
                  status = 'Failed to load duplicates (HTTP ${res.statusCode}).';
                });
              }
            }).catchError((e) {
              if (!ctx.mounted) return;
              setDialogState(() {
                loading = false;
                status = 'Error loading duplicates: $e';
              });
            });
          }
            Future<void> resolvePair(int keepId, int deleteId) async {
              if (resolving) return;
              setDialogState(() {
                resolving = true;
                status = 'Deleting #$deleteId... Please wait.';
              });
              try {
                final resolveRes = await http.post(
                  Uri.parse('${widget.apiBaseUrl}/admin/activities/duplicates/resolve'),
                  headers: AuthState.authHeaders({'Content-Type': 'application/json'}),
                  body: jsonEncode({'keepId': keepId, 'deleteId': deleteId}),
                );
                if (!ctx.mounted) return;
                if (resolveRes.statusCode == 200) {
                  setDialogState(() {
                    pairs = pairs
                        .where((p) => p['id1'] != deleteId && p['id2'] != deleteId)
                        .toList();
                    status = 'Kept #$keepId and deleted #$deleteId.';
                  });
                } else {
                  setDialogState(() => status = 'Failed (${resolveRes.statusCode}) resolving pair.');
                }
              } catch (e) {
                if (ctx.mounted) setDialogState(() => status = 'Error: $e');
              } finally {
                if (ctx.mounted) setDialogState(() => resolving = false);
              }
            }

            Future<void> bulkDelete(String mode) async {
              if (resolving || pairs.isEmpty) return;
              final toDelete = <int>{};
              for (final p in pairs) {
                final id1 = (p['id1'] as num).toInt();
                final id2 = (p['id2'] as num).toInt();
                final oldId = id1 < id2 ? id1 : id2;
                final newId = id1 < id2 ? id2 : id1;
                if (mode == 'old') {
                  toDelete.add(oldId);
                } else if (mode == 'new') {
                  toDelete.add(newId);
                } else {
                  toDelete.add(oldId);
                  toDelete.add(newId);
                }
              }
              setDialogState(() {
                resolving = true;
                status = 'Deleting ${toDelete.length} activity(ies) ($mode)... Please wait.';
              });
              try {
                final delRes = await http.delete(
                  Uri.parse('${widget.apiBaseUrl}/activities'),
                  headers: AuthState.authHeaders({'Content-Type': 'application/json'}),
                  body: jsonEncode({'ids': toDelete.toList()}),
                );
                if (!ctx.mounted) return;
                if (delRes.statusCode == 200) {
                  final data = jsonDecode(delRes.body) as Map<String, dynamic>;
                  final deleted = data['deleted'] ?? toDelete.length;
                  setDialogState(() {
                    pairs = pairs
                        .where((p) => !toDelete.contains((p['id1'] as num).toInt()) && !toDelete.contains((p['id2'] as num).toInt()))
                        .toList();
                    status = 'Deleted $deleted activity(ies) ($mode).';
                  });
                } else {
                  setDialogState(() => status = 'Bulk delete failed (${delRes.statusCode}).');
                }
              } catch (e) {
                if (ctx.mounted) setDialogState(() => status = 'Error: $e');
              } finally {
                if (ctx.mounted) setDialogState(() => resolving = false);
              }
            }

            return AlertDialog(
              title: Text('Duplicate Activity Candidates (${pairs.length})'),
              content: SizedBox(
                width: 720,
                height: 420,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (loading || resolving)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: LinearProgressIndicator(),
                      ),
                    if (status != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(status!, style: const TextStyle(fontSize: 12, color: Colors.amber)),
                      ),
                    Expanded(
                      child: loading
                          ? const Center(child: Text('Searching for duplicate activities...'))
                          : pairs.isEmpty
                              ? const Center(child: Text('No duplicate activity pairs found.'))
                              : ListView.separated(
                              itemCount: pairs.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final p = pairs[i];
                                final id1 = (p['id1'] as num).toInt();
                                final id2 = (p['id2'] as num).toInt();
                                final d1 = (p['distanceKm1'] as num?)?.toStringAsFixed(2) ?? '?';
                                final d2 = (p['distanceKm2'] as num?)?.toStringAsFixed(2) ?? '?';
                                return ListTile(
                                  dense: true,
                                  title: Text('#$id1 ${p['name1'] ?? ''} ($d1 km)  ↔  #$id2 ${p['name2'] ?? ''} ($d2 km)', style: const TextStyle(fontSize: 12)),
                                  subtitle: Text('${p['startedAt1'] ?? ''}  /  ${p['startedAt2'] ?? ''}', style: const TextStyle(fontSize: 11)),
                                  trailing: Wrap(
                                    spacing: 4,
                                    children: [
                                      TextButton(
                                        onPressed: resolving ? null : () => resolvePair(id1, id2),
                                        child: Text('Keep #$id1', style: const TextStyle(fontSize: 11)),
                                      ),
                                      TextButton(
                                        onPressed: resolving ? null : () => resolvePair(id2, id1),
                                        child: Text('Keep #$id2', style: const TextStyle(fontSize: 11)),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (pairs.isNotEmpty) ...[
                  TextButton(
                    onPressed: resolving ? null : () => bulkDelete('old'),
                    child: const Text('Delete All Old'),
                  ),
                  TextButton(
                    onPressed: resolving ? null : () => bulkDelete('new'),
                    child: const Text('Delete All New'),
                  ),
                  TextButton(
                    onPressed: resolving ? null : () => bulkDelete('all'),
                    style: TextButton.styleFrom(foregroundColor: Colors.red),
                    child: const Text('Delete All'),
                  ),
                ],
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            );
          },
        ),
      );
  }

  Future<void> _openCityAnomaliesDialog() async {
    try {
      final res = await http.get(Uri.parse('${widget.apiBaseUrl}/admin/cities/anomalies'), headers: AuthState.authHeaders());
      if (!mounted || res.statusCode != 200) return;
      final rows = (jsonDecode(res.body) as List<dynamic>).cast<Map<String, dynamic>>();
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('City Boundary Anomalies (${rows.length})'),
          content: SizedBox(
            width: 560,
            height: 360,
            child: rows.isEmpty
                ? const Center(child: Text('No anomalous city boundaries detected.'))
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final r = rows[i];
                      final cityId = (r['cityId'] as num?)?.toInt();
                      final cityName = r['cityName']?.toString() ?? 'Unknown';
                      final country = r['country']?.toString();
                      final totalStreets = (r['totalStreets'] as num?)?.toInt() ?? 0;
                      final coveredStreets = (r['coveredStreets'] as num?)?.toInt() ?? 0;
                      final totalKm = (r['totalKm'] as num?)?.toDouble() ?? 0.0;
                      final ratio = totalStreets > 0 ? coveredStreets / totalStreets : 0.0;
                      void openCity() {
                        if (cityId == null) return;
                        Navigator.pop(ctx);
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => CityMapPage(
                              city: CityCoverage(
                                cityId: cityId,
                                cityName: cityName,
                                country: (country != null && country.isNotEmpty) ? country : null,
                                totalStreets: totalStreets,
                                coveredStreets: coveredStreets,
                                totalLengthM: totalKm * 1000.0,
                                coveredLengthM: ((r['coveredKm'] as num?)?.toDouble() ?? 0.0) * 1000.0,
                                coveredRatio: ratio,
                              ),
                              apiBaseUrl: widget.apiBaseUrl,
                            ),
                          ),
                        );
                      }

                      return ListTile(
                        dense: true,
                        onTap: cityId == null ? null : openCity,
                        title: Text('$cityName, ${country ?? ''} (${r['totalKm']} km)'),
                        subtitle: Text('${r['reason']} • $coveredStreets/$totalStreets streets'),
                        trailing: cityId == null
                            ? null
                            : IconButton(
                                tooltip: 'Open city map',
                                icon: const Icon(Icons.open_in_new, size: 18),
                                onPressed: openCity,
                              ),
                      );
                    },
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      );
    } catch (_) {}
  }

  Future<void> _openStatsOverviewDialog() async {
    try {
      final res = await http.get(Uri.parse('${widget.apiBaseUrl}/admin/stats/overview'), headers: AuthState.authHeaders());
      if (!mounted || res.statusCode != 200) return;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final byYear = (data['byYear'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      final byCountry = (data['byCountry'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Year-in-Review, Streaks & Countries'),
          content: SizedBox(
            width: 600,
            height: 420,
            child: ListView(
              children: [
                Text(
                  'Active days: ${data['activeDays']}  •  Current streak: ${data['currentStreakDays']}d  •  Longest streak: ${data['longestStreakDays']}d',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 12),
                const Text('By Year', style: TextStyle(fontWeight: FontWeight.bold)),
                for (final y in byYear)
                  ListTile(
                    dense: true,
                    title: Text('${y['year']}'),
                    trailing: Text('${y['activities']} act • ${y['distanceKm']} km'),
                  ),
                const Divider(),
                const Text('By Country', style: TextStyle(fontWeight: FontWeight.bold)),
                for (final c in byCountry.take(20))
                  ListTile(
                    dense: true,
                    title: Text('${c['country']} (${c['cities']} cities)'),
                    trailing: Text('${c['coveredStreets']}/${c['totalStreets']} st • ${c['coveredKm']} km'),
                  ),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      );
    } catch (_) {}
  }

  Widget _colorPickerRow(
    String label,
    Color selected,
    List<Color> options,
    ValueChanged<Color> onPick,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ),
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final c in options)
                  GestureDetector(
                    onTap: () => onPick(c),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected.toARGB32() == c.toARGB32()
                              ? Theme.of(context).colorScheme.onSurface
                              : Colors.black26,
                          width: selected.toARGB32() == c.toARGB32() ? 3 : 1,
                        ),
                      ),
                      child: selected.toARGB32() == c.toARGB32()
                          ? const Icon(Icons.check, size: 15, color: Colors.black87)
                          : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _numField(TextEditingController ctrl, String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: ctrl,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        keyboardType: TextInputType.number,
      ),
    );
  }
}
