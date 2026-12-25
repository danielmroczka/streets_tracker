import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// Shared HTTP helpers that always attach [AuthState.authHeaders] so new pages
/// and actions never accidentally send unauthenticated API requests.
Future<http.Response> authGet(Uri uri, {Map<String, String>? headers}) =>
    http.get(uri, headers: AuthState.authHeaders(headers));

Future<http.Response> authPost(
  Uri uri, {
  Map<String, String>? headers,
  Object? body,
}) =>
    http.post(uri, headers: AuthState.authHeaders(headers), body: body);

Future<http.Response> authPut(
  Uri uri, {
  Map<String, String>? headers,
  Object? body,
}) =>
    http.put(uri, headers: AuthState.authHeaders(headers), body: body);

Future<http.Response> authPatch(
  Uri uri, {
  Map<String, String>? headers,
  Object? body,
}) =>
    http.patch(uri, headers: AuthState.authHeaders(headers), body: body);

Future<http.Response> authDelete(
  Uri uri, {
  Map<String, String>? headers,
  Object? body,
}) =>
    http.delete(uri, headers: AuthState.authHeaders(headers), body: body);
