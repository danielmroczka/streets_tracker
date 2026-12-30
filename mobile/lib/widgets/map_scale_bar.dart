import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Compact dynamic metric scale bar for `flutter_map` views.
///
/// Computes ground resolution from [latitude] and [zoom] using Web Mercator
/// projection and picks a clean rounded distance (1, 2, or 5 × 10^n meters).
class MapScaleBar extends StatelessWidget {
  final double latitude;
  final double zoom;
  final double maxWidthPx;

  const MapScaleBar({
    super.key,
    required this.latitude,
    required this.zoom,
    this.maxWidthPx = 120.0,
  });

  @override
  Widget build(BuildContext context) {
    final cosLat = math.cos(latitude * math.pi / 180.0).abs().clamp(0.1, 1.0);
    final metersPerPixel = 156543.03392 * cosLat / math.pow(2.0, zoom);
    final maxMeters = metersPerPixel * maxWidthPx;

    double niceMeters = _pickNiceDistance(maxMeters);
    final barWidth = (niceMeters / metersPerPixel).clamp(24.0, maxWidthPx);
    final label = niceMeters >= 1000
        ? '${(niceMeters / 1000).toStringAsFixed(niceMeters % 1000 == 0 ? 0 : 1)} km'
        : '${niceMeters.round()} m';

    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: barWidth,
              height: 4,
              decoration: const BoxDecoration(
                border: Border(
                  left: BorderSide(color: Colors.white, width: 1.5),
                  right: BorderSide(color: Colors.white, width: 1.5),
                  bottom: BorderSide(color: Colors.white, width: 2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static double _pickNiceDistance(double maxMeters) {
    if (maxMeters <= 0 || !maxMeters.isFinite) return 100.0;
    final exp = (math.log(maxMeters) / math.ln10).floor();
    final base = math.pow(10.0, exp).toDouble();
    final ratio = maxMeters / base;
    if (ratio >= 5.0) return 5.0 * base;
    if (ratio >= 2.0) return 2.0 * base;
    return base;
  }
}
