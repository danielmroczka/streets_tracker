import '../models/city_coverage.dart';
import '../services/api_client.dart';

class CitiesRepository {
  final ApiClient client;

  const CitiesRepository(this.client);

  Future<List<CityCoverage>> listCoverage() async {
    final list = await client.getJson('/cities/coverage') as List<dynamic>;
    return list.map((e) => CityCoverage.fromJson(e as Map<String, dynamic>)).toList();
  }
}
