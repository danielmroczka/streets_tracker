/// Immutable model for city-level street coverage summary.
class CityCoverage {
  final int cityId;
  final String cityName;
  final String? country;
  final int totalStreets;
  final int coveredStreets;
  final double totalLengthM;
  final double coveredLengthM;
  final double coveredRatio;

  const CityCoverage({
    required this.cityId,
    required this.cityName,
    this.country,
    required this.totalStreets,
    required this.coveredStreets,
    required this.totalLengthM,
    required this.coveredLengthM,
    required this.coveredRatio,
  });

  factory CityCoverage.fromJson(Map<String, dynamic> json) {
    return CityCoverage(
      cityId: (json['cityId'] as num).toInt(),
      cityName: json['cityName'] as String,
      country: json['country'] as String?,
      totalStreets: (json['totalStreets'] as num).toInt(),
      coveredStreets: (json['coveredStreets'] as num?)?.toInt() ?? 0,
      totalLengthM: (json['totalLengthM'] as num).toDouble(),
      coveredLengthM: (json['coveredLengthM'] as num).toDouble(),
      coveredRatio: (json['coveredRatio'] as num).toDouble(),
    );
  }

  int get coveredPercent => (coveredRatio * 100).round();

  double get streetCoverageRatio =>
      totalStreets > 0 ? coveredStreets / totalStreets : 0.0;

  double get lengthCoverageRatio =>
      totalLengthM > 0 ? coveredLengthM / totalLengthM : 0.0;
}
