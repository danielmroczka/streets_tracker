/// Immutable model representing street-level walking coverage
/// returned by the Spring Boot backend.
class StreetCoverage {
  final int streetId;
  final String streetName;
  final String? highway;
  final double totalLengthM;
  final double coveredLengthM;
  final double remainingLengthM;
  final double coveredRatio;
  final double? distanceToUserM;

  const StreetCoverage({
    required this.streetId,
    required this.streetName,
    this.highway,
    required this.totalLengthM,
    required this.coveredLengthM,
    required this.remainingLengthM,
    required this.coveredRatio,
    this.distanceToUserM,
  });

  /// Factory constructor parsing JSON from `/api/v1/streets/*`.
  /// Uses `(num).toDouble()` because JSON integers (e.g. `0`)
  /// are parsed as `int` in Dart, not `double`.
  factory StreetCoverage.fromJson(Map<String, dynamic> json) {
    return StreetCoverage(
      streetId: (json['streetId'] as num).toInt(),
      streetName: json['streetName'] as String,
      highway: json['highway'] as String?,
      totalLengthM: (json['totalLengthM'] as num).toDouble(),
      coveredLengthM: (json['coveredLengthM'] as num).toDouble(),
      remainingLengthM: (json['remainingLengthM'] as num).toDouble(),
      coveredRatio: (json['coveredRatio'] as num).toDouble(),
      distanceToUserM: (json['distanceToUserM'] as num?)?.toDouble(),
    );
  }

  int get coveredPercent => (coveredRatio * 100).round();
}
