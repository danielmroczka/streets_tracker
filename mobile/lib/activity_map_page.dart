import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'models/activity_summary.dart';
import 'models/map_colors.dart';
import 'models/street_coverage.dart';
import 'services/auth_service.dart';
import 'widgets/osm_tile_layer.dart';

class ActivityMapPage extends StatefulWidget {
  final ActivitySummary activity;
  final String apiBaseUrl;

  const ActivityMapPage({
    super.key,
    required this.activity,
    required this.apiBaseUrl,
  });

  @override
  State<ActivityMapPage> createState() => _ActivityMapPageState();
}

class _ActivityMapPageState extends State<ActivityMapPage> {
  bool _loading = true;
  bool _recalculating = false;
  bool _loadingStreets = true;
  bool _showSidebar = true;
  String? _error;
  List<LatLng> _points = const [];
  List<StreetCoverage> _streets = const [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    try {
      final trackRes = await http
          .get(
            Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/track?tolerance=0.0005'),
            headers: AuthState.authHeaders(),
          )
          .timeout(const Duration(seconds: 10));

      if (trackRes.statusCode == 200) {
        final list = jsonDecode(trackRes.body) as List<dynamic>;
        _points = list
            .map((p) => LatLng(
                  (p['lat'] as num).toDouble(),
                  (p['lon'] as num).toDouble(),
                ))
            .toList();
      } else {
        _error = 'Failed to load track (${trackRes.statusCode})';
      }

      if (!mounted) return;
      setState(() => _loading = false);

      // Stage 2: load streets and refine track in the background
      http
          .get(
            Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/streets'),
            headers: AuthState.authHeaders(),
          )
          .then((streetsRes) {
        if (!mounted) return;
        if (streetsRes.statusCode == 200) {
          final list = jsonDecode(streetsRes.body) as List<dynamic>;
          setState(() {
            _streets = list
                .map((s) => StreetCoverage.fromJson(s as Map<String, dynamic>))
                .toList();
            _loadingStreets = false;
          });
        } else {
          setState(() => _loadingStreets = false);
        }
      }).catchError((_) {
        if (mounted) setState(() => _loadingStreets = false);
      });

      // Stage 2: refine track in the background
      http
          .get(
            Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/track?tolerance=0.00005'),
            headers: AuthState.authHeaders(),
          )
          .then((fineRes) {
        if (!mounted || fineRes.statusCode != 200) return;
        final list = jsonDecode(fineRes.body) as List<dynamic>;
        final finePoints = list
            .map((p) => LatLng(
                  (p['lat'] as num).toDouble(),
                  (p['lon'] as num).toDouble(),
                ))
            .toList();
        if (finePoints.isNotEmpty) {
          setState(() => _points = finePoints);
        }
      }).catchError((_) {});
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Error: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.activity.name ?? 'Activity #${widget.activity.id}';
    final closedCount = _streets.where((s) => s.coveredRatio >= 0.995).length;
    final progressedCount = _streets.where((s) => s.coveredRatio > 0 && s.coveredRatio < 0.995).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            icon: _recalculating
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            tooltip: 'Recalculate coverage for this activity',
            onPressed: _recalculating
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    setState(() => _recalculating = true);
                    try {
                      final res = await http.post(
                        Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/recalculate'),
                        headers: AuthState.authHeaders(),
                      );
                      if (!mounted) return;
                      if (res.statusCode == 200) {
                        final data = jsonDecode(res.body) as Map<String, dynamic>;
                        final updated = (data['updatedSegments'] as num?)?.toInt() ?? 0;
                        messenger.showSnackBar(
                          SnackBar(content: Text('Recalculated $updated segments — refreshing view...')),
                        );
                        await _loadData();
                      } else {
                        messenger.showSnackBar(
                          SnackBar(content: Text('Recalculate failed (HTTP ${res.statusCode})')),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        messenger.showSnackBar(
                          SnackBar(content: Text('Error recalculating: $e')),
                        );
                      }
                    } finally {
                      if (mounted) setState(() => _recalculating = false);
                    }
                  },
          ),
          IconButton(
            icon: Icon(_showSidebar ? Icons.view_sidebar : Icons.view_sidebar_outlined),
            tooltip: _showSidebar ? 'Hide street breakdown' : 'Show street breakdown',
            onPressed: () => setState(() => _showSidebar = !_showSidebar),
          ),
        ],
      ),
      body: _loading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('Loading route...'),
                ],
              ),
            )
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 720;
                    final mapWidget = _points.isEmpty
                        ? const Center(child: Text('No track points found.'))
                        : Stack(
                            children: [
                              FlutterMap(
                                options: MapOptions(
                                  initialCenter: _points.first,
                                  initialZoom: 14,
                                ),
                                children: [
                                  buildOsmTileLayer(),
                                  ValueListenableBuilder<MapColorsConfig>(
                                    valueListenable: mapColorsNotifier,
                                    builder: (context, colors, _) {
                                      return PolylineLayer(
                                        polylines: [
                                          Polyline(
                                            points: _points,
                                            strokeWidth: 4.5,
                                            color: colors.activityTrack,
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ],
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
                                    _loadingStreets
                                        ? '${((widget.activity.distanceM ?? 0) / 1000).toStringAsFixed(2)} km • Loading streets...'
                                        : '${((widget.activity.distanceM ?? 0) / 1000).toStringAsFixed(2)} km • ${_streets.length} streets ($closedCount closed)',
                                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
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
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.activity.name ?? 'Activity #${widget.activity.id}',
                                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 4),
                                if (widget.activity.startedAt != null)
                                  Text(
                                    'Date: ${widget.activity.startedAt!.toLocal().toString().substring(0, 16)}',
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                Text(
                                  'Distance: ${((widget.activity.distanceM ?? 0) / 1000).toStringAsFixed(2)} km'
                                  '${widget.activity.activityType != null ? ' • ${widget.activity.activityType}' : ''}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Text(
                              'Streets: ${_streets.length}  (+$closedCount completed • +$progressedCount progressed)',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          Expanded(
                            child: _streets.isEmpty
                                ? const Center(child: Text('No matched streets.'))
                                : ListView.builder(
                                    itemCount: _streets.length,
                                    itemBuilder: (context, index) {
                                      final s = _streets[index];
                                      final isClosed = s.coveredRatio >= 0.995;
                                      return ListTile(
                                        dense: true,
                                        leading: Icon(
                                          isClosed ? Icons.check_circle : Icons.timelapse,
                                          color: isClosed ? Colors.green : Colors.orange,
                                          size: 20,
                                        ),
                                        title: Text(s.streetName, style: const TextStyle(fontSize: 13)),
                                        subtitle: Text(
                                          '${s.coveredLengthM.round()}m / ${s.totalLengthM.round()}m',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        trailing: Text(
                                          '${s.coveredPercent}%',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: isClosed ? Colors.green : null,
                                          ),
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
                          SizedBox(width: 320, child: sidebar),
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
