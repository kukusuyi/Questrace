import '../../features/auth/auth_controller.dart';
import '../storage/key_value_store.dart';
import 'relay_tls.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/effective_api_base_url.dart';
import 'read_retry_interceptor.dart';
import '../storage/auth_session_repository.dart';
import 'api_exception.dart';

final apiClientProvider = Provider<Dio>((ref) {
  final baseUrl = ref.watch(effectiveApiBaseUrlProvider);
  final sessionRepository = ref.watch(authSessionRepositoryProvider);

  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      headers: const {HttpHeaders.acceptHeader: 'application/json'},
    ),
  );

  // Release idle sockets promptly when the phone or PC changes network state.
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () =>
        HttpClient()..idleTimeout = const Duration(seconds: 5),
  );
  final key = ref.watch(serverStorageKeyProvider);
  final relay = key.startsWith('relay:');
  if (relay) {
    final pin =
        ref.watch(keyValueStoreProvider).readString('questrace:pin:$key') ?? '';
    dio.options.followRedirects = false;
    dio.httpClientAdapter = relayAdapter(Uri.parse(baseUrl), pin);
  }
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    dio.close();
  });

  void rejectSession(RequestOptions request) {
    // A late response from the previous connection must not log out its replacement.
    if (disposed ||
        !request.path.startsWith('/api/v1/') ||
        request.path.startsWith('/api/v1/auth/')) {
      return;
    }
    final token = sessionRepository.readToken();
    if (token == null ||
        token.isEmpty ||
        request.headers[HttpHeaders.authorizationHeader] != 'Bearer $token') {
      return;
    }
    ref.read(authControllerProvider.notifier).expireSession(token);
  }

  dio.interceptors.add(ReadRetryInterceptor(dio));

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        if (relay &&
            (options.uri.scheme != 'https' ||
                options.uri.origin != Uri.parse(baseUrl).origin)) {
          handler.reject(
            DioException(requestOptions: options, error: '无效的中转目标'),
          );
          return;
        }
        final token = sessionRepository.readToken();
        if (token != null && token.isNotEmpty) {
          options.headers[HttpHeaders.authorizationHeader] = 'Bearer $token';
        }
        handler.next(options);
      },
      onResponse: (response, handler) {
        final payload = response.data;
        if (payload is Map<String, dynamic> && payload['code'] is int) {
          final code = payload['code'] as int;
          if (code == 40100) rejectSession(response.requestOptions);
          if (code != 0) {
            handler.reject(
              DioException(
                requestOptions: response.requestOptions,
                response: response,
                error: ApiException(
                  code: code,
                  statusCode: response.statusCode,
                  message: (payload['message'] ?? '请求失败').toString(),
                ),
              ),
            );
            return;
          }

          response.data = payload['data'];
        }
        handler.next(response);
      },
      onError: (error, handler) {
        if (error.response?.statusCode == 401) {
          rejectSession(error.requestOptions);
        }
        handler.next(_normalizeDioException(error));
      },
    ),
  );

  if (kDebugMode && !relay) {
    dio.interceptors.add(
      LogInterceptor(requestHeader: false, responseHeader: false),
    );
  }

  return dio;
});

DioException _normalizeDioException(DioException error) {
  if (error.error is ApiException) {
    return error;
  }

  final payload = error.response?.data;
  if (payload is Map<String, dynamic>) {
    return DioException(
      requestOptions: error.requestOptions,
      response: error.response,
      type: error.type,
      message: (payload['message'] ?? error.message ?? '请求失败').toString(),
      error: ApiException(
        code: payload['code'] is int ? payload['code'] as int : null,
        statusCode: error.response?.statusCode,
        message: (payload['message'] ?? error.message ?? '请求失败').toString(),
      ),
      stackTrace: error.stackTrace,
    );
  }

  return DioException(
    requestOptions: error.requestOptions,
    response: error.response,
    type: error.type,
    message: error.message ?? '网络请求失败，请检查后端服务。',
    error: ApiException(
      statusCode: error.response?.statusCode,
      message: error.message ?? '网络请求失败，请检查后端服务。',
    ),
    stackTrace: error.stackTrace,
  );
}
