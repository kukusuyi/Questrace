import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';
import '../../core/config/effective_api_base_url.dart';

import '../../core/network/api_exception.dart';
import '../../core/storage/auth_session_repository.dart';
import '../../shared/models/auth_models.dart';
import 'auth_repository.dart';

class AuthState {
  const AuthState({this.session, this.isSubmitting = false, this.errorMessage});

  final AuthSession? session;
  final bool isSubmitting;
  final String? errorMessage;

  bool get isAuthenticated => session != null;

  AuthState copyWith({
    AuthSession? session,
    bool clearSession = false,
    bool? isSubmitting,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuthState(
      session: clearSession ? null : (session ?? this.session),
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    final session = ref.watch(authSessionRepositoryProvider).readSession();
    return AuthState(session: session);
  }

  Future<void> login(LoginPayload payload) async {
    state = state.copyWith(isSubmitting: true, clearError: true);

    final targetRepository = ref.read(authSessionRepositoryProvider);
    try {
      final session = await ref.read(authRepositoryProvider).login(payload);
      if (!identical(
        targetRepository,
        ref.read(authSessionRepositoryProvider),
      )) {
        return;
      }
      await targetRepository.saveSession(session);
      state = state.copyWith(session: session, isSubmitting: false);
    } catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: describeError(error),
      );
      rethrow;
    }
  }

  Future<void> register(RegisterPayload payload) async {
    state = state.copyWith(isSubmitting: true, clearError: true);

    final targetRepository = ref.read(authSessionRepositoryProvider);
    try {
      final session = await ref.read(authRepositoryProvider).register(payload);
      if (!identical(
        targetRepository,
        ref.read(authSessionRepositoryProvider),
      )) {
        return;
      }
      await targetRepository.saveSession(session);
      state = state.copyWith(session: session, isSubmitting: false);
    } catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: describeError(error),
      );
      rethrow;
    }
  }

  // The server already rejected this session. Do not send another logout
  // request or wait for it before redirecting the router to the login page.
  Future<void> expireSession(String token) async {
    if (state.session?.token != token) return;
    final repo = ref.read(authSessionRepositoryProvider);
    final clearing = repo.clearSession();
    state = const AuthState(errorMessage: '登录已失效，请重新登录。');
    await clearing;
  }

  Future<void> logout() async {
    final repo = ref.read(authSessionRepositoryProvider);
    if (ref.read(serverStorageKeyProvider).startsWith('relay:') &&
        repo.readToken() != null) {
      try {
        await ref
            .read(apiClientProvider)
            .post('/api/v1/auth/logout')
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    await repo.clearSession();
    state = state.copyWith(clearSession: true, clearError: true);
  }
}
