import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'gpx_downloader_stub.dart' if (dart.library.js_interop) 'gpx_downloader_web.dart';

class RoutePlannerPage extends StatefulWidget {
  const RoutePlannerPage({
    super.key,
    required this.apiBaseUrl,
    this.targetPlaceNotifier,
  });

  final String apiBaseUrl;
  final ValueNotifier<String?>? targetPlaceNotifier;

  @override
  State<RoutePlannerPage> createState() => _RoutePlannerPageState();
}

class _RoutePlannerPageState extends State<RoutePlannerPage> {
  final _startLatController = TextEditingController(text: '52.2297');
  final _startLonController = TextEditingController(text: '21.0122');
  final _endLatController = TextEditingController();
  final _endLonController = TextEditingController();
  final _startDisplayController = TextEditingController(text: '52.22970, 21.01220');
  final _endDisplayController = TextEditingController();
  final _addressController = TextEditingController();
  final _mapController = MapController();

  double _targetKm = 5.0;
  int _variant = 0;
  String _pickMode = 'start';
  String _optimizeMode = 'complete';
  bool _showCoords = false;
  bool _showWalkedRoads = false;
  bool _loading = false;
  bool _geocoding = false;
  Timer? _autocompleteTimer;
  List<({String label, double lat, double lon})> _addressSuggestions = [];
  final List<({String label, double lat, double lon})> _savedPoints = [
    (label: 'Warsaw Center', lat: 52.2297, lon: 21.0122),
  ];
  String? _error;
  final List<LatLng> _waypoints = [];
  int? _movingWaypointIndex;
  List<List<LatLng>> _walkedSegments = [];

  final List<Map<String, dynamic>> _routeHistory = [];
  int _historyIndex = -1;

  void _resetRouteHistory() {
    _routeHistory.clear();
    _historyIndex = -1;
    _variant = 0;
  }

  double? _totalDistanceKm;
  double? _newCoverageKm;
  double? _repetitionKm;
  double? _newCoverageRatio;
  List<String> _completedStreets = [];
  List<String> _progressedStreetDetails = [];
  List<LatLng> _routePoints = [];
  List<({List<LatLng> points, bool isRepetition})> _routeSegments = [];
  Map<String, LatLng> _streetCenters = {};
  Map<String, List<List<LatLng>>> _streetPolylines = {};
  String? _selectedStreetName;

  @override
  void initState() {
    super.initState();
    widget.targetPlaceNotifier?.addListener(_onTargetPlaceChanged);
  }

  void _onTargetPlaceChanged() {
    final place = widget.targetPlaceNotifier?.value;
    if (place != null && place.isNotEmpty) {
      _addressController.text = place;
      _pickMode = 'start';
      _geocodeAndSetPoint();
    }
  }

  @override
  void dispose() {
    widget.targetPlaceNotifier?.removeListener(_onTargetPlaceChanged);
    _startLatController.dispose();
    _startLonController.dispose();
    _endLatController.dispose();
    _endLonController.dispose();
    _startDisplayController.dispose();
    _endDisplayController.dispose();
    _addressController.dispose();
    _autocompleteTimer?.cancel();
    super.dispose();
  }

