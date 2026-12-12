import '../models/activity_summary.dart';
import '../services/api_client.dart';

class ActivitiesRepository {
  final ApiClient client;

  const ActivitiesRepository(this.client);

  Future<List<ActivitySummary>> list({
    int limit = 50,
    int offset = 0,
    String? from,
    String? to,
  }) async {
    final qp = <String, String>{
      'limit': limit.toString(),
      'offset': offset.toString(),
      if (from != null) 'from': from,
      if (to != null) 'to': to,
    };
    final list = await client.getJson('/activities', qp) as List<dynamic>;
    return list.map((e) => ActivitySummary.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<int> count() async {
    final res = await client.getJson('/activities/count') as Map<String, dynamic>;
    return (res['count'] as num?)?.toInt() ?? 0;
  }
}
