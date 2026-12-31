import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import '../app_config.dart';
import '../models/street_coverage.dart';
import '../services/auth_service.dart';
import '../services/street_cache.dart';
import '../widgets/empty_state.dart';
class StreetCheckPage extends StatefulWidget {
  const StreetCheckPage({super.key});

  @override
  State<StreetCheckPage> createState() => _StreetCheckPageState();
}

class _StreetCheckPageState extends State<StreetCheckPage> {
  final _addressController = TextEditingController();
  final _latController = TextEditingController(text: '52.224522');
  final _lonController = TextEditingController(text: '20.961315');

  bool _loading = false;
  bool _showSidebar = true;
  bool _hasChecked = false;
  String? _error;
  StreetCoverage? _currentStreet;
  List<StreetCoverage> _nearbyStreets = const [];
  final _streetMapController = MapController();
  final _radiusController = TextEditingController(text: '500');
  int _radiusM = 500;
  bool _liveHunt = false;

  void _applyRadiusText({bool triggerCheck = true}) {
    final parsed = int.tryParse(_radiusController.text.trim());
    if (parsed == null) return;
    final clamped = parsed.clamp(50, 20000);
    if (clamped.toString() != _radiusController.text.trim()) {
      _radiusController.text = clamped.toString();
    }
    if (_radiusM != clamped) {
      setState(() => _radiusM = clamped);
    }
    if (triggerCheck) {
      _checkStreets();
    }
  }
  StreamSubscription<Position>? _liveHuntSub;
  Timer? _addressTimer;
  List<({String label, double lat, double lon})> _addressSuggestions = [];
  final Set<int> _selectedStreetIds = {};
  final Map<int, ({List<List<LatLng>> segments, List<List<LatLng>> covered})> _streetGeoms = {};

