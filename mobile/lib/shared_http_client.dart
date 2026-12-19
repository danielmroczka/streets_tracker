import 'package:http/http.dart' as http;

/// Shared persistent HTTP client to reuse TCP/Keep-Alive connections across requests.
final http.Client sharedHttpClient = http.Client();
