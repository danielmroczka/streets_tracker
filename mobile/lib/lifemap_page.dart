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
  bool _loading = true;
  String? _error;
  bool _showSidebar = true;
  List<List<LatLng>> _tracks = const [];
  List<({String name, int pct})> _almostFinished = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final responses = await Future.wait([
        http.get(Uri.parse('${widget.apiBaseUrl}/activities/lifemap')),
        http.get(Uri.parse('${widget.apiBaseUrl}/streets/almost-finished')),
      ]);
      if (responses[0].statusCode == 200) {
        final raw = jsonDecode(responses[0].body) as List<dynamic>;
        _tracks = raw
            .map((t) => (t as List<dynamic>)
                .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
                .toList())
            .where((t) => t.isNotEmpty)
            .toList();
      }
      if (responses[1].statusCode == 200) {
        final raw = jsonDecode(responses[1].body) as List<dynamic>;
        _almostFinished = raw
            .map((e) => (
                  name: e['name'].toString(),
                  pct: (e['coveredPercent'] as num?)?.toInt() ?? 0,
                ))
            .toList();
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load LifeMap: $e';
          _loading = false;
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final map = Stack(
                      children: [
                        FlutterMap(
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
