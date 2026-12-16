import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:questrace_flutter/core/network/api_client.dart';
import 'package:questrace_flutter/core/config/effective_api_base_url.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:questrace_flutter/app/app.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';

class _ExpiredSessionAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    final public = request.path == '/api/v1/system/status';
    return ResponseBody.fromString(
      public ? '{"code":0,"data":{}}' : '{"code":40100}',
      public ? 200 : 401,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

void main() {
  testWidgets('rejected home session returns to login and keeps the server', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'questrace:auth-session:test':
          '{"user_id":1,"username":"student","token":"old"}',
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        effectiveApiBaseUrlProvider.overrideWithValue(
          'https://example.invalid',
        ),
        serverStorageKeyProvider.overrideWithValue('test'),
      ],
    );
    addTearDown(container.dispose);
    container.read(apiClientProvider).httpClientAdapter =
        _ExpiredSessionAdapter();
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const App()),
    );
    await tester.pumpAndSettle();
    expect(find.text('题迹 Questrace'), findsOneWidget);
    expect(find.text('登录已失效，请重新登录。'), findsOneWidget);
    expect(prefs.containsKey('questrace:auth-session:test'), isFalse);
    expect(
      container.read(effectiveApiBaseUrlProvider),
      'https://example.invalid',
    );
  });

  testWidgets('shows auth page when no session is stored', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('题迹 Questrace'), findsOneWidget);
    expect(find.text('连接电脑'), findsWidgets);
  });
}
