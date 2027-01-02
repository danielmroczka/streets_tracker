import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../city_map_page.dart';
import '../../models/city_coverage.dart';
import '../../services/auth_service.dart';

class AdminSegmentsTab extends StatefulWidget {
  final String apiBaseUrl;
  const AdminSegmentsTab({super.key, required this.apiBaseUrl});

  @override
  State<AdminSegmentsTab> createState() => AdminSegmentsTabState();
}

class AdminSegmentsTabState extends State<AdminSegmentsTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];
  String _searchQuery = '';
  String _sortBy = 'segments'; // segments, streets, coverage, missing, name
  bool _sortAsc = false;
  String _filter = 'all'; // all, missing, complete, empty
  final Set<int> _recalculatingCityIds = {};
  final Set<int> _importingConnectorsCityIds = {};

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
        Uri.parse('${widget.apiBaseUrl}/admin/segments/summary'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200 && mounted) {
        final raw = jsonDecode(res.body) as List<dynamic>;
        setState(() {
          _rows = raw.cast<Map<String, dynamic>>();
          _loading = false;
        });
      } else if (mounted) {
        setState(() {
          _error = 'Failed to load segments (${res.statusCode})';
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Error: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _importConnectors(int cityId, String cityName) async {
    setState(() => _importingConnectorsCityIds.add(cityId));
    try {
      final res = await http.post(
        Uri.parse('${widget.apiBaseUrl}/admin/cities/$cityId/import-connectors'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final imported = (data['connectorsImported'] as num?)?.toInt() ?? 0;
        final total = (data['totalConnectors'] as num?)?.toInt() ?? imported;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Imported $imported routing connectors for $cityName (total: $total)')),
        );
        await _load();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to import connectors for $cityName (${res.statusCode})')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error importing connectors: $e')),
      );
    } finally {
      if (mounted) setState(() => _importingConnectorsCityIds.remove(cityId));
    }
  }

  Future<void> _recalculateCity(int cityId, String cityName) async {
    setState(() => _recalculatingCityIds.add(cityId));
    try {
      final res = await http.post(
        Uri.parse('${widget.apiBaseUrl}/coverage/recalculate?cityId=$cityId'),
        headers: AuthState.authHeaders(),
      );
      if (!mounted) return;
      if (res.statusCode == 200 || res.statusCode == 202) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Started coverage recalculation for $cityName')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to start recalculation (${res.statusCode})')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) setState(() => _recalculatingCityIds.remove(cityId));
    }
  }

  List<Map<String, dynamic>> get _filteredRows {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = _rows.where((r) {
      final name = (r['cityName']?.toString() ?? '').toLowerCase();
      final country = (r['country']?.toString() ?? '').toLowerCase();
      if (q.isNotEmpty && !name.contains(q) && !country.contains(q)) {
        return false;
      }
      final segs = (r['segmentCount'] as num?)?.toInt() ?? 0;
      final cov = (r['coveredSegmentCount'] as num?)?.toInt() ?? 0;
      switch (_filter) {
        case 'missing':
          return segs > 0 && cov < segs;
        case 'complete':
          return segs > 0 && cov >= segs;
        case 'empty':
          return segs == 0;
        default:
          return true;
      }
    }).toList();

    filtered.sort((a, b) {
      final aName = (a['cityName']?.toString() ?? '').toLowerCase();
      final bName = (b['cityName']?.toString() ?? '').toLowerCase();
      final aStreets = (a['streetCount'] as num?)?.toInt() ?? 0;
      final bStreets = (b['streetCount'] as num?)?.toInt() ?? 0;
      final aSegs = (a['segmentCount'] as num?)?.toInt() ?? 0;
      final bSegs = (b['segmentCount'] as num?)?.toInt() ?? 0;
      final aCov = (a['coveredSegmentCount'] as num?)?.toInt() ?? 0;
      final bCov = (b['coveredSegmentCount'] as num?)?.toInt() ?? 0;

      int cmp;
      switch (_sortBy) {
        case 'streets':
          cmp = aStreets.compareTo(bStreets);
          break;
        case 'coverage':
          final aPct = aSegs > 0 ? aCov / aSegs : 0.0;
          final bPct = bSegs > 0 ? bCov / bSegs : 0.0;
          cmp = aPct.compareTo(bPct);
          break;
        case 'missing':
          cmp = (aSegs - aCov).compareTo(bSegs - bCov);
          break;
        case 'name':
          cmp = aName.compareTo(bName);
          break;
        default:
          cmp = aSegs.compareTo(bSegs);
      }
      return _sortAsc ? cmp : -cmp;
    });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 8),
            FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Retry')),
          ],
        ),
      );
    }

    final rows = _filteredRows;
    final totalSegments = rows.fold<int>(0, (sum, r) => sum + ((r['segmentCount'] as num?)?.toInt() ?? 0));
    final totalCovered = rows.fold<int>(0, (sum, r) => sum + ((r['coveredSegmentCount'] as num?)?.toInt() ?? 0));
    final overallPct = totalSegments > 0 ? (totalCovered / totalSegments * 100.0) : 0.0;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cities: ${rows.length}/${_rows.length}  •  Segments: $totalSegments  •  Routable: $totalCovered (${overallPct.toStringAsFixed(1)}%)',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: 'Search city or country...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _sortBy,
                    isDense: true,
                    items: const [
                      DropdownMenuItem(value: 'segments', child: Text('Sort: Segments')),
                      DropdownMenuItem(value: 'streets', child: Text('Sort: Streets')),
                      DropdownMenuItem(value: 'coverage', child: Text('Sort: Coverage %')),
                      DropdownMenuItem(value: 'missing', child: Text('Sort: Missing')),
                      DropdownMenuItem(value: 'name', child: Text('Sort: Name')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _sortBy = v);
                    },
                  ),
                  IconButton(
                    icon: Icon(_sortAsc ? Icons.arrow_upward : Icons.arrow_downward, size: 18),
                    tooltip: _sortAsc ? 'Ascending' : 'Descending',
                    onPressed: () => setState(() => _sortAsc = !_sortAsc),
                  ),
                  ChoiceChip(
                    label: const Text('All'),
                    selected: _filter == 'all',
                    onSelected: (_) => setState(() => _filter = 'all'),
                    visualDensity: VisualDensity.compact,
                  ),
                  ChoiceChip(
                    label: const Text('With missing'),
                    selected: _filter == 'missing',
                    onSelected: (_) => setState(() => _filter = 'missing'),
                    visualDensity: VisualDensity.compact,
                  ),
                  ChoiceChip(
                    label: const Text('Complete'),
                    selected: _filter == 'complete',
                    onSelected: (_) => setState(() => _filter = 'complete'),
                    visualDensity: VisualDensity.compact,
                  ),
                  ChoiceChip(
                    label: const Text('Empty'),
                    selected: _filter == 'empty',
                    onSelected: (_) => setState(() => _filter = 'empty'),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('No cities match the current filter.'))
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final r = rows[index];
                    final cityId = (r['cityId'] as num?)?.toInt();
                    final name = r['cityName']?.toString() ?? '';
                    final country = r['country']?.toString() ?? '';
                    final streets = (r['streetCount'] as num?)?.toInt() ?? 0;
                    final segments = (r['segmentCount'] as num?)?.toInt() ?? 0;
                    final covered = (r['coveredSegmentCount'] as num?)?.toInt() ?? 0;
                    final connectors = (r['connectorCount'] as num?)?.toInt() ?? 0;
                    final missing = (segments - covered).clamp(0, segments);
                    final ratio = segments > 0 ? (covered / segments).clamp(0.0, 1.0) : 0.0;
                    final pct = (ratio * 100.0).toStringAsFixed(1);
                    final isRecalc = cityId != null && _recalculatingCityIds.contains(cityId);
                    final isImportingConn = cityId != null && _importingConnectorsCityIds.contains(cityId);

                    return ListTile(
                      dense: true,
                      onTap: cityId == null
                          ? null
                          : () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => CityMapPage(
                                    city: CityCoverage(
                                      cityId: cityId,
                                      cityName: name,
                                      country: country.isNotEmpty ? country : null,
                                      totalStreets: streets,
                                      coveredStreets: (ratio * streets).round().clamp(0, streets),
                                      totalLengthM: 0,
                                      coveredLengthM: 0,
                                      coveredRatio: ratio,
                                    ),
                                    apiBaseUrl: widget.apiBaseUrl,
                                  ),
                                ),
                              );
                            },
                      title: Text(country.isNotEmpty ? '$name, $country' : name),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Streets: $streets  •  Routable: $covered / $segments  •  Missing: $missing ($pct%)  •  Connectors: $connectors'),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(value: ratio, minHeight: 4),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Chip(
                            label: Text('$segments seg', style: const TextStyle(fontSize: 12)),
                            visualDensity: VisualDensity.compact,
                          ),
                          if (cityId != null && segments > 0) ...[
                            const SizedBox(width: 4),
                            IconButton(
                              icon: isImportingConn
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : Icon(
                                      Icons.alt_route,
                                      size: 18,
                                      color: connectors == 0 ? Colors.amber : null,
                                    ),
                              tooltip: connectors == 0
                                  ? 'Import OSM routing connectors for $name (missing)'
                                  : 'Refresh OSM routing connectors for $name ($connectors)',
                              onPressed: isImportingConn ? null : () => _importConnectors(cityId, name),
                            ),
                            IconButton(
                              icon: isRecalc
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.sync, size: 18),
                              tooltip: 'Recalculate coverage for $name',
                              onPressed: isRecalc ? null : () => _recalculateCity(cityId, name),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