  Future<void> _fetchStreetGeometry(int streetId) async {
    if (_streetGeoms.containsKey(streetId)) return;
    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/streets/$streetId/geometry'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        List<List<LatLng>> parseList(String key) =>
            (data[key] as List<dynamic>? ?? [])
                .map((seg) => (seg as List<dynamic>)
                    .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                    .toList())
                .where((seg) => seg.length >= 2)
                .toList();
        setState(() {
          _streetGeoms[streetId] = (
            segments: parseList('segments'),
            covered: parseList('coveredSegments'),
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _loadAllNearbyGeometries(List<int> ids) async {
    const batchSize = 6;
    for (int i = 0; i < ids.length; i += batchSize) {
      if (!mounted) return;
      final chunk = ids.sublist(i, (i + batchSize).clamp(0, ids.length));
      await Future.wait(chunk.map(_fetchStreetGeometry));
    }
  }

  Future<void> _toggleStreetSelection(int streetId) async {
    setState(() {
      if (_selectedStreetIds.contains(streetId)) {
        _selectedStreetIds.remove(streetId);
      } else {
        _selectedStreetIds.add(streetId);
      }
    });
    if (_selectedStreetIds.contains(streetId)) {
      await _fetchStreetGeometry(streetId);
    }
  }

  void _onAddressChanged(String value) {
    _addressTimer?.cancel();
    final q = value.trim();
    if (q.length < 3) {
      if (_addressSuggestions.isNotEmpty) {
        setState(() => _addressSuggestions = []);
      }
      return;
    }
    _addressTimer = Timer(const Duration(milliseconds: 400), () async {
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
          final refPoint = _streetMapController.camera.center;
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
          setState(() => _addressSuggestions = parsed);
        }
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _liveHuntSub?.cancel();
    _addressTimer?.cancel();
    _addressController.dispose();
    _latController.dispose();
    _lonController.dispose();
    _radiusController.dispose();
    _streetMapController.dispose();
    super.dispose();
  }

  Future<void> _searchAddress() async {
    final query = _addressController.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final res = await http.get(
        Uri.parse('$apiBaseUrl/geocode?q=${Uri.encodeQueryComponent(query)}'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final lat = (data['lat'] as num).toDouble();
        final lon = (data['lon'] as num).toDouble();
        _latController.text = lat.toStringAsFixed(6);
        _lonController.text = lon.toStringAsFixed(6);
        _addressSuggestions = [];
        _streetMapController.move(LatLng(lat, lon), 15);
        await _checkStreets();
      } else {
        setState(() {
          _error = 'Address not found';
          _loading = false;
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Geocode error: $e';
        _loading = false;
      });
    }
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
      _addressController.text = 'GPS (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)})';
      _addressSuggestions = [];
      _streetMapController.move(LatLng(pos.latitude, pos.longitude), 15);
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
        http.get(
          Uri.parse('$apiBaseUrl/streets/current?lat=$lat&lon=$lon'),
          headers: AuthState.authHeaders(),
        ),
        http.get(
          Uri.parse('$apiBaseUrl/streets/nearby?lat=$lat&lon=$lon&radius=$_radiusM'),
          headers: AuthState.authHeaders(),
        ),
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

      final allIds = <int>[
        if (current != null) current.streetId,
        ...nearby.map((s) => s.streetId),
      ];
      OfflineStreetCache.save(nearby);
      setState(() {
        _hasChecked = true;
        _currentStreet = current;
        _nearbyStreets = nearby;
        _selectedStreetIds
          ..clear()
          ..addAll(allIds);
        _loading = false;
      });
      _loadAllNearbyGeometries(allIds);
    } catch (e) {
      setState(() {
        _error = 'Backend error: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('street_check.title')),
        actions: [
          IconButton(
            icon: Icon(_showSidebar ? Icons.view_sidebar : Icons.view_sidebar_outlined),
            tooltip: _showSidebar ? 'Hide Nearby Streets' : 'Show Nearby Streets',
            onPressed: () => setState(() => _showSidebar = !_showSidebar),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: colorScheme.surfaceContainerLow,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: TextField(
                          controller: _addressController,
                          style: const TextStyle(fontSize: 13),
                          decoration: InputDecoration(
                            labelText: 'Address or tap map',
                            hintText: 'Type address (e.g. Marszałkowska 1)...',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            prefixIcon: IconButton(
                              icon: const Icon(Icons.my_location, size: 18),
                              tooltip: 'Use current GPS',
                              onPressed: _loading ? null : _useLiveGps,
                            ),
                            suffixIcon: _addressController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close, size: 16),
                                    tooltip: 'Clear address',
                                    onPressed: () => setState(() {
                                      _addressController.clear();
                                      _addressSuggestions = [];
                                    }),
                                  )
                                : null,
                          ),
                          textInputAction: TextInputAction.search,
                          onChanged: _onAddressChanged,
                          onSubmitted: (_) => _loading ? null : _searchAddress(),
                        ),
                      ),
                      SizedBox(
                        width: 88,
                        child: Focus(
                          onFocusChange: (hasFocus) {
                            if (!hasFocus) _applyRadiusText(triggerCheck: true);
                          },
                          child: TextField(
                            controller: _radiusController,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              suffixText: 'm',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (v) {
                              final parsed = int.tryParse(v.trim());
                              if (parsed != null && parsed >= 50 && parsed <= 20000) {
                                setState(() => _radiusM = parsed);
                              }
                            },
                            onSubmitted: (_) => _applyRadiusText(triggerCheck: true),
                          ),
                        ),
                      ),
                      FilterChip(
                        label: const Text('Live Hunt'),
                        visualDensity: VisualDensity.compact,
                        selected: _liveHunt,
                        onSelected: (enabled) {
                          _liveHuntSub?.cancel();
                          setState(() => _liveHunt = enabled);
                          if (enabled) {
                            _useLiveGps();
                            _liveHuntSub = Geolocator.getPositionStream(
                              locationSettings: const LocationSettings(distanceFilter: 15),
                            ).listen((pos) {
                              if (!mounted) return;
                              _latController.text = pos.latitude.toStringAsFixed(6);
                              _lonController.text = pos.longitude.toStringAsFixed(6);
                              _addressController.text =
                                  'GPS (${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)})';
                              _streetMapController.move(LatLng(pos.latitude, pos.longitude), 15);
                              _checkStreets();
                            });
                          }
                        },
                      ),
                      FilledButton.icon(
                        onPressed: _loading ? null : _checkStreets,
                        icon: const Icon(Icons.search, size: 17),
                        label: const Text('Check'),
                      ),
                      if (_currentStreet != null && MediaQuery.sizeOf(context).width >= 900)
                        Flexible(
                          child: _buildCurrentStreetCard(context, colorScheme),
                        ),
                    ],
                  ),
                ),
                if (_loading) const LinearProgressIndicator(minHeight: 2),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                    child: Text(_error!, style: TextStyle(color: colorScheme.error, fontSize: 12)),
                  ),
                if (_currentStreet != null && MediaQuery.sizeOf(context).width < 900)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _buildCurrentStreetCard(context, colorScheme),
                    ),
                  ),
                const Divider(height: 1),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 720;
                final mapWidget = Stack(
                  children: [
                    FlutterMap(
                      mapController: _streetMapController,
                      options: MapOptions(
                        initialCenter: LatLng(
                          double.tryParse(_latController.text) ?? 52.2297,
                          double.tryParse(_lonController.text) ?? 21.0122,
                        ),
                        initialZoom: 15,
                        onTap: (_, point) {
                          setState(() {
                            _latController.text = point.latitude.toStringAsFixed(5);
                            _lonController.text = point.longitude.toStringAsFixed(5);
                            _addressController.text =
                                '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
                            _addressSuggestions = [];
                          });
                          _checkStreets();
                        },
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
                          polylines: [
                            for (final id in _selectedStreetIds)
                              if (_streetGeoms[id] != null) ...[
                                for (final seg in _streetGeoms[id]!.segments)
                                  Polyline(points: seg, strokeWidth: 5.0, color: Colors.redAccent),
                                for (final cov in _streetGeoms[id]!.covered)
                                  Polyline(points: cov, strokeWidth: 5.5, color: Colors.green),
                              ],
                          ],
                        ),
                        if (double.tryParse(_latController.text) != null &&
                            double.tryParse(_lonController.text) != null)
                          CircleLayer(
                            circles: [
                              CircleMarker(
                                point: LatLng(
                                  double.parse(_latController.text),
                                  double.parse(_lonController.text),
                                ),
                                radius: _radiusM.toDouble(),
                                useRadiusInMeter: true,
                                color: Colors.lightBlueAccent.withValues(alpha: 0.12),
                                borderColor: Colors.lightBlueAccent,
                                borderStrokeWidth: 2,
                              ),
                            ],
                          ),
                        if (double.tryParse(_latController.text) != null &&
                            double.tryParse(_lonController.text) != null)
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: LatLng(
                                  double.parse(_latController.text),
                                  double.parse(_lonController.text),
                                ),
                                width: 32,
                                height: 32,
                                child: const Icon(Icons.my_location, color: Colors.blueAccent, size: 28),
                              ),
                              Marker(
                                point: const Distance().offset(
                                  LatLng(
                                    double.parse(_latController.text),
                                    double.parse(_lonController.text),
                                  ),
                                  _radiusM.toDouble(),
                                  90,
                                ),
                                width: 112,
                                height: 44,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.resizeLeftRight,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onPanUpdate: (details) {
                                      final lat = double.tryParse(_latController.text.trim()) ?? 0.0;
                                      final zoom = _streetMapController.camera.zoom;
                                      final metersPerPx = 156543.03392 *
                                          math.cos(lat * math.pi / 180.0) /
                                          math.pow(2, zoom.clamp(0, 22));
                                      final deltaM = details.delta.dx * metersPerPx;
                                      final next = (_radiusM + deltaM).round().clamp(50, 20000);
                                      if (next != _radiusM) {
                                        setState(() {
                                          _radiusM = next;
                                          _radiusController.text = '$next';
                                        });
                                      }
                                    },
                                    onPanEnd: (_) => _checkStreets(),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 26,
                                          height: 26,
                                          decoration: BoxDecoration(
                                            color: Colors.lightBlueAccent,
                                            shape: BoxShape.circle,
                                            border: Border.all(color: Colors.white, width: 2),
                                            boxShadow: const [
                                              BoxShadow(color: Colors.black38, blurRadius: 4),
                                            ],
                                          ),
                                          child: const Icon(
                                            Icons.open_in_full,
                                            size: 13,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(alpha: 0.72),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            _radiusM >= 1000
                                                ? '${(_radiusM / 1000).toStringAsFixed(1)} km'
                                                : '$_radiusM m',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    if (_addressSuggestions.isNotEmpty)
                      Positioned(
                        top: 10,
                        left: 10,
                        right: 10,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(10),
                            color: colorScheme.surface,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 380, maxHeight: 170),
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
                                      _addressController.text = item.label.split(',').first;
                                      _latController.text = item.lat.toStringAsFixed(6);
                                      _lonController.text = item.lon.toStringAsFixed(6);
                                      setState(() => _addressSuggestions = []);
                                      _streetMapController.move(LatLng(item.lat, item.lon), 15);
                                      _checkStreets();
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_currentStreet != null && _currentStreet!.coveredRatio >= 0.75)
                      Positioned(
                        top: 10,
                        left: 12,
                        right: 12,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: _currentStreet!.coveredRatio >= 0.995
                                  ? Colors.green.shade800.withValues(alpha: 0.92)
                                  : Colors.amber.shade900.withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _currentStreet!.coveredRatio >= 0.995 ? Icons.check_circle : Icons.flag_circle,
                                  color: Colors.white,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    _currentStreet!.coveredRatio >= 0.995
                                        ? '${_currentStreet!.streetName} — Completed (100%)!'
                                        : '${_currentStreet!.streetName} — Almost done (${(_currentStreet!.coveredRatio * 100).round()}%, ${_currentStreet!.remainingLengthM.round()} m left)',
                                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(width: 14, height: 4, child: ColoredBox(color: Colors.green)),
                            SizedBox(width: 6),
                            Text('Covered', style: TextStyle(color: Colors.white, fontSize: 11)),
                            SizedBox(width: 10),
                            SizedBox(width: 14, height: 4, child: ColoredBox(color: Colors.redAccent)),
                            SizedBox(width: 6),
                            Text('Remaining', style: TextStyle(color: Colors.white, fontSize: 11)),
                          ],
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
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Nearby Streets (${_visibleNearbyStreets.length})',
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            if (_selectedStreetIds.isNotEmpty)
                              TextButton(
                                onPressed: () => setState(() => _selectedStreetIds.clear()),
                                child: const Text('Clear'),
                              )
                            else if (_visibleNearbyStreets.isNotEmpty)
                              TextButton(
                                onPressed: () {
                                  final allIds = <int>[
                                    if (_currentStreet != null) _currentStreet!.streetId,
                                    ..._visibleNearbyStreets.map((s) => s.streetId),
                                  ];
                                  setState(() => _selectedStreetIds.addAll(allIds));
                                  _loadAllNearbyGeometries(allIds);
                                },
                                child: const Text('Select all'),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: _visibleNearbyStreets.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Text(
                                    _hasChecked
                                        ? 'No incomplete nearby streets.'
                                        : 'Tap Check or tap on the map to inspect nearby streets.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                itemCount: _visibleNearbyStreets.length,
                                itemBuilder: (context, index) {
                                  final s = _visibleNearbyStreets[index];
                                  final isSelected = _selectedStreetIds.contains(s.streetId);
                                  return ListTile(
                                    dense: true,
                                    selected: isSelected,
                                    selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.4),
                                    onTap: () => _toggleStreetSelection(s.streetId),
                                    leading: Icon(
                                      isSelected ? Icons.visibility : Icons.visibility_off_outlined,
                                      size: 18,
                                      color: isSelected ? colorScheme.primary : null,
                                    ),
                                    title: Text(
                                      s.streetName,
                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${s.coveredPercent}% • ${s.remainingLengthM.round()}m left',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        const SizedBox(height: 3),
                                        LinearProgressIndicator(
                                          value: s.coveredRatio,
                                          minHeight: 3,
                                          borderRadius: BorderRadius.circular(3),
                                          color: coverageColor(s.coveredRatio),
                                        ),
                                      ],
                                    ),
                                    trailing: Text(
                                      '${s.distanceToUserM?.round() ?? 0}m',
                                      style: Theme.of(context).textTheme.labelSmall,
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
          ),
        ],
      ),
    );
  }
  List<StreetCoverage> get _visibleNearbyStreets {
    final incomplete = _nearbyStreets.where((s) => s.coveredRatio < 0.99).toList();
    incomplete.sort((a, b) => b.coveredRatio.compareTo(a.coveredRatio));
    return incomplete;
  }

  Widget _buildCurrentStreetCard(BuildContext context, ColorScheme colorScheme) {
    final current = _currentStreet!;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Current: ${current.streetName} (${current.coveredPercent}%)',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: current.coveredRatio,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(4),
                    color: coverageColor(current.coveredRatio),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '${current.coveredLengthM.round()}m / ${current.totalLengthM.round()}m\n${current.remainingLengthM.round()}m left',
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

