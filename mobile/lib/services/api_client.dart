import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

class ApiException implements Exception {
  final int? statusCode;
  final String message;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => statusCode != null ? 'HTTP $statusCode: $message' : message;
}

class ApiClient {
  final String baseUrl;
  final Duration timeout;

  const ApiClient({
    required this.baseUrl,
    this.timeout = const Duration(seconds: 20),
  });

  Uri uri(String path, [Map<String, String>? queryParameters]) {
    final normalized = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$baseUrl$normalized').replace(
      queryParameters: (queryParameters == null || queryParameters.isEmpty) ? null : queryParameters,
    );
  }

  Future<dynamic> getJson(String path, [Map<String, String>? queryParameters]) async {
    final res = await http
        .get(uri(path, queryParameters), headers: AuthState.authHeaders())
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.body.isNotEmpty ? res.body : 'Request failed', statusCode: res.statusCode);
    }
    return jsonDecode(res.body);
  }

  Future<dynamic> postJson(String path, {Object? body, Map<String, String>? queryParameters}) async {
    final res = await http
        .post(
          uri(path, queryParameters),
          headers: AuthState.authHeaders(body != null ? {'Content-Type': 'application/json'} : null),
          body: body != null ? jsonEncode(body) : null,
        )
        .timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.body.isNotEmpty ? res.body : 'Request failed', statusCode: res.statusCode);
    }
    return res.body.isEmpty ? null : jsonDecode(res.body);
  }
}
