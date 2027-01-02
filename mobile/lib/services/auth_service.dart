import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../app_config.dart';
import '../l10n/app_strings.dart';
import '../theme_prefs_stub.dart' if (dart.library.js_interop) '../theme_prefs_web.dart';

class AuthUser {
  const AuthUser({
    required this.id,
    required this.username,
    required this.role,
    required this.enabled,
    this.preferredLanguage = 'en',
  });

  final int id;
  final String username;
  final String role;
  final bool enabled;
  final String preferredLanguage;

  bool get isAdmin => role.toUpperCase() == 'ADMIN';

  AuthUser copyWith({String? preferredLanguage}) => AuthUser(
        id: id,
        username: username,
        role: role,
        enabled: enabled,
        preferredLanguage: preferredLanguage ?? this.preferredLanguage,
      );

  factory AuthUser.fromJson(Map<String, dynamic> json) => AuthUser(
        id: (json['id'] as num).toInt(),
        username: json['username']?.toString() ?? '',
        role: json['role']?.toString() ?? 'USER',
        enabled: json['enabled'] as bool? ?? true,
        preferredLanguage: AppStrings.normalize(json['preferredLanguage']?.toString()),
      );
}

class AuthState {
  AuthState._();

  static const _tokenKey = 'auth_token';
  static const _userKey = 'auth_user';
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

  static Future<void> updatePreferredLanguage(String language) async {
    final normalized = AppStrings.normalize(language);
    appLocaleNotifier.value = normalized;
    final user = currentUser.value;
    if (user != null) {
      final updated = user.copyWith(preferredLanguage: normalized);
      currentUser.value = updated;
      _saveCachedUser({
        'id': updated.id,
        'username': updated.username,
        'role': updated.role,
        'enabled': updated.enabled,
        'preferredLanguage': updated.preferredLanguage,
      });
    }
    final activeToken = token;
    if (activeToken == null || activeToken.isEmpty) return;
    try {
      await http.patch(
        Uri.parse('$apiBaseUrl/auth/preferences'),
        headers: authHeaders({'Content-Type': 'application/json'}),
        body: jsonEncode({'preferredLanguage': normalized}),
      );
    } catch (_) {}
  }

  static void _saveCachedUser(Map<String, dynamic> userJson) {
    savePref(_userKey, jsonEncode(userJson));
  }

  static void _restoreCachedUser(String savedToken) {
    final raw = loadPref(_userKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final user = AuthUser.fromJson(body);
      token = savedToken;
      currentUser.value = user;
      appLocaleNotifier.value = user.preferredLanguage;
    } catch (_) {}
  }

  static Future<void> restoreSession() async {
    final saved = loadPref(_tokenKey);
    if (saved == null || saved.isEmpty) return;
    try {
      final res = await http
          .get(
            Uri.parse('$apiBaseUrl/auth/me'),
            headers: {'Authorization': 'Bearer $saved'},
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final user = AuthUser.fromJson(body);
        token = saved;
        currentUser.value = user;
        appLocaleNotifier.value = user.preferredLanguage;
        _saveCachedUser(body);
      } else if (res.statusCode == 401) {
        savePref(_tokenKey, '');
        savePref(_userKey, '');
        token = null;
        currentUser.value = null;
      } else {
        // Backend restarting / 5xx — keep last logged-in user
        _restoreCachedUser(saved);
      }
    } catch (_) {
      // Backend temporarily unreachable — keep last logged-in user
      _restoreCachedUser(saved);
    }
  }

  static Future<String?> login(String username, String password) async {
    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username.trim(), 'password': password}),
      );
      Map<String, dynamic>? body;
      try {
        body = jsonDecode(res.body) as Map<String, dynamic>;
      } catch (_) {}
      if (res.statusCode != 200) {
        return body?['error']?.toString() ?? 'Login failed (${res.statusCode})';
      }
      if (body == null) return 'Invalid server response (${res.statusCode})';
      final newToken = body['token']?.toString();
      token = newToken;
      if (newToken != null && newToken.isNotEmpty) {
        savePref(_tokenKey, newToken);
      }
      final userJson = body['user'] as Map<String, dynamic>;
      _saveCachedUser(userJson);
      final user = AuthUser.fromJson(userJson);
      currentUser.value = user;
      appLocaleNotifier.value = user.preferredLanguage;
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
      Map<String, dynamic>? body;
      try {
        body = jsonDecode(res.body) as Map<String, dynamic>;
      } catch (_) {}
      if (res.statusCode != 200) {
        return body?['error']?.toString() ?? 'Registration failed (${res.statusCode})';
      }
      if (body == null) return 'Invalid server response (${res.statusCode})';
      final newToken = body['token']?.toString();
      token = newToken;
      if (newToken != null && newToken.isNotEmpty) {
        savePref(_tokenKey, newToken);
      }
      final userJson = body['user'] as Map<String, dynamic>;
      _saveCachedUser(userJson);
      final user = AuthUser.fromJson(userJson);
      currentUser.value = user;
      appLocaleNotifier.value = user.preferredLanguage;
      return null;
    } catch (e) {
      return 'Connection error: $e';
    }
  }

  static Future<void> logout() async {
    final t = token;
    token = null;
    savePref(_tokenKey, '');
    savePref(_userKey, '');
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
