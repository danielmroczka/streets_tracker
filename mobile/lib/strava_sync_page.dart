import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class StravaSyncPage extends StatefulWidget {
  final String apiBaseUrl;

  const StravaSyncPage({super.key, required this.apiBaseUrl});

  @override
  State<StravaSyncPage> createState() => _StravaSyncPageState();
}

class _StravaSyncPageState extends State<StravaSyncPage> {
  final _tokenController = TextEditingController();
  Timer? _pollTimer;

  bool _hasToken = false;
  bool _autoSync = false;
  String _status = 'IDLE';
  int _currentPage = 1;
  int _totalEstimated = 0;
  int _exportedCount = 0;
  int _failedCount = 0;
  String? _lastError;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _fetchStatus());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _fetchStatus() async {
    try {
      final res = await http.get(Uri.parse('${widget.apiBaseUrl}/strava/status'));
      if (res.statusCode == 200) {
        _applyStatus(jsonDecode(res.body) as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  void _applyStatus(Map<String, dynamic> data) {
    if (!mounted) return;
    setState(() {
      _hasToken = data['hasToken'] == true;
      _autoSync = data['autoSyncEnabled'] == true;
      _status = data['status'] as String? ?? 'IDLE';
      _currentPage = (data['currentPage'] as num?)?.toInt() ?? 1;
      _totalEstimated = (data['totalEstimated'] as num?)?.toInt() ?? 0;
      _exportedCount = (data['exportedCount'] as num?)?.toInt() ?? 0;
      _failedCount = (data['failedCount'] as num?)?.toInt() ?? 0;
      _lastError = data['lastError'] as String?;
    });
  }

  Future<void> _saveConfig({bool? autoSync}) async {
    final res = await http.post(
      Uri.parse('${widget.apiBaseUrl}/strava/config'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'accessToken': _tokenController.text.trim().isEmpty ? null : _tokenController.text.trim(),
        'autoSyncEnabled': autoSync ?? _autoSync,
      }),
    );
    if (res.statusCode == 200) {
      _tokenController.clear();
      _applyStatus(jsonDecode(res.body) as Map<String, dynamic>);
    }
  }

  Future<void> _action(String endpoint) async {
    final res = await http.post(Uri.parse('${widget.apiBaseUrl}/strava/sync/$endpoint'));
    if (res.statusCode == 200) {
      _applyStatus(jsonDecode(res.body) as Map<String, dynamic>);
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _totalEstimated > 0
        ? (_exportedCount / _totalEstimated).clamp(0.0, 1.0)
        : (_status == 'COMPLETED' ? 1.0 : 0.0);
    final remaining = (_totalEstimated - _exportedCount).clamp(0, 999999);

    return Scaffold(
      appBar: AppBar(title: const Text('Strava Sync (Web Only • Walk & Run)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Configuration', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _tokenController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: _hasToken ? 'Strava Access Token (saved)' : 'Strava Access Token',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-sync new Walk/Run activities'),
                    value: _autoSync,
                    onChanged: (val) => _saveConfig(autoSync: val),
                  ),
                  ElevatedButton(
                    onPressed: () => _saveConfig(),
                    child: const Text('Save Token & Settings'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sync Status: $_status', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: _status == 'RUNNING' && _totalEstimated == 0 ? null : progress),
                  const SizedBox(height: 8),
                  Text('Exported: $_exportedCount • Remaining (est.): $remaining • Failed: $_failedCount • Page: $_currentPage'),
                  if (_lastError != null) ...[
                    const SizedBox(height: 8),
                    Text(_lastError!, style: const TextStyle(color: Colors.red)),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _status == 'RUNNING' ? null : () => _action('start'),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(_status == 'PAUSED' ? 'Resume' : 'Start'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _status == 'RUNNING' ? () => _action('pause') : null,
                        icon: const Icon(Icons.pause),
                        label: const Text('Pause'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _action('restart'),
                        icon: const Icon(Icons.restart_alt),
                        label: const Text('Restart'),
                      ),
                      if (_failedCount > 0 || _status == 'ERROR')
                        OutlinedButton.icon(
                          onPressed: () => _action('retry'),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