  void _onAddressChanged(String value) {
    _autocompleteTimer?.cancel();
    final q = value.trim();
    if (q.length < 3) {
      if (_addressSuggestions.isNotEmpty) {
        setState(() => _addressSuggestions = []);
      }
      return;
    }
    _autocompleteTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': q,
          'format': 'json',
          'limit': '5',
        });
        final res = await http.get(
          uri,
          headers: {'User-Agent': 'com.streetstracker.mobile'},
        );
        if (res.statusCode == 200 && mounted) {
          final list = jsonDecode(res.body) as List<dynamic>;
          final refPoint = _mapController.camera.center;
          const dist = Distance();
          final parsed = list
              .map((e) => (
                    label: (e['display_name'] ?? '').toString(),
                    lat: double.parse(e['lat'].toString()),
                    lon: double.parse(e['lon'].toString()),
                  ))
              .toList();
          parsed.sort((a, b) {
            final da = dist.as(LengthUnit.Meter, refPoint, LatLng(a.lat, a.lon));
            final db = dist.as(LengthUnit.Meter, refPoint, LatLng(b.lat, b.lon));
            return da.compareTo(db);
          });
          setState(() {
            _addressSuggestions = parsed;
          });
        }
      } catch (_) {}
    });
  }

  void _applyPoint(double lat, double lon, {String? label}) {
    final point = LatLng(lat, lon);
    final coordsText = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';
    final displayText = label != null && label.isNotEmpty ? '$label ($coordsText)' : coordsText;
    setState(() {
      if (_pickMode == 'end') {
        _endLatController.text = lat.toStringAsFixed(5);
        _endLonController.text = lon.toStringAsFixed(5);
        _endDisplayController.text = displayText;
      } else {
        _startLatController.text = lat.toStringAsFixed(5);
        _startLonController.text = lon.toStringAsFixed(5);
        _startDisplayController.text = displayText;
      }
      _addressSuggestions = [];
      _resetRouteHistory();
    });
    _mapController.move(point, 14);
    if (_showWalkedRoads) {
      _loadWalkedSegments();
    }
  }

  Future<void> _loadWalkedSegments() async {
    final lat = double.tryParse(_startLatController.text.trim());
    final lon = double.tryParse(_startLonController.text.trim());
    if (lat == null || lon == null) return;
    try {
      final uri = Uri.parse('${widget.apiBaseUrl}/routes/walked-segments').replace(
        queryParameters: {
          'lat': lat.toString(),
          'lon': lon.toString(),
          'radiusM': '2500',
        },
      );
      final res = await http.get(uri);
      if (res.statusCode == 200 && mounted) {
        final raw = jsonDecode(res.body) as List<dynamic>;
        final segs = raw
            .map((line) => (line as List<dynamic>)
                .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                .toList())
            .where((line) => line.length >= 2)
            .toList();
        setState(() => _walkedSegments = segs);
      }
    } catch (_) {}
  }

  void _saveCurrentStartPoint() {
    final lat = double.tryParse(_startLatController.text.trim());
    final lon = double.tryParse(_startLonController.text.trim());
    if (lat == null || lon == null) return;
    final label = _addressController.text.trim().isNotEmpty
        ? _addressController.text.trim().split(',').first
        : '${lat.toStringAsFixed(3)}, ${lon.toStringAsFixed(3)}';
    setState(() {
      _savedPoints.removeWhere((p) => (p.lat - lat).abs() < 0.0005 && (p.lon - lon).abs() < 0.0005);
      _savedPoints.insert(0, (label: label, lat: lat, lon: lon));
      if (_savedPoints.length > 5) _savedPoints.removeLast();
    });
  }

  Future<void> _geocodeAndSetPoint() async {
    final query = _addressController.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _geocoding = true;
      _error = null;
    });

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query,
        'format': 'json',
        'limit': '1',
      });
      final res = await http.get(
        uri,
        headers: {'User-Agent': 'com.streetstracker.mobile'},
      );
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final list = jsonDecode(res.body) as List<dynamic>;
      if (list.isEmpty) {
        setState(() => _error = 'Address not found: $query');
        return;
      }
      final first = list.first as Map<String, dynamic>;
      final lat = double.parse(first['lat'].toString());
      final lon = double.parse(first['lon'].toString());
      _applyPoint(lat, lon, label: query);
    } catch (e) {
      setState(() => _error = 'Failed to geocode address: $e');
    } finally {
      if (mounted) {
        setState(() => _geocoding = false);
      }
    }
  }

  Future<void> _useCurrentGps({bool forEnd = false}) async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        setState(() => _error = 'Location permission denied.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition();
      final coords = '${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      setState(() {
        if (forEnd) {
          _endLatController.text = pos.latitude.toStringAsFixed(5);
          _endLonController.text = pos.longitude.toStringAsFixed(5);
          _endDisplayController.text = 'GPS ($coords)';
        } else {
          _startLatController.text = pos.latitude.toStringAsFixed(5);
          _startLonController.text = pos.longitude.toStringAsFixed(5);
          _startDisplayController.text = 'GPS ($coords)';
        }
        _error = null;
        _resetRouteHistory();
      });
      _mapController.move(LatLng(pos.latitude, pos.longitude), 14);
      if (_showWalkedRoads) _loadWalkedSegments();
    } catch (e) {
      setState(() => _error = 'Failed to get GPS position: $e');
    }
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
        'variant': _variant.toString(),
        'mode': _optimizeMode,
        if (_waypoints.isNotEmpty)
          'waypoints': _waypoints
              .map((w) => '${w.latitude.toStringAsFixed(5)},${w.longitude.toStringAsFixed(5)}')
              .join(';'),
        if (endLat != null && endLon != null) ...{
          'endLat': endLat.toString(),
          'endLon': endLon.toString(),
        },
      };

      final uri = Uri.parse('${widget.apiBaseUrl}/routes/optimize')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      _applyRouteData(data, pushHistory: true);
    } catch (e) {
      setState(() => _error = 'Failed to optimize route: $e');
    } finally {
      setState(() => _loading = false);
    }
  }

  void _applyRouteData(Map<String, dynamic> data, {required bool pushHistory}) {
    final rawPoints = (data['points'] as List<dynamic>? ?? []);
    final points = rawPoints
        .map((p) => LatLng(
              (p['lat'] as num).toDouble(),
              (p['lon'] as num).toDouble(),
            ))
        .toList();

    setState(() {
      if (pushHistory) {
        if (_historyIndex < _routeHistory.length - 1) {
          _routeHistory.removeRange(_historyIndex + 1, _routeHistory.length);
        }
        _routeHistory.add(data);
        _historyIndex = _routeHistory.length - 1;
      }
      _totalDistanceKm = (data['totalDistanceKm'] as num?)?.toDouble();
      _newCoverageKm = (data['newCoverageKm'] as num?)?.toDouble();
      _repetitionKm = (data['repetitionKm'] as num?)?.toDouble();
      _newCoverageRatio = (data['newCoverageRatio'] as num?)?.toDouble();
      _completedStreets = (data['completedStreets'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList();
      _progressedStreetDetails = (data['progressedStreetDetails'] as List<dynamic>? ?? [])
          .map((e) {
            final before = (e['beforePct'] as num?)?.toInt() ?? 0;
            final after = (e['afterPct'] as num?)?.toInt() ?? 0;
            final delta = (after - before).clamp(0, 100);
            return '${e['name']}||+$delta%';
          })
          .toList();
      _routeSegments = (data['segments'] as List<dynamic>? ?? [])
          .map((seg) => (
                points: (seg['points'] as List<dynamic>? ?? [])
                    .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                    .toList(),
                isRepetition: seg['isRepetition'] == true,
              ))
          .where((seg) => seg.points.length >= 2)
          .toList();
      _routePoints = points;
      final rawCenters = data['streetCenters'] as Map<String, dynamic>? ?? {};
      _streetCenters = rawCenters.map(
        (k, v) => MapEntry(
          k,
          LatLng((v['lat'] as num).toDouble(), (v['lon'] as num).toDouble()),
        ),
      );
      final rawPolylines = data['streetPolylines'] as Map<String, dynamic>? ?? {};
      _streetPolylines = rawPolylines.map(
        (k, v) => MapEntry(
          k,
          (v as List<dynamic>)
              .map((line) => (line as List<dynamic>)
                  .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                  .toList())
              .where((line) => line.length >= 2)
              .toList(),
        ),
      );
      _selectedStreetName = null;
    });
  }

  Future<void> _evaluateCustomRoute() async {
    if (_routePoints.length < 2) return;
    try {
      final res = await http.post(
        Uri.parse('${widget.apiBaseUrl}/routes/evaluate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'points': _routePoints
              .map((p) => {'lat': p.latitude, 'lon': p.longitude})
              .toList(),
        }),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _totalDistanceKm = (data['totalDistanceKm'] as num?)?.toDouble();
          _newCoverageKm = (data['newCoverageKm'] as num?)?.toDouble();
          _repetitionKm = (data['repetitionKm'] as num?)?.toDouble();
          _newCoverageRatio = (data['newCoverageRatio'] as num?)?.toDouble();
          _completedStreets = (data['completedStreets'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .toList();
          _progressedStreetDetails = (data['progressedStreetDetails'] as List<dynamic>? ?? [])
              .map((e) {
                final before = (e['beforePct'] as num?)?.toInt() ?? 0;
                final after = (e['afterPct'] as num?)?.toInt() ?? 0;
                final delta = (after - before).clamp(0, 100);
                return '${e['name']}||+$delta%';
              })
              .toList();
        });
      }
    } catch (_) {}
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
      appBar: AppBar(
        title: const Text('Route Optimizer'),
        actions: [
          IconButton(
            icon: Icon(_showCoords ? Icons.expand_less : Icons.tune),
            tooltip: _showCoords ? 'Hide coordinates' : 'Edit coordinates',
            onPressed: () => setState(() => _showCoords = !_showCoords),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(
              children: [
                if (_showCoords) ...[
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
                  const SizedBox(height: 6),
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
                  const SizedBox(height: 6),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _addressController,
                        decoration: InputDecoration(
                          hintText: _pickMode == 'end'
                              ? 'Search End address or place...'
                              : 'Search Start address or place...',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        textInputAction: TextInputAction.search,
                        onChanged: _onAddressChanged,
                        onSubmitted: (_) => _geocodeAndSetPoint(),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filledTonal(
                      onPressed: _geocoding ? null : _geocodeAndSetPoint,
                      tooltip: 'Set ${_pickMode == 'end' ? 'End' : 'Start'} from address',
                      icon: _geocoding
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.search, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (_addressSuggestions.isNotEmpty) ...[
                  Container(
                    constraints: const BoxConstraints(maxHeight: 150),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      border: Border.all(color: Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _addressSuggestions.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = _addressSuggestions[index];
                        return ListTile(
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          leading: const Icon(Icons.place, size: 16),
                          title: Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onTap: () {
                            final shortLabel = item.label.split(',').first;
                            _addressController.text = shortLabel;
                            _applyPoint(item.lat, item.lon, label: shortLabel);
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                SizedBox(
                  height: 30,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.bookmark_add_outlined, size: 14),
                        label: const Text('Save Start', style: TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                        onPressed: _saveCurrentStartPoint,
                      ),
                      const SizedBox(width: 6),
                      for (final pt in _savedPoints) ...[
                        ActionChip(
                          avatar: const Icon(Icons.bookmark, size: 14),
                          label: Text(pt.label, style: const TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _applyPoint(pt.lat, pt.lon),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final hasEnd = _endLatController.text.trim().isNotEmpty || _pickMode == 'end';
                    final isWide = constraints.maxWidth >= 700;
                    final startField = TextField(
                      controller: _startDisplayController,
                      readOnly: true,
                      onTap: () => setState(() => _pickMode = 'start'),
                      decoration: InputDecoration(
                        labelText: 'Start (tap map or search)',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: IconButton(
                          icon: const Icon(Icons.my_location, size: 18),
                          tooltip: 'Use current GPS as Start',
                          onPressed: () => _useCurrentGps(forEnd: false),
                        ),
                      ),
                    );
                    final endField = TextField(
                      controller: _endDisplayController,
                      readOnly: true,
                      onTap: () => setState(() => _pickMode = 'end'),
                      decoration: InputDecoration(
                        labelText: 'End (optional)',
                        hintText: 'Tap map or search to set End',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: IconButton(
                          icon: const Icon(Icons.my_location, size: 18),
                          tooltip: 'Use current GPS as End',
                          onPressed: () => _useCurrentGps(forEnd: true),
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          tooltip: 'Clear End (finish anywhere)',
                          onPressed: () => setState(() {
                            _endLatController.clear();
                            _endLonController.clear();
                            _endDisplayController.clear();
                            if (_pickMode == 'end') _pickMode = 'start';
                            _resetRouteHistory();
                          }),
                        ),
                      ),
                    );
                    if (isWide && hasEnd) {
                      return Row(
                        children: [
                          Expanded(child: startField),
                          const SizedBox(width: 8),
                          Expanded(child: endField),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        startField,
                        if (hasEnd) ...[
                          const SizedBox(height: 6),
                          endField,
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Start'),
                      selected: _pickMode == 'start',
                      onSelected: (_) => setState(() {
                        _pickMode = 'start';
                        _movingWaypointIndex = null;
                      }),
                      visualDensity: VisualDensity.compact,
                    ),
                    ChoiceChip(
                      label: Text(
                        _endLatController.text.trim().isNotEmpty ? 'End (set)' : '+ End (optional)',
                      ),
                      selected: _pickMode == 'end',
                      onSelected: (_) => setState(() {
                        _pickMode = 'end';
                        _movingWaypointIndex = null;
                      }),
                      visualDensity: VisualDensity.compact,
                    ),
                    ChoiceChip(
                      label: Text(_waypoints.isEmpty ? 'Waypoint' : 'Waypoint (${_waypoints.length})'),
                      selected: _pickMode == 'waypoint',
                      onSelected: (_) => setState(() => _pickMode = 'waypoint'),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (_waypoints.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.clear_all, size: 18),
                        tooltip: 'Clear all waypoints',
                        onPressed: () => setState(() {
                          _waypoints.clear();
                          _movingWaypointIndex = null;
                          _resetRouteHistory();
                        }),
                      ),
                    ChoiceChip(
                      label: const Text('Edit'),
                      selected: _pickMode == 'edit',
                      onSelected: (_) => setState(() => _pickMode = 'edit'),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (_pickMode == 'edit' && _routePoints.length > 2)
                      IconButton(
                        icon: const Icon(Icons.undo, size: 18),
                        tooltip: 'Undo last point',
                        onPressed: () {
                          setState(() => _routePoints.removeLast());
                          _evaluateCustomRoute();
                        },
                      ),
                    FilterChip(
                      avatar: const Icon(Icons.layers_outlined, size: 15),
                      label: const Text('Walked roads'),
                      selected: _showWalkedRoads,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) {
                        setState(() => _showWalkedRoads = v);
                        if (v) _loadWalkedSegments();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Complete streets'),
                      selected: _optimizeMode == 'complete',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() {
                        _optimizeMode = 'complete';
                        _resetRouteHistory();
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Fill local area'),
                      selected: _optimizeMode == 'local',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() {
                        _optimizeMode = 'local';
                        _resetRouteHistory();
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Min repeat'),
                      selected: _optimizeMode == 'no_repeat',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() {
                        _optimizeMode = 'no_repeat';
                        _resetRouteHistory();
                      }),
                    ),
                    const SizedBox(width: 6),
                    for (final kmPreset in const [3.0, 5.0, 10.0, 15.0, 20.0, 25.0])
                      ChoiceChip(
                        label: Text('${kmPreset.toInt()} km'),
                        selected: (_targetKm - kmPreset).abs() < 0.05,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() {
                          _targetKm = kmPreset;
                          _resetRouteHistory();
                        }),
                      ),
                    Text('${_targetKm.toStringAsFixed(1)} km', style: const TextStyle(fontWeight: FontWeight.w600)),
                    SizedBox(
                      width: 150,
                      child: Slider(
                        value: _targetKm,
                        min: 1.0,
                        max: 25.0,
                        divisions: 48,
                        label: '${_targetKm.toStringAsFixed(1)} km',
                        onChanged: (v) => setState(() {
                          _targetKm = v;
                          _resetRouteHistory();
                        }),
                      ),
                    ),
                    if (_routeHistory.length > 1) ...[
                      IconButton(
                        icon: const Icon(Icons.arrow_back, size: 18),
                        tooltip: 'Previous route',
                        onPressed: _historyIndex > 0
                            ? () {
                                _historyIndex--;
                                _applyRouteData(_routeHistory[_historyIndex], pushHistory: false);
                              }
                            : null,
                      ),
                      Text('${_historyIndex + 1}/${_routeHistory.length}', style: const TextStyle(fontSize: 12)),
                      IconButton(
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        tooltip: 'Next route',
                        onPressed: _historyIndex < _routeHistory.length - 1
                            ? () {
                                _historyIndex++;
                                _applyRouteData(_routeHistory[_historyIndex], pushHistory: false);
                              }
                            : null,
                      ),
                    ],
                    if (_totalDistanceKm != null)
                      IconButton(
                        icon: const Icon(Icons.shuffle, size: 20),
                        tooltip: 'Try another variant',
                        onPressed: _loading
                            ? null
                            : () {
                                _variant++;
                                _optimizeRoute();
                              },
                      ),
                    FilledButton.icon(
                      onPressed: _loading
                          ? null
                          : () {
                              if (_totalDistanceKm != null) {
                                _variant++;
                              } else {
                                _variant = 0;
                              }
                              _optimizeRoute();
                            },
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
                if (_movingWaypointIndex != null && _movingWaypointIndex! < _waypoints.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Material(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.open_with, size: 16),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Waypoint ${_movingWaypointIndex! + 1} selected — tap map to move it',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => setState(() {
                                _waypoints.removeAt(_movingWaypointIndex!);
                                _movingWaypointIndex = null;
                                _resetRouteHistory();
                              }),
                              icon: const Icon(Icons.delete_outline, size: 16),
                              label: const Text('Delete'),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () => setState(() => _movingWaypointIndex = null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(),
                        SizedBox(height: 4),
                        Text(
                          'Querying street network and optimizing route...',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: center,
                initialZoom: 14,
                onTap: (_, point) {
                  if (_movingWaypointIndex != null && _movingWaypointIndex! < _waypoints.length) {
                    setState(() {
                      _waypoints[_movingWaypointIndex!] = point;
                      _movingWaypointIndex = null;
                      _resetRouteHistory();
                    });
                    return;
                  }
                  if (_pickMode == 'edit') {
                    setState(() => _routePoints = [..._routePoints, point]);
                    _evaluateCustomRoute();
                    return;
                  }
                  final coordsText = '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
                  setState(() {
                    _resetRouteHistory();
                    if (_pickMode == 'start') {
                      _startLatController.text = point.latitude.toStringAsFixed(5);
                      _startLonController.text = point.longitude.toStringAsFixed(5);
                      _startDisplayController.text = coordsText;
                    } else if (_pickMode == 'waypoint') {
                      _waypoints.add(point);
                    } else {
                      _endLatController.text = point.latitude.toStringAsFixed(5);
                      _endLonController.text = point.longitude.toStringAsFixed(5);
                      _endDisplayController.text = coordsText;
                    }
                  });
                  if (_pickMode == 'start' && _showWalkedRoads) {
                    _loadWalkedSegments();
                  }
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.streetstracker.mobile',
                ),
                if (_showWalkedRoads && _walkedSegments.isNotEmpty)
                  PolylineLayer(
                    polylines: _walkedSegments
                        .map((pts) => Polyline(
                              points: pts,
                              strokeWidth: 3.5,
                              color: Colors.teal.withValues(alpha: 0.55),
                            ))
                        .toList(),
                  ),
                if (_routeSegments.isNotEmpty)
                  PolylineLayer(
                    polylines: _routeSegments
                        .map((seg) => Polyline(
                              points: seg.points,
                              strokeWidth: 4.5,
                              color: seg.isRepetition ? Colors.redAccent : Colors.blueAccent,
                            ))
                        .toList(),
                  )
                else if (_routePoints.isNotEmpty)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: _routePoints,
                        strokeWidth: 4.5,
                        color: Colors.blueAccent,
                      ),
                    ],
                  ),
                if (_selectedStreetName != null &&
                    (_streetPolylines[_selectedStreetName]?.isNotEmpty ?? false))
                  PolylineLayer(
                    polylines: _streetPolylines[_selectedStreetName]!
                        .map((pts) => Polyline(
                              points: pts,
                              strokeWidth: 8.5,
                              color: Colors.amberAccent,
                            ))
                        .toList(),
                  ),
                MarkerLayer(
                  markers: [
                    for (int i = 0; i < _waypoints.length; i++)
                      Marker(
                        point: _waypoints[i],
                        width: 30,
                        height: 30,
                        child: Tooltip(
                          message: 'Waypoint ${i + 1} (tap to move or delete)',
                          child: GestureDetector(
                            onTap: () => setState(() {
                              _movingWaypointIndex = _movingWaypointIndex == i ? null : i;
                            }),
                            child: Container(
                              decoration: BoxDecoration(
                                color: _movingWaypointIndex == i ? Colors.amber.shade700 : Colors.deepPurple,
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '${i + 1}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_routePoints.length >= 2)
                      for (int i = 1; i < _routePoints.length; i += math.max(1, _routePoints.length ~/ 12))
                        Marker(
                          point: _routePoints[i],
                          width: 20,
                          height: 20,
                          child: Transform.rotate(
                            angle: math.atan2(
                              _routePoints[i].longitude - _routePoints[i - 1].longitude,
                              _routePoints[i].latitude - _routePoints[i - 1].latitude,
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.navigation, color: Colors.white, size: 13),
                            ),
                          ),
                        ),
                    if (double.tryParse(_startLatController.text) != null &&
                        double.tryParse(_startLonController.text) != null)
                      Marker(
                        point: LatLng(
                          double.parse(_startLatController.text),
                          double.parse(_startLonController.text),
                        ),
                        width: 36,
                        height: 36,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.green,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Icon(Icons.play_arrow, color: Colors.white, size: 22),
                        ),
                      ),
                    if (double.tryParse(_endLatController.text) != null &&
                        double.tryParse(_endLonController.text) != null)
                      Marker(
                        point: LatLng(
                          double.parse(_endLatController.text),
                          double.parse(_endLonController.text),
                        ),
                        width: 36,
                        height: 36,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Icon(Icons.flag, color: Colors.white, size: 20),
                        ),
                      )
                    else if (_routePoints.isNotEmpty)
                      Marker(
                        point: _routePoints.last,
                        width: 36,
                        height: 36,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Icon(Icons.flag, color: Colors.white, size: 20),
                        ),
                      ),
                  ],
                ),
              ],
            ),
                      if (_routePoints.isNotEmpty || _showWalkedRoads)
                        Positioned(
                          left: 10,
                          bottom: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_routePoints.isNotEmpty) ...[
                                  const SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: Colors.blueAccent),
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'New coverage',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                  const SizedBox(width: 10),
                                  const SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: Colors.redAccent),
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Repetition',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                ],
                                if (_showWalkedRoads) ...[
                                  if (_routePoints.isNotEmpty) const SizedBox(width: 10),
                                  const SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: Colors.teal),
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Walked',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_totalDistanceKm != null)
                  SizedBox(
                    width: 280,
                    child: Card(
                      margin: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_totalDistanceKm!.toStringAsFixed(2)} km  •  New: ${_newCoverageKm!.toStringAsFixed(2)} km',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  'Repeat: ${_repetitionKm!.toStringAsFixed(2)} km  •  ${((_newCoverageRatio ?? 0) * 100).toStringAsFixed(1)}% new',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                if (_routeHistory.length > 1) ...[
                                  const SizedBox(height: 8),
                                  SizedBox(
                                    height: 34,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      itemCount: _routeHistory.length,
                                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                                      itemBuilder: (context, index) {
                                        final item = _routeHistory[index];
                                        final km = (item['totalDistanceKm'] as num?)?.toDouble() ?? 0.0;
                                        final ratio = (item['newCoverageRatio'] as num?)?.toDouble() ?? 0.0;
                                        final completedCount = (item['completedStreets'] as List<dynamic>? ?? []).length;
                                        return ChoiceChip(
                                          label: Text(
                                            'V${index + 1}: ${km.toStringAsFixed(1)}km • ${(ratio * 100).round()}% • +$completedCount',
                                            style: const TextStyle(fontSize: 11),
                                          ),
                                          selected: _historyIndex == index,
                                          visualDensity: VisualDensity.compact,
                                          onSelected: (_) {
                                            setState(() {
                                              _historyIndex = index;
                                              _applyRouteData(item, pushHistory: false);
                                            });
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.tonalIcon(
                                    onPressed: () {
                                      final startLat = double.tryParse(_startLatController.text.trim());
                                      final startLon = double.tryParse(_startLonController.text.trim());
                                      if (startLat == null || startLon == null) return;
                                      final endLat = _endLatController.text.trim().isEmpty
                                          ? null
                                          : double.tryParse(_endLatController.text.trim());
                                      final endLon = _endLonController.text.trim().isEmpty
                                          ? null
                                          : double.tryParse(_endLonController.text.trim());
                                      final uri = Uri.parse('${widget.apiBaseUrl}/routes/optimize/gpx')
                                          .replace(queryParameters: {
                                        'startLat': startLat.toString(),
                                        'startLon': startLon.toString(),
                                        'targetKm': _targetKm.toStringAsFixed(1),
                                        if (endLat != null && endLon != null) ...{
                                          'endLat': endLat.toString(),
                                          'endLon': endLon.toString(),
                                        },
                                      });
                                      downloadGpxUrl(uri.toString());
                                      if (!kIsWeb) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('GPX download URL copied to clipboard'),
                                            duration: Duration(seconds: 3),
                                          ),
                                        );
                                      }
                                    },
                                    icon: const Icon(Icons.download, size: 16),
                                    label: const Text('Export GPX'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              children: [
                                Text(
                                  'Completed streets: ${_completedStreets.length}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                const SizedBox(height: 4),
                                for (final name in _completedStreets)
                                  InkWell(
                                    onTap: () {
                                      setState(() {
                                        _selectedStreetName = _selectedStreetName == name ? null : name;
                                      });
                                      final center = _streetCenters[name];
                                      if (center != null) {
                                        _mapController.move(center, 16);
                                      }
                                    },
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      margin: const EdgeInsets.only(bottom: 2),
                                      decoration: BoxDecoration(
                                        color: _selectedStreetName == name
                                            ? Colors.blueAccent.withValues(alpha: 0.14)
                                            : null,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        '- $name',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: _selectedStreetName == name ? FontWeight.w600 : FontWeight.normal,
                                        ),
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 10),
                                Text(
                                  'Progressed streets: ${_progressedStreetDetails.length}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                const SizedBox(height: 4),
                                for (final detail in _progressedStreetDetails)
                                  InkWell(
                                    onTap: () {
                                      final streetName = detail.split('||').first;
                                      setState(() {
                                        _selectedStreetName = _selectedStreetName == streetName ? null : streetName;
                                      });
                                      final center = _streetCenters[streetName];
                                      if (center != null) {
                                        _mapController.move(center, 16);
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      margin: const EdgeInsets.only(bottom: 2),
                                      decoration: BoxDecoration(
                                        color: _selectedStreetName == detail.split('||').first
                                            ? Colors.blueAccent.withValues(alpha: 0.14)
                                            : null,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '- ${detail.split('||').first}',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: _selectedStreetName == detail.split('||').first
                                                    ? FontWeight.w600
                                                    : FontWeight.normal,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            detail.split('||').last,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.blueAccent,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
