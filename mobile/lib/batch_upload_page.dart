import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class BatchUploadPage extends StatefulWidget {
  final String apiBaseUrl;

  const BatchUploadPage({super.key, required this.apiBaseUrl});

  @override
  State<BatchUploadPage> createState() => _BatchUploadPageState();
}

class _BatchUploadPageState extends State<BatchUploadPage> {
  Timer? _pollTimer;
  bool _enabled = true;
  bool _running = false;
  String _uploadDir = '';
  int _pending = 0;
  int _completed = 0;
  int _errorCount = 0;
  String? _lastFile;
  String? _lastError;
  List<String> _recentErrors = const [];
  int _diskUsageBytes = 0;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _fetchStatus());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchStatus() async {
    try {
      final res = await http.get(Uri.parse('${widget.apiBaseUrl}/batch-upload/status'));
      if (res.statusCode == 200) {
        _apply(jsonDecode(res.body) as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  void _apply(Map<String, dynamic> data) {
    if (!mounted) return;
    setState(() {
      _enabled = data['enabled'] == true;
      _running = data['running'] == true;
      _uploadDir = data['uploadDir'] as String? ?? '';
      _pending = (data['pendingCount'] as num?)?.toInt() ?? 0;
      _completed = (data['completedCount'] as num?)?.toInt() ?? 0;
      _errorCount = (data['errorCount'] as num?)?.toInt() ?? 0;
      _lastFile = data['lastProcessedFile'] as String?;
      _lastError = data['lastError'] as String?;
      _recentErrors = (data['recentErrors'] as List<dynamic>?)?.cast<String>() ?? const [];
      _diskUsageBytes = (data['diskUsageBytes'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _post(String path) async {
    final res = await http.post(Uri.parse('${widget.apiBaseUrl}/batch-upload/$path'));
    if (res.statusCode == 200) {
      _apply(jsonDecode(res.body) as Map<String, dynamic>);
    }
  }

  Future<void> _clearFiles() async {
    final res = await http.delete(Uri.parse('${widget.apiBaseUrl}/batch-upload/files'));
    if (res.statusCode == 200) {
      _apply(jsonDecode(res.body) as Map<String, dynamic>);
    }
  }

  Future<void> _enqueueFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gpx', 'tcx', 'gz', 'zip'],
    );
    if (files.isEmpty) return;

    final request = http.MultipartRequest(
      'POST',
      Uri.parse('${widget.apiBaseUrl}/batch-upload/enqueue'),
    );
    for (final file in files) {
      final bytes = await file.readAsBytes();
      request.files.add(http.MultipartFile.fromBytes(
        'files',
        bytes,
        filename: file.name,
      ));
    }
    final streamed = await request.send();
    if (streamed.statusCode == 200) {
      final body = await streamed.stream.bytesToString();
      _apply(jsonDecode(body) as Map<String, dynamic>);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _pending + _completed + _errorCount;
    final progress = total > 0 ? (_completed / total).clamp(0.0, 1.0) : 0.0;

    return Scaffold(
      appBar: AppBar(title: const Text('Batch Upload (Web Only)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-watch /upload folder (every 10s)'),
                    subtitle: Text(_uploadDir),
                    value: _enabled,
                    onChanged: (val) => _post('toggle?enabled=$val'),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: _running && total == 0 ? null : progress),
                  const SizedBox(height: 8),
                  Text('Pending: $_pending • Completed: $_completed • Errors: $_errorCount'),
                  Text('Disk usage: ${(_diskUsageBytes / (1024 * 1024)).toStringAsFixed(2)} MB'),
                  if (_lastFile != null) Text('Last file: $_lastFile'),
                  if (_lastError != null)
                    Text(_lastError!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _enqueueFiles,
                        icon: const Icon(Icons.upload_file),
                        label: const Text('Add Files to /upload'),
                      ),
                      ElevatedButton.icon(
                        onPressed: _running ? null : () => _post('trigger'),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Run Now'),
                      ),
                      if (_errorCount > 0)
                        OutlinedButton.icon(
                          onPressed: () => _post('retry-errors'),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry Errors'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _running || _diskUsageBytes == 0 ? null : _clearFiles,
                        icon: const Icon(Icons.delete_sweep, color: Colors.red),
                        label: const Text('Clear All Files', style: TextStyle(color: Colors.red)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_recentErrors.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Errors (${_recentErrors.length})',
                      style: TextStyle(
                        color: Colors.red.shade900,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final err in _recentErrors)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '• $err',
                          style: TextStyle(color: Colors.red.shade800),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
