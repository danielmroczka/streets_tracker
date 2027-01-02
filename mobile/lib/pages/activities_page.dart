import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import '../activity_map_page.dart';
import '../app_config.dart';
import '../l10n/app_strings.dart';
import '../services/auth_service.dart';
import '../models/activity_summary.dart';
import '../theme_prefs_stub.dart' if (dart.library.js_interop) '../theme_prefs_web.dart';
import '../web_drop_stub.dart' if (dart.library.js_interop) '../web_drop_web.dart';
import '../widgets/empty_state.dart';
class ActivitiesPage extends StatefulWidget {
  final int? initialActivityId;
  const ActivitiesPage({super.key, this.initialActivityId});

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
  bool _batchScheduled = false;
  final Set<int> _pendingBatchIds = {};
  int _pageSize = (int.tryParse(loadPref('activity_list_default_limit') ?? '') ?? 50).clamp(20, 1000);

  void _ensureTrackLoaded(int activityId) {
    if (_trackCache.containsKey(activityId) || _loadingTracks.contains(activityId)) return;
    _pendingBatchIds.add(activityId);
    if (_batchScheduled) return;
    _batchScheduled = true;
    Future.microtask(() async {
      _batchScheduled = false;
      final ids = _pendingBatchIds.take(100).toList();
      _pendingBatchIds.removeAll(ids);
      if (ids.isEmpty || !mounted) return;
      _loadingTracks.addAll(ids);
      try {
        final uri = Uri.parse('$apiBaseUrl/activities/tracks/batch').replace(
          queryParameters: {'ids': ids.join(','), 'tolerance': '0.0002'},
        );
        final res = await http.get(uri, headers: AuthState.authHeaders());
        if (res.statusCode == 200 && mounted) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          setState(() {
            for (final entry in data.entries) {
              final id = int.tryParse(entry.key);
              if (id == null) continue;
              final list = entry.value as List<dynamic>;
              _trackCache[id] = list
                  .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                  .toList();
            }
          });
        }
      } catch (_) {
      } finally {
        _loadingTracks.removeAll(ids);
      }
    });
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
    _syncPageSizeFromConfig();
    if (widget.initialActivityId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final id = widget.initialActivityId!;
        final match = _activities.where((a) => a.id == id).firstOrNull;
        final target = match ??
            ActivitySummary(
              id: id,
              name: 'Activity #$id',
              activityType: 'walking',
              startedAt: null,
              distanceM: null,
              importedAt: DateTime.now(),
            );
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ActivityMapPage(
              activity: target,
              apiBaseUrl: apiBaseUrl,
            ),
          ),
        );
      });
    }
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

  Future<void> _syncPageSizeFromConfig() async {
    if (AuthState.currentUser.value?.isAdmin != true) return;
    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/admin/config'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200 && mounted) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final limit = (json['activityListDefaultLimit'] as num?)?.toInt();
        if (limit != null && limit >= 20 && limit <= 1000 && limit != _pageSize) {
          savePref('activity_list_default_limit', '$limit');
          setState(() => _pageSize = limit);
        }
      }
    } catch (_) {}
  }

  Future<void> _loadActivities() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final qp = <String, String>{'limit': '$_pageSize'};
      if (_filterFrom != null) qp['from'] = _fmtDate(_filterFrom!);
      if (_filterTo != null) qp['to'] = _fmtDate(_filterTo!);
      final uri = Uri.parse('$apiBaseUrl/activities').replace(queryParameters: qp);
      final responses = await Future.wait([
        http.get(uri, headers: AuthState.authHeaders()),
        http.get(Uri.parse('$apiBaseUrl/activities/count'), headers: AuthState.authHeaders()),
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
      final qp = <String, String>{'limit': '$_pageSize', 'offset': _activities.length.toString()};
      if (_filterFrom != null) qp['from'] = _fmtDate(_filterFrom!);
      if (_filterTo != null) qp['to'] = _fmtDate(_filterTo!);
      final uri = Uri.parse('$apiBaseUrl/activities').replace(queryParameters: qp);
      final res = await http.get(uri, headers: AuthState.authHeaders());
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
    final now = DateTime.now();
    DateTime start = _filterFrom ?? DateTime(now.year, now.month, 1);
    DateTime end = _filterTo ?? now;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Select date range'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('Last 7 days', style: TextStyle(fontSize: 12)),
                    onPressed: () => setDialogState(() {
                      end = now;
                      start = now.subtract(const Duration(days: 6));
                    }),
                  ),
                  ActionChip(
                    label: const Text('Last 30 days', style: TextStyle(fontSize: 12)),
                    onPressed: () => setDialogState(() {
                      end = now;
                      start = now.subtract(const Duration(days: 29));
                    }),
                  ),
                  ActionChip(
                    label: const Text('This month', style: TextStyle(fontSize: 12)),
                    onPressed: () => setDialogState(() {
                      start = DateTime(now.year, now.month, 1);
                      end = now;
                    }),
                  ),
                  ActionChip(
                    label: const Text('This year', style: TextStyle(fontSize: 12)),
                    onPressed: () => setDialogState(() {
                      start = DateTime(now.year, 1, 1);
                      end = now;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 15),
                      label: Text(_fmtDate(start)),
                      onPressed: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate: start,
                          firstDate: DateTime(2005),
                          lastDate: now.add(const Duration(days: 1)),
                        );
                        if (d != null) {
                          setDialogState(() {
                            start = d;
                            if (end.isBefore(start)) end = start;
                          });
                        }
                      },
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('→'),
                  ),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 15),
                      label: Text(_fmtDate(end)),
                      onPressed: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate: end.isBefore(start) ? start : end,
                          firstDate: start,
                          lastDate: now.add(const Duration(days: 1)),
                        );
                        if (d != null) setDialogState(() => end = d);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _filterFrom = start;
      _filterTo = end;
      _filterLabel = '${_fmtDate(start)} → ${_fmtDate(end)}';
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
      request.headers.addAll(AuthState.authHeaders());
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
        headers: AuthState.authHeaders({'Content-Type': 'application/json'}),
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
          SystemNavigator.routeInformationUpdated(
            uri: Uri(path: '/activities/${act.id}'),
          );
          Navigator.of(context)
              .push(
                MaterialPageRoute(
                  builder: (_) => ActivityMapPage(
                    activity: act,
                    apiBaseUrl: apiBaseUrl,
                  ),
                ),
              )
              .then((_) {
            SystemNavigator.routeInformationUpdated(
              uri: Uri(path: '/activities'),
            );
          });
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
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    km,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text('km', softWrap: false, style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10)),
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
        title: Text('${tr('activities.title')} (${_totalCount ?? _activities.length})'),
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
            tooltip: 'Upload activity files (.gpx, .tcx, .fit, .gz, .zip)',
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
                          if (kIsWeb && MediaQuery.sizeOf(context).width >= 840)
                            Text(
                              'Tip: drop .gpx, .tcx, .fit, .gz, or .zip anywhere to upload',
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
                            title: tr('activities.empty_title'),
                            subtitle: tr('activities.empty_subtitle'),
                            actionLabel: tr('action.upload'),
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
                                      WidgetsBinding.instance.addPostFrameCallback((_) {
                                        if (mounted) _loadMoreActivities();
                                      });
                                      return const Padding(
                                        padding: EdgeInsets.all(16),
                                        child: Center(child: CircularProgressIndicator()),
                                      );
                                    }
                                    if (index >= _activities.length - 4) {
                                      WidgetsBinding.instance.addPostFrameCallback((_) {
                                        if (mounted) _loadMoreActivities();
                                      });
                                    }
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
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      if (mounted) _loadMoreActivities();
                                    });
                                    return const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Center(child: CircularProgressIndicator()),
                                    );
                                  }
                                  if (rowIdx >= rowCount - 2) {
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      if (mounted) _loadMoreActivities();
                                    });
                                  }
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
                            'Drop .gpx, .tcx, .fit, .gz, or .zip files to upload',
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

