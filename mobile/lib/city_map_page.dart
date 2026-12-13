import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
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
  List<({String name, int pct})> _inProgressStreets = const [];
  List<({int id, String name, String? date})> _activities = const [];
  int? _selectedActivityIndex;
  bool _showActivitiesTab = false;
  bool _showSidebar = true;

  @override
  void initState() {
    super.initState();
    _loadTracks();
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

        // Stage 2: refine city tracks and load boundary + street breakdown in the background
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
                  ))
              .toList();
          final activities = (data['activities'] as List<dynamic>? ?? [])
              .map((a) => (
                    id: (a['id'] as num).toInt(),
                    name: (a['name'] as String?) ?? 'Activity #${a['id']}',
                    date: (a['startedAt'] as String?)?.substring(0, 10),
                  ))
              .toList();
          setState(() {
            _boundary = boundary;
            _completedStreets = completed;
            _inProgressStreets = inProgress;
            _activities = activities;
          });
        }).catchError((_) {});
      } else {
        setState(() {
          _error = 'Failed to load city tracks (${res.statusCode})';
          _loading = false;
        });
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
              : _tracks.isEmpty
                  ? const Center(child: Text('No activities found in this city.'))
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 720;
                        final mapWidget = Stack(
                          children: [
                            FlutterMap(
                              options: MapOptions(
                                initialCenter: _tracks.first.first,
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
                                  polylines: _selectedActivityIndex != null &&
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
                                          .toList(),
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
                                  '${widget.city.coveredPercent}% • ${widget.city.coveredStreets}/${widget.city.totalStreets} streets',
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
                                    : ListView(
                                        padding: const EdgeInsets.all(12),
                                        children: [
                                          Text(
                                            'Completed (100%): ${_completedStreets.length}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          ),
                                          const SizedBox(height: 4),
                                          for (final name in _completedStreets)
                                            Padding(
                                              padding: const EdgeInsets.symmetric(vertical: 1.5),
                                              child: Text('• $name', style: const TextStyle(fontSize: 12)),
                                            ),
                                          const SizedBox(height: 12),
                                          Text(
                                            'In progress: ${_inProgressStreets.length}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          ),
                                          const SizedBox(height: 4),
                                          for (final s in _inProgressStreets)
                                            Padding(
                                              padding: const EdgeInsets.symmetric(vertical: 2),
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Expanded(
                                                    child: Text('• ${s.name}', style: const TextStyle(fontSize: 12)),
                                                  ),
                                                  Text(
                                                    '${s.pct}%',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      color: Colors.blueAccent,
                                                    ),
                                                  ),
                                                ],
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
