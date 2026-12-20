import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'shared_http_client.dart';
import 'package:latlong2/latlong.dart';
import 'models/city_coverage.dart';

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
  bool _showActivitiesTab = false;
  bool _showSidebar = true;
  List<List<LatLng>> _inProgressLines = const [];
  List<List<LatLng>> _unwalkedLines = const [];
  bool _showCompleted = true;
  bool _showInProgress = false;
  bool _showUnwalked = false;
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

  @override
  void dispose() {
    _timelinePlayTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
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
      final res = await sharedHttpClient.get(uri);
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
          .get(Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/tracks?tolerance=0.0005'))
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

        // Stage 2: refine city tracks in the background (skip for very large cities to keep UI responsive)
        if (_tracks.length <= 600) {
          setState(() => _bgTasks.add('Refining tracks'));
          http
              .get(Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/tracks?tolerance=0.00008'))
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
        }

        setState(() => _bgTasks.add('Loading incomplete streets'));
        http
            .get(Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/incomplete-segments'))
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
            .get(Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/details'))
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

  @override
  Widget build(BuildContext context) {
    final hasSidebarContent =
        _completedStreets.isNotEmpty || _inProgressStreets.isNotEmpty || _activities.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.city.cityName} (${_tracks.length} activities)'),
        actions: [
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
                              ),
                              children: [
                                TileLayer(
                                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                                  userAgentPackageName: 'com.streetstracker.app',
                                ),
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
                                    ...(_selectedActivityIndex != null &&
                                            _selectedActivityIndex! < _tracks.length
                                        ? [
                                            Polyline(
                                              points: _tracks[_selectedActivityIndex!],
                                              strokeWidth: 4.5,
                                              color: Colors.purpleAccent,
                                            ),
                                          ]
                                        : _showCompleted
                                            ? (() {
                                                final visibleCount = (_showTimeline && _timelinePoints.isNotEmpty)
                                                    ? ((_timelinePoints[_timelineIndex].cumCount /
                                                                _timelinePoints.last.cumCount.clamp(1, 1 << 30)) *
                                                            _tracks.length)
                                                        .round()
                                                        .clamp(0, _tracks.length)
                                                    : _tracks.length;
                                                return _tracks
                                                    .take(visibleCount)
                                                    .map((pts) => Polyline(
                                                          points: pts,
                                                          strokeWidth: 3.5,
                                                          color: Colors.teal,
                                                        ))
                                                    .toList();
                                              })()
                                            : const <Polyline>[]),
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
                              bottom: 12,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Text(
                                  '${widget.city.coveredPercent}% • ${(_completedStreets.isNotEmpty || _inProgressStreets.isNotEmpty) ? _completedStreets.length : widget.city.coveredStreets}/${widget.city.totalStreets} streets',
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
                                      onSelected: (_) => setState(() => _showActivitiesTab = false),
                                    ),
                                    ChoiceChip(
                                      label: Text('Activities (${_activities.length})'),
                                      selected: _showActivitiesTab,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (_) => setState(() => _showActivitiesTab = true),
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
                                            onTap: () => setState(() {
                                              _selectedActivityIndex = selected ? null : index;
                                            }),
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
                                                           if (_completedStreetsInfo.any((e) => e.name == name))
                                                             Text(
                                                               '${_completedStreetsInfo.firstWhere((e) => e.name == name).totalKm.toStringAsFixed(2)} km',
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
                                                             '${s.coveredKm.toStringAsFixed(2)}/${s.totalKm.toStringAsFixed(2)} km • ${s.pct}%',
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
                                                 Text(
                                                   'Not started: ${filteredUnwalked.length}',
                                                   style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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
                                                       child: Text('• $name', style: const TextStyle(fontSize: 12)),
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

class _CityTimelineSheet extends StatefulWidget {
  final String cityName;
  final int cityId;
  final String apiBaseUrl;

  const _CityTimelineSheet({
    required this.cityName,
    required this.cityId,
    required this.apiBaseUrl,
  });

  @override
  State<_CityTimelineSheet> createState() => _CityTimelineSheetState();
}

class _CityTimelineSheetState extends State<_CityTimelineSheet> {
  bool _loading = true;
  String? _error;
  List<({String date, int count, int cumCount, double distKm, double cumDistKm})> _points = const [];
  int _selectedIndex = 0;
  Timer? _playTimer;

  @override
  void initState() {
    super.initState();
    _loadTimeline();
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadTimeline() async {
    try {
      final res = await sharedHttpClient.get(
        Uri.parse('${widget.apiBaseUrl}/cities/${widget.cityId}/timeline'),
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
          _points = parsed;
          _selectedIndex = parsed.isEmpty ? 0 : parsed.length - 1;
          _loading = false;
        });
      } else {
        setState(() {
          _error = 'Failed to load timeline (${res.statusCode})';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Error: $e';
        _loading = false;
      });
    }
  }

  void _togglePlay() {
    if (_playTimer != null) {
      _playTimer?.cancel();
      setState(() => _playTimer = null);
      return;
    }
    if (_points.length <= 1) return;
    if (_selectedIndex >= _points.length - 1) {
      setState(() => _selectedIndex = 0);
    }
    final timer = Timer.periodic(const Duration(milliseconds: 220), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_selectedIndex >= _points.length - 1) {
        t.cancel();
        setState(() => _playTimer = null);
      } else {
        setState(() => _selectedIndex++);
      }
    });
    setState(() => _playTimer = timer);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.65,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.timeline, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${widget.cityName} — Timeline',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_points.length > 1)
                  IconButton.filledTonal(
                    icon: Icon(_playTimer != null ? Icons.pause : Icons.play_arrow),
                    tooltip: _playTimer != null ? 'Pause' : 'Play',
                    onPressed: _togglePlay,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_error != null)
              Expanded(child: Center(child: Text(_error!, style: const TextStyle(color: Colors.red))))
            else if (_points.isEmpty)
              const Expanded(child: Center(child: Text('No dated activities in this city yet.')))
            else ...[
              Builder(builder: (context) {
                final pt = _points[_selectedIndex];
                final totalCumDist = _points.last.cumDistKm;
                final progress = totalCumDist > 0 ? (pt.cumDistKm / totalCumDist).clamp(0.0, 1.0) : 0.0;
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(pt.date, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            Text('${(progress * 100).toStringAsFixed(1)}% of total km', style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: progress, minHeight: 6),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 16,
                          runSpacing: 6,
                          children: [
                            Text('That day: ${pt.count} act • ${pt.distKm.toStringAsFixed(2)} km', style: const TextStyle(fontSize: 12)),
                            Text('Cumulative: ${pt.cumCount} act • ${pt.cumDistKm.toStringAsFixed(2)} km', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              if (_points.length > 1)
                Slider(
                  min: 0,
                  max: (_points.length - 1).toDouble(),
                  divisions: _points.length - 1,
                  value: _selectedIndex.toDouble(),
                  label: _points[_selectedIndex].date,
                  onChanged: (v) {
                    _playTimer?.cancel();
                    setState(() {
                      _playTimer = null;
                      _selectedIndex = v.round();
                    });
                  },
                ),
              const SizedBox(height: 4),
              Expanded(
                child: ListView.separated(
                  itemCount: _points.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final pt = _points[index];
                    final selected = index == _selectedIndex;
                    return ListTile(
                      dense: true,
                      selected: selected,
                      onTap: () {
                        _playTimer?.cancel();
                        setState(() {
                          _playTimer = null;
                          _selectedIndex = index;
                        });
                      },
                      title: Text(pt.date, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      subtitle: Text('Day: +${pt.count} act (${pt.distKm.toStringAsFixed(2)} km)', style: const TextStyle(fontSize: 11)),
                      trailing: Text(
                        '${pt.cumCount} act • ${pt.cumDistKm.toStringAsFixed(1)} km',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
