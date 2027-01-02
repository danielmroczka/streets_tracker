import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'services/auth_service.dart';

import 'theme_prefs_stub.dart' if (dart.library.js_interop) 'theme_prefs_web.dart';

class StravaSyncPage extends StatefulWidget {
  final String apiBaseUrl;

  const StravaSyncPage({super.key, required this.apiBaseUrl});

  @override
  State<StravaSyncPage> createState() => _StravaSyncPageState();
}

class _StravaSyncPageState extends State<StravaSyncPage> {
  final _clientIdController = TextEditingController();
  final _clientSecretController = TextEditingController();
  final _refreshTokenController = TextEditingController();
  final _tokenController = TextEditingController();
  Timer? _pollTimer;

  bool _hasToken = false;
  bool _hasClientCredentials = false;
  bool _hasRefreshToken = false;
  bool _showSecrets = false;
  bool get _canSync => _hasToken || (_hasClientCredentials && _hasRefreshToken);
  String? _savedClientId;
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
    _schedulePoll();
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    if (_status != 'RUNNING' && !_canSync) return;
    final interval = _status == 'RUNNING' ? const Duration(seconds: 3) : const Duration(seconds: 30);
    _pollTimer = Timer(interval, () async {
      if (!mounted) return;
      await _fetchStatus();
      if (mounted) _schedulePoll();
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _clientIdController.dispose();
    _clientSecretController.dispose();
    _refreshTokenController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _fetchStatus() async {
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/strava/status'),
        headers: AuthState.authHeaders(),
      );
      if (res.statusCode == 200) {
        _applyStatus(jsonDecode(res.body) as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  void _applyStatus(Map<String, dynamic> data) {
    if (!mounted) return;
    setState(() {
      _hasToken = data['hasToken'] == true;
      _hasClientCredentials = data['hasClientCredentials'] == true;
      _hasRefreshToken = data['hasRefreshToken'] == true;
      _savedClientId = data['clientId'] as String?;
      if (_clientIdController.text.isEmpty && _savedClientId != null) {
        _clientIdController.text = _savedClientId!;
      }
      _autoSync = data['autoSyncEnabled'] == true;
      _status = data['status'] as String? ?? 'IDLE';
      _currentPage = (data['currentPage'] as num?)?.toInt() ?? 1;
      _totalEstimated = (data['totalEstimated'] as num?)?.toInt() ?? 0;
      _exportedCount = (data['exportedCount'] as num?)?.toInt() ?? 0;
      _failedCount = (data['failedCount'] as num?)?.toInt() ?? 0;
      _lastError = data['lastError'] as String?;
    });
    _schedulePoll();
  }

  Future<void> _saveConfig({bool? autoSync}) async {
    final res = await http.post(
      Uri.parse('${widget.apiBaseUrl}/strava/config'),
      headers: AuthState.authHeaders({'Content-Type': 'application/json'}),
      body: jsonEncode({
        'clientId': _clientIdController.text.trim().isEmpty ? null : _clientIdController.text.trim(),
        'clientSecret': _clientSecretController.text.trim().isEmpty ? null : _clientSecretController.text.trim(),
        'refreshToken': _refreshTokenController.text.trim().isEmpty ? null : _refreshTokenController.text.trim(),
        'accessToken': _tokenController.text.trim().isEmpty ? null : _tokenController.text.trim(),
        'autoSyncEnabled': autoSync ?? _autoSync,
      }),
    );
    if (res.statusCode == 200) {
      _clientSecretController.clear();
      _refreshTokenController.clear();
      _tokenController.clear();
      _applyStatus(jsonDecode(res.body) as Map<String, dynamic>);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Strava settings saved')),
        );
      }
    }
  }

  Future<void> _connectWithStrava() async {
    await _saveConfig();
    final cid = _clientIdController.text.trim().isNotEmpty
        ? _clientIdController.text.trim()
        : (_savedClientId ?? '');
    if (cid.isEmpty) return;

    final stateRes = await http.post(
      Uri.parse('${widget.apiBaseUrl}/strava/oauth/state'),
      headers: AuthState.authHeaders(),
    );
    if (stateRes.statusCode != 200) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to start Strava OAuth flow')),
        );
      }
      return;
    }
    final state = (jsonDecode(stateRes.body) as Map<String, dynamic>)['state'] as String? ?? '';
    final redirectUri = Uri.base
        .resolve('${widget.apiBaseUrl}/strava/oauth/callback')
        .toString();
    final authUri = Uri.https('www.strava.com', '/oauth/authorize', {
      'client_id': cid,
      'response_type': 'code',
      'redirect_uri': redirectUri,
      'approval_prompt': 'force',
      'scope': 'activity:read_all',
      if (state.isNotEmpty) 'state': state,
    });
    openExternalUrl(authUri.toString());
  }

  Future<void> _action(String endpoint) async {
    final res = await http.post(
      Uri.parse('${widget.apiBaseUrl}/strava/sync/$endpoint'),
      headers: AuthState.authHeaders(),
    );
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
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Free API Key Setup (strava.com/settings/api)', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '1. Create a free app at strava.com/settings/api (Authorization Callback Domain: localhost or your server host).\n'
                    '2. Enter Client ID & Client Secret below, click "Connect with Strava" (auto-refreshes tokens every 6h) or paste your Refresh Token directly.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Chip(
                        avatar: Icon(
                          _hasClientCredentials ? Icons.check_circle : Icons.warning_amber_rounded,
                          size: 16,
                          color: _hasClientCredentials ? Colors.green : Colors.amber,
                        ),
                        label: Text(_hasClientCredentials ? 'Client ID/Secret saved' : 'Client ID/Secret missing'),
                        visualDensity: VisualDensity.compact,
                      ),
                      Chip(
                        avatar: Icon(
                          _hasRefreshToken ? Icons.autorenew : Icons.warning_amber_rounded,
                          size: 16,
                          color: _hasRefreshToken ? Colors.green : Colors.amber,
                        ),
                        label: Text(_hasRefreshToken ? 'Auto-refresh active' : 'No refresh token'),
                        visualDensity: VisualDensity.compact,
                      ),
                      Chip(
                        avatar: Icon(
                          _hasToken ? Icons.key : Icons.key_off,
                          size: 16,
                          color: _hasToken ? Colors.green : Colors.amber,
                        ),
                        label: Text(_hasToken ? 'Token ready' : 'No token'),
                        visualDensity: VisualDensity.compact,
                      ),
                      IconButton(
                        tooltip: _showSecrets ? 'Hide secrets' : 'Show secrets',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(_showSecrets ? Icons.visibility_off : Icons.visibility, size: 18),
                        onPressed: () => setState(() => _showSecrets = !_showSecrets),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 560;
                      final clientIdField = TextField(
                        controller: _clientIdController,
                        autofillHints: const [],
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Strava Client ID',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                      );
                      final clientSecretField = TextField(
                        controller: _clientSecretController,
                        autofillHints: const [],
                        enableSuggestions: false,
                        autocorrect: false,
                        obscureText: !_showSecrets,
                        decoration: InputDecoration(
                          labelText: _hasClientCredentials ? 'Client Secret (saved)' : 'Strava Client Secret',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      );
                      final refreshField = TextField(
                        controller: _refreshTokenController,
                        autofillHints: const [],
                        enableSuggestions: false,
                        autocorrect: false,
                        obscureText: !_showSecrets,
                        decoration: InputDecoration(
                          labelText: _hasRefreshToken ? 'Refresh Token (saved)' : 'Refresh Token (optional if using Connect)',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      );
                      final accessField = TextField(
                        controller: _tokenController,
                        obscureText: !_showSecrets,
                        decoration: InputDecoration(
                          labelText: _hasToken ? 'Access Token (auto-managed)' : 'Manual Access Token (optional)',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      );
                      if (wide) {
                        return Column(
                          children: [
                            Row(
                              children: [
                                Expanded(child: clientIdField),
                                const SizedBox(width: 10),
                                Expanded(child: clientSecretField),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(child: refreshField),
                                const SizedBox(width: 10),
                                Expanded(child: accessField),
                              ],
                            ),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          clientIdField,
                          const SizedBox(height: 10),
                          clientSecretField,
                          const SizedBox(height: 10),
                          refreshField,
                          const SizedBox(height: 10),
                          accessField,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-sync new Walk/Run activities (every 5 min)'),
                    value: _autoSync,
                    onChanged: (val) => _saveConfig(autoSync: val),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _saveConfig(),
                        icon: const Icon(Icons.save, size: 18),
                        label: const Text('Save Credentials'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _connectWithStrava,
                        icon: const Icon(Icons.link, size: 18),
                        label: const Text('Connect with Strava'),
                      ),
                    ],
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
                    Text(
                      _lastError!.contains('Inactive') && _lastError!.contains('403')
                          ? 'Strava API app is currently marked Inactive (HTTP 403). Check your Strava API settings or reconnect with an active app.'
                          : _lastError!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        onPressed: (_status == 'RUNNING' || !_canSync) ? null : () => _action('start'),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(_status == 'PAUSED' ? 'Resume' : 'Start'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _status == 'RUNNING' ? () => _action('pause') : null,
                        icon: const Icon(Icons.pause),
                        label: const Text('Pause'),
                      ),
                      OutlinedButton.icon(
                        onPressed: !_canSync ? null : () => _action('restart'),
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
        ),
      ),
    );
  }
}
