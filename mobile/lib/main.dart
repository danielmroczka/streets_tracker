import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'models/street_coverage.dart';

void main() {
  runApp(const StreetsTrackerApp());
}

class StreetsTrackerApp extends StatelessWidget {
  const StreetsTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Streets Tracker',
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      home: const StreetCheckPage(),
    );
  }
}

class StreetCheckPage extends StatefulWidget {
  const StreetCheckPage({super.key});

  @override
  State<StreetCheckPage> createState() => _StreetCheckPageState();
}

class _StreetCheckPageState extends State<StreetCheckPage> {
  // Default coordinates from the sample Warsaw GPX file
  final _latController = TextEditingController(text: '52.224522');
  final _lonController = TextEditingController(text: '20.961315');

  static const _baseUrl = 'http://localhost:8080/api/v1';

  bool _loading = false;
  String? _error;
  StreetCoverage? _currentStreet;
  List<StreetCoverage> _nearbyStreets = const [];

  @override
  void dispose() {
    _latController.dispose();
    _lonController.dispose();
    super.dispose();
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
      // Run both HTTP requests concurrently with Future.wait
      final responses = await Future.wait([
        http.get(Uri.parse('$_baseUrl/streets/current?lat=$lat&lon=$lon')),
        http.get(Uri.parse('$_baseUrl/streets/nearby?lat=$lat&lon=$lon&radius=300')),
      ]);

      final currentRes = responses[0];
      final nearbyRes = responses[1];

      StreetCoverage? current;
      if (currentRes.statusCode == 200) {
        current = StreetCoverage.fromJson(
          jsonDecode(currentRes.body) as Map<String, dynamic>,
        );
      }

      List<StreetCoverage> nearby = const [];
      if (nearbyRes.statusCode == 200) {
        final list = jsonDecode(nearbyRes.body) as List<dynamic>;
        nearby = list
            .map((e) => StreetCoverage.fromJson(e as Map<String, dynamic>))
            .toList();
      }

      setState(() {
        _currentStreet = current;
        _nearbyStreets = nearby;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Backend error: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Streets Tracker')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _latController,
                    decoration: const InputDecoration(labelText: 'Latitude'),
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _lonController,
                    decoration: const InputDecoration(labelText: 'Longitude'),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: _loading ? null : _checkStreets,
                  icon: const Icon(Icons.search),
                  label: const Text('Check Street'),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _useLiveGps,
                  icon: const Icon(Icons.my_location),
                  label: const Text('Use GPS'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Colors.red)),
            if (_currentStreet != null) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Current: ${_currentStreet!.streetName}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: _currentStreet!.coveredRatio),
                      const SizedBox(height: 8),
                      Text(
                        '${_currentStreet!.coveredPercent}% covered '
                        '(${_currentStreet!.coveredLengthM.round()}m / '
                        '${_currentStreet!.totalLengthM.round()}m) — '
                        '${_currentStreet!.remainingLengthM.round()}m left',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              'Nearby Streets (${_nearbyStreets.length})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: _nearbyStreets.length,
                itemBuilder: (context, index) {
                  final s = _nearbyStreets[index];
                  return ListTile(
                    title: Text(s.streetName),
                    subtitle: Text(
                      '${s.coveredPercent}% covered • '
                      '${s.remainingLengthM.round()}m left',
                    ),
                    trailing: Text('${s.distanceToUserM?.round() ?? 0}m'),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
