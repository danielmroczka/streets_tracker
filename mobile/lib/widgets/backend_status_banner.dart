import 'dart:async';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Displays a slim red banner when the backend is unreachable.
///
/// When [onlineListenable] is provided (e.g. from `HomeShell`), the banner
/// reuses that single health signal instead of issuing duplicate `/health` polls.
/// Users can collapse the banner into a compact red cloud-off icon; both the
/// banner and icon automatically disappear once communication is restored.
class BackendStatusBanner extends StatefulWidget {
  final String apiBaseUrl;
  final ValueListenable<bool>? onlineListenable;

  const BackendStatusBanner({
    super.key,
    required this.apiBaseUrl,
    this.onlineListenable,
  });

  @override
  State<BackendStatusBanner> createState() => _BackendStatusBannerState();
}

class _BackendStatusBannerState extends State<BackendStatusBanner> {
  Timer? _timer;
  bool _offline = false;
  bool _collapsed = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    final external = widget.onlineListenable;
    if (external != null) {
      _offline = !external.value;
      external.addListener(_onExternalStatusChanged);
    } else {
      _check();
      _timer = Timer.periodic(const Duration(seconds: 10), (_) => _check());
    }
  }

  void _onExternalStatusChanged() {
    final isOnline = widget.onlineListenable?.value ?? true;
    if (mounted && _offline == isOnline) {
      setState(() {
        _offline = !isOnline;
        if (isOnline) _collapsed = false;
      });
    }
  }

  @override
  void dispose() {
    widget.onlineListenable?.removeListener(_onExternalStatusChanged);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking) return;
    _checking = true;
    try {
      final res = await http
          .get(Uri.parse('${widget.apiBaseUrl}/health'))
          .timeout(const Duration(seconds: 4));
      final isOnline = res.statusCode >= 200 && res.statusCode < 500;
      if (mounted && _offline == isOnline) {
        setState(() {
          _offline = !isOnline;
          if (isOnline) _collapsed = false;
        });
      }
    } catch (_) {
      if (mounted && !_offline) {
        setState(() => _offline = true);
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_offline) return const SizedBox.shrink();

    if (_collapsed) {
      return Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 6, right: 8),
          child: Tooltip(
            message: 'Backend offline — tap to show details',
            child: InkWell(
              onTap: () => setState(() => _collapsed = false),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.red.shade800,
                  shape: BoxShape.circle,
                  boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
                ),
                child: const Icon(Icons.cloud_off, color: Colors.white, size: 18),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: Colors.red.shade800,
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            const Icon(Icons.cloud_off, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Backend unreachable (${widget.apiBaseUrl}). Reconnecting automatically...',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.refresh, color: Colors.white, size: 18),
              tooltip: 'Retry now',
              visualDensity: VisualDensity.compact,
              onPressed: _check,
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 18),
              tooltip: 'Hide banner',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _collapsed = true),
            ),
          ],
        ),
      ),
    );
  }
}
