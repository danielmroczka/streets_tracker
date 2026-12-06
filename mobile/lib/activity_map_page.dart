import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'models/activity_summary.dart';
import 'models/street_coverage.dart';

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
          .get(Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/track?tolerance=0.0005'))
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
          .get(Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/streets'))
          .then((streetsRes) {
        if (!mounted || streetsRes.statusCode != 200) return;
        final list = jsonDecode(streetsRes.body) as List<dynamic>;
        setState(() {
          _streets = list
              .map((s) => StreetCoverage.fromJson(s as Map<String, dynamic>))
              .toList();
        });
      }).catchError((_) {});

      // Stage 2: refine track in the background
      http
          .get(Uri.parse('${widget.apiBaseUrl}/activities/${widget.activity.id}/track?tolerance=0.00005'))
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
      setState(() {
        _error = 'Error: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.activity.name ?? 'Activity #${widget.activity.id}';
    final closedCount = _streets.where((s) => s.coveredRatio >= 0.99).length;

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
              : Column(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _points.isEmpty
                          ? const Center(child: Text('No track points found.'))
                          : FlutterMap(
                              options: MapOptions(
                                initialCenter: _points.first,
                                initialZoom: 14,
                              ),
                              children: [
                                TileLayer(
                                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                                  userAgentPackageName: 'com.streetstracker.app',
                                ),
                                PolylineLayer(
                                  polylines: [
                                    Polyline(
                                      points: _points,
                                      strokeWidth: 4,
                                      color: Colors.teal,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Row(
                        children: [
                          Text(
                            'Streets in this activity: ${_streets.length} ($closedCount closed)',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: _streets.isEmpty
                          ? const Center(child: Text('No matched streets.'))
                          : ListView.builder(
                              itemCount: _streets.length,
                              itemBuilder: (context, index) {
                                final s = _streets[index];
                                final isClosed = s.coveredRatio >= 0.99;
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    isClosed ? Icons.check_circle : Icons.timelapse,
                                    color: isClosed ? Colors.green : Colors.orange,
                                  ),
                                  title: Text(s.streetName),
                                  subtitle: Text(
                                    '${s.coveredLengthM.round()}m / ${s.totalLengthM.round()}m',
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
  }
}
