import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'activity_map_page.dart';
import 'models/activity_summary.dart';
import 'models/city_coverage.dart';
import 'models/street_coverage.dart';

const String apiBaseUrl = 'http://localhost:8080/api/v1';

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
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;

  static const _pages = [
    ActivitiesPage(),
    StreetCheckPage(),
    CitiesPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _pages[_selectedIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) => setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.directions_walk),
            label: 'Activities',
          ),
          NavigationDestination(
            icon: Icon(Icons.my_location),
            label: 'Street Check',
          ),
          NavigationDestination(
            icon: Icon(Icons.location_city),
            label: 'Cities',
          ),
        ],
      ),
    );
  }
}

class StreetCheckPage extends StatefulWidget {
  const StreetCheckPage({super.key});

  @override
  State<StreetCheckPage> createState() => _StreetCheckPageState();
}

class _StreetCheckPageState extends State<StreetCheckPage> {
  final _latController = TextEditingController(text: '52.224522');
  final _lonController = TextEditingController(text: '20.961315');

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
      final responses = await Future.wait([
        http.get(Uri.parse('$apiBaseUrl/streets/current?lat=$lat&lon=$lon')),
        http.get(Uri.parse('$apiBaseUrl/streets/nearby?lat=$lat&lon=$lon&radius=300')),
      ]);

      StreetCoverage? current;
      if (responses[0].statusCode == 200) {
        current = StreetCoverage.fromJson(
          jsonDecode(responses[0].body) as Map<String, dynamic>,
        );
      }

      List<StreetCoverage> nearby = const [];
      if (responses[1].statusCode == 200) {
        final list = jsonDecode(responses[1].body) as List<dynamic>;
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
      appBar: AppBar(title: const Text('Streets Tracker — Check')),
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

class ActivitiesPage extends StatefulWidget {
  const ActivitiesPage({super.key});

  @override
  State<ActivitiesPage> createState() => _ActivitiesPageState();
}

class _ActivitiesPageState extends State<ActivitiesPage> {
  bool _loading = false;
  String? _statusMessage;
  List<ActivitySummary> _activities = const [];
  final Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _loadActivities();
  }

  Future<void> _loadActivities() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/activities'));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _activities = list
              .map((e) => ActivitySummary.fromJson(e as Map<String, dynamic>))
              .toList();
          _selectedIds.clear();
        });
      }
    } catch (e) {
      setState(() => _statusMessage = 'Error loading activities: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _uploadGpxFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gpx', 'gz'],
    );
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
      for (final file in files) {
        final bytes = await file.readAsBytes();
        request.files.add(http.MultipartFile.fromBytes(
          'files',
          bytes,
          filename: file.name,
        ));
      }
      final streamed = await request.send();
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200) {
        final summary = jsonDecode(body) as Map<String, dynamic>;
        setState(() {
          _statusMessage =
              'Imported: ${summary['imported']}, Duplicates: ${summary['skippedDuplicates']}, Invalid: ${summary['skippedInvalid']}';
        });
        await _loadActivities();
      } else {
        setState(() => _statusMessage = 'Upload failed (${streamed.statusCode})');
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
        headers: {'Content-Type': 'application/json'},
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Activities (${_activities.length})'),
        actions: [
          if (_selectedIds.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete),
              tooltip: 'Delete selected',
              onPressed: _loading ? null : _deleteSelected,
            ),
          IconButton(
            icon: const Icon(Icons.upload_file),
            tooltip: 'Upload GPX files',
            onPressed: _loading ? null : _uploadGpxFiles,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _loadActivities,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_statusMessage!),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: _activities.length,
              itemBuilder: (context, index) {
                final act = _activities[index];
                final checked = _selectedIds.contains(act.id);
                final km = ((act.distanceM ?? 0) / 1000).toStringAsFixed(2);
                return ListTile(
                  leading: Checkbox(
                    value: checked,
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
                  title: Text(act.name ?? 'Activity #${act.id}'),
                  subtitle: Text(
                    '${act.activityType ?? 'unknown'} • $km km • ${act.startedAt?.toLocal().toString().split('.').first ?? ''}',
                  ),
                  trailing: const Icon(Icons.map_outlined),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ActivityMapPage(
                          activity: act,
                          apiBaseUrl: apiBaseUrl,
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class CitiesPage extends StatefulWidget {
  const CitiesPage({super.key});

  @override
  State<CitiesPage> createState() => _CitiesPageState();
}

class _CitiesPageState extends State<CitiesPage> {
  bool _loading = false;
  String? _statusMessage;
  List<CityCoverage> _cities = const [];

  @override
  void initState() {
    super.initState();
    _loadCities();
  }

  Future<void> _loadCities() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    try {
      final res = await http.get(Uri.parse('$apiBaseUrl/cities/coverage'));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _cities = list
              .map((e) => CityCoverage.fromJson(e as Map<String, dynamic>))
              .toList();
        });
      }
    } catch (e) {
      setState(() => _statusMessage = 'Error loading cities: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _recalculate() async {
    setState(() {
      _loading = true;
      _statusMessage = 'Recalculating coverage...';
    });
    try {
      final res = await http.post(Uri.parse('$apiBaseUrl/coverage/recalculate'));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() => _statusMessage = 'Updated ${data['segmentsUpdated']} segments');
        await _loadCities();
      }
    } catch (e) {
      setState(() => _statusMessage = 'Recalculate error: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cities Coverage'),
        actions: [
          IconButton(
            icon: const Icon(Icons.calculate),
            tooltip: 'Recalculate coverage',
            onPressed: _loading ? null : _recalculate,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _loadCities,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_statusMessage!),
            ),
          Expanded(
            child: _cities.isEmpty
                ? const Center(child: Text('No cities imported yet.'))
                : ListView.builder(
                    itemCount: _cities.length,
                    itemBuilder: (context, index) {
                      final c = _cities[index];
                      final totalKm = (c.totalLengthM / 1000).toStringAsFixed(1);
                      final coveredKm = (c.coveredLengthM / 1000).toStringAsFixed(1);
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${c.cityName}${c.country != null ? ', ${c.country}' : ''}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                              LinearProgressIndicator(value: c.coveredRatio),
                              const SizedBox(height: 8),
                              Text(
                                '${c.coveredPercent}% • $coveredKm / $totalKm km • ${c.totalStreets} streets',
                              ),
                            ],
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
