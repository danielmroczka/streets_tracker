import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'services/auth_service.dart';
import 'widgets/osm_tile_layer.dart';
import 'widgets/map_scale_bar.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'shared_http_client.dart';
import 'package:latlong2/latlong.dart';
import 'app_config.dart';
import 'l10n/app_strings.dart';
import 'models/city_coverage.dart';
import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';

class CityMapPage extends StatefulWidget {
  final CityCoverage city;
  final String apiBaseUrl;

  const CityMapPage({
    super.key,
    required this.city,
    required this.apiBaseUrl,
  });

  @override
  State<CityMapPage> createState() => _CityMapPageState();
}

class _CityMapPageState extends State<CityMapPage> {
  bool _loading = true;
  String _loadingStage = 'Connecting to backend...';
  final Set<String> _bgTasks = {};
  String? _error;
  List<List<LatLng>> _tracks = const [];
  List<LatLng> _boundary = const [];
  List<String> _completedStreets = const [];
  List<({String name, double totalKm})> _completedStreetsInfo = const [];
  List<({String name, int pct, double coveredKm, double totalKm})> _inProgressStreets = const [];
  List<({int id, String name, String? dateTime, double? distanceKm})> _activities = const [];
  int? _selectedActivityIndex;
  LatLng? _selectedTapPoint;
  double _currentZoom = 12.0;
  double _currentLat = 50.0647;
  bool _showActivitiesTab = false;
  bool _showSidebar = true;
  List<List<LatLng>> _inProgressLines = const [];
  List<List<LatLng>> _unwalkedLines = const [];
  bool _showCompleted = true;
  bool _showInProgress = false;
  bool _showUnwalked = false;
  bool _showHeatmap = false;
  List<String> _unwalkedStreets = const [];
  String? _selectedStreetName;
  List<List<LatLng>> _highlightedStreetSegments = const [];
  List<List<LatLng>> _highlightedCoveredSegments = const [];
  final MapController _mapController = MapController();
  String _streetFilter = '';
  String _streetCategory = 'all';
  String _inProgressSort = 'pct'; // pct, remaining, name
  bool _recalculating = false;
  bool _showTimeline = false;
  bool _timelineLoading = false;
  List<({String date, int count, int cumCount, double distKm, double cumDistKm})> _timelinePoints = const [];
  int _timelineIndex = 0;
  Timer? _timelinePlayTimer;

  void _syncCityUrl() {
    final tab = _showActivitiesTab ? 'activities' : 'streets';
    setUrlFragment('/cities/${widget.city.cityId}/$tab');
  }

