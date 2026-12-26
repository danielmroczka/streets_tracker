import 'package:flutter_test/flutter_test.dart';
import 'package:streets_tracker_mobile/services/auth_service.dart';

void main() {
  group('AuthUser', () {
    test('fromJson parses admin and regular user roles', () {
      final admin = AuthUser.fromJson({
        'id': 1,
        'username': 'daniel',
        'role': 'ADMIN',
        'enabled': true,
      });
      expect(admin.id, 1);
      expect(admin.username, 'daniel');
      expect(admin.isAdmin, isTrue);
      expect(admin.enabled, isTrue);

      final user = AuthUser.fromJson({
        'id': 2,
        'username': 'strava',
        'role': 'user',
        'enabled': false,
      });
      expect(user.isAdmin, isFalse);
      expect(user.enabled, isFalse);
    });
  });

  group('AuthState.authHeaders', () {
    tearDown(() {
      AuthState.token = null;
    });

    test('omits Authorization header when token is null or empty', () {
      AuthState.token = null;
      expect(AuthState.authHeaders(), isEmpty);

      AuthState.token = '';
      expect(AuthState.authHeaders({'Content-Type': 'application/json'}), {
        'Content-Type': 'application/json',
      });
    });

    test('attaches Bearer token and preserves base headers', () {
      AuthState.token = 'abc123';
      expect(
        AuthState.authHeaders({'Content-Type': 'application/json'}),
        {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer abc123',
        },
      );
    });
  });
}
