import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/core/network/relay_tls.dart';
import 'package:questrace_flutter/core/storage/auth_session_repository.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';
import 'package:questrace_flutter/shared/models/auth_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('pairing displays the same fingerprint prefix as the desktop', () {
    expect(pairCode('0123456789abcdef' * 4), '0123 4567 89AB CDEF');
  });

  test('a relay cannot inherit another dataset session', () async {
    SharedPreferences.setMockInitialValues({});
    final store = KeyValueStore(await SharedPreferences.getInstance());
    final local = AuthSessionRepository(store, 'device:one');
    final relay = AuthSessionRepository(store, 'relay:one:a');
    final other = AuthSessionRepository(store, 'relay:one:b');
    await local.saveSession(
      const AuthSession(userId: 1, username: 'owner', token: 'local'),
    );
    expect(relay.readToken(), isNull);
    await relay.saveSession(
      const AuthSession(userId: 1, username: 'owner', token: 'cloud'),
    );
    expect(other.readToken(), isNull);
    expect(local.readToken(), 'local');
    await relay.clearSession();
    expect(local.readToken(), 'local');
  });
}