  @override
  void dispose() {
    _timelinePlayTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  static const _distance = Distance();

  static List<List<LatLng>> _splitGpsSpikes(List<LatLng> pts) {
    if (pts.length < 2) return const [];
    final chunks = <List<LatLng>>[];
    var current = <LatLng>[pts.first];
    for (var i = 1; i < pts.length; i++) {
      final d = _distance.as(LengthUnit.Meter, pts[i - 1], pts[i]);
      if (d > 5000) {
        if (current.length >= 2) chunks.add(current);
        current = <LatLng>[pts[i]];
      } else {
        current.add(pts[i]);
      }
    }
    if (current.length >= 2) chunks.add(current);
    return chunks;
  }

  @override
  void initState() {
    super.initState();
    final rawUrl = Uri.base.toString();
    final fragment = rawUrl.contains('#') ? rawUrl.split('#').last.trim() : '';
    final urlParts = fragment.split('/').where((s) => s.isNotEmpty).toList();
    if (urlParts.length >= 3 && urlParts[0] == 'cities') {
      _showActivitiesTab = urlParts[2] == 'activities';
    }
    _syncCityUrl();
    _loadTracks();
  }

  Future<void> _selectStreet(String name) async {
    if (_selectedStreetName == name) {
      setState(() {
        _selectedStreetName = null;
        _highlightedStreetSegments = const [];
        _highlightedCoveredSegments = const [];
      });
      return;
    }
    setState(() => _selectedStreetName = name);
    try {
      final uri = Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/street-geometry')
          .replace(queryParameters: {'name': name});
      final res = await sharedHttpClient.get(uri, headers: AuthState.authHeaders());
      if (!mounted || res.statusCode != 200 || _selectedStreetName != name) return;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      List<List<LatLng>> parseLines(dynamic raw) => (raw as List<dynamic>? ?? [])
          .map((line) => (line as List<dynamic>)
              .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
              .toList())
          .where((l) => l.length >= 2)
          .toList();
      final allSegs = parseLines(data['segments']);
      final covSegs = parseLines(data['coveredSegments']);
      setState(() {
        _highlightedStreetSegments = allSegs;
        _highlightedCoveredSegments = covSegs;
      });
      if (allSegs.isNotEmpty && allSegs.first.isNotEmpty) {
        _mapController.move(allSegs.first.first, 15.5);
      }
    } catch (_) {}
  }

  Future<void> _loadTracks() async {
    setState(() {
      _loading = true;
      _loadingStage = 'Loading activity tracks (preview)...';
    });
    try {
      final res = await http
          .get(
            Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/tracks?tolerance=0.0005'),
            headers: AuthState.authHeaders(),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) {
        if (!mounted) return;
        setState(() => _loadingStage = 'Parsing activity tracks...');
        final rawTracks = jsonDecode(res.body) as List<dynamic>;
        if (!mounted) return;
        setState(() {
          _tracks = rawTracks
              .map((track) => (track as List<dynamic>)
                  .map((p) => LatLng(
                        (p['lat'] as num).toDouble(),
                        (p['lon'] as num).toDouble(),
                      ))
                  .toList())
              .where((t) => t.isNotEmpty)
              .toList();
          _loading = false;
        });
        if (_tracks.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _mapController.move(_tracks.first.first, 13.0);
          });
        }

        // Stage 2: refine city tracks in the background with adaptive tolerance for large cities
        final fineTolerance = _tracks.length <= 600
            ? 0.00008
            : (_tracks.length <= 2500 ? 0.00015 : 0.00025);
        if (fineTolerance >= 0.0005) return;
        setState(() => _bgTasks.add('Refining tracks'));
        http
            .get(
              Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/tracks?tolerance=$fineTolerance'),
              headers: AuthState.authHeaders(),
            )
            .timeout(const Duration(seconds: 60))
            .then((fineRes) {
          if (!mounted || fineRes.statusCode != 200) return;
          final rawFine = jsonDecode(fineRes.body) as List<dynamic>;
          final fineTracks = rawFine
              .map((track) => (track as List<dynamic>)
                  .map((p) => LatLng(
                        (p['lat'] as num).toDouble(),
                        (p['lon'] as num).toDouble(),
                      ))
                  .toList())
              .where((t) => t.isNotEmpty)
              .toList();
          if (fineTracks.isNotEmpty) {
            setState(() => _tracks = fineTracks);
          }
        }).catchError((_) {}).whenComplete(() {
          if (mounted) setState(() => _bgTasks.remove('Refining tracks'));
        });

        setState(() => _bgTasks.add('Loading incomplete streets'));
        http
            .get(
              Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/incomplete-segments'),
              headers: AuthState.authHeaders(),
            )
            .then((segRes) {
          if (!mounted || segRes.statusCode != 200) return;
          final data = jsonDecode(segRes.body) as Map<String, dynamic>;
          List<List<LatLng>> parseLines(dynamic raw) => (raw as List<dynamic>? ?? [])
              .map((line) => (line as List<dynamic>)
                  .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                  .toList())
              .where((l) => l.length >= 2)
              .toList();
          setState(() {
            _inProgressLines = parseLines(data['inProgress']);
            _unwalkedLines = parseLines(data['unwalked']);
          });
        }).catchError((_) {}).whenComplete(() {
          if (mounted) setState(() => _bgTasks.remove('Loading incomplete streets'));
        });

        setState(() => _bgTasks.add('Loading city details & streets'));
        http
            .get(
              Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/details'),
              headers: AuthState.authHeaders(),
            )
            .then((detailsRes) {
          if (!mounted || detailsRes.statusCode != 200) return;
          final data = jsonDecode(detailsRes.body) as Map<String, dynamic>;
          final boundary = (data['boundary'] as List<dynamic>? ?? [])
              .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
              .toList();
          final completed = (data['completedStreets'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .toList();
          final inProgress = (data['inProgressStreets'] as List<dynamic>? ?? [])
              .map((e) => (
                    name: e['name'].toString(),
                    pct: (e['coveredPercent'] as num?)?.toInt() ?? 0,
                    coveredKm: (e['coveredKm'] as num?)?.toDouble() ?? 0.0,
                    totalKm: (e['totalKm'] as num?)?.toDouble() ?? 0.0,
                  ))
              .toList();
          final activities = (data['activities'] as List<dynamic>? ?? [])
              .map((a) {
                final rawStarted = a['startedAt'] as String?;
                String? formatted;
                if (rawStarted != null && rawStarted.isNotEmpty) {
                  final parsed = DateTime.tryParse(rawStarted)?.toLocal();
                  if (parsed != null) {
                    final y = parsed.year.toString().padLeft(4, '0');
                    final m = parsed.month.toString().padLeft(2, '0');
                    final d = parsed.day.toString().padLeft(2, '0');
                    final hh = parsed.hour.toString().padLeft(2, '0');
                    final mm = parsed.minute.toString().padLeft(2, '0');
                    formatted = '$y-$m-$d $hh:$mm';
                  } else {
                    formatted = rawStarted.length >= 16
                        ? '${rawStarted.substring(0, 10)} ${rawStarted.substring(11, 16)}'
                        : rawStarted;
                  }
                }
                return (
                  id: (a['id'] as num).toInt(),
                  name: (a['name'] as String?) ?? 'Activity #${a['id']}',
                  dateTime: formatted,
                  distanceKm: (a['distanceKm'] as num?)?.toDouble(),
                );
              })
              .toList();
          final unwalked = (data['unwalkedStreets'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .toList();
          final completedInfo = (data['completedStreetsInfo'] as List<dynamic>? ?? [])
              .map((e) => (
                    name: e['name'].toString(),
                    totalKm: (e['totalKm'] as num?)?.toDouble() ?? 0.0,
                  ))
              .toList();
          setState(() {
            _boundary = boundary;
            _completedStreets = completed;
            _completedStreetsInfo = completedInfo;
            _inProgressStreets = inProgress;
            _activities = activities;
            _unwalkedStreets = unwalked;
          });
          if (boundary.length >= 3) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _mapController.fitCamera(
                  CameraFit.bounds(
                    bounds: LatLngBounds.fromPoints(boundary),
                    padding: const EdgeInsets.all(24),
                  ),
                );
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  final cam = _mapController.camera;
                  _mapController.move(cam.center, cam.zoom + 0.001);
                });
              }
            });
          }
        }).catchError((_) {}).whenComplete(() {
          if (mounted) setState(() => _bgTasks.remove('Loading city details & streets'));
        });
      } else {
        setState(() {
          _error = 'Failed to load city tracks (${res.statusCode})';
          _loading = false;
        });
        if (_tracks.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _mapController.move(_tracks.first.first, 13.0);
          });
        }
      }
    } catch (e) {
      setState(() {
        _error = 'Error: $e';
        _loading = false;
      });
    }
  }

  void _fitCityBoundary() {
    if (_boundary.length >= 3) {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(_boundary),
          padding: const EdgeInsets.all(24),
        ),
      );
    } else if (_tracks.isNotEmpty) {
      final pts = _tracks.expand((t) => t).toList();
      if (pts.length >= 2) {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(pts),
            padding: const EdgeInsets.all(24),
          ),
        );
      }
    }
  }

  Future<void> _recalculateCity() async {
    setState(() => _recalculating = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.apiBaseUrl}/coverage/recalculate?cityId=${widget.city.cityId}'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      final ok = res.statusCode == 200 || res.statusCode == 202;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Started coverage recalculation for ${widget.city.cityName}'
                : 'Failed to start recalculation (${res.statusCode})',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }

  Future<void> _openTimelineSheet() async {
    if (_showTimeline) {
      _timelinePlayTimer?.cancel();
      setState(() {
        _showTimeline = false;
        _timelinePlayTimer = null;
      });
      return;
    }
    setState(() {
      _showTimeline = true;
      _timelineLoading = _timelinePoints.isEmpty;
    });
    if (_timelinePoints.isNotEmpty) return;
    try {
      final res = await sharedHttpClient.get(
        Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/timeline'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        final raw = jsonDecode(res.body) as List<dynamic>;
        final parsed = raw
            .map((e) {
              final m = e as Map<String, dynamic>;
              return (
                date: m['date'].toString(),
                count: (m['activitiesCount'] as num?)?.toInt() ?? 0,
                cumCount: (m['cumulativeActivities'] as num?)?.toInt() ?? 0,
                distKm: (m['distanceKm'] as num?)?.toDouble() ?? 0.0,
                cumDistKm: (m['cumulativeDistanceKm'] as num?)?.toDouble() ?? 0.0,
              );
            })
            .toList();
        setState(() {
          _timelinePoints = parsed;
          _timelineIndex = parsed.isEmpty ? 0 : parsed.length - 1;
          _timelineLoading = false;
        });
      } else {
        setState(() => _timelineLoading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _timelineLoading = false);
    }
  }

  void _toggleTimelinePlay() {
    if (_timelinePlayTimer != null) {
      _timelinePlayTimer?.cancel();
      setState(() => _timelinePlayTimer = null);
      return;
    }
    if (_timelinePoints.length <= 1) return;
    if (_timelineIndex >= _timelinePoints.length - 1) {
      setState(() => _timelineIndex = 0);
    }
    final timer = Timer.periodic(const Duration(milliseconds: 260), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_timelineIndex >= _timelinePoints.length - 1) {
        t.cancel();
        setState(() => _timelinePlayTimer = null);
      } else {
        setState(() => _timelineIndex++);
      }
    });
    setState(() => _timelinePlayTimer = timer);
  }

  double _trackLengthKm(List<LatLng> pts) {
    if (pts.length < 2) return 0.0;
    const dist = Distance();
    double meters = 0.0;
    for (int i = 1; i < pts.length; i++) {
      meters += dist(pts[i - 1], pts[i]);
    }
    return meters / 1000.0;
  }

  void _handleMapTap(LatLng tapPoint) {
    if (_tracks.isEmpty || !_showCompleted) return;
    final zoom = _mapController.camera.zoom;
    final cosLat = math.cos(tapPoint.latitude * math.pi / 180.0).abs().clamp(0.1, 1.0);
    final metersPerPixel = 156543.03392 * cosLat / math.pow(2.0, zoom);
    final maxDistM = (metersPerPixel * 14.0).clamp(15.0, 400.0);

    final visibleCount = (_showTimeline && _timelinePoints.isNotEmpty)
        ? ((_timelinePoints[_timelineIndex].cumCount /
                    _timelinePoints.last.cumCount.clamp(1, 1 << 30)) *
                _tracks.length)
            .round()
            .clamp(0, _tracks.length)
        : _tracks.length;

    const mPerDegLat = 111320.0;
    final mPerDegLon = 111320.0 * cosLat;
    final hits = <({int index, double dist})>[];

    for (int t = 0; t < visibleCount; t++) {
      final pts = _tracks[t];
      double minDist = maxDistM;
      for (int i = 0; i < pts.length - 1; i++) {
        final ax = (pts[i].longitude - tapPoint.longitude) * mPerDegLon;
        final ay = (pts[i].latitude - tapPoint.latitude) * mPerDegLat;
        final bx = (pts[i + 1].longitude - tapPoint.longitude) * mPerDegLon;
        final by = (pts[i + 1].latitude - tapPoint.latitude) * mPerDegLat;
        final dx = bx - ax;
        final dy = by - ay;
        final lenSq = dx * dx + dy * dy;
        double proj = 0.0;
        if (lenSq > 0.0) {
          proj = (-(ax * dx + ay * dy) / lenSq).clamp(0.0, 1.0);
        }
        final cx = ax + proj * dx;
        final cy = ay + proj * dy;
        final dist = math.sqrt(cx * cx + cy * cy);
        if (dist < minDist) {
          minDist = dist;
        }
      }
      if (minDist < maxDistM) {
        hits.add((index: t, dist: minDist));
      }
    }

    if (hits.isEmpty) {
      setState(() {
        _selectedActivityIndex = null;
        _selectedTapPoint = null;
      });
      return;
    }

    if (hits.length == 1) {
      setState(() {
        _selectedActivityIndex = hits.first.index;
        _selectedTapPoint = tapPoint;
      });
      return;
    }

    final candidates = hits.where((h) => h.index < _activities.length).toList();
    if (candidates.length <= 1) {
      setState(() {
        _selectedActivityIndex = hits.first.index;
        _selectedTapPoint = tapPoint;
      });
      return;
    }

    if (candidates.length < 10) {
      candidates.sort((a, b) {
        final da = _activities[a.index].dateTime ?? '';
        final db = _activities[b.index].dateTime ?? '';
        return da.compareTo(db);
      });
    } else {
      candidates.sort((a, b) => a.dist.compareTo(b.dist));
    }

    showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          candidates.length < 10
              ? 'Activities here (${candidates.length}, chronological)'
              : 'Activities here (${candidates.length}, nearest first)',
        ),
        content: SizedBox(
          width: 360,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 380),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: candidates.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final idx = candidates[i].index;
                final act = _activities[idx];
                return ListTile(
                  dense: true,
                  title: Text(act.name, style: const TextStyle(fontSize: 13)),
                  subtitle: Text(
                    [
                      if (act.dateTime != null) act.dateTime!,
                      if (act.distanceKm != null) '${act.distanceKm!.toStringAsFixed(2)} km',
                    ].join('  •  '),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onTap: () => Navigator.of(ctx).pop(idx),
                );
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ).then((pickedIndex) {
      if (!mounted || pickedIndex == null) return;
      setState(() {
        _selectedActivityIndex = pickedIndex;
        _selectedTapPoint = tapPoint;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasSidebarContent =
        _completedStreets.isNotEmpty || _inProgressStreets.isNotEmpty || _activities.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.city.cityName} (${_tracks.length} activities)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.route),
            tooltip: tr('cities.plan_route'),
            onPressed: () {
              final query = widget.city.country != null
                  ? '${widget.city.cityName}, ${widget.city.country}'
                  : widget.city.cityName;
              routeTargetCityNotifier.value = query;
              Navigator.of(context).popUntil((route) => route.isFirst);
              tabIndexNotifier.value = 3;
            },
          ),
          IconButton(
            icon: const Icon(Icons.fit_screen),
            tooltip: 'Fit city boundary',
            onPressed: _fitCityBoundary,
          ),
          IconButton(
            icon: _recalculating
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync),
            tooltip: 'Recalculate coverage for ${widget.city.cityName}',
            onPressed: _recalculating ? null : _recalculateCity,
          ),
          IconButton(
            icon: const Icon(Icons.timeline),
            tooltip: 'City timeline',
            onPressed: _openTimelineSheet,
          ),
          if (hasSidebarContent)
            IconButton(
              icon: Icon(_showSidebar ? Icons.view_sidebar : Icons.view_sidebar_outlined),
              tooltip: _showSidebar ? 'Hide details panel' : 'Show details panel',
              onPressed: () => setState(() => _showSidebar = !_showSidebar),
            ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
          : (_loading && _tracks.isEmpty)
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text('Loading ${widget.city.cityName}...'),
                      const SizedBox(height: 6),
                      Text(
                        _loadingStage,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                )
              : (!_loading && _tracks.isEmpty)
              ? const Center(child: Text('No activities found in this city.'))
              : LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 720;
                        final mapWidget = Stack(
                          children: [
                            FlutterMap(
                              mapController: _mapController,
                              options: MapOptions(
                                initialCenter: _tracks.isNotEmpty
                                    ? _tracks.first.first
                                    : const LatLng(50.0647, 19.9450),
                                initialZoom: 12,
                                onPositionChanged: (pos, _) {
                                  final z = pos.zoom;
                                  final lat = pos.center.latitude;
                                  if ((z - _currentZoom).abs() > 0.05 || (lat - _currentLat).abs() > 0.01) {
                                    setState(() {
                                      _currentZoom = z;
                                      _currentLat = lat;
                                    });
                                  }
                                },
                                onTap: (_, latLng) => _handleMapTap(latLng),
                              ),
                              children: [
                                buildOsmTileLayer(),
                                if (_boundary.length >= 3)
                                  PolygonLayer(
                                    polygons: [
                                      Polygon(
                                        points: _boundary,
                                        color: Colors.blueAccent.withValues(alpha: 0.08),
                                        borderColor: Colors.blueAccent,
                                        borderStrokeWidth: 2.5,
                                      ),
                                    ],
                                  ),
                                if (_showHeatmap && (_inProgressLines.isNotEmpty || _unwalkedLines.isNotEmpty))
                                  CircleLayer(
                                    circles: [
                                      for (final line in _inProgressLines)
                                        if (line.isNotEmpty)
                                          CircleMarker(
                                            point: line[line.length ~/ 2],
                                            radius: 38,
                                            useRadiusInMeter: true,
                                            color: Colors.amber.withValues(alpha: 0.22),
                                            borderStrokeWidth: 0,
                                          ),
                                      for (final line in _unwalkedLines)
                                        if (line.isNotEmpty)
                                          CircleMarker(
                                            point: line[line.length ~/ 2],
                                            radius: 48,
                                            useRadiusInMeter: true,
                                            color: Colors.red.withValues(alpha: 0.22),
                                            borderStrokeWidth: 0,
                                          ),
                                    ],
                                  ),
                                PolylineLayer(
                                  polylines: [
                                    if (_showUnwalked)
                                      ..._unwalkedLines.map((pts) => Polyline(
                                            points: pts,
                                            strokeWidth: 2.4,
                                            color: Colors.red.shade700,
                                          )),
                                    if (_showInProgress)
                                      ..._inProgressLines.map((pts) => Polyline(
                                            points: pts,
                                            strokeWidth: 2.8,
                                            color: Colors.amber.shade700,
                                          )),
                                    if (_showCompleted)
                                      ...(() {
                                        final visibleCount = (_showTimeline && _timelinePoints.isNotEmpty)
                                            ? ((_timelinePoints[_timelineIndex].cumCount /
                                                        _timelinePoints.last.cumCount.clamp(1, 1 << 30)) *
                                                    _tracks.length)
                                                .round()
                                                .clamp(0, _tracks.length)
                                            : _tracks.length;
                                        final trackColor = _selectedActivityIndex != null
                                            ? Colors.teal.withValues(alpha: 0.45)
                                            : Colors.teal;
                                        return _tracks
                                            .take(visibleCount)
                                            .expand(_splitGpsSpikes)
                                            .map((pts) => Polyline(
                                                  points: pts,
                                                  strokeWidth: _selectedActivityIndex != null ? 2.8 : 3.5,
                                                  color: trackColor,
                                                ))
                                            .toList();
                                      })(),
                                    if (_selectedActivityIndex != null &&
                                        _selectedActivityIndex! < _tracks.length)
                                      ..._splitGpsSpikes(_tracks[_selectedActivityIndex!]).map(
                                        (pts) => Polyline(
                                          points: pts,
                                          strokeWidth: 4.5,
                                          color: Colors.purpleAccent,
                                        ),
                                      ),
                                    ..._highlightedStreetSegments.map((pts) => Polyline(
                                          points: pts,
                                          strokeWidth: 5.5,
                                          color: Colors.red,
                                        )),
                                    ..._highlightedCoveredSegments.map((pts) => Polyline(
                                          points: pts,
                                          strokeWidth: 5.5,
                                          color: Colors.lightGreenAccent,
                                        )),
                                  ],
                                ),
                                if (_selectedActivityIndex != null &&
                                    _selectedActivityIndex! < _tracks.length &&
                                    _tracks[_selectedActivityIndex!].isNotEmpty)
                                  MarkerLayer(
                                    markers: [
                                      Marker(
                                        point: _tracks[_selectedActivityIndex!].first,
                                        width: 28,
                                        height: 28,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: Colors.green.shade600,
                                            shape: BoxShape.circle,
                                            border: Border.all(color: Colors.white, width: 2),
                                            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 4)],
                                          ),
                                          child: const Icon(Icons.play_arrow, color: Colors.white, size: 16),
                                        ),
                                      ),
                                      if (_tracks[_selectedActivityIndex!].length >= 2)
                                        Marker(
                                          point: _tracks[_selectedActivityIndex!].last,
                                          width: 28,
                                          height: 28,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: Colors.red.shade600,
                                              shape: BoxShape.circle,
                                              border: Border.all(color: Colors.white, width: 2),
                                              boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 4)],
                                            ),
                                            child: const Icon(Icons.flag, color: Colors.white, size: 15),
                                          ),
                                        ),
                                      Marker(
                                        key: ValueKey('popup-${_selectedActivityIndex!}'),
                                        point: _selectedTapPoint ??
                                            _tracks[_selectedActivityIndex!][_tracks[_selectedActivityIndex!].length ~/ 2],
                                        width: 280,
                                        height: 90,
                                        alignment: Alignment.topCenter,
                                        child: Align(
                                          alignment: Alignment.bottomCenter,
                                          child: Padding(
                                            padding: const EdgeInsets.only(bottom: 10),
                                            child: Material(
                                              elevation: 6,
                                              borderRadius: BorderRadius.circular(10),
                                              color: Theme.of(context).colorScheme.surfaceContainerHigh,
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  crossAxisAlignment: CrossAxisAlignment.center,
                                                  children: [
                                                    const Icon(Icons.directions_walk, color: Colors.purpleAccent, size: 17),
                                                    const SizedBox(width: 6),
                                                    Flexible(
                                                      child: Column(
                                                        mainAxisSize: MainAxisSize.min,
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Text(
                                                            _selectedActivityIndex! < _activities.length
                                                                ? _activities[_selectedActivityIndex!].name
                                                                : 'Activity #${_selectedActivityIndex! + 1}',
                                                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                          const SizedBox(height: 2),
                                                          Wrap(
                                                            spacing: 6,
                                                            children: [
                                                              if (_selectedActivityIndex! < _activities.length &&
                                                                  _activities[_selectedActivityIndex!].dateTime != null)
                                                                Text(
                                                                  _activities[_selectedActivityIndex!].dateTime!,
                                                                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                                                ),
                                                              Text(
                                                                '${(_selectedActivityIndex! < _activities.length && _activities[_selectedActivityIndex!].distanceKm != null ? _activities[_selectedActivityIndex!].distanceKm! : _trackLengthKm(_tracks[_selectedActivityIndex!])).toStringAsFixed(2)} km',
                                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                                              ),
                                                            ],
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    InkWell(
                                                      borderRadius: BorderRadius.circular(12),
                                                      onTap: () => setState(() {
                                                        _selectedActivityIndex = null;
                                                        _selectedTapPoint = null;
                                                      }),
                                                      child: const Padding(
                                                        padding: EdgeInsets.all(2),
                                                        child: Icon(Icons.close, size: 15),
                                                      ),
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
                              ],
                            ),
                            Positioned(
                              left: 12,
                              top: 12,
                              child: Wrap(
                                spacing: 6,
                                children: [
                                  FilterChip(
                                    label: const Text('Completed', style: TextStyle(fontSize: 12)),
                                    selected: _showCompleted,
                                    selectedColor: Colors.teal.withValues(alpha: 0.25),
                                    onSelected: (v) => setState(() => _showCompleted = v),
                                  ),
                                  FilterChip(
                                    label: const Text('In progress', style: TextStyle(fontSize: 12)),
                                    selected: _showInProgress,
                                    selectedColor: Colors.amber.shade700.withValues(alpha: 0.25),
                                    onSelected: (v) => setState(() => _showInProgress = v),
                                  ),
                                  FilterChip(
                                    label: Text('To do (${_unwalkedStreets.length})', style: const TextStyle(fontSize: 12)),
                                    selected: _showUnwalked,
                                    selectedColor: Colors.red.shade700.withValues(alpha: 0.25),
                                    onSelected: (v) => setState(() => _showUnwalked = v),
                                  ),
                                  FilterChip(
                                    label: const Text('Heatmap', style: TextStyle(fontSize: 12)),
                                    selected: _showHeatmap,
                                    selectedColor: Colors.deepOrange.withValues(alpha: 0.25),
                                    onSelected: (v) => setState(() => _showHeatmap = v),
                                  ),
                                ],
                              ),
                            ),
                            if (_bgTasks.isNotEmpty)
                              Positioned(
                                right: 12,
                                top: 12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        _bgTasks.join(' • '),
                                        style: const TextStyle(color: Colors.white, fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (_showTimeline)
                              Positioned(
                                left: 12,
                                right: 12,
                                bottom: 44,
                                child: Material(
                                  color: Colors.black.withValues(alpha: 0.82),
                                  borderRadius: BorderRadius.circular(14),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    child: _timelineLoading
                                        ? const SizedBox(
                                            height: 36,
                                            child: Center(
                                              child: SizedBox(
                                                width: 18,
                                                height: 18,
                                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                              ),
                                            ),
                                          )
                                        : _timelinePoints.isEmpty
                                            ? Row(
                                                children: [
                                                  const Expanded(
                                                    child: Text(
                                                      'No dated activities for timeline.',
                                                      style: TextStyle(color: Colors.white, fontSize: 12),
                                                    ),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(Icons.close, color: Colors.white, size: 18),
                                                    onPressed: _openTimelineSheet,
                                                  ),
                                                ],
                                              )
                                            : Row(
                                                children: [
                                                  IconButton(
                                                    icon: Icon(
                                                      _timelinePlayTimer != null ? Icons.pause : Icons.play_arrow,
                                                      color: Colors.white,
                                                    ),
                                                    tooltip: _timelinePlayTimer != null ? 'Pause' : 'Play',
                                                    visualDensity: VisualDensity.compact,
                                                    onPressed: _toggleTimelinePlay,
                                                  ),
                                                  Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        _timelinePoints[_timelineIndex].date,
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontWeight: FontWeight.bold,
                                                          fontSize: 12,
                                                        ),
                                                      ),
                                                      Text(
                                                        '${_timelinePoints[_timelineIndex].cumCount}/${_timelinePoints.last.cumCount} act • ${_timelinePoints[_timelineIndex].cumDistKm.toStringAsFixed(1)} km',
                                                        style: const TextStyle(color: Colors.white70, fontSize: 10),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Slider(
                                                      min: 0,
                                                      max: (_timelinePoints.length - 1).toDouble().clamp(1.0, double.infinity),
                                                      divisions: _timelinePoints.length > 1 ? _timelinePoints.length - 1 : 1,
                                                      value: _timelineIndex.toDouble().clamp(
                                                            0.0,
                                                            (_timelinePoints.length - 1).toDouble().clamp(1.0, double.infinity),
                                                          ),
                                                      onChanged: _timelinePoints.length <= 1
                                                          ? null
                                                          : (v) {
                                                              _timelinePlayTimer?.cancel();
                                                              setState(() {
                                                                _timelinePlayTimer = null;
                                                                _timelineIndex = v.round();
                                                              });
                                                            },
                                                    ),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                                                    tooltip: 'Close timeline',
                                                    visualDensity: VisualDensity.compact,
                                                    onPressed: _openTimelineSheet,
                                                  ),
                                                ],
                                              ),
                                  ),
                                ),
                              ),
                            Positioned(
                              right: 12,
                              bottom: 12,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.circle, size: 8, color: Colors.teal),
                                    SizedBox(width: 4),
                                    Text('Completed', style: TextStyle(color: Colors.white, fontSize: 10)),
                                    SizedBox(width: 8),
                                    Icon(Icons.circle, size: 8, color: Colors.amber),
                                    SizedBox(width: 4),
                                    Text('In progress', style: TextStyle(color: Colors.white, fontSize: 10)),
                                    SizedBox(width: 8),
                                    Icon(Icons.circle, size: 8, color: Colors.red),
                                    SizedBox(width: 4),
                                    Text('To do', style: TextStyle(color: Colors.white, fontSize: 10)),
                                    SizedBox(width: 8),
                                    Icon(Icons.circle, size: 8, color: Colors.purpleAccent),
                                    SizedBox(width: 4),
                                    Text('Activity', style: TextStyle(color: Colors.white, fontSize: 10)),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              left: 12,
                              bottom: 44,
                              child: MapScaleBar(
                                latitude: _currentLat,
                                zoom: _currentZoom,
                              ),
                            ),
                            Positioned(
                              left: 12,
                              bottom: 12,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Text(
                                  () {
                                    final doneCount = (_completedStreets.isNotEmpty || _inProgressStreets.isNotEmpty)
                                        ? _completedStreets.length
                                        : widget.city.coveredStreets;
                                    final totalCount = widget.city.totalStreets;
                                    final streetPct = totalCount > 0 ? ((doneCount / totalCount) * 100).round() : 0;
                                    return '$streetPct% • $doneCount/$totalCount streets';
                                  }(),
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
                                ),
                              ),
                            ),
                          ],
                        );
                        if (!hasSidebarContent || !_showSidebar) return mapWidget;
                        final sidebar = Card(
                          margin: EdgeInsets.only(
                            left: isWide ? 8 : 10,
                            right: 10,
                            top: isWide ? 8 : 6,
                            bottom: 10,
                          ),
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    ChoiceChip(
                                      label: const Text('Streets'),
                                      selected: !_showActivitiesTab,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (_) {
                                        setState(() => _showActivitiesTab = false);
                                        _syncCityUrl();
                                      },
                                    ),
                                    ChoiceChip(
                                      label: Text(
                                        _tracks.length > _activities.length
                                            ? 'Activities (${_activities.length}/${_tracks.length})'
                                            : 'Activities (${_activities.length})',
                                      ),
                                      selected: _showActivitiesTab,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (_) {
                                        setState(() => _showActivitiesTab = true);
                                        _syncCityUrl();
                                      },
                                    ),
                                    if (_showActivitiesTab && _activities.isNotEmpty) ...[
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                        ),
                                        onPressed: () => setState(() {
                                          _showCompleted = true;
                                          _selectedActivityIndex = null;
                                        }),
                                        child: const Text('Select All'),
                                      ),
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                        ),
                                        onPressed: () => setState(() {
                                          _showCompleted = false;
                                          _selectedActivityIndex = null;
                                        }),
                                        child: const Text('Clear All'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const Divider(height: 1),
                              Expanded(
                                child: _showActivitiesTab
                                    ? ListView.builder(
                                        itemCount: _activities.length,
                                        itemBuilder: (context, index) {
                                          final act = _activities[index];
                                          final selected = _selectedActivityIndex == index;
                                          return ListTile(
                                            dense: true,
                                            selected: selected,
                                            selectedTileColor: Colors.purpleAccent.withValues(alpha: 0.14),
                                            onTap: () {
                                              setState(() {
                                                _selectedActivityIndex = selected ? null : index;
                                              });
                                              if (!selected && index < _tracks.length && _tracks[index].isNotEmpty) {
                                                final pts = _tracks[index];
                                                double minLat = pts.first.latitude, maxLat = pts.first.latitude;
                                                double minLon = pts.first.longitude, maxLon = pts.first.longitude;
                                                for (final p in pts) {
                                                  if (p.latitude < minLat) minLat = p.latitude;
                                                  if (p.latitude > maxLat) maxLat = p.latitude;
                                                  if (p.longitude < minLon) minLon = p.longitude;
                                                  if (p.longitude > maxLon) maxLon = p.longitude;
                                                }
                                                final bounds = LatLngBounds(LatLng(minLat, minLon), LatLng(maxLat, maxLon));
                                                _mapController.fitCamera(
                                                  CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(48)),
                                                );
                                              }
                                            },
                                            title: Text(act.name, style: const TextStyle(fontSize: 12)),
                                            subtitle: (act.dateTime != null || act.distanceKm != null)
                                                ? Text(
                                                    [
                                                      if (act.dateTime != null) act.dateTime!,
                                                      if (act.distanceKm != null) '${act.distanceKm!.toStringAsFixed(2)} km',
                                                    ].join('  •  '),
                                                    style: const TextStyle(fontSize: 11),
                                                  )
                                                : null,
                                          );
                                        },
                                      )
                                     : Builder(
                                         builder: (context) {
                                           final q = _streetFilter.trim().toLowerCase();
                                           final completedKmByName = <String, double>{
                                             for (final info in _completedStreetsInfo) info.name: info.totalKm,
                                           };
                                           final filteredCompleted = q.isEmpty
                                               ? _completedStreets
                                               : _completedStreets.where((n) => n.toLowerCase().contains(q)).toList();
                                           final filteredInProgress = (q.isEmpty
                                                   ? _inProgressStreets
                                                   : _inProgressStreets.where((s) => s.name.toLowerCase().contains(q)))
                                               .where((s) => _streetCategory != 'almost' || s.pct >= 80)
                                               .toList();
                                           filteredInProgress.sort((a, b) {
                                             if (_inProgressSort == 'pct') {
                                               return b.pct.compareTo(a.pct);
                                             } else if (_inProgressSort == 'remaining') {
                                               final remA = a.totalKm - a.coveredKm;
                                               final remB = b.totalKm - b.coveredKm;
                                               return remA.compareTo(remB);
                                             }
                                             return a.name.toLowerCase().compareTo(b.name.toLowerCase());
                                           });
                                           final filteredUnwalked = q.isEmpty
                                               ? _unwalkedStreets
                                               : _unwalkedStreets.where((n) => n.toLowerCase().contains(q)).toList();
                                           return ListView(
                                             padding: const EdgeInsets.all(12),
                                             children: [
                                               TextField(
                                                 decoration: InputDecoration(
                                                   hintText: 'Filter streets...',
                                                   isDense: true,
                                                   prefixIcon: const Icon(Icons.search, size: 16),
                                                   suffixIcon: _streetFilter.isNotEmpty
                                                       ? IconButton(
                                                           icon: const Icon(Icons.clear, size: 16),
                                                           onPressed: () => setState(() => _streetFilter = ''),
                                                         )
                                                       : null,
                                                   border: const OutlineInputBorder(),
                                                   contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                                 ),
                                                 style: const TextStyle(fontSize: 12),
                                                 onChanged: (v) => setState(() => _streetFilter = v),
                                               ),
                                               const SizedBox(height: 8),
                                               Wrap(
                                                 spacing: 4,
                                                 runSpacing: 4,
                                                 children: [
                                                   for (final entry in const [
                                                     ('all', 'All'),
                                                     ('completed', 'Completed'),
                                                     ('in_progress', 'In progress'),
                                                     ('almost', 'Almost ≥80%'),
                                                     ('not_started', 'Not started'),
                                                   ])
                                                     ChoiceChip(
                                                       label: Text(entry.$2, style: const TextStyle(fontSize: 11)),
                                                       selected: _streetCategory == entry.$1,
                                                       visualDensity: VisualDensity.compact,
                                                       onSelected: (_) => setState(() => _streetCategory = entry.$1),
                                                     ),
                                                 ],
                                               ),
                                               const SizedBox(height: 10),
                                               if (_streetCategory == 'all' || _streetCategory == 'completed') ...[
                                                 Text(
                                                   'Completed (100%): ${filteredCompleted.length}',
                                                   style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                                 ),
                                                 const SizedBox(height: 4),
                                                 for (final name in filteredCompleted)
                                                   InkWell(
                                                     onTap: () => _selectStreet(name),
                                                     child: Container(
                                                       padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                                                       color: _selectedStreetName == name
                                                           ? Colors.lightGreenAccent.withValues(alpha: 0.18)
                                                           : null,
                                                       child: Row(
                                                         mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                         children: [
                                                           Expanded(
                                                             child: Text('• $name', style: const TextStyle(fontSize: 12)),
                                                           ),
                                                           if (completedKmByName.containsKey(name))
                                                             Text(
                                                               '${completedKmByName[name]!.toStringAsFixed(2)} km',
                                                               style: TextStyle(
                                                                 fontSize: 11,
                                                                 color: Theme.of(context).colorScheme.onSurfaceVariant,
                                                               ),
                                                             ),
                                                         ],
                                                       ),
                                                     ),
                                                   ),
                                                 const SizedBox(height: 12),
                                               ],
                                               if (_streetCategory == 'all' || _streetCategory == 'in_progress' || _streetCategory == 'almost') ...[
                                                 Row(
                                                   children: [
                                                     Expanded(
                                                       child: Text(
                                                         'In progress: ${filteredInProgress.length}',
                                                         style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                                       ),
                                                     ),
                                                     DropdownButton<String>(
                                                       value: _inProgressSort,
                                                       isDense: true,
                                                       style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface),
                                                       items: const [
                                                         DropdownMenuItem(value: 'pct', child: Text('Sort: %')),
                                                         DropdownMenuItem(value: 'remaining', child: Text('Sort: Left km')),
                                                         DropdownMenuItem(value: 'name', child: Text('Sort: Name')),
                                                       ],
                                                       onChanged: (v) {
                                                         if (v != null) setState(() => _inProgressSort = v);
                                                       },
                                                     ),
                                                   ],
                                                 ),
                                                 const SizedBox(height: 4),
                                                 for (final s in filteredInProgress)
                                                   InkWell(
                                                     onTap: () => _selectStreet(s.name),
                                                     child: Container(
                                                       padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                                                       color: _selectedStreetName == s.name
                                                           ? Colors.redAccent.withValues(alpha: 0.18)
                                                           : null,
                                                       child: Row(
                                                         mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                         children: [
                                                           Expanded(
                                                             child: Text('• ${s.name}', style: const TextStyle(fontSize: 12)),
                                                           ),
                                                           Text(
                                                             '${s.coveredKm.toStringAsFixed(2)}/${s.totalKm.toStringAsFixed(2)} km • ${s.pct >= 99 ? 98 : s.pct}%',
                                                             style: const TextStyle(
                                                               fontSize: 11,
                                                               fontWeight: FontWeight.w600,
                                                               color: Colors.blueAccent,
                                                             ),
                                                           ),
                                                         ],
                                                       ),
                                                     ),
                                                   ),
                                                 const SizedBox(height: 12),
                                               ],
                                               if ((_streetCategory == 'all' || _streetCategory == 'not_started') &&
                                                   filteredUnwalked.isNotEmpty) ...[
                                                 Row(
                                                   children: [
                                                     Text(
                                                       'Not started: ${filteredUnwalked.length}',
                                                       style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                                     ),
                                                     const Spacer(),
                                                     IconButton(
                                                       icon: const Icon(Icons.my_location, size: 15, color: Colors.lightBlueAccent),
                                                       tooltip: 'Next best street',
                                                       padding: EdgeInsets.zero,
                                                       constraints: const BoxConstraints(),
                                                       onPressed: () {
                                                         if (_inProgressStreets.isNotEmpty) {
                                                           final best = _inProgressStreets.reduce((a, b) => a.pct >= b.pct ? a : b);
                                                           _selectStreet(best.name);
                                                         } else if (filteredUnwalked.isNotEmpty) {
                                                           _selectStreet(filteredUnwalked.first);
                                                         }
                                                       },
                                                     ),
                                                     const SizedBox(width: 8),
                                                     IconButton(
                                                       icon: const Icon(Icons.copy, size: 15),
                                                       tooltip: 'Copy to-do streets list',
                                                       padding: EdgeInsets.zero,
                                                       constraints: const BoxConstraints(),
                                                       onPressed: () {
                                                         Clipboard.setData(ClipboardData(text: filteredUnwalked.join('\n')));
                                                         ScaffoldMessenger.of(context).showSnackBar(
                                                           SnackBar(
                                                             content: Text('Copied ${filteredUnwalked.length} to-do streets to clipboard.'),
                                                             duration: const Duration(seconds: 2),
                                                           ),
                                                         );
                                                       },
                                                     ),
                                                   ],
                                                 ),
                                                 const SizedBox(height: 4),
                                                 for (final name in filteredUnwalked)
                                                   InkWell(
                                                     onTap: () => _selectStreet(name),
                                                     child: Container(
                                                       padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                                                       color: _selectedStreetName == name
                                                           ? Colors.red.withValues(alpha: 0.18)
                                                           : null,
                                                       child: Row(
                                                         children: [
                                                           Expanded(child: Text('• $name', style: const TextStyle(fontSize: 12))),
                                                           IconButton(
                                                             icon: const Icon(Icons.visibility_off_outlined, size: 14, color: Colors.white54),
                                                             tooltip: 'Exclude street from city',
                                                             padding: EdgeInsets.zero,
                                                             constraints: const BoxConstraints(),
                                                             onPressed: () async {
                                                               final messenger = ScaffoldMessenger.of(context);
                                                               final uri = Uri.parse(
                                                                 '${widget.apiBaseUrl}/cities/${widget.city.cityId}/streets/exclude?name=${Uri.encodeQueryComponent(name)}&excluded=true',
                                                               );
                                                               try {
                                                                 final res = await http.patch(uri, headers: AuthState.authHeaders());
                                                                 if (!mounted) return;
                                                                 if (res.statusCode == 200) {
                                                                   setState(() {
                                                                     _unwalkedStreets = _unwalkedStreets.where((s) => s != name).toList();
                                                                     if (_selectedStreetName == name) {
                                                                       _selectedStreetName = null;
                                                                       _highlightedStreetSegments = const [];
                                                                       _highlightedCoveredSegments = const [];
                                                                     }
                                                                   });
                                                                   messenger.showSnackBar(
                                                                     SnackBar(
                                                                       content: Text('Excluded "$name" from ${widget.city.cityName}.'),
                                                                       duration: const Duration(seconds: 2),
                                                                     ),
                                                                   );
                                                                 } else {
                                                                   messenger.showSnackBar(
                                                                     SnackBar(
                                                                       content: Text('Failed to exclude "$name" (HTTP ${res.statusCode}).'),
                                                                       duration: const Duration(seconds: 3),
                                                                     ),
                                                                   );
                                                                 }
                                                               } catch (e) {
                                                                 if (!mounted) return;
                                                                 messenger.showSnackBar(
                                                                   SnackBar(
                                                                     content: Text('Error excluding "$name": $e'),
                                                                     duration: const Duration(seconds: 3),
                                                                   ),
                                                                 );
                                                               }
                                                             },
                                                           ),
                                                         ],
                                                       ),
                                                     ),
                                                   ),
                                               ],
                                             ],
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
    );
  }
}
