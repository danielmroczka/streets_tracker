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

  @override
  void initState() {
    super.initState();
    _loadTracks();
  }

  Future<void> _loadTracks() async {
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/cities/${widget.city.cityId}/tracks'),
      );
      if (res.statusCode == 200) {
        final rawTracks = jsonDecode(res.body) as List<dynamic>;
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
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.city.cityName} (${_tracks.length} activities)'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
              : _tracks.isEmpty
                  ? const Center(child: Text('No activities found in this city.'))
                  : FlutterMap(
                      options: MapOptions(
                        initialCenter: _tracks.first.first,
                        initialZoom: 12,
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.streetstracker.app',
                        ),
                        PolylineLayer(
                          polylines: _tracks
                              .map((pts) => Polyline(
                                    points: pts,
                                    strokeWidth: 3.5,
                                    color: Colors.teal,
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
    );
  }
}
