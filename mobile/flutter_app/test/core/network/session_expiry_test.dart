import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:questrace_flutter/core/config/effective_api_base_url.dart';
import 'package:questrace_flutter/core/network/api_client.dart';
import 'package:questrace_flutter/core/storage/auth_session_repository.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';
import 'package:questrace_flutter/features/auth/auth_controller.dart';
import 'package:questrace_flutter/shared/models/auth_models.dart';

void main() {
  const session = AuthSession(userId: 1, username: 'student', token: 'old');
  late ProviderContainer container;
  late Dio client;
  late AuthSessionRepository store;
  final waiting = Completer<void>();
  final release = Completer<void>();
  setUp(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final path = req.uri.path;
      if (path.endsWith('/slow')) {
        waiting.complete();
        await release.future;
      }
      final status = path.endsWith('/forbidden')
          ? 403
          : path.endsWith('/envelope')
          ? 200
          : 401;
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'code': status == 403 ? 40300 : 40100}));
      await req.response.close();
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        effectiveApiBaseUrlProvider.overrideWithValue(
          'http://127.0.0.1:${server.port}',
        ),
        serverStorageKeyProvider.overrideWithValue('test'),
      ],
    );
    addTearDown(container.dispose);
    store = container.read(authSessionRepositoryProvider);
    await store.saveSession(session);
    expect(container.read(authControllerProvider).isAuthenticated, isTrue);
    client = container.read(apiClientProvider);
  });
  Future<void> rejected(String path) =>
      expectLater(client.get('/api/v1/$path'), throwsA(isA<DioException>()));

  test('concurrent home failures invalidate the session once', () async {
    var changes = 0;
    container.listen(authControllerProvider, (_, next) {
      if (!next.isAuthenticated) changes++;
    });
    await Future.wait([
      for (final path in ['study/report', 'study/questions', 'study/attempts'])
        rejected(path),
    ]);
    expect(changes, 1);
    expect(store.readToken(), isNull);
    expect(container.read(authControllerProvider).isAuthenticated, isFalse);
  });
  test(
    'authentication error in a success envelope expires the session',
    () async {
      await rejected('envelope');
      expect(store.readToken(), isNull);
      expect(container.read(authControllerProvider).isAuthenticated, isFalse);
    },
  );
  test('permission and login errors do not invalidate the session', () async {
    await rejected('forbidden');
    await rejected('auth/login');
    expect(store.readToken(), 'old');
    expect(container.read(authControllerProvider).isAuthenticated, isTrue);
  });
  test('late 401 cannot clear a replacement session', () async {
    final pending = rejected('slow');
    await waiting.future;
    await store.saveSession(
      const AuthSession(userId: 1, username: 'student', token: 'new'),
    );
    container.invalidate(authControllerProvider);
    expect(container.read(authControllerProvider).session?.token, 'new');
    release.complete();
    await pending;
    expect(store.readToken(), 'new');
    expect(container.read(authControllerProvider).session?.token, 'new');
  });
}
