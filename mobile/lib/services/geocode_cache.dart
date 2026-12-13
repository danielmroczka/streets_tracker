import 'dart:collection';

class GeocodeCache {
  GeocodeCache._();

  static const int _maxEntries = 500;
  static const Duration _ttl = Duration(hours: 24);

  static final LinkedHashMap<String, ({DateTime expiresAt, List<({String label, double lat, double lon})> results})>
      _cache = LinkedHashMap();

  static List<({String label, double lat, double lon})>? get(String query) {
    final key = query.trim().toLowerCase();
    final entry = _cache.remove(key);
    if (entry == null) return null;
    if (DateTime.now().isAfter(entry.expiresAt)) return null;
    _cache[key] = entry;
    return entry.results;
  }

  static void put(String query, List<({String label, double lat, double lon})> results) {
    final key = query.trim().toLowerCase();
    _cache.remove(key);
    if (_cache.length >= _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = (expiresAt: DateTime.now().add(_ttl), results: results);
  }
}
