import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'services/auth_service.dart';

import 'web_drop_stub.dart' if (dart.library.js_interop) 'web_drop_web.dart';

class BatchUploadPage extends StatefulWidget {
  final String apiBaseUrl;
  final bool embedded;

  const BatchUploadPage({super.key, required this.apiBaseUrl, this.embedded = false});

  @override
  State<BatchUploadPage> createState() => _BatchUploadPageState();
}

class _BatchUploadPageState extends State<BatchUploadPage> {
  Timer? _pollTimer;
  bool _enabled = true;
  bool _running = false;
  String _uploadDir = '';
  int _pending = 0;
  int _processing = 0;
  int _completed = 0;
  int _ignored = 0;
  int _duplicated = 0;
  int _added = 0;
  int _errorCount = 0;
  int _elapsedMs = 0;
  double _ratePerSec = 0.0;
  String? _lastFile;
  String? _lastError;
  List<String> _recentErrors = const [];
  int _diskUsageBytes = 0;
  bool _uploading = false;
  int _uploadingFileCount = 0;
  int _uploadingTotalBytes = 0;
  String? _uploadError;
  bool _isDraggingFiles = false;
  VoidCallback? _unregisterDrop;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _fetchStatus());
    _unregisterDrop = registerWebFileDrop(
      onDraggingChanged: (dragging) {
        if (mounted) setState(() => _isDraggingFiles = dragging);
      },
      onFilesDropped: (files) {
        _enqueueByteFiles(
          files.map((f) => (name: f.name, bytes: f.bytes as List<int>)).toList(),
        );
      },
    );
  }

  @override
  void dispose() {
    _unregisterDrop?.call();
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchStatus() async {
    try {
      final res = await http.get(
        Uri.parse('${widget.apiBaseUrl}/batch-upload/status'),
        headers: AuthState.authHeaders(),
      );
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
      _processing = (data['processingCount'] as num?)?.toInt() ?? 0;
      _completed = (data['completedCount'] as num?)?.toInt() ?? 0;
      _ignored = (data['ignoredCount'] as num?)?.toInt() ?? 0;
      _duplicated = (data['duplicatedCount'] as num?)?.toInt() ?? 0;
      _added = (data['addedCount'] as num?)?.toInt() ?? 0;
      _errorCount = (data['errorCount'] as num?)?.toInt() ?? 0;
      _elapsedMs = (data['elapsedMs'] as num?)?.toInt() ?? 0;
      _ratePerSec = (data['ratePerSec'] as num?)?.toDouble() ?? 0.0;
      _lastFile = data['lastProcessedFile'] as String?;
      _lastError = data['lastError'] as String?;
      _recentErrors = (data['recentErrors'] as List<dynamic>?)?.cast<String>() ?? const [];
      _diskUsageBytes = (data['diskUsageBytes'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _post(String path) async {
    final res = await http.post(
      Uri.parse('${widget.apiBaseUrl}/batch-upload/$path'),
      headers: AuthState.authHeaders(),
    );
    if (res.statusCode == 200) {
      _apply(jsonDecode(res.body) as Map<String, dynamic>);
    }
  }

  Future<void> _clearFiles() async {
    final res = await http.delete(
      Uri.parse('${widget.apiBaseUrl}/batch-upload/files'),
      headers: AuthState.authHeaders(),
    );
    if (res.statusCode == 200) {
      _apply(jsonDecode(res.body) as Map<String, dynamic>);
    }
  }

  Future<void> _enqueueFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gpx', 'tcx', 'fit', 'gz', 'zip'],
    );
    if (files.isEmpty || _uploading) return;
    if (mounted) {
      setState(() {
        _uploading = true;
        _uploadingFileCount = files.length;
        _uploadingTotalBytes = 0;
        _uploadError = null;
      });
    }
    try {
      for (final file in files) {
        final len = (await file.length()) ?? 0;
        if (mounted) {
          setState(() => _uploadingTotalBytes += len);
        }
        final request = http.MultipartRequest(
          'POST',
          Uri.parse('${widget.apiBaseUrl}/batch-upload/enqueue'),
        );
        request.headers.addAll(AuthState.authHeaders());
        final bytes = await file.readAsBytes();
        request.files.add(http.MultipartFile.fromBytes(
          'files',
          bytes,
          filename: file.name,
        ));
        final streamed = await request.send();
        if (streamed.statusCode == 200) {
          final body = await streamed.stream.bytesToString();
          _apply(jsonDecode(body) as Map<String, dynamic>);
        } else {
          if (mounted) {
            setState(() {
              _uploadError = 'Upload failed (HTTP ${streamed.statusCode})';
            });
          }
          return;
        }
      }
      if (!_running) {
        await _post('trigger');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _uploadError = 'Upload failed: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadingFileCount = 0;
          _uploadingTotalBytes = 0;
        });
      }
    }
  }

  Future<void> _enqueueByteFiles(List<({String name, List<int> bytes})> items) async {
    if (items.isEmpty || _uploading) return;
    final totalBytes = items.fold<int>(0, (sum, item) => sum + item.bytes.length);
    if (mounted) {
      setState(() {
        _uploading = true;
        _uploadingFileCount = items.length;
        _uploadingTotalBytes = totalBytes;
        _uploadError = null;
      });
    }
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('${widget.apiBaseUrl}/batch-upload/enqueue'),
      );
      request.headers.addAll(AuthState.authHeaders());
      for (final item in items) {
        request.files.add(http.MultipartFile.fromBytes(
          'files',
          item.bytes,
          filename: item.name,
        ));
      }
      final streamed = await request.send();
      if (streamed.statusCode == 200) {
        final body = await streamed.stream.bytesToString();
        _apply(jsonDecode(body) as Map<String, dynamic>);
        if (!_running) {
          await _post('trigger');
        }
      } else {
        if (mounted) {
          setState(() {
            _uploadError = 'Upload failed (HTTP ${streamed.statusCode})';
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _uploadError = 'Upload failed: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadingFileCount = 0;
          _uploadingTotalBytes = 0;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _pending + _processing + _completed + _errorCount;
    final progress = total > 0 ? (_completed / total).clamp(0.0, 1.0) : 0.0;

    final content = Stack(
        children: [
          ListView(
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
                  LinearProgressIndicator(
                    value: _uploading || (_running && total == 0) ? null : progress,
                  ),
                  if (_uploading) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Uploading $_uploadingFileCount file(s) '
                            '(${(_uploadingTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MB)... '
                            'In progress, please wait.',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ] else if (_running) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            total > 0
                                ? ((_processing == 0 && _completed == 0)
                                    ? 'Scanning / preparing... (0/$total)'
                                    : 'Processing in progress... ($_completed/$total • ${(100.0 * _completed / total).toStringAsFixed(1)}%)')
                                : 'Processing in progress...',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ] else if (_pending > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Queued: $_pending file(s) waiting to be processed.',
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ] else if (_pending == 0 && _processing == 0 && _completed > 0) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.check_circle, size: 18, color: Colors.greenAccent),
                        const SizedBox(width: 8),
                        Text(
                          'Import completed ($_completed processed, $_added added)',
                          style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.greenAccent),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'Pending: $_pending • Processing: $_processing • Completed: $_completed • Added: $_added • Ignored: $_ignored • Duplicated: $_duplicated • Errors: $_errorCount',
                  ),
                  if (_elapsedMs > 0)
                    Text(
                      'Elapsed: ${_elapsedMs >= 60000 ? '${_elapsedMs ~/ 60000}m ${(_elapsedMs % 60000) ~/ 1000}s' : '${(_elapsedMs / 1000).toStringAsFixed(1)}s'} • Speed: ${_ratePerSec.toStringAsFixed(1)} act/s',
                    ),
                  Text('Disk usage: ${(_diskUsageBytes / (1024 * 1024)).toStringAsFixed(2)} MB'),
                  if (_lastFile != null) Text('Last file: $_lastFile'),
                  if (_uploadError != null)
                    Text(_uploadError!, style: const TextStyle(color: Colors.red)),
                  if (_lastError != null)
                    Text(_lastError!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _uploading ? null : _enqueueFiles,
                        icon: _uploading
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.upload_file),
                        label: Text(_uploading ? 'Uploading...' : 'Add Files to /upload'),
                      ),
                      ElevatedButton.icon(
                        onPressed: _uploading || _running ? null : () => _post('trigger'),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Run Now'),
                      ),
                      if (_running)
                        OutlinedButton.icon(
                          onPressed: _uploading ? null : () => _post('stop'),
                          icon: const Icon(Icons.stop_circle_outlined, color: Colors.orange),
                          label: const Text('Stop', style: TextStyle(color: Colors.orange)),
                        ),
                      if (_errorCount > 0)
                        OutlinedButton.icon(
                          onPressed: _uploading ? null : () => _post('retry-errors'),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry Errors'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _uploading || _running || _diskUsageBytes == 0 ? null : _clearFiles,
                        icon: Icon(
                          Icons.delete_sweep,
                          color: (_uploading || _running || _diskUsageBytes == 0) ? Colors.grey : Colors.red,
                        ),
                        label: Text(
                          'Clear All Files',
                          style: TextStyle(
                            color: (_uploading || _running || _diskUsageBytes == 0) ? Colors.grey : Colors.red,
                          ),
                        ),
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
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _errorCount > _recentErrors.length
                                ? 'Recent Errors (${_recentErrors.length} of $_errorCount)'
                                : 'Errors (${_recentErrors.length})',
                            style: TextStyle(
                              color: Colors.red.shade900,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy all errors',
                          icon: Icon(Icons.copy, size: 18, color: Colors.red.shade900),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: _recentErrors.join('\n')));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Errors copied to clipboard')),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SelectionArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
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
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
          if (_isDraggingFiles)
            Positioned.fill(
              child: Container(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.14),
                child: Center(
                  child: Card(
                    elevation: 6,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.cloud_upload, size: 40, color: Theme.of(context).colorScheme.primary),
                          const SizedBox(height: 8),
                          const Text(
                            'Drop GPX / TCX / FIT / ZIP / GZ files to enqueue',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('Batch Upload (Web Only)')),
      body: content,
    );
  }
}
