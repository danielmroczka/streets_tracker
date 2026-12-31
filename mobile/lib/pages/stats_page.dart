import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../services/auth_service.dart';

class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.apiBaseUrl});

  final String apiBaseUrl;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _cities = const [];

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
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/cities/coverage'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        final raw = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _cities = raw.cast<Map<String, dynamic>>();
          _loading = false;
        });
      } else {
        setState(() {
          _error = 'HTTP ${res.statusCode}';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalCities = _cities.length;
    int totalStreets = 0;
    int coveredStreets = 0;
    double totalKm = 0;
    double coveredKm = 0;

    final byCountry = <String, ({int cities, int total, int covered, double totalKm, double coveredKm})>{};
    for (final c in _cities) {
      final country = (c['country']?.toString().trim().isNotEmpty ?? false) ? c['country'].toString() : 'Other';
      final ts = (c['totalStreets'] as num?)?.toInt() ?? 0;
      final cs = (c['coveredStreets'] as num?)?.toInt() ?? 0;
      final tkm = ((c['totalLengthM'] as num?)?.toDouble() ?? 0) / 1000.0;
      final ckm = ((c['coveredLengthM'] as num?)?.toDouble() ?? 0) / 1000.0;
      totalStreets += ts;
      coveredStreets += cs;
      totalKm += tkm;
      coveredKm += ckm;
      final prev = byCountry[country] ?? (cities: 0, total: 0, covered: 0, totalKm: 0.0, coveredKm: 0.0);
      byCountry[country] = (
        cities: prev.cities + 1,
        total: prev.total + ts,
        covered: prev.covered + cs,
        totalKm: prev.totalKm + tkm,
        coveredKm: prev.coveredKm + ckm,
      );
    }

    final overallPct = totalStreets > 0 ? coveredStreets * 100.0 / totalStreets : 0.0;
    final countryEntries = byCountry.entries.toList()
      ..sort((a, b) => b.value.covered.compareTo(a.value.covered));
    final topCities = List<Map<String, dynamic>>.from(_cities)
      ..sort((a, b) => ((b['coveredStreets'] as num?)?.toInt() ?? 0)
          .compareTo((a['coveredStreets'] as num?)?.toInt() ?? 0));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Report & Statistics'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), tooltip: 'Refresh', onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('Error: $_error'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          _KpiCard(title: 'Cities', value: '$totalCities', icon: Icons.location_city),
                          _KpiCard(
                            title: 'Streets Covered',
                            value: '$coveredStreets / $totalStreets',
                            subtitle: '${overallPct.toStringAsFixed(1)}%',
                            icon: Icons.route,
                          ),
                          _KpiCard(
                            title: 'Distance Covered',
                            value: '${coveredKm.toStringAsFixed(1)} km',
                            subtitle: 'of ${totalKm.toStringAsFixed(1)} km',
                            icon: Icons.straighten,
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Text('By Country', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      for (final e in countryEntries)
                        _ProgressRow(
                          title: '${e.key} (${e.value.cities} cities)',
                          ratio: e.value.total > 0 ? e.value.covered / e.value.total : 0.0,
                          trailing: '${e.value.covered}/${e.value.total} • ${e.value.coveredKm.toStringAsFixed(0)} km',
                        ),
                      const SizedBox(height: 24),
                      Text('Top Cities', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      for (final c in topCities.take(15))
                        _ProgressRow(
                          title: '${c['cityName']} (${c['country'] ?? ''})',
                          ratio: ((c['totalStreets'] as num?)?.toInt() ?? 0) > 0
                              ? ((c['coveredStreets'] as num?)?.toInt() ?? 0) / ((c['totalStreets'] as num?)?.toInt() ?? 1)
                              : 0.0,
                          trailing:
                              '${c['coveredStreets'] ?? 0}/${c['totalStreets'] ?? 0} • ${(((c['coveredLengthM'] as num?)?.toDouble() ?? 0) / 1000.0).toStringAsFixed(1)} km',
                        ),
                    ],
                  ),
                ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.title, required this.value, this.subtitle, required this.icon});

  final String title;
  final String value;
  final String? subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.bodySmall),
                    Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                    if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({required this.title, required this.ratio, required this.trailing});

  final String title;
  final double ratio;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final pct = (ratio * 100).clamp(0.0, 100.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w500))),
              Text('${pct.toStringAsFixed(1)}% • $trailing', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(value: ratio.clamp(0.0, 1.0), minHeight: 8, borderRadius: BorderRadius.circular(4)),
        ],
      ),
    );
  }
}
