import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'activity_map_page.dart';
import 'models/activity_summary.dart';
import 'models/map_colors.dart';
import 'services/auth_service.dart';

class _LifeMapTrack {
  final int id;
  final String? name;
  final String? activityType;
  final DateTime? startedAt;
  final double? distanceM;
  final List<LatLng> points;

  const _LifeMapTrack({
    required this.id,
    this.name,
    this.activityType,
    this.startedAt,
    this.distanceM,
    required this.points,
  });

  factory _LifeMapTrack.fromJson(Map<String, dynamic> json) {
    final pts = (json['points'] as List<dynamic>? ?? [])
        .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
        .toList();
    return _LifeMapTrack(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String?,
      activityType: json['activityType'] as String?,
      startedAt: json['startedAt'] != null ? DateTime.tryParse(json['startedAt'].toString()) : null,
      distanceM: (json['distanceM'] as num?)?.toDouble(),
      points: pts,
    );
  }
}

class LifeMapPage extends StatefulWidget {
  const LifeMapPage({super.key, required this.apiBaseUrl});

  final String apiBaseUrl;

  @override
  State<LifeMapPage> createState() => _LifeMapPageState();
}

class _LifeMapPageState extends State<LifeMapPage> {
  final MapController _mapController = MapController();
  bool _loading = true;
  int _totalCount = 0;
  int _loadGen = 0;
  String? _error;
  List<_LifeMapTrack> _tracks = [];
  List<_LifeMapTrack> _matchingTracks = [];
  _LifeMapTrack? _selectedTrack;
  Set<int> _anomalyIds = {};
  bool _hideAnomalies = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _totalCount = 0;
      _error = null;
      _tracks = [];
      _matchingTracks = [];
      _selectedTrack = null;
      _anomalyIds = {};
      _hideAnomalies = false;
    });

    try {
      http.get(Uri.parse('${widget.apiBaseUrl}/activities/count'), headers: AuthState.authHeaders()).then((res) {
        if (!mounted || gen != _loadGen || res.statusCode != 200) return;
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() => _totalCount = (data['count'] as num?)?.toInt() ?? 0);
      }).catchError((_) {});

      const chunkSize = 150;
      int offset = 0;
      bool movedCamera = false;
      final loaded = <_LifeMapTrack>[];

      while (mounted && gen == _loadGen) {
        final uri = Uri.parse('${widget.apiBaseUrl}/activities/lifemap/chunks').replace(
          queryParameters: {'limit': '$chunkSize', 'offset': '$offset'},
        );
        final res = await http.get(uri, headers: AuthState.authHeaders());
        if (!mounted || gen != _loadGen) return;
        if (res.statusCode != 200) {
          setState(() {
            _error = 'Failed to load LifeMap (${res.statusCode})';
            _loading = false;
          });
          return;
        }

        final raw = jsonDecode(res.body) as List<dynamic>;
        if (raw.isEmpty) break;

        final chunk = raw
            .map((e) => _LifeMapTrack.fromJson(e as Map<String, dynamic>))
            .where((t) => t.points.isNotEmpty)
            .toList();

        if (chunk.isNotEmpty) {
          loaded.addAll(chunk);
          setState(() {
            _tracks = List<_LifeMapTrack>.of(loaded);
          });
          if (!movedCamera) {
            movedCamera = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _mapController.move(chunk.first.points.first, 11);
            });
          }
        }

        offset += raw.length;
        if (raw.length < chunkSize) break;
      }

      if (mounted && gen == _loadGen) {
        setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _error = 'Failed to load LifeMap: $e';
          _loading = false;
        });
      }
    }
  }

  void _onMapTap(LatLng tapPoint) {
    if (_tracks.isEmpty) return;
    const dist = Distance();
    const thresholdM = 80.0;
    final hits = <_LifeMapTrack>[];

    for (final track in _tracks) {
      for (final pt in track.points) {
        if (dist.as(LengthUnit.Meter, tapPoint, pt) <= thresholdM) {
          hits.add(track);
          break;
        }
      }
    }

    setState(() {
      _matchingTracks = hits;
      _selectedTrack = hits.isNotEmpty ? hits.first : null;
    });
  }

  void _openActivity(_LifeMapTrack t) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActivityMapPage(
          apiBaseUrl: widget.apiBaseUrl,
          activity: ActivitySummary(
            id: t.id,
            name: t.name,
            activityType: t.activityType,
            startedAt: t.startedAt,
            distanceM: t.distanceM,
            importedAt: t.startedAt ?? DateTime.now(),
          ),
        ),
      ),
    );
  }

  void _openAnomaliesDetector() {
    const dist = Distance();
    const thresholdKm = 20.0;
    final found = <({_LifeMapTrack track, double maxJumpKm})>[];
    for (final t in _tracks) {
      var maxJump = 0.0;
      for (var i = 1; i < t.points.length; i++) {
        final km = dist.as(LengthUnit.Kilometer, t.points[i - 1], t.points[i]);
        if (km > maxJump) maxJump = km;
      }
      if (maxJump >= thresholdKm) {
        found.add((track: t, maxJumpKm: maxJump));
      }
    }
    found.sort((a, b) => b.maxJumpKm.compareTo(a.maxJumpKm));
    setState(() {
      _anomalyIds = found.map((e) => e.track.id).toSet();
    });

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.6,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Colors.orange),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'GPS Anomalies (${found.length} ≥ ${thresholdKm.toInt()} km jump)',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (found.isNotEmpty)
                        FilterChip(
                          label: const Text('Hide on map', style: TextStyle(fontSize: 12)),
                          selected: _hideAnomalies,
                          onSelected: (v) {
                            setState(() => _hideAnomalies = v);
                            setSheetState(() {});
                          },
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (found.isEmpty)
                    const Expanded(
                      child: Center(
                        child: Text('No GPS jumps ≥ 20 km detected in loaded tracks.'),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView.separated(
                        itemCount: found.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, index) {
                          final item = found[index];
                          final t = item.track;
                          final dateStr = t.startedAt?.toLocal().toString().substring(0, 10) ?? '—';
                          final distStr = t.distanceM != null ? '${(t.distanceM! / 1000).toStringAsFixed(1)} km' : '—';
                          return ListTile(
                            dense: true,
                            title: Text(
                              '${t.name ?? 'Activity #${t.id}'} (#${t.id})',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              '$dateStr  •  Distance: $distStr  •  Max jump: ${item.maxJumpKm.toStringAsFixed(1)} km',
                              style: const TextStyle(fontSize: 11, color: Colors.redAccent),
                            ),
                            onTap: () {
                              Navigator.of(sheetCtx).pop();
                              setState(() => _selectedTrack = t);
                              if (t.points.length >= 2) {
                                _mapController.fitCamera(
                                  CameraFit.bounds(
                                    bounds: LatLngBounds.fromPoints(t.points),
                                    padding: const EdgeInsets.all(40),
                                  ),
                                );
                              }
                            },
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.content_cut, size: 18),
                                  tooltip: 'Trim GPS spikes (>= 20 km)',
                                  onPressed: () async {
                                    final res = await http.post(
                                      Uri.parse('${widget.apiBaseUrl}/activities/${t.id}/trim-spikes?maxJumpKm=20'),
                                      headers: AuthState.authHeaders(),
                                    );
                                    if (!mounted) return;
                                    if (res.statusCode == 200) {
                                      final data = jsonDecode(res.body) as Map<String, dynamic>;
                                      final removed = data['removedPoints'] ?? 0;
                                      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Removed $removed spike point(s) from #${t.id}. Refreshing...')),
                                      );
                                      _load();
                                    }
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.open_in_new, size: 18),
                                  tooltip: 'Open activity',
                                  onPressed: () {
                                    Navigator.of(sheetCtx).pop();
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => ActivityMapPage(
                                          activity: ActivitySummary(
                                            id: t.id,
                                            name: t.name ?? 'Activity #${t.id}',
                                            activityType: t.activityType ?? 'walking',
                                            startedAt: t.startedAt,
                                            distanceM: t.distanceM,
                                            importedAt: t.startedAt ?? DateTime.now(),
                                          ),
                                          apiBaseUrl: widget.apiBaseUrl,
                                        ),
                                      ),
                                    );
                                  },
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
          );
        },
      ),
    );
  }

  static List<List<LatLng>> _splitGpsJumps(List<LatLng> points, {double maxJumpM = 5000.0}) {
    if (points.length < 2) return const [];
    const dist = Distance();
    final segments = <List<LatLng>>[];
    var current = <LatLng>[points.first];
    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final next = points[i];
      if (dist.as(LengthUnit.Meter, prev, next) > maxJumpM) {
        if (current.length >= 2) segments.add(current);
        current = <LatLng>[next];
      } else {
        current.add(next);
      }
    }
    if (current.length >= 2) segments.add(current);
    return segments;
  }

  @override
  Widget build(BuildContext context) {
    final center = _tracks.isNotEmpty ? _tracks.first.points.first : const LatLng(52.2297, 21.0122);

    return Scaffold(
      appBar: AppBar(
        title: Text('LifeMap (${_tracks.length}${_totalCount > _tracks.length ? ' / $_totalCount' : ''} tracks)'),
        actions: [
          IconButton(
            icon: Icon(
              Icons.warning_amber_rounded,
              color: _anomalyIds.isNotEmpty ? Colors.orange : null,
            ),
            onPressed: _tracks.isEmpty ? null : _openAnomaliesDetector,
            tooltip: 'Detect GPS anomalies',
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load, tooltip: 'Refresh'),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
          : Stack(
              children: [
                if (_tracks.isEmpty && _loading)
                  const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('Loading LifeMap tracks...'),
                      ],
                    ),
                  )
                else
                  ValueListenableBuilder<MapColorsConfig>(
                    valueListenable: mapColorsNotifier,
                    builder: (context, colors, _) {
                      return FlutterMap(
                        mapController: _mapController,
                        options: MapOptions(
                          initialCenter: center,
                          initialZoom: 11,
                          onTap: (_, latLng) => _onMapTap(latLng),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.streetstracker.mobile',
                          ),
                          SimpleAttributionLayer(
                            builder: (_) => const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10, color: Colors.black87)),
                            ),
                          ),
                        PolylineLayer(
                          polylines: _tracks
                              .where((t) =>
                                  t.id != _selectedTrack?.id &&
                                  (!_hideAnomalies || !_anomalyIds.contains(t.id)))
                              .expand((t) => _splitGpsJumps(t.points, maxJumpM: 5000.0))
                              .map((pts) => Polyline(
                                    points: pts,
                                    strokeWidth: 2.8,
                                    color: colors.activityTrack.withValues(alpha: 0.78),
                                  ))
                              .toList(),
                        ),
                        if (_selectedTrack != null) ...[
                          PolylineLayer(
                            polylines: [
                              Polyline(
                                points: _selectedTrack!.points,
                                strokeWidth: 7.5,
                                color: Colors.black87,
                              ),
                              Polyline(
                                points: _selectedTrack!.points,
                                strokeWidth: 5.0,
                                color: Colors.amberAccent,
                              ),
                            ],
                          ),
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: _selectedTrack!.points.first,
                                width: 28,
                                height: 28,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.green,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 2),
                                  ),
                                  child: const Icon(Icons.play_arrow, color: Colors.white, size: 16),
                                ),
                              ),
                              Marker(
                                point: _selectedTrack!.points.last,
                                width: 28,
                                height: 28,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.red,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 2),
                                  ),
                                  child: const Icon(Icons.flag, color: Colors.white, size: 15),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    );
                  },
                ),
                if (_loading)
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Center(
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 320),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _totalCount > 0
                                  ? 'Loading activities: ${_tracks.length} / $_totalCount'
                                  : 'Loading activities: ${_tracks.length}...',
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                            ),
                            const SizedBox(height: 6),
                            LinearProgressIndicator(
                              value: _totalCount > 0 ? (_tracks.length / _totalCount).clamp(0.0, 1.0) : null,
                              minHeight: 4,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            if (_tracks.isNotEmpty && _tracks.last.startedAt != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                '${_tracks.last.startedAt!.month.toString().padLeft(2, '0')}/${_tracks.last.startedAt!.year}',
                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_selectedTrack != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Card(
                          elevation: 6,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_matchingTracks.length > 1) ...[
                                  Text(
                                    '${_matchingTracks.length} activities at this location:',
                                    style: Theme.of(context).textTheme.labelSmall,
                                  ),
                                  const SizedBox(height: 6),
                                  SizedBox(
                                    height: 32,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      itemCount: _matchingTracks.length,
                                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                                      itemBuilder: (context, idx) {
                                        final item = _matchingTracks[idx];
                                        final dateLabel = item.startedAt != null
                                            ? item.startedAt!.toLocal().toString().substring(0, 10)
                                            : '#${item.id}';
                                        return ChoiceChip(
                                          label: Text(dateLabel, style: const TextStyle(fontSize: 11)),
                                          selected: item.id == _selectedTrack?.id,
                                          visualDensity: VisualDensity.compact,
                                          onSelected: (_) => setState(() => _selectedTrack = item),
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _selectedTrack!.name ?? 'Activity #${_selectedTrack!.id}',
                                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            [
                                              if (_selectedTrack!.startedAt != null)
                                                _selectedTrack!.startedAt!.toLocal().toString().substring(0, 16),
                                              if (_selectedTrack!.distanceM != null)
                                                '${(_selectedTrack!.distanceM! / 1000).toStringAsFixed(2)} km',
                                              if (_selectedTrack!.activityType != null)
                                                normalizeActivityType(_selectedTrack!.activityType),
                                            ].join(' • '),
                                            style: Theme.of(context).textTheme.bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _openActivity(_selectedTrack!),
                                      icon: const Icon(Icons.open_in_new, size: 16),
                                      label: const Text('Details'),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () => setState(() {
                                        _selectedTrack = null;
                                        _matchingTracks = [];
                                      }),
                                    ),
                                  ],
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
