import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class LifeMapPage extends StatefulWidget {
  const LifeMapPage({super.key, required this.apiBaseUrl});

  final String apiBaseUrl;

  @override
  State<LifeMapPage> createState() => _LifeMapPageState();
}

class _LifeMapPageState extends State<LifeMapPage> {
  final MapController _mapController = MapController();
  bool _fetching = true;
  int _loadedCount = 0;
  int _totalCount = 0;
  String? _error;
  bool _showSidebar = true;
  List<List<LatLng>> _tracks = [];
  List<({String name, int pct})> _almostFinished = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _fetching = true;
      _loadedCount = 0;
      _totalCount = 0;
      _error = null;
      _tracks = [];
    });

    // Load almost-finished streets independently
    http.get(Uri.parse('${widget.apiBaseUrl}/streets/almost-finished')).then((res) {
      if (!mounted || res.statusCode != 200) return;
      final raw = jsonDecode(res.body) as List<dynamic>;
      setState(() {
        _almostFinished = raw
            .map((e) => (
                  name: e['name'].toString(),
                  pct: (e['coveredPercent'] as num?)?.toInt() ?? 0,
                ))
            .toList();
      });
    }).catchError((_) {});

    try {
      final res = await http.get(Uri.parse('${widget.apiBaseUrl}/activities/lifemap'));
      if (!mounted) return;
      if (res.statusCode != 200) {
        setState(() {
          _error = 'Failed to load LifeMap (${res.statusCode})';
          _fetching = false;
        });
        return;
      }

      final raw = jsonDecode(res.body) as List<dynamic>;
      final allTracks = raw
          .map((t) => (t as List<dynamic>)
              .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
              .toList())
          .where((t) => t.isNotEmpty)
          .toList();

      setState(() {
        _fetching = false;
        _totalCount = allTracks.length;
      });

      if (allTracks.isNotEmpty) {
        _mapController.move(allTracks.first.first, 6);
      }

      const batchSize = 25;
      for (var i = 0; i < allTracks.length; i += batchSize) {
        if (!mounted) return;
        final end = (i + batchSize).clamp(0, allTracks.length);
        setState(() {
          _tracks.addAll(allTracks.sublist(i, end));
          _loadedCount = end;
        });
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load LifeMap: $e';
          _fetching = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final center = _tracks.isNotEmpty ? _tracks.first.first : const LatLng(52.2297, 21.0122);

    return Scaffold(
      appBar: AppBar(
        title: Text('LifeMap (${_tracks.length} tracks)'),
        actions: [
          IconButton(
            icon: Icon(_showSidebar ? Icons.view_sidebar : Icons.view_sidebar_outlined),
            tooltip: _showSidebar ? 'Hide Almost Finished panel' : 'Show Almost Finished panel',
            onPressed: () => setState(() => _showSidebar = !_showSidebar),
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
          : LayoutBuilder(
              builder: (context, constraints) {
                final isLoadingTracks = _fetching || (_totalCount > 0 && _loadedCount < _totalCount);
                final map = Stack(
                  children: [
                    FlutterMap(
                      mapController: _mapController,
                      options: MapOptions(initialCenter: center, initialZoom: 6),
                          children: [
                            TileLayer(
                              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName: 'com.streetstracker.mobile',
                            ),
                            PolylineLayer(
                              polylines: _tracks
                                  .map((t) => Polyline(
                                        points: t,
                                        strokeWidth: 2.5,
                                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.72),
                                      ))
                                  .toList(),
                            ),
                          ],
                        ),
                        if (isLoadingTracks)
                          Positioned(
                            top: 12,
                            left: 12,
                            right: 12,
                            child: Center(
                              child: Container(
                                constraints: const BoxConstraints(maxWidth: 320),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.78),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _fetching
                                          ? 'Loading activities...'
                                          : 'Loading activities: $_loadedCount / $_totalCount',
                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                                    ),
                                    const SizedBox(height: 6),
                                    LinearProgressIndicator(
                                      value: (!_fetching && _totalCount > 0) ? _loadedCount / _totalCount : null,
                                      minHeight: 4,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ],
                                ),
                              ),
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
                              '${_tracks.length} tracks • ${_almostFinished.length} almost finished',
                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ],
                    );
                    if (!_showSidebar) return map;
                    final isWide = constraints.maxWidth >= 720;
                    final panel = Card(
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
                            child: Text(
                              'Almost Finished (80–99%): ${_almostFinished.length}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: _almostFinished.isEmpty
                                ? const Center(child: Text('No streets in 80–99% range.'))
                                : ListView.builder(
                                    itemCount: _almostFinished.length,
                                    itemBuilder: (context, index) {
                                      final s = _almostFinished[index];
                                      return ListTile(
                                        dense: true,
                                        title: Text(s.name, style: const TextStyle(fontSize: 13)),
                                        subtitle: Padding(
                                          padding: const EdgeInsets.only(top: 4),
                                          child: LinearProgressIndicator(
                                            value: (s.pct / 100.0).clamp(0.0, 1.0),
                                            minHeight: 4,
                                            borderRadius: BorderRadius.circular(4),
                                            color: Colors.orange,
                                          ),
                                        ),
                                        trailing: Text(
                                          '${s.pct}%',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: Colors.orange,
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
                          Expanded(child: map),
                          SizedBox(width: 300, child: panel),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Expanded(flex: 6, child: map),
                        Expanded(flex: 4, child: panel),
                      ],
                    );
                  },
                ),
    );
  }
}
