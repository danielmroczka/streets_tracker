/// Immutable model for an imported GPX/Strava activity.
class ActivitySummary {
  final int id;
  final String? name;
  final String? activityType;
  final DateTime? startedAt;
  final double? distanceM;
  final DateTime importedAt;

  const ActivitySummary({
    required this.id,
    this.name,
    this.activityType,
    this.startedAt,
    this.distanceM,
    required this.importedAt,
  });

  factory ActivitySummary.fromJson(Map<String, dynamic> json) {
    return ActivitySummary(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String?,
      activityType: json['activityType'] as String?,
      startedAt: json['startedAt'] != null
          ? DateTime.parse(json['startedAt'] as String)
          : null,
      distanceM: (json['distanceM'] as num?)?.toDouble(),
      importedAt: DateTime.parse(json['importedAt'] as String),
    );
  }
}
