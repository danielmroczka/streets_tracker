import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../app_config.dart';

class AuthUser {
  const AuthUser({
    required this.id,
    required this.username,
    required this.role,
    required this.enabled,
  });

  final int id;
  final String username;
  final String role;
  final bool enabled;

  bool get isAdmin => role.toUpperCase() == 'ADMIN';

  factory AuthUser.fromJson(Map<String, dynamic> json) => AuthUser(
        id: (json['id'] as num).toInt(),
        username: json['username']?.toString() ?? '',
        role: json['role']?.toString() ?? 'USER',
        enabled: json['enabled'] as bool? ?? true,
      );
}

class AuthState {
  AuthState._();

  static final ValueNotifier<AuthUser?> currentUser = ValueNotifier<AuthUser?>(null);
  static String? token;

  static Map<String, String> authHeaders([Map<String, String>? base]) {
    final headers = <String, String>{...?base};
    final t = token;
    if (t != null && t.isNotEmpty) {
      headers['Authorization'] = 'Bearer $t';
    }
    return headers;
  }

  static Future<String?> login(String username, String password) async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username.trim(), 'password': password}),
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        return body['error']?.toString() ?? 'Login failed (${res.statusCode})';
      }
      token = body['token']?.toString();
      currentUser.value = AuthUser.fromJson(body['user'] as Map<String, dynamic>);
      return null;
    } catch (e) {
      return 'Connection error: $e';
    }
  }

  static Future<String?> register(String username, String password) async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/auth/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username.trim(), 'password': password}),
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        return body['error']?.toString() ?? 'Registration failed (${res.statusCode})';
      }
      token = body['token']?.toString();
      currentUser.value = AuthUser.fromJson(body['user'] as Map<String, dynamic>);
      return null;
    } catch (e) {
      return 'Connection error: $e';
    }
  }

  static Future<void> logout() async {
    final t = token;
    token = null;
    currentUser.value = null;
    if (t != null && t.isNotEmpty) {
      try {
        await http.post(
          Uri.parse('$apiBaseUrl/auth/logout'),
          headers: {'Authorization': 'Bearer $t'},
        );
      } catch (_) {}
    }
  }
}
