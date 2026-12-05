import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class RoutePlannerPage extends StatefulWidget {
  const RoutePlannerPage({super.key, required this.apiBaseUrl});

  final String apiBaseUrl;

  @override
  State<RoutePlannerPage> createState() => _RoutePlannerPageState();
}

class _RoutePlannerPageState extends State<RoutePlannerPage> {
  final _startLatController = TextEditingController(text: '52.2297');
  final _startLonController = TextEditingController(text: '21.0122');
  final _endLatController = TextEditingController();
  final _endLonController = TextEditingController();

  double _targetKm = 5.0;
  bool _loading = false;
  String? _error;

  double? _totalDistanceKm;
  double? _newCoverageKm;
  double? _repetitionKm;
  double? _newCoverageRatio;
  List<String> _streetNames = [];
  List<LatLng> _routePoints = [];

  @override
  void dispose() {
    _startLatController.dispose();
    _startLonController.dispose();
    _endLatController.dispose();
    _endLonController.dispose();
    super.dispose();
  }

  Future<void> _optimizeRoute() async {
    final startLat = double.tryParse(_startLatController.text.trim());
    final startLon = double.tryParse(_startLonController.text.trim());
    if (startLat == null || startLon == null) {
      setState(() => _error = 'Enter valid start latitude and longitude.');
      return;
    }

    final endLat = _endLatController.text.trim().isEmpty
        ? null
        : double.tryParse(_endLatController.text.trim());
    final endLon = _endLonController.text.trim().isEmpty
        ? null
        : double.tryParse(_endLonController.text.trim());

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final queryParams = <String, String>{
        'startLat': startLat.toString(),
        'startLon': startLon.toString(),
        'targetKm': _targetKm.toStringAsFixed(1),
        if (endLat != null && endLon != null) ...{
          'endLat': endLat.toString(),
          'endLon': endLon.toString(),
        },
      };

      final uri = Uri.parse('${widget.apiBaseUrl}/api/v1/routes/optimize')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final rawPoints = (data['points'] as List<dynamic>? ?? []);
      final points = rawPoints
          .map((p) => LatLng(
                (p['lat'] as num).toDouble(),
                (p['lon'] as num).toDouble(),
              ))
          .toList();

      setState(() {
        _totalDistanceKm = (data['totalDistanceKm'] as num?)?.toDouble();
        _newCoverageKm = (data['newCoverageKm'] as num?)?.toDouble();
        _repetitionKm = (data['repetitionKm'] as num?)?.toDouble();
        _newCoverageRatio = (data['newCoverageRatio'] as num?)?.toDouble();
        _streetNames = (data['streetNames'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList();
        _routePoints = points;
      });
    } catch (e) {
      setState(() => _error = 'Failed to optimize route: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final center = _routePoints.isNotEmpty
        ? _routePoints.first
        : LatLng(
            double.tryParse(_startLatController.text) ?? 52.2297,
            double.tryParse(_startLonController.text) ?? 21.0122,
          );

    return Scaffold(
      appBar: AppBar(title: const Text('Route Optimizer')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _startLatController,
                        decoration: const InputDecoration(
                          labelText: 'Start Lat',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _startLonController,
                        decoration: const InputDecoration(
                          labelText: 'Start Lon',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _endLatController,
                        decoration: const InputDecoration(
                          labelText: 'End Lat (optional)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _endLonController,
                        decoration: const InputDecoration(
                          labelText: 'End Lon (optional)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('Target: ${_targetKm.toStringAsFixed(1)} km'),
                    Expanded(
                      child: Slider(
                        value: _targetKm,
                        min: 1.0,
                        max: 25.0,
                        divisions: 48,
                        label: '${_targetKm.toStringAsFixed(1)} km',
                        onChanged: (v) => setState(() => _targetKm = v),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _loading ? null : _optimizeRoute,
                      icon: _loading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.route),
                      label: const Text('Optimize'),
                    ),
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                if (_totalDistanceKm != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Distance: ${_totalDistanceKm!.toStringAsFixed(2)} km  |  '
                            'New: ${_newCoverageKm!.toStringAsFixed(2)} km  |  '
                            'Repeat: ${_repetitionKm!.toStringAsFixed(2)} km  |  '
                            'New ratio: ${((_newCoverageRatio ?? 0) * 100).toStringAsFixed(1)}%',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          if (_streetNames.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Streets (${_streetNames.length}): ${_streetNames.take(6).join(', ')}'
                              '${_streetNames.length > 6 ? '...' : ''}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: FlutterMap(
              options: MapOptions(
                initialCenter: center,
                initialZoom: 14,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.streetstracker.mobile',
                ),
                if (_routePoints.isNotEmpty)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: _routePoints,
                        strokeWidth: 4.5,
                        color: Colors.blueAccent,
                      ),
                    ],
                  ),
                if (_routePoints.isNotEmpty)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: _routePoints.first,
                        width: 32,
                        height: 32,
                        child: const Icon(Icons.play_arrow, color: Colors.green, size: 28),
                      ),
                      Marker(
                        point: _routePoints.last,
                        width: 32,
                        height: 32,
                        child: const Icon(Icons.flag, color: Colors.red, size: 26),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
