import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'l10n/app_strings.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'shared_http_client.dart';
import 'package:latlong2/latlong.dart';

import 'gpx_downloader_stub.dart' if (dart.library.js_interop) 'gpx_downloader_web.dart';
import 'models/map_colors.dart';
import 'services/auth_http.dart';
import 'services/auth_service.dart';
import 'services/geocode_cache.dart';
import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';
import 'utils/navigation_links.dart';
import 'widgets/google_maps_pin_icon.dart';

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
  final _targetKmController = TextEditingController(text: '5.0');
  final _targetStreetsController = TextEditingController(text: '10');
  int _targetStreets = 10;
  final _radiusMetersController = TextEditingController(text: '500');
  int _radiusMeters = 500;
  bool _learningMode = loadPref('route_learning_mode') == 'true';
  final _mapController = MapController();

  double _targetKm = 5.0;

  void _applyTargetKmText() {
    final parsed = double.tryParse(_targetKmController.text.replaceAll(',', '.').trim());
    if (parsed == null) return;
    final clamped = parsed.clamp(0.5, 50.0);
    final formatted = clamped.toStringAsFixed(1);
    if (formatted != _targetKmController.text.trim()) {
      _targetKmController.text = formatted;
    }
    if ((_targetKm - clamped).abs() > 1e-6) {
      setState(() {
        _targetKm = clamped;
        _resetRouteHistory();
      });
    }
  }
  int _variant = 0;
  String _pickMode = 'start';
  String _optimizeMode = 'complete';
  bool _showControls = true;
  bool _reportExpanded = true;
  bool _showReport = true;
  bool _showWalkedRoads = false;
  bool _loading = false;
  Timer? _loadingTimer;
  int _loadingSeconds = 0;
  String? _loadingStatus;
  http.Client? _optimizeClient;
  int _optimizeRequestId = 0;
  Timer? _autocompleteTimer;
  Timer? _walkedPanDebounce;
  List<({String label, double lat, double lon})> _addressSuggestions = [];
  List<({String label, double lat, double lon})> _favoriteAddresses = [];
  String? _error;
  final List<LatLng> _waypoints = [];
  int? _movingWaypointIndex;
  List<List<LatLng>> _walkedSegments = [];
  String? _walkedCacheKey;
  int _walkedLoadGen = 0;
  bool _walkedLoading = false;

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
  double? _deadEndReturnKm;
  double? _newCoverageRatio;
  String? _learningBucket;
  double? _elevationGainM;
  double? _elevationLossM;
  List<Map<String, dynamic>> _roadTypeBreakdown = [];
  List<String> _completedStreets = [];
  Map<String, int> _completedStreetGains = {};
  List<String> _routeWarnings = [];
  List<String> _progressedStreetDetails = [];
  List<LatLng> _routePoints = [];
  List<LatLng> _cityBoundary = [];
  String? _cityName;
  int? _cityTotalStreets;
  int? _cityCompletedBefore;
  int? _cityCompletedAfter;
  double? _cityProgressBeforePct;
  double? _cityProgressAfterPct;
  List<({List<LatLng> points, bool isRepetition, bool isDeadEndReturn, bool isRewalkInRoute})> _routeSegments = [];
  Map<String, LatLng> _streetCenters = {};
  Map<String, List<List<LatLng>>> _streetPolylines = {};
  String? _selectedStreetName;

  @override
  void initState() {
    super.initState();
    final savedLat = loadPref('route_last_start_lat');
    final savedLon = loadPref('route_last_start_lon');
    if (savedLat != null && savedLon != null) {
      _startLatController.text = savedLat;
      _startLonController.text = savedLon;
      _startDisplayController.text = '$savedLat, $savedLon';
    }
    _loadFavoriteAddresses();
    widget.targetPlaceNotifier?.addListener(_onTargetPlaceChanged);
    final initialPlace = widget.targetPlaceNotifier?.value;
    if (initialPlace != null && initialPlace.isNotEmpty) {
      widget.targetPlaceNotifier?.value = null;
      _startDisplayController.text = initialPlace;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _geocodeAndSetPoint(initialPlace);
      });
    } else {
      _initCurrentLocation();
    }
  }

  Future<void> _initCurrentLocation() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 5));
      if (!mounted) return;
      final coords = '${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      setState(() {
        _startLatController.text = pos.latitude.toStringAsFixed(5);
        _startLonController.text = pos.longitude.toStringAsFixed(5);
        _startDisplayController.text = coords;
      });
      savePref('route_last_start_lat', _startLatController.text);
      savePref('route_last_start_lon', _startLonController.text);
      _mapController.move(LatLng(pos.latitude, pos.longitude), 14);
      if (_showWalkedRoads) _loadWalkedSegments();
    } catch (_) {}
  }

  void _onTargetPlaceChanged() {
    final place = widget.targetPlaceNotifier?.value;
    if (place != null && place.isNotEmpty) {
      widget.targetPlaceNotifier?.value = null;
      _startDisplayController.text = place;
      _pickMode = 'start';
      _geocodeAndSetPoint(place);
    }
  }

  void _loadFavoriteAddresses() {
    final raw = loadPref('route_favorite_addresses');
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      _favoriteAddresses = list
          .map((e) => (
                label: e['label'].toString(),
                lat: (e['lat'] as num).toDouble(),
                lon: (e['lon'] as num).toDouble(),
              ))
          .toList();
    } catch (_) {}
  }

  void _saveFavoriteAddress(String label, double lat, double lon) {
    final clean = label.trim();
    if (clean.isEmpty) return;
    setState(() {
      _favoriteAddresses.removeWhere((f) => f.label.toLowerCase() == clean.toLowerCase());
      _favoriteAddresses.insert(0, (label: clean, lat: lat, lon: lon));
      if (_favoriteAddresses.length > 15) {
        _favoriteAddresses = _favoriteAddresses.sublist(0, 15);
      }
    });
    savePref(
      'route_favorite_addresses',
      jsonEncode(_favoriteAddresses.map((f) => {'label': f.label, 'lat': f.lat, 'lon': f.lon}).toList()),
    );
  }

  void _removeFavoriteAddress(String label) {
    setState(() {
      _favoriteAddresses.removeWhere((f) => f.label.toLowerCase() == label.toLowerCase());
      _addressSuggestions.removeWhere((s) => s.label.toLowerCase() == label.toLowerCase());
    });
    savePref(
      'route_favorite_addresses',
      jsonEncode(_favoriteAddresses.map((f) => {'label': f.label, 'lat': f.lat, 'lon': f.lon}).toList()),
    );
  }

  bool _isFavorite(({String label, double lat, double lon}) item) {
    return _favoriteAddresses.any((f) => f.label.toLowerCase() == item.label.toLowerCase());
  }

  void _startLoadingTimer(String? initialStatus) {
    _loadingTimer?.cancel();
    _loadingSeconds = 0;
    _loadingStatus = initialStatus;
    _loadingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_loading) {
        _loadingTimer?.cancel();
        return;
      }
      setState(() => _loadingSeconds++);
    });
  }

  void _stopLoadingTimer() {
    _loadingTimer?.cancel();
    _loadingTimer = null;
    _loadingSeconds = 0;
    _loadingStatus = null;
  }

  @override
  void dispose() {
    _loadingTimer?.cancel();
    widget.targetPlaceNotifier?.removeListener(_onTargetPlaceChanged);
    _startLatController.dispose();
    _startLonController.dispose();
    _endLatController.dispose();
    _endLonController.dispose();
    _startDisplayController.dispose();
    _endDisplayController.dispose();
    _targetKmController.dispose();
    _targetStreetsController.dispose();
    _radiusMetersController.dispose();
    _autocompleteTimer?.cancel();
    _walkedPanDebounce?.cancel();
    _optimizeClient?.close();
    _mapController.dispose();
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
      final cached = GeocodeCache.get(q);
      if (cached != null) {
        final qLower = q.toLowerCase();
        final favMatches = _favoriteAddresses.where((f) => f.label.toLowerCase().contains(qLower)).toList();
        final favLabels = favMatches.map((f) => f.label.toLowerCase()).toSet();
        if (mounted) {
          setState(() {
            _addressSuggestions = [
              ...favMatches,
              ...cached.where((p) => !favLabels.contains(p.label.split(',').first.toLowerCase())),
            ];
          });
        }
        return;
      }
      try {
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': q,
          'format': 'json',
          'limit': '5',
        });
        final res = await sharedHttpClient.get(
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
          GeocodeCache.put(q, parsed);
          final qLower = q.toLowerCase();
          final favMatches = _favoriteAddresses
              .where((f) => f.label.toLowerCase().contains(qLower))
              .toList();
          final favLabels = favMatches.map((f) => f.label.toLowerCase()).toSet();
          final combined = [
            ...favMatches,
            ...parsed.where((p) => !favLabels.contains(p.label.split(',').first.toLowerCase())),
          ];
          setState(() {
            _addressSuggestions = combined;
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

  Future<void> _loadWalkedSegments({LatLng? centerOverride}) async {
    final startLat = double.tryParse(_startLatController.text.trim());
    final startLon = double.tryParse(_startLonController.text.trim());
    if (centerOverride == null && (startLat == null || startLon == null)) return;
    final endLat = double.tryParse(_endLatController.text.trim());
    final endLon = double.tryParse(_endLonController.text.trim());
    final lat = centerOverride?.latitude ??
        ((endLat != null && endLon != null && startLat != null) ? (startLat + endLat) / 2.0 : startLat!);
    final lon = centerOverride?.longitude ??
        ((endLat != null && endLon != null && startLon != null) ? (startLon + endLon) / 2.0 : startLon!);
    final radiusM = (centerOverride == null && startLat != null && startLon != null && endLat != null && endLon != null)
        ? math.max(
            2500.0,
            const Distance().as(LengthUnit.Meter, LatLng(startLat, startLon), LatLng(endLat, endLon)) * 0.65 + 1500.0,
          )
        : (() {
            final zoom = _mapController.camera.zoom;
            if (zoom <= 11.5) return 10000.0;
            if (zoom <= 12.5) return 7500.0;
            if (zoom <= 13.5) return 5000.0;
            return 2500.0;
          })();
    final cacheKey = '${lat.toStringAsFixed(3)},${lon.toStringAsFixed(3)},${radiusM.round()}';
    if (_walkedCacheKey == cacheKey && _walkedSegments.isNotEmpty) return;
    _walkedCacheKey = cacheKey;
    final gen = ++_walkedLoadGen;
    setState(() {
      if (centerOverride == null) {
        _walkedSegments = [];
      }
      _walkedLoading = true;
    });

    int offset = 0;
    const firstBatch = 250;
    const nextBatch = 350;
    const maxSegments = 8000;
    final loaded = <List<LatLng>>[];

    try {
      while (mounted && _showWalkedRoads && gen == _walkedLoadGen && offset < maxSegments) {
        final limit = offset == 0 ? firstBatch : nextBatch;
        final zoom = centerOverride != null ? _mapController.camera.zoom : 14.0;
        final walkedTolerance = zoom <= 11.5
            ? '0.00025'
            : (zoom <= 12.5 ? '0.00018' : (zoom <= 13.5 ? '0.00012' : '0.00008'));
        final uri = Uri.parse('${widget.apiBaseUrl}/routes/walked-segments').replace(
          queryParameters: {
            'lat': lat.toString(),
            'lon': lon.toString(),
            'radiusM': radiusM.round().toString(),
            'limit': limit.toString(),
            'offset': offset.toString(),
            'tolerance': walkedTolerance,
          },
        );
        final res = await sharedHttpClient.get(uri, headers: AuthState.authHeaders());
        if (res.statusCode != 200 || !mounted || !_showWalkedRoads || gen != _walkedLoadGen) break;
        final raw = jsonDecode(res.body) as List<dynamic>;
        if (raw.isEmpty) break;
        final chunk = raw
            .map((line) => (line as List<dynamic>)
                .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                .toList())
            .where((line) => line.length >= 2)
            .toList();
        if (chunk.isEmpty) break;
        loaded.addAll(chunk);
        // When panning (centerOverride != null), keep previously visible segments until the
        // new viewport finishes loading so streets do not flicker/disappear mid-pan.
        if (centerOverride == null) {
          setState(() {
            _walkedSegments = List<List<LatLng>>.of(loaded);
          });
        }
        offset += raw.length;
        if (raw.length < limit) break;
      }

      if (centerOverride != null &&
          mounted &&
          _showWalkedRoads &&
          gen == _walkedLoadGen &&
          loaded.isNotEmpty) {
        setState(() {
          _walkedSegments = List<List<LatLng>>.of(loaded);
        });
      }

      // Single-pass load with balanced tolerance avoids redundant Stage 2 requests
      // and keeps Walked roads responsive when panning across dense areas.
    } catch (_) {
    } finally {
      if (mounted && gen == _walkedLoadGen) {
        setState(() => _walkedLoading = false);
      }
    }
  }

  Future<void> _geocodeAndSetPoint([String? overrideQuery]) async {
    final query = (overrideQuery ??
            (_pickMode == 'end' ? _endDisplayController.text : _startDisplayController.text))
        .trim();
    if (query.isEmpty) return;

    setState(() {
      _error = null;
    });

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query,
        'format': 'json',
        'limit': '1',
      });
      final res = await sharedHttpClient.get(
        uri,
        headers: kIsWeb ? null : {'User-Agent': 'com.streetstracker.mobile'},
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
      _saveFavoriteAddress(query, lat, lon);
      _applyPoint(lat, lon, label: query);
    } catch (e) {
      setState(() => _error = 'Failed to geocode address: $e');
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

  void _cancelOptimizeRoute() {
    _optimizeRequestId++;
    _optimizeClient?.close();
    _optimizeClient = null;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = 'Route calculation cancelled.';
    });
  }

  Future<int?> _pickCityForBorder(
    double startLat,
    double startLon,
    http.Client client,
  ) async {
    try {
      final uri = Uri.parse('${widget.apiBaseUrl}/routes/cities-near').replace(
        queryParameters: {
          'lat': startLat.toString(),
          'lon': startLon.toString(),
          'radiusM': '300',
        },
      );
      final res = await client
          .get(uri, headers: AuthState.authHeaders())
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200 || !mounted) return null;
      final raw = jsonDecode(res.body) as List<dynamic>;
      final candidates = raw
          .whereType<Map<String, dynamic>>()
          .map((m) => (
                id: (m['id'] as num).toInt(),
                name: m['name']?.toString() ?? 'Unknown',
                distanceMeters: (m['distanceMeters'] as num?)?.toDouble() ?? 0.0,
              ))
          .toList();
      if (candidates.length == 1) return candidates.first.id;
      if (candidates.length < 2) return null;

      return await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Select city'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'The start point is near the border of multiple cities. Choose which city to use:',
                ),
                const SizedBox(height: 12),
                for (final city in candidates)
                  ListTile(
                    leading: const Icon(Icons.location_city),
                    title: Text(city.name),
                    subtitle: Text(
                      '${city.distanceMeters.round()} m from boundary',
                    ),
                    onTap: () => Navigator.of(ctx).pop(city.id),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(-1),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _optimizeRoute({int? cityId}) async {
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

    if (_optimizeMode == 'point_to_point' && (endLat == null || endLon == null)) {
      setState(() => _error = 'End point is required for Point-to-point mode.');
      return;
    }

    _optimizeClient?.close();
    final requestId = ++_optimizeRequestId;
    final client = http.Client();
    _optimizeClient = client;

    setState(() {
      _loading = true;
      _error = null;
      _startLoadingTimer(
        (_optimizeMode == 'city_border' || _optimizeMode == 'complete_city')
            ? 'Checking nearby city boundaries...'
            : null,
      );
    });

    try {
      int? selectedCityId = cityId;
      if ((_optimizeMode == 'city_border' || _optimizeMode == 'complete_city') && selectedCityId == null) {
        final picked = await _pickCityForBorder(startLat, startLon, client);
        if (requestId != _optimizeRequestId || !mounted) return;
        if (picked == -1) {
          setState(() {
            _stopLoadingTimer();
            _loading = false;
          });
          return;
        }
        selectedCityId = picked;
        if (mounted) {
          setState(() {
            _loadingStatus = switch (_optimizeMode) {
              'city_border' => 'Loading city boundary & routing perimeter (Valhalla / street graph)...',
              'complete_city' => 'Loading all streets inside city boundary & optimizing route...',
              _ => _loadingStatus,
            };
          });
        }
      }

      final queryParams = <String, String>{
        'startLat': startLat.toString(),
        'startLon': startLon.toString(),
        'targetKm': _targetKm.toStringAsFixed(1),
        'variant': _variant.toString(),
        'mode': _optimizeMode,
        if (_optimizeMode == 'complete_n') 'targetStreets': '$_targetStreets',
        if (_optimizeMode == 'complete_radius') 'radiusMeters': '$_radiusMeters',
        if (selectedCityId != null) 'cityId': '$selectedCityId',
        if (_learningMode) 'learningMode': 'true',
        if (_waypoints.isNotEmpty)
          'waypoints': _waypoints
              .map((w) => '${w.latitude.toStringAsFixed(5)},${w.longitude.toStringAsFixed(5)}')
              .join(';'),
        if (endLat != null && endLon != null) ...{
          'endLat': endLat.toString(),
          'endLon': endLon.toString(),
        },
      };

      final useStream = _optimizeMode == 'complete_city' ||
          _optimizeMode == 'complete_radius' ||
          (_optimizeMode == 'complete_n' && _targetStreets >= 25);
      if (useStream) {
        final streamUri = Uri.parse('${widget.apiBaseUrl}/routes/optimize/stream')
            .replace(queryParameters: queryParams);
        final streamReq = http.Request('GET', streamUri)
          ..headers.addAll(AuthState.authHeaders());
        final streamedRes = await client.send(streamReq);
        if (requestId != _optimizeRequestId || !mounted) return;
        if (streamedRes.statusCode != 200) {
          throw Exception('HTTP ${streamedRes.statusCode}');
        }
        setState(() {
          _routeSegments = [];
          _routePoints = [];
        });
        final streamedSegments = <({List<LatLng> points, bool isRepetition, bool isDeadEndReturn, bool isRewalkInRoute})>[];
        final streamedPoints = <LatLng>[];
        var lastFlushMs = 0;
        String currentEvent = '';
        await for (final line in streamedRes.stream.transform(utf8.decoder).transform(const LineSplitter())) {
          if (requestId != _optimizeRequestId || !mounted) return;
          if (line.startsWith('event:')) {
            currentEvent = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            final payload = line.substring(5).trim();
            if (payload.isEmpty) continue;
            final decoded = jsonDecode(payload) as Map<String, dynamic>;
            if (currentEvent == 'chunk') {
              final rawSegs = (decoded['routeSegments'] as List<dynamic>? ?? []);
              var addedAny = false;
              for (final s in rawSegs) {
                final m = s as Map<String, dynamic>;
                final pts = (m['points'] as List<dynamic>? ?? [])
                    .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                    .toList();
                if (pts.length >= 2) {
                  streamedSegments.add((
                    points: pts,
                    isRepetition: m['isRepetition'] == true,
                    isDeadEndReturn: m['isDeadEndReturn'] == true,
                    isRewalkInRoute: m['isRewalkInRoute'] == true,
                  ));
                  streamedPoints.addAll(pts);
                  addedAny = true;
                }
              }
              final nowMs = DateTime.now().millisecondsSinceEpoch;
              if (addedAny && nowMs - lastFlushMs >= 250) {
                lastFlushMs = nowMs;
                final merged = _mergeRouteSegments(streamedSegments);
                setState(() {
                  _routeSegments = merged;
                  _routePoints = streamedPoints.length <= 4000
                      ? List.of(streamedPoints)
                      : streamedPoints.sublist(streamedPoints.length - 4000);
                });
              }
            } else if (currentEvent == 'done') {
              _applyRouteData(decoded, pushHistory: true);
            }
          }
        }
      } else {
        final uri = Uri.parse('${widget.apiBaseUrl}/routes/optimize')
            .replace(queryParameters: queryParams);
        final response = await client.get(uri, headers: AuthState.authHeaders());

        if (requestId != _optimizeRequestId || !mounted) return;

        if (response.statusCode != 200) {
          throw Exception('HTTP ${response.statusCode}: ${response.body}');
        }

        final data = jsonDecode(response.body) as Map<String, dynamic>;
        _applyRouteData(data, pushHistory: true);
      }
    } catch (e) {
      if (requestId != _optimizeRequestId || !mounted) return;
      setState(() => _error = 'Failed to optimize route: $e');
    } finally {
      client.close();
      if (requestId == _optimizeRequestId) {
        _optimizeClient = null;
        if (mounted) {
          setState(() => _loading = false);
        }
      }
    }
  }

  static const int _maxRouteHistory = 5;

  /// Merges consecutive segments sharing the same style flags so CanvasKit
  /// draws far fewer polylines on large city/radius routes with identical visuals.
  List<({List<LatLng> points, bool isRepetition, bool isDeadEndReturn, bool isRewalkInRoute})> _mergeRouteSegments(
    List<({List<LatLng> points, bool isRepetition, bool isDeadEndReturn, bool isRewalkInRoute})> raw,
  ) {
    if (raw.length <= 1) return raw;
    final merged = <({List<LatLng> points, bool isRepetition, bool isDeadEndReturn, bool isRewalkInRoute})>[];
    var curPoints = List<LatLng>.of(raw.first.points);
    var curRep = raw.first.isRepetition;
    var curDead = raw.first.isDeadEndReturn;
    var curRewalk = raw.first.isRewalkInRoute;
    for (int i = 1; i < raw.length; i++) {
      final seg = raw[i];
      if (seg.points.length < 2) continue;
      if (seg.isRepetition == curRep &&
          seg.isDeadEndReturn == curDead &&
          seg.isRewalkInRoute == curRewalk &&
          curPoints.isNotEmpty &&
          curPoints.last == seg.points.first) {
        curPoints.addAll(seg.points.skip(1));
      } else {
        if (curPoints.length >= 2) {
          merged.add((points: curPoints, isRepetition: curRep, isDeadEndReturn: curDead, isRewalkInRoute: curRewalk));
        }
        curPoints = List<LatLng>.of(seg.points);
        curRep = seg.isRepetition;
        curDead = seg.isDeadEndReturn;
        curRewalk = seg.isRewalkInRoute;
      }
    }
    if (curPoints.length >= 2) {
      merged.add((points: curPoints, isRepetition: curRep, isDeadEndReturn: curDead, isRewalkInRoute: curRewalk));
    }
    return merged;
  }

  Color _roadTypeColor(String type) => switch (type.toLowerCase()) {
        'residential' => const Color(0xFF38BDF8),
        'tertiary' || 'tertiary_link' => const Color(0xFF34D399),
        'secondary' || 'secondary_link' => const Color(0xFFFBBF24),
        'primary' || 'primary_link' || 'trunk' || 'trunk_link' => const Color(0xFFF87171),
        'footway' || 'pedestrian' || 'steps' => const Color(0xFFA78BFA),
        'path' || 'track' || 'bridleway' => const Color(0xFF4ADE80),
        'cycleway' => const Color(0xFF22D3EE),
        'service' || 'living_street' => const Color(0xFF94A3B8),
        _ => const Color(0xFF64748B),
      };

  IconData _roadTypeIcon(String raw) => switch (raw.trim().toLowerCase()) {
        'residential' || 'living_street' => Icons.home_outlined,
        'footway' || 'pedestrian' => Icons.directions_walk,
        'steps' => Icons.stairs,
        'path' || 'track' || 'bridleway' => Icons.terrain,
        'cycleway' => Icons.directions_bike,
        'primary' || 'trunk' => Icons.add_road,
        'secondary' || 'tertiary' || 'unclassified' => Icons.alt_route,
        'service' => Icons.local_parking,
        _ => Icons.more_horiz,
      };

  String _roadTypeLabel(String raw) {
    final cleaned = raw.replaceAll('_', ' ').trim();
    if (cleaned.isEmpty) return 'Other';
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  Widget _buildRoadTypeBreakdown(BuildContext context) {
    final entries = <({String type, String label, int pct, double km, Color color})>[];
    final top = _roadTypeBreakdown.take(5).toList();
    int sumPct = 0;
    double sumKm = 0.0;
    for (final item in top) {
      final type = item['roadType']?.toString() ?? 'other';
      final pct = (item['pct'] as num?)?.toInt() ?? 0;
      final km = (item['lengthKm'] as num?)?.toDouble() ?? 0.0;
      if (pct <= 0 && km <= 0.0) continue;
      sumPct += pct;
      sumKm += km;
      entries.add((
        type: type,
        label: _roadTypeLabel(type),
        pct: pct,
        km: km,
        color: _roadTypeColor(type),
      ));
    }
    if (_roadTypeBreakdown.length > 5 || sumPct < 100) {
      double extraKm = 0.0;
      for (final item in _roadTypeBreakdown.skip(5)) {
        extraKm += (item['lengthKm'] as num?)?.toDouble() ?? 0.0;
      }
      final remPct = (100 - sumPct).clamp(0, 100);
      final remainingFromTotal = math.max(0.0, (_totalDistanceKm ?? sumKm) - sumKm);
      final otherKm = math.max(extraKm, remainingFromTotal);
      if (remPct > 0 || otherKm > 0.0) {
        entries.add((
          type: 'other',
          label: 'Other',
          pct: remPct,
          km: otherKm,
          color: _roadTypeColor('other'),
        ));
      }
    }
    if (entries.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(Icons.alt_route, size: 13, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(
              'Road types',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            height: 10,
            child: Row(
              children: [
                for (int i = 0; i < entries.length; i++)
                  if (entries[i].pct > 0)
                    Expanded(
                      flex: entries[i].pct,
                      child: Tooltip(
                        message: '${entries[i].label}: ${entries[i].pct}% (${entries[i].km.toStringAsFixed(1)} km)',
                        child: Container(
                          margin: EdgeInsets.only(right: i == entries.length - 1 ? 0 : 1.5),
                          color: entries[i].color,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final e in entries)
              Tooltip(
                message: '${e.label}: ${e.pct}% (${e.km.toStringAsFixed(1)} km)',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: e.color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: e.color.withValues(alpha: 0.45), width: 0.8),
                  ),
                  child: Icon(_roadTypeIcon(e.type), size: 14, color: e.color),
                ),
              ),
          ],
        ),
      ],
    );
  }

  String _routeSignature(Map<String, dynamic> data) {
    final dist = ((data['totalDistanceKm'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(3);
    final cov = ((data['newCoverageRatio'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(4);
    final streets = (data['streetNames'] as List<dynamic>? ?? []).map((e) => e.toString()).join('|');
    final ptsLen = (data['points'] as List<dynamic>? ?? []).length;
    return '$dist|$cov|$ptsLen|$streets';
  }

  void _applyRouteData(Map<String, dynamic> data, {required bool pushHistory}) {
    final rawPoints = (data['points'] as List<dynamic>? ?? []);
    final points = rawPoints
        .map((p) => LatLng(
              (p['lat'] as num).toDouble(),
              (p['lon'] as num).toDouble(),
            ))
        .toList();

    if (pushHistory && _routeHistory.isNotEmpty) {
      final newSig = _routeSignature(data);
      final isDuplicate = _routeHistory.any((existing) => _routeSignature(existing) == newSig);
      if (isDuplicate) {
        setState(() {
          _error = 'No more distinct routes available for these settings.';
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No more distinct routes available for these settings.'),
              duration: Duration(seconds: 3),
            ),
          );
        }
        return;
      }
    }

    setState(() {
      if (pushHistory) {
        if (_historyIndex < _routeHistory.length - 1) {
          _routeHistory.removeRange(_historyIndex + 1, _routeHistory.length);
        }
        _routeHistory.add(data);
        if (_routeHistory.length > _maxRouteHistory) {
          _routeHistory.removeAt(0);
        }
        _historyIndex = _routeHistory.length - 1;
      }
      _totalDistanceKm = (data['totalDistanceKm'] as num?)?.toDouble();
      if (mounted && MediaQuery.of(context).size.width < 840) {
        _showControls = false;
      }
      _newCoverageKm = (data['newCoverageKm'] as num?)?.toDouble();
      _repetitionKm = (data['repetitionKm'] as num?)?.toDouble();
      _deadEndReturnKm = (data['deadEndReturnKm'] as num?)?.toDouble();
      _newCoverageRatio = (data['newCoverageRatio'] as num?)?.toDouble();
      _learningBucket = data['learningBucket']?.toString();
      _elevationGainM = (data['elevationGainM'] as num?)?.toDouble();
      _elevationLossM = (data['elevationLossM'] as num?)?.toDouble();
      _roadTypeBreakdown = (data['roadTypeBreakdown'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      _cityBoundary = (data['cityBoundary'] as List<dynamic>? ?? [])
          .map((pt) => LatLng((pt['lat'] as num).toDouble(), (pt['lon'] as num).toDouble()))
          .toList();
      _cityName = data['cityName']?.toString();
      _cityTotalStreets = (data['cityTotalStreets'] as num?)?.toInt();
      _cityCompletedBefore = (data['cityCompletedBefore'] as num?)?.toInt();
      _cityCompletedAfter = (data['cityCompletedAfter'] as num?)?.toInt();
      _cityProgressBeforePct = (data['cityProgressBeforePct'] as num?)?.toDouble();
      _cityProgressAfterPct = (data['cityProgressAfterPct'] as num?)?.toDouble();
      _routeWarnings = (data['warnings'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList();
      _completedStreets = (data['completedStreets'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList();
      _completedStreetGains = {
        for (final e in (data['completedStreetDetails'] as List<dynamic>? ?? []))
          if (e is Map && e['name'] != null)
            e['name'].toString(): (((e['afterPct'] as num?)?.toInt() ?? 0) - ((e['beforePct'] as num?)?.toInt() ?? 0)).clamp(0, 100),
      };
      _progressedStreetDetails = (data['progressedStreetDetails'] as List<dynamic>? ?? [])
          .map((e) {
            final before = (e['beforePct'] as num?)?.toInt() ?? 0;
            final after = (e['afterPct'] as num?)?.toInt() ?? 0;
            final delta = (after - before).clamp(0, 100);
            return '${e['name']}||+$delta%';
          })
          .toList();
      _routeSegments = _mergeRouteSegments(
        (data['segments'] as List<dynamic>? ?? [])
            .map((seg) => (
                  points: (seg['points'] as List<dynamic>? ?? [])
                      .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                      .toList(),
                  isRepetition: seg['isRepetition'] == true,
                  isDeadEndReturn: seg['isDeadEndReturn'] == true,
                  isRewalkInRoute: seg['isRewalkInRoute'] == true,
                ))
            .where((seg) => seg.points.length >= 2)
            .toList(),
      );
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
    final fitPts = _cityBoundary.length >= 3 ? _cityBoundary : _routePoints;
    if (fitPts.length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(fitPts),
            padding: const EdgeInsets.all(36),
          ),
        );
      });
    }
  }

  Future<void> _sendLearningFeedback(int rating) async {
    final bucket = _learningBucket;
    if (bucket == null) return;
    try {
      await http.post(
        Uri.parse('${widget.apiBaseUrl}/routes/learning/feedback'),
        headers: {'Content-Type': 'application/json', ...AuthState.authHeaders()},
        body: jsonEncode({
          'mode': _optimizeMode,
          'densityBucket': bucket,
          'rating': rating,
        }),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(rating > 0 ? 'Feedback saved: reinforced $bucket' : 'Feedback saved: adjusted $bucket'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _openLearningStatsDialog() async {
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/routes/learning/stats'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted || res.statusCode != 200) return;
      var profiles = (jsonDecode(res.body) as List<dynamic>).cast<Map<String, dynamic>>();
      showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text('Learning Mode Profiles (${profiles.length})'),
            content: SizedBox(
              width: 560,
              height: 320,
              child: profiles.isEmpty
                  ? const Center(child: Text('No learned profiles yet. Calculate routes with Learn enabled to start adapting weights.'))
                  : ListView.separated(
                      itemCount: profiles.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final p = profiles[i];
                        final w = (p['weights'] as Map<String, dynamic>?) ?? {};
                        final newW = ((w['newRewardMultiplier'] as num?)?.toDouble() ?? 1.0).toStringAsFixed(2);
                        final repW = ((w['repetitionMultiplier'] as num?)?.toDouble() ?? 1.0).toStringAsFixed(2);
                        final compW = ((w['completionBonusMultiplier'] as num?)?.toDouble() ?? 1.0).toStringAsFixed(2);
                        return ListTile(
                          dense: true,
                          title: Text('${p['mode']} • ${p['densityBucket']} (${p['samples']} samples)'),
                          subtitle: Text('best=${p['bestScore']} • new=$newW • rep=$repW • close=$compW', style: const TextStyle(fontSize: 11)),
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await http.delete(
                    Uri.parse('${widget.apiBaseUrl}/routes/learning/reset'),
                    headers: AuthState.authHeaders(),
                  );
                  setDialogState(() => profiles = []);
                },
                child: const Text('Reset'),
              ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          ),
        ),
      );
    } catch (_) {}
  }

  Future<void> _evaluateCustomRoute() async {
    if (_routePoints.length < 2) return;
    try {
      final res = await http.post(
        Uri.parse('${widget.apiBaseUrl}/routes/evaluate'),
        headers: {'Content-Type': 'application/json', ...AuthState.authHeaders()},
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
      if (mounted && MediaQuery.of(context).size.width < 840) {
        _showControls = false;
      }
          _newCoverageKm = (data['newCoverageKm'] as num?)?.toDouble();
          _repetitionKm = (data['repetitionKm'] as num?)?.toDouble();
          _deadEndReturnKm = (data['deadEndReturnKm'] as num?)?.toDouble();
          _newCoverageRatio = (data['newCoverageRatio'] as num?)?.toDouble();
          _elevationGainM = (data['elevationGainM'] as num?)?.toDouble();
          _elevationLossM = (data['elevationLossM'] as num?)?.toDouble();
          _roadTypeBreakdown = (data['roadTypeBreakdown'] as List<dynamic>? ?? [])
              .whereType<Map<String, dynamic>>()
              .toList();
          _cityBoundary = (data['cityBoundary'] as List<dynamic>? ?? [])
          .map((pt) => LatLng((pt['lat'] as num).toDouble(), (pt['lon'] as num).toDouble()))
          .toList();
      _cityName = data['cityName']?.toString();
      _cityTotalStreets = (data['cityTotalStreets'] as num?)?.toInt();
      _cityCompletedBefore = (data['cityCompletedBefore'] as num?)?.toInt();
      _cityCompletedAfter = (data['cityCompletedAfter'] as num?)?.toInt();
      _cityProgressBeforePct = (data['cityProgressBeforePct'] as num?)?.toDouble();
      _cityProgressAfterPct = (data['cityProgressAfterPct'] as num?)?.toDouble();
      _routeWarnings = (data['warnings'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList();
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
        title: Text(tr('routes.title')),
        actions: [
          if (_totalDistanceKm != null)
            IconButton(
              icon: Icon(_showReport ? Icons.view_sidebar : Icons.view_sidebar_outlined),
              tooltip: _showReport ? 'Hide street report' : 'Show street report',
              onPressed: () => setState(() => _showReport = !_showReport),
            ),
          IconButton(
            icon: Icon(_showControls ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down),
            tooltip: _showControls ? 'Collapse controls (maximize map)' : 'Expand controls',
            onPressed: () => setState(() => _showControls = !_showControls),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_showControls)
            Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                LayoutBuilder(
                  builder: (context, fieldConstraints) {
                    final startField = TextField(
                      controller: _startDisplayController,
                      onTap: () => setState(() {
                        _pickMode = 'start';
                        if (_startDisplayController.text.trim().isEmpty && _favoriteAddresses.isNotEmpty) {
                          _addressSuggestions = List.of(_favoriteAddresses);
                        }
                      }),
                      onChanged: (v) {
                        _pickMode = 'start';
                        _onAddressChanged(v);
                      },
                      onSubmitted: (v) {
                        _pickMode = 'start';
                        _geocodeAndSetPoint(v);
                      },
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Start',
                        hintText: 'Tap map or type address...',
                        border: const OutlineInputBorder(),
                        enabledBorder: _pickMode == 'start'
                            ? OutlineInputBorder(
                                borderSide: BorderSide(color: Theme.of(context).colorScheme.primary, width: 1.8),
                              )
                            : null,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        prefixIcon: IconButton(
                          icon: const Icon(Icons.my_location, size: 17),
                          tooltip: 'Use current GPS as Start',
                          onPressed: () => _useCurrentGps(forEnd: false),
                        ),
                        suffixIcon: _startDisplayController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close, size: 15),
                                tooltip: 'Clear Start',
                                onPressed: () => setState(() {
                                  _startLatController.clear();
                                  _startLonController.clear();
                                  _startDisplayController.clear();
                                  _addressSuggestions = [];
                                  _resetRouteHistory();
                                }),
                              )
                            : null,
                      ),
                    );
                    final endField = TextField(
                      controller: _endDisplayController,
                      onTap: () => setState(() {
                        _pickMode = 'end';
                        if (_endDisplayController.text.trim().isEmpty && _favoriteAddresses.isNotEmpty) {
                          _addressSuggestions = List.of(_favoriteAddresses);
                        }
                      }),
                      onChanged: (v) {
                        _pickMode = 'end';
                        _onAddressChanged(v);
                      },
                      onSubmitted: (v) {
                        _pickMode = 'end';
                        _geocodeAndSetPoint(v);
                      },
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'End (optional)',
                        hintText: 'Finish anywhere or tap/type...',
                        border: const OutlineInputBorder(),
                        enabledBorder: _pickMode == 'end'
                            ? OutlineInputBorder(
                                borderSide: BorderSide(color: Theme.of(context).colorScheme.primary, width: 1.8),
                              )
                            : null,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        prefixIcon: IconButton(
                          icon: const Icon(Icons.my_location, size: 17),
                          tooltip: 'Use current GPS as End',
                          onPressed: () => _useCurrentGps(forEnd: true),
                        ),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_startLatController.text.trim().isNotEmpty &&
                                _startLonController.text.trim().isNotEmpty)
                              IconButton(
                                icon: const Icon(Icons.loop, size: 16),
                                tooltip: 'Set End same as Start (loop)',
                                onPressed: () => setState(() {
                                  _endLatController.text = _startLatController.text;
                                  _endLonController.text = _startLonController.text;
                                  _endDisplayController.text = _startDisplayController.text.isNotEmpty
                                      ? _startDisplayController.text
                                      : '${_startLatController.text}, ${_startLonController.text}';
                                  _addressSuggestions = [];
                                  _resetRouteHistory();
                                }),
                              ),
                            if (_endLatController.text.trim().isNotEmpty ||
                                _endDisplayController.text.isNotEmpty)
                              IconButton(
                                icon: const Icon(Icons.close, size: 15),
                                tooltip: 'Clear End (finish anywhere)',
                                onPressed: () => setState(() {
                                  _endLatController.clear();
                                  _endLonController.clear();
                                  _endDisplayController.clear();
                                  _addressSuggestions = [];
                                  if (_pickMode == 'end') _pickMode = 'start';
                                  _resetRouteHistory();
                                }),
                              ),
                          ],
                        ),
                      ),
                    );
                    final isWideFields = fieldConstraints.maxWidth >= 540;
                    final isSingleRowWide = fieldConstraints.maxWidth >= 960;
                    final controls = <Widget>[
                      if (!isSingleRowWide) ...[
                        SizedBox(
                          width: isWideFields ? 210 : fieldConstraints.maxWidth,
                          child: startField,
                        ),
                        SizedBox(
                          width: isWideFields ? 210 : fieldConstraints.maxWidth,
                          child: endField,
                        ),
                      ],
                        Tooltip(
                          message: _optimizeMode == 'complete'
                              ? 'Prioritizes finishing started and almost-completed streets'
                              : _optimizeMode == 'local'
                                  ? 'Completes streets closest to Start first, expanding outward'
                                  : _optimizeMode == 'point_to_point'
                                      ? 'Shortest point-to-point route maximizing covered streets'
                                      : _optimizeMode == 'complete_n'
                                          ? 'Closes N streets from Start (km limit & End are suggestions)'
                                          : _optimizeMode == 'complete_radius'
                                              ? 'Closes all remaining streets within the chosen radius (optional End, no km limit)'
                                              : _optimizeMode == 'complete_city'
                                                  ? 'Closes all remaining streets in the nearest city, minimizing distance'
                                                  : _optimizeMode == 'city_border'
                                                      ? 'Traces the perimeter around the nearest city from the Start point'
                                                      : 'Strongly avoids already-walked segments and backtracking',
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.6),
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _optimizeMode,
                                isDense: true,
                              items: const [
                                DropdownMenuItem(
                                  value: 'complete',
                                  child: Tooltip(
                                    message: 'Prioritizes finishing started and almost-completed streets',
                                    child: Text('Maximize completion', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'local',
                                  child: Tooltip(
                                    message: 'Completes streets closest to Start first, expanding outward',
                                    child: Text('Local area first', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'no_repeat',
                                  child: Tooltip(
                                    message: 'Strongly avoids already-walked segments and backtracking',
                                    child: Text('Minimize repeats', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'point_to_point',
                                  child: Tooltip(
                                    message: 'Shortest point-to-point route maximizing covered streets',
                                    child: Text('Point-to-point', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'complete_n',
                                  child: Tooltip(
                                    message: 'Closes N streets from Start (distance limit and End are optional guides)',
                                    child: Text('Complete N streets', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'complete_radius',
                                  child: Tooltip(
                                    message: 'Closes all remaining streets within the chosen radius (optional End, no distance limit)',
                                    child: Text('Complete within radius', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'complete_city',
                                  child: Tooltip(
                                    message: 'Closes all remaining streets in the selected city while minimizing distance',
                                    child: Text('Complete city', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'city_border',
                                  child: Tooltip(
                                    message: 'Traces the perimeter around the selected city from the Start point',
                                    child: Text('City perimeter', style: TextStyle(fontSize: 13)),
                                  ),
                                ),
                              ],
                              onChanged: (v) {
                                if (v == null) return;
                                setState(() {
                                  _optimizeMode = v;
                                  _resetRouteHistory();
                                });
                              },
                              ),
                            ),
                          ),
                        ),
                        if (_optimizeMode == 'complete_n')
                          SizedBox(
                            width: 72,
                            child: TextField(
                              controller: _targetStreetsController,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(fontSize: 13),
                              decoration: const InputDecoration(
                                labelText: 'Streets',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              ),
                              onChanged: (v) {
                                final parsed = int.tryParse(v.trim());
                                if (parsed != null && parsed > 0) {
                                  _targetStreets = parsed.clamp(1, 5000);
                                }
                              },
                            ),
                          ),
                        if (_optimizeMode == 'complete_radius')
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 84,
                                child: TextField(
                                  controller: _radiusMetersController,
                                  keyboardType: TextInputType.number,
                                  style: const TextStyle(fontSize: 13),
                                  decoration: const InputDecoration(
                                    labelText: 'Radius',
                                    suffixText: 'm',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  ),
                                  onChanged: (v) {
                                    final parsed = int.tryParse(v.trim());
                                    if (parsed != null && parsed >= 100) {
                                      setState(() => _radiusMeters = parsed.clamp(100, 5000));
                                    }
                                  },
                                ),
                              ),
                              SizedBox(
                                width: 150,
                                child: Slider(
                                  min: 100,
                                  max: 5000,
                                  divisions: 49,
                                  value: _radiusMeters.clamp(100, 5000).toDouble(),
                                  label: '$_radiusMeters m',
                                  onChanged: (value) {
                                    final rounded = value.round();
                                    setState(() {
                                      _radiusMeters = rounded;
                                      _radiusMetersController.text = '$rounded';
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        ChoiceChip(
                          label: Text(_waypoints.isEmpty ? 'Waypoint' : 'Waypoint (${_waypoints.length})'),
                          selected: _pickMode == 'waypoint',
                          onSelected: (_) => setState(() => _pickMode = _pickMode == 'waypoint' ? 'start' : 'waypoint'),
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.psychology,
                            size: 20,
                            color: _learningMode ? Theme.of(context).colorScheme.primary : null,
                          ),
                          tooltip: _learningMode
                              ? 'Learning mode ON (tap to disable)'
                              : 'Learning mode: adapts scoring weights per mode and area density',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            final next = !_learningMode;
                            setState(() => _learningMode = next);
                            savePref('route_learning_mode', '$next');
                          },
                        ),
                        if (_learningMode)
                          IconButton(
                            icon: const Icon(Icons.insights, size: 18),
                            tooltip: 'View learned routing weights',
                            visualDensity: VisualDensity.compact,
                            onPressed: _openLearningStatsDialog,
                          ),
                        IconButton(
                          icon: const Icon(Icons.loop, size: 18),
                          tooltip: 'Set End equal to Start for a round-trip loop',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            if (_startLatController.text.trim().isEmpty || _startLonController.text.trim().isEmpty) return;
                            setState(() {
                              _endLatController.text = _startLatController.text;
                              _endLonController.text = _startLonController.text;
                              _endDisplayController.text = _startDisplayController.text;
                              _resetRouteHistory();
                            });
                          },
                        ),
                        if (_waypoints.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.clear_all, size: 17),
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
                          onSelected: (_) => setState(() => _pickMode = _pickMode == 'edit' ? 'start' : 'edit'),
                          visualDensity: VisualDensity.compact,
                        ),
                        if (_pickMode == 'edit' && _routePoints.length > 2)
                          IconButton(
                            icon: const Icon(Icons.undo, size: 17),
                            tooltip: 'Undo last point',
                            onPressed: () {
                              setState(() => _routePoints.removeLast());
                              _evaluateCustomRoute();
                            },
                          ),
                    if (_optimizeMode != 'complete_n' &&
                        _optimizeMode != 'complete_city' &&
                        _optimizeMode != 'complete_radius' &&
                        _optimizeMode != 'city_border') ...[
                      SizedBox(
                        width: 82,
                        child: Focus(
                          onFocusChange: (hasFocus) {
                            if (!hasFocus) _applyTargetKmText();
                          },
                          child: TextField(
                            controller: _targetKmController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                              suffixText: 'km',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (v) {
                              final parsed = double.tryParse(v.replaceAll(',', '.').trim());
                              if (parsed != null && parsed >= 0.5 && parsed <= 50.0) {
                                setState(() {
                                  _targetKm = parsed;
                                  _resetRouteHistory();
                                });
                              }
                            },
                            onSubmitted: (_) => _applyTargetKmText(),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 140,
                        child: Slider(
                          value: _targetKm.clamp(0.5, 50.0),
                          min: 0.5,
                          max: 50.0,
                          divisions: 99,
                          label: '${_targetKm.toStringAsFixed(1)} km',
                          onChanged: (v) => setState(() {
                            _targetKm = v;
                            _targetKmController.text = v.toStringAsFixed(1);
                            _resetRouteHistory();
                          }),
                        ),
                      ),
                    ],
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
                        icon: const Icon(Icons.shuffle, size: 18),
                        tooltip: 'Try another variant',
                        onPressed: _loading
                            ? null
                            : () {
                                _variant++;
                                _optimizeRoute();
                              },
                      ),
                    if (_loading)
                      OutlinedButton.icon(
                        onPressed: _cancelOptimizeRoute,
                        icon: const Icon(Icons.stop, size: 17),
                        label: const Text('Cancel'),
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
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.route, size: 17),
                      label: Text(tr('routes.calculate')),
                    ),
                    ];
                    if (isSingleRowWide) {
                      return Row(
                        children: [
                          Expanded(child: startField),
                          const SizedBox(width: 8),
                          Expanded(child: endField),
                          const SizedBox(width: 8),
                          for (var i = 0; i < controls.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            controls[i],
                          ],
                        ],
                      );
                    }
                    return Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: controls,
                    );
                  },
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
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const LinearProgressIndicator(),
                        const SizedBox(height: 4),
                        Text(
                          '${_loadingStatus ?? switch (_optimizeMode) {
                            'city_border' => 'Loading city boundary & routing perimeter (Valhalla / street graph)...',
                            'complete_city' => 'Loading all streets inside city boundary & optimizing route...',
                            'complete_radius' => 'Scanning streets within $_radiusMeters m & optimizing route...',
                            'complete_n' => 'Finding & chaining $_targetStreets target streets...',
                            _ => 'Querying street network and optimizing ${_targetKm.toStringAsFixed(1)} km route...',
                          }}${_loadingSeconds > 0 ? ' (${_loadingSeconds}s)' : ''}',
                          style: const TextStyle(fontSize: 12),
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
                  const Divider(height: 1),
                ],
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 720;
                final mapStack = ValueListenableBuilder<MapColorsConfig>(
                  valueListenable: mapColorsNotifier,
                  builder: (context, mapColors, _) => Stack(
                  children: [
                    FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: center,
                initialZoom: 14,
                onPositionChanged: (pos, hasGesture) {
                  if (!hasGesture || !_showWalkedRoads) return;
                  _walkedPanDebounce?.cancel();
                  _walkedPanDebounce = Timer(const Duration(milliseconds: 600), () {
                    if (mounted && _showWalkedRoads) {
                      _loadWalkedSegments(centerOverride: pos.center);
                    }
                  });
                },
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
                    setState(() {
                      _routeSegments = const [];
                      _routePoints = [..._routePoints, point];
                    });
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
                SimpleAttributionLayer(
                  builder: (_) => const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10, color: Colors.black87)),
                  ),
                ),
                if (_showWalkedRoads && _walkedSegments.isNotEmpty)
                  PolylineLayer(
                    polylines: _walkedSegments
                        .map((pts) => Polyline(
                              points: pts,
                              strokeWidth: 4.5,
                              color: mapColors.walked.withValues(alpha: 0.85),
                            ))
                        .toList(),
                  ),
                if (_optimizeMode == 'complete_radius' &&
                    double.tryParse(_startLatController.text.trim()) != null &&
                    double.tryParse(_startLonController.text.trim()) != null)
                  CircleLayer(
                    circles: [
                      CircleMarker(
                        point: LatLng(
                          double.parse(_startLatController.text.trim()),
                          double.parse(_startLonController.text.trim()),
                        ),
                        radius: _radiusMeters.toDouble(),
                        useRadiusInMeter: true,
                        color: Colors.lightBlueAccent.withValues(alpha: 0.12),
                        borderColor: Colors.lightBlueAccent,
                        borderStrokeWidth: 2,
                      ),
                    ],
                  ),
                if (_optimizeMode == 'complete_radius' &&
                    double.tryParse(_startLatController.text.trim()) != null &&
                    double.tryParse(_startLonController.text.trim()) != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: const Distance().offset(
                          LatLng(
                            double.parse(_startLatController.text.trim()),
                            double.parse(_startLonController.text.trim()),
                          ),
                          _radiusMeters.toDouble(),
                          90,
                        ),
                        width: 28,
                        height: 28,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.resizeLeftRight,
                          child: GestureDetector(
                            onPanUpdate: (details) {
                              final lat = double.tryParse(_startLatController.text.trim()) ?? 0.0;
                              final zoom = _mapController.camera.zoom;
                              final metersPerPx = 156543.03392 *
                                  math.cos(lat * math.pi / 180.0) /
                                  math.pow(2, zoom.clamp(0, 22));
                              final deltaM = details.delta.dx * metersPerPx;
                              final next = (_radiusMeters + deltaM).round().clamp(100, 5000);
                              if (next != _radiusMeters) {
                                setState(() {
                                  _radiusMeters = next;
                                  _radiusMetersController.text = '$next';
                                });
                              }
                            },
                            child: Tooltip(
                              message: 'Drag to resize radius ($_radiusMeters m)',
                              child: Container(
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
                                  size: 14,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                if (_cityBoundary.length >= 2)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: _cityBoundary,
                        strokeWidth: 2.5,
                        color: Colors.purpleAccent.withValues(alpha: 0.85),
                      ),
                    ],
                  ),
                if (_routePoints.isNotEmpty &&
                    double.tryParse(_startLatController.text) != null &&
                    double.tryParse(_startLonController.text) != null)
                  PolylineLayer(
                    polylines: () {
                      final startPin = LatLng(
                        double.parse(_startLatController.text),
                        double.parse(_startLonController.text),
                      );
                      final firstPt = _routePoints.first;
                      if (const Distance().as(LengthUnit.Meter, startPin, firstPt) <= 10.0) {
                        return const <Polyline>[];
                      }
                      return [
                        Polyline(
                          points: [startPin, firstPt],
                          strokeWidth: 3.0,
                          color: Colors.greenAccent.shade400.withValues(alpha: 0.9),
                        ),
                      ];
                    }(),
                  ),
                if (_routeSegments.isNotEmpty)
                  PolylineLayer(
                    polylines: _routeSegments
                        .map((seg) => Polyline(
                              points: seg.points,
                              strokeWidth: seg.isDeadEndReturn ? 3.5 : (seg.isRewalkInRoute ? 3.8 : 4.5),
                              color: seg.isDeadEndReturn
                                  ? Colors.orangeAccent.shade200
                                  : (seg.isRewalkInRoute
                                      ? Colors.purpleAccent
                                      : (seg.isRepetition ? mapColors.repetition : mapColors.newCoverage)),
                            ))
                        .toList(),
                  )
                else if (_routePoints.isNotEmpty)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: _routePoints,
                        strokeWidth: 4.5,
                        color: mapColors.newCoverage,
                      ),
                    ],
                  ),
                if (_selectedStreetName != null &&
                    (_streetPolylines[_selectedStreetName]?.isNotEmpty ?? false))
                  PolylineLayer(
                    polylines: _streetPolylines[_selectedStreetName]!
                        .map((pts) => Polyline(
                              points: pts,
                              strokeWidth: 11.0,
                              color: mapColors.selectedStreet,
                              borderStrokeWidth: 2.5,
                              borderColor: Colors.black87,
                            ))
                        .toList(),
                  ),
                MarkerLayer(
                  markers: [
                    if (_selectedStreetName != null && _streetCenters[_selectedStreetName] != null)
                      Marker(
                        point: _streetCenters[_selectedStreetName]!,
                        width: 34,
                        height: 34,
                        child: Container(
                          decoration: BoxDecoration(
                            color: mapColors.selectedStreet,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black87, width: 2.5),
                          ),
                          child: const Icon(Icons.place, color: Colors.black87, size: 20),
                        ),
                      ),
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
                      for (int i = 1, stepNum = 1;
                          i < _routePoints.length;
                          i += math.max(1, _routePoints.length ~/ 12), stepNum++)
                        Marker(
                          point: _routePoints[i],
                          width: 30,
                          height: 30,
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              Transform.rotate(
                                angle: math.atan2(
                                  (_routePoints[i].longitude - _routePoints[i - 1].longitude) *
                                      math.cos((_routePoints[i].latitude + _routePoints[i - 1].latitude) * 0.5 * math.pi / 180.0),
                                  _routePoints[i].latitude - _routePoints[i - 1].latitude,
                                ),
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.navigation, color: Colors.white, size: 13),
                                ),
                              ),
                              Positioned(
                                top: -2,
                                right: -2,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: Colors.deepOrange,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.white, width: 1),
                                  ),
                                  child: Text(
                                    '$stepNum',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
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
                        child: Tooltip(
                          message: 'End (user-selected)',
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: const Icon(Icons.flag, color: Colors.white, size: 20),
                          ),
                        ),
                      )
                    else if (_routePoints.isNotEmpty)
                      Marker(
                        point: _routePoints.last,
                        width: 34,
                        height: 34,
                        child: Tooltip(
                          message: 'Auto finish (calculated)',
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.orange.shade800, width: 2.5),
                            ),
                            child: Icon(Icons.outlined_flag, color: Colors.orange.shade800, size: 19),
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
                          left: (_pickMode == 'end' && constraints.maxWidth >= 720)
                              ? math.min(constraints.maxWidth - math.min(380.0, constraints.maxWidth - 20) - 10, 320.0)
                              : 10,
                          child: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(10),
                            color: Theme.of(context).colorScheme.surface,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: math.min(380.0, constraints.maxWidth - 20),
                                maxHeight: 170,
                              ),
                              child: ListView.separated(
                                shrinkWrap: true,
                                itemCount: _addressSuggestions.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final item = _addressSuggestions[index];
                                  final isFav = _isFavorite(item);
                                  return ListTile(
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: Icon(
                                      isFav ? Icons.star : Icons.place,
                                      size: 16,
                                      color: isFav ? Colors.amber : null,
                                    ),
                                    title: Text(
                                      item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    trailing: isFav
                                        ? IconButton(
                                            icon: const Icon(Icons.close, size: 14),
                                            tooltip: 'Remove from favorites',
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                            onPressed: () => _removeFavoriteAddress(item.label),
                                          )
                                        : null,
                                    onTap: () {
                                      final shortLabel = item.label.split(',').first;
                                      _saveFavoriteAddress(shortLabel, item.lat, item.lon);
                                      _applyPoint(item.lat, item.lon, label: shortLabel);
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        top: 10,
                        right: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_optimizeMode == 'complete_city' &&
                                _cityTotalStreets != null &&
                                _cityTotalStreets! > 0) ...[
                              Builder(builder: (_) {
                                final beforePct = _cityProgressBeforePct ?? 0.0;
                                final afterPct = _cityProgressAfterPct ?? 0.0;
                                final beforeCnt = _cityCompletedBefore ?? 0;
                                final afterCnt = _cityCompletedAfter ?? 0;
                                final totalCnt = _cityTotalStreets!;
                                final isComplete = afterPct >= 99.95;
                                final accent = isComplete ? Colors.greenAccent : Colors.amberAccent;
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.78),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: accent.withValues(alpha: 0.8), width: 1.2),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        isComplete ? Icons.verified : Icons.warning_amber_rounded,
                                        size: 16,
                                        color: accent,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '${(_cityName != null && _cityName!.isNotEmpty) ? _cityName! : 'City'}: ${beforePct.toStringAsFixed(1)}% → ${afterPct.toStringAsFixed(1)}% ($beforeCnt → $afterCnt / $totalCnt)',
                                        style: TextStyle(
                                          color: accent,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                            Material(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(20),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () {
                                  final next = !_showWalkedRoads;
                                  setState(() => _showWalkedRoads = next);
                                  if (next) _loadWalkedSegments();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _showWalkedRoads ? Icons.layers : Icons.layers_outlined,
                                        size: 16,
                                        color: _showWalkedRoads ? mapColors.walked : Colors.white,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _showWalkedRoads
                                            ? (_walkedLoading
                                                ? 'Walked roads (${_walkedSegments.length}...)'
                                                : 'Walked roads (${_walkedSegments.length})')
                                            : 'Walked roads',
                                        style: TextStyle(
                                          color: _showWalkedRoads ? mapColors.walked : Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_routePoints.isNotEmpty || _showWalkedRoads)
                        Positioned(
                          left: 10,
                          right: 10,
                          bottom: 10,
                          child: Align(
                            alignment: Alignment.bottomLeft,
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
                                  SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: mapColors.newCoverage),
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'New coverage',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: mapColors.repetition),
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Repetition',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: Colors.orangeAccent.shade200),
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Dead-end return',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                  const SizedBox(width: 10),
                                  Container(width: 14, height: 3, color: Colors.purpleAccent),
                                  const SizedBox(width: 4),
                                  const Text(
                                    'Re-walk (new)',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                ],
                                if (_showWalkedRoads) ...[
                                  if (_routePoints.isNotEmpty) const SizedBox(width: 10),
                                  SizedBox(
                                    width: 14,
                                    height: 4,
                                    child: ColoredBox(color: mapColors.walked),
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
                        ),
                    ],
                  ),
                );
                if (_totalDistanceKm == null || !_showReport) {
                  return mapStack;
                }
                final reportCard = Card(
                  margin: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${(_totalDistanceKm ?? 0).toStringAsFixed(2)} km  •  New: ${(_newCoverageKm ?? 0).toStringAsFixed(2)} km',
                                        style: Theme.of(context).textTheme.titleSmall,
                                      ),
                                    ),
                                    IconButton(
                                      icon: Icon(_reportExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up, size: 20),
                                      tooltip: _reportExpanded ? 'Collapse summary' : 'Expand summary',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => setState(() => _reportExpanded = !_reportExpanded),
                                    ),
                                  ],
                                ),
                                if (_reportExpanded) ...[
                                Text(
                                  ((_deadEndReturnKm ?? 0) > 0)
                                      ? 'Repeat: ${(_repetitionKm ?? 0).toStringAsFixed(2)} km  •  Dead-end: ${(_deadEndReturnKm ?? 0).toStringAsFixed(2)} km  •  ${((_newCoverageRatio ?? 0) * 100).toStringAsFixed(1)}% new'
                                      : 'Repeat: ${(_repetitionKm ?? 0).toStringAsFixed(2)} km  •  ${((_newCoverageRatio ?? 0) * 100).toStringAsFixed(1)}% new',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                if (_learningMode && _learningBucket != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        Text('Rate route:', style: Theme.of(context).textTheme.bodySmall),
                                        const SizedBox(width: 4),
                                        IconButton(
                                          icon: const Icon(Icons.thumb_up_outlined, size: 16),
                                          tooltip: 'Good route (reinforce learned weights)',
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          onPressed: () => _sendLearningFeedback(1),
                                        ),
                                        const SizedBox(width: 10),
                                        IconButton(
                                          icon: const Icon(Icons.thumb_down_outlined, size: 16),
                                          tooltip: 'Suboptimal route (penalize learned weights)',
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          onPressed: () => _sendLearningFeedback(-1),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (_elevationGainM != null || _elevationLossM != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Elevation: +${(_elevationGainM ?? 0).round()} m / -${(_elevationLossM ?? 0).round()} m',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                                if (_roadTypeBreakdown.isNotEmpty)
                                  _buildRoadTypeBreakdown(context),
                                ],
                                if (_routeHistory.length > 1) ...[
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<int>(
                                    key: ValueKey('history-$_historyIndex-${_routeHistory.length}'),
                                    initialValue: _historyIndex.clamp(0, _routeHistory.length - 1),
                                    isDense: true,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      border: OutlineInputBorder(),
                                    ),
                                    items: [
                                      for (int index = 0; index < _routeHistory.length; index++)
                                        DropdownMenuItem<int>(
                                          value: index,
                                          child: Text(
                                            'V${index + 1}: ${((_routeHistory[index]['totalDistanceKm'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(1)}km • '
                                            '${(((_routeHistory[index]['newCoverageRatio'] as num?)?.toDouble() ?? 0.0) * 100).round()}% • '
                                            '+${(_routeHistory[index]['completedStreets'] as List<dynamic>? ?? []).length}',
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                        ),
                                    ],
                                    onChanged: (index) {
                                      if (index == null) return;
                                      setState(() {
                                        _historyIndex = index;
                                        _applyRouteData(_routeHistory[index], pushHistory: false);
                                      });
                                    },
                                  ),
                                ],
                                const SizedBox(height: 8),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.tonalIcon(
                                    onPressed: (_routePoints.length < 2 || (_totalDistanceKm ?? 0) <= 0)
                                        ? null
                                        : () async {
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
                                        'variant': _variant.toString(),
                                        'mode': _optimizeMode,
                                        if (_optimizeMode == 'complete_n') 'targetStreets': '$_targetStreets',
                                        if (_optimizeMode == 'complete_radius') 'radiusMeters': '$_radiusMeters',
                                        if (_learningMode) 'learningMode': 'true',
                                        if (_waypoints.isNotEmpty)
                                          'waypoints': _waypoints
                                              .map((w) => '${w.latitude.toStringAsFixed(5)},${w.longitude.toStringAsFixed(5)}')
                                              .join(';'),
                                        if (endLat != null && endLon != null) ...{
                                          'endLat': endLat.toString(),
                                          'endLon': endLon.toString(),
                                        },
                                      });
                                      final messenger = ScaffoldMessenger.of(context);
                                      try {
                                        final res = await authGet(uri);
                                        if (res.statusCode != 200) {
                                          if (!mounted) return;
                                          messenger.showSnackBar(
                                            SnackBar(
                                              content: Text('GPX export failed (${res.statusCode}): ${res.body}'),
                                              duration: const Duration(seconds: 4),
                                            ),
                                          );
                                          return;
                                        }
                                        final saved = await downloadGpxBytes(
                                          res.bodyBytes,
                                          'streets-tracker-route-${_targetKm.toStringAsFixed(1)}km.gpx',
                                        );
                                        if (!mounted || kIsWeb || saved == null) return;
                                        messenger.showSnackBar(
                                          SnackBar(
                                            content: Text('GPX saved to $saved'),
                                            duration: const Duration(seconds: 4),
                                          ),
                                        );
                                      } catch (e) {
                                        if (!mounted) return;
                                        messenger.showSnackBar(
                                          SnackBar(
                                            content: Text('GPX export error: $e'),
                                            duration: const Duration(seconds: 4),
                                          ),
                                        );
                                      }
                                    },
                                    icon: const Icon(Icons.download, size: 16),
                                    label: const Text('Download GPX'),
                                  ),
                                ),
                                if (_routePoints.length >= 2 && (_totalDistanceKm ?? 0) > 0) ...[
                                  const SizedBox(height: 6),
                                  SizedBox(
                                    width: double.infinity,
                                    child: PopupMenuButton<String>(
                                      tooltip: 'Export / Navigate options',
                                      onSelected: (value) {
                                        if (value == 'mapy') {
                                          final uri = NavigationLinks.buildMapyComUrl(_routePoints);
                                          if (uri != null) openExternalUrl(uri.toString());
                                        } else if (value == 'google') {
                                          final uri = NavigationLinks.buildGoogleMapsUrl(_routePoints);
                                          if (uri != null) openExternalUrl(uri.toString());
                                        } else if (value == 'gpxmapy') {
                                          openExternalUrl('https://gpxmapy.cz');
                                          if (mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text('Opening gpxmapy.cz (allow popups if blocked)'),
                                                duration: Duration(seconds: 3),
                                              ),
                                            );
                                          }
                                        } else if (value == 'qr') {
                                          final startLat = double.tryParse(_startLatController.text.trim());
                                          final startLon = double.tryParse(_startLonController.text.trim());
                                          if (startLat == null || startLon == null) return;
                                          final endLat = _endLatController.text.trim().isEmpty
                                              ? null
                                              : double.tryParse(_endLatController.text.trim());
                                          final endLon = _endLonController.text.trim().isEmpty
                                              ? null
                                              : double.tryParse(_endLonController.text.trim());
                                          final gpxUri = Uri.base
                                              .resolve('${widget.apiBaseUrl}/routes/optimize/gpx')
                                              .replace(queryParameters: {
                                            'startLat': startLat.toString(),
                                            'startLon': startLon.toString(),
                                            'targetKm': _targetKm.toString(),
                                            'variant': _variant.toString(),
                                            'mode': _optimizeMode,
                                            if (_optimizeMode == 'complete_n') 'targetStreets': '$_targetStreets',
                                            if (_optimizeMode == 'complete_radius') 'radiusMeters': '$_radiusMeters',
                                            if (_learningMode) 'learningMode': 'true',
                                            if (_waypoints.isNotEmpty)
                                              'waypoints': _waypoints
                                                  .map((w) => '${w.latitude.toStringAsFixed(5)},${w.longitude.toStringAsFixed(5)}')
                                                  .join(';'),
                                            if (endLat != null && endLon != null) ...{
                                              'endLat': endLat.toString(),
                                              'endLon': endLon.toString(),
                                            },
                                            if (AuthState.token != null && AuthState.token!.isNotEmpty)
                                              'token': AuthState.token!,
                                          });
                                          final qrUrl = Uri.https('api.qrserver.com', '/v1/create-qr-code/', {
                                            'size': '240x240',
                                            'data': gpxUri.toString(),
                                          }).toString();
                                          showDialog<void>(
                                            context: context,
                                            builder: (dialogCtx) => AlertDialog(
                                              title: const Text('Send GPX to phone'),
                                              content: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Container(
                                                    padding: const EdgeInsets.all(10),
                                                    decoration: BoxDecoration(
                                                      color: Colors.white,
                                                      borderRadius: BorderRadius.circular(12),
                                                    ),
                                                    child: Image.network(
                                                      qrUrl,
                                                      width: 220,
                                                      height: 220,
                                                      errorBuilder: (_, _, _) => const SizedBox(
                                                        width: 220,
                                                        height: 220,
                                                        child: Center(
                                                          child: Text('Could not load QR image'),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(height: 12),
                                                  const Text(
                                                    'Scan with your phone camera to download the full GPX file for OsmAnd, Komoot, Organic Maps, or Mapy.com.',
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(fontSize: 12),
                                                  ),
                                                ],
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.of(dialogCtx).pop(),
                                                  child: const Text('Close'),
                                                ),
                                              ],
                                            ),
                                          );
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: 'mapy',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Container(
                                              width: 22,
                                              height: 22,
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF00A83F),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: const Text(
                                                'M',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                            title: const Text('Open in Mapy.com'),
                                            subtitle: const Text('Walking plan (max 15 via-points)'),
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'google',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: GoogleMapsPinIcon(size: 22),
                                            title: Text('Open in Google Maps'),
                                            subtitle: Text('Simplified (max 9 stops)'),
                                          ),
                                        ),
                                        const PopupMenuDivider(),
                                        const PopupMenuItem(
                                          value: 'gpxmapy',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(Icons.open_in_new, size: 18, color: Color(0xFF00A83F)),
                                            title: Text('Convert GPX → Mapy.com'),
                                            subtitle: Text('gpxmapy.cz (55+ points)'),
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'qr',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(Icons.qr_code_2, size: 20),
                                            title: Text('Send GPX to phone'),
                                            subtitle: Text('Scan QR to download full GPX'),
                                          ),
                                        ),
                                      ],
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: const Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(Icons.navigation_outlined, size: 15),
                                            SizedBox(width: 6),
                                            Text('Navigate', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                                            SizedBox(width: 2),
                                            Icon(Icons.arrow_drop_down, size: 18),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              children: [
                                if (_routeWarnings.isNotEmpty) ...[
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.withValues(alpha: 0.15),
                                      border: Border.all(color: Colors.amber),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: _routeWarnings
                                          .map((w) => Text(w, style: const TextStyle(fontSize: 11, color: Colors.amber)))
                                          .toList(),
                                    ),
                                  ),
                                ],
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
                                        _completedStreetGains.containsKey(name)
                                            ? '- $name (+${_completedStreetGains[name]}%)'
                                            : '- $name',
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
                    );
                if (isWide) {
                  return Row(
                    children: [
                      Expanded(child: mapStack),
                      SizedBox(width: 280, child: reportCard),
                    ],
                  );
                }
                return Column(
                  children: [
                    Expanded(flex: 6, child: mapStack),
                    Expanded(flex: 4, child: reportCard),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
