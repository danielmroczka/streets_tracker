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
  String? _error;
  List<List<LatLng>> _tracks = const [];
  List<LatLng> _boundary = const [];
  List<String> _completedStreets = const [];
  List<({String name, double totalKm})> _completedStreetsInfo = const [];
  List<({String name, int pct, double coveredKm, double totalKm})> _inProgressStreets = const [];
  List<({int id, String name, String? date})> _activities = const [];
  int? _selectedActivityIndex;
  bool _showActivitiesTab = false;
  bool _showSidebar = true;
  List<List<LatLng>> _inProgressLines = const [];
  List<List<LatLng>> _unwalkedLines = const [];
  bool _showInProgress = false;
  bool _showUnwalked = false;
  List<String> _unwalkedStreets = const [];
  String? _selectedStreetName;
  List<List<LatLng>> _highlightedStreetSegments = const [];
  List<List<LatLng>> _highlightedCoveredSegments = const [];
  final MapController _mapController = MapController();
  String _streetFilter = '';
  String _streetCategory = 'all';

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
    try {
      final res = await http
          .get(Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/tracks?tolerance=0.0005'))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) {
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
          }).catchError((_) {});
        }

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
        }).catchError((_) {});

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
              .map((a) => (
                    id: (a['id'] as num).toInt(),
                    name: (a['name'] as String?) ?? 'Activity #${a['id']}',
                    date: (a['startedAt'] as String?)?.substring(0, 10),
                  ))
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
        }).catchError((_) {});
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

  @override
  Widget build(BuildContext context) {
    final hasSidebarContent =
        _completedStreets.isNotEmpty || _inProgressStreets.isNotEmpty || _activities.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.city.cityName} (${_tracks.length} activities)'),
        actions: [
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
                                            color: Colors.redAccent,
                                          )),
                                    ...(_selectedActivityIndex != null &&
                                            _selectedActivityIndex! < _tracks.length
                                        ? [
                                            Polyline(
                                              points: _tracks[_selectedActivityIndex!],
                                              strokeWidth: 4.5,
                                              color: Colors.deepOrange,
                                            ),
                                          ]
                                        : _tracks
                                            .map((pts) => Polyline(
                                                  points: pts,
                                                  strokeWidth: 3.5,
                                                  color: Colors.teal,
                                                ))
                                            .toList()),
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
                                    label: const Text('In progress', style: TextStyle(fontSize: 12)),
                                    selected: _showInProgress,
                                    selectedColor: Colors.redAccent.withValues(alpha: 0.25),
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
                                    if (_selectedActivityIndex != null)
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                        ),
                                        onPressed: () => setState(() => _selectedActivityIndex = null),
                                        child: const Text('All'),
                                      ),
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
                                            onTap: () => setState(() {
                                              _selectedActivityIndex = selected ? null : index;
                                            }),
                                            title: Text(act.name, style: const TextStyle(fontSize: 12)),
                                            subtitle: act.date != null
                                                ? Text(act.date!, style: const TextStyle(fontSize: 11))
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
                                           final filteredInProgress = q.isEmpty
                                               ? _inProgressStreets
                                               : _inProgressStreets.where((s) => s.name.toLowerCase().contains(q)).toList();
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
                                               if (_streetCategory == 'all' || _streetCategory == 'in_progress') ...[
                                                 Text(
                                                   'In progress: ${filteredInProgress.length}',
                                                   style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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
