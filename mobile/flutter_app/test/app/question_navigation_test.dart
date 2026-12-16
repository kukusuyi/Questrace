import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:questrace_flutter/app/app_router.dart';
import 'package:questrace_flutter/core/storage/auth_session_repository.dart';
import 'package:questrace_flutter/shared/models/auth_models.dart';
import 'package:questrace_flutter/shared/utils/question_navigation.dart';

class _FakeAuthSessionRepository implements AuthSessionRepository {
  @override
  AuthSession? readSession() => null;

  @override
  String? readToken() => null;

  @override
  Future<void> saveSession(AuthSession session) async {}

  @override
  Future<void> clearSession() async {}
}

final _rootKey = GlobalKey<NavigatorState>(debugLabel: 'test-root');

GoRouter _router() {
  return GoRouter(
    navigatorKey: _rootKey,
    initialLocation: '/dashboard',
    routes: [
      StatefulShellRoute(
        builder: (context, state, navigationShell) => navigationShell,
        navigatorContainerBuilder: (context, navigationShell, children) =>
            IndexedStack(
              index: navigationShell.currentIndex,
              children: children,
            ),
        branches: [
          StatefulShellBranch(
            initialLocation: '/dashboard',
            routes: [
              GoRoute(
                path: '/dashboard',
                builder: (context, state) =>
                    const Scaffold(body: Center(child: Text('首页占位'))),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: '/bank',
            routes: [
              GoRoute(
                path: '/bank',
                builder: (context, state) =>
                    const Scaffold(body: Center(child: Text('题库列表占位'))),
              ),
              GoRoute(
                path: '/questions/create',
                builder: (context, state) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => openQuestionAfterSave(context, 7),
                      child: const Text('保存并打开详情'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/questions/:id/edit',
        builder: (context, state) => Scaffold(
          body: TextButton(
            onPressed: () => leaveQuestionEditor(context, 7),
            child: const Text('退出编辑'),
          ),
        ),
      ),
      GoRoute(
        path: '/questions/:id',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('错题详情')),
          body: Text('详情占位 ${state.pathParameters['id']}'),
        ),
      ),
    ],
  );
}

Widget _app(GoRouter router) => MaterialApp.router(routerConfig: router);

void main() {
  testWidgets('独立打开编辑页退出后，详情返回题库而非编辑页', (tester) async {
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(_app(router));
    router.go('/questions/7/edit');
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出编辑'));
    await tester.pumpAndSettle();
    expect(find.text('详情占位 7'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('题库列表占位'), findsOneWidget);
    expect(find.text('退出编辑'), findsNothing);
  });


  test('app 路由把详情、编辑、相似题放在 shell 之外的顶层路由', () {
    final container = ProviderContainer(
      overrides: [
        authSessionRepositoryProvider.overrideWithValue(
          _FakeAuthSessionRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);

    final router = container.read(appRouterProvider);
    final detailPaths = <String>{
      '/questions/:id',
      '/questions/:id/edit',
      '/questions/:id/similar',
    };

    final topLevelPaths = router.configuration.routes
        .whereType<GoRoute>()
        .map((route) => route.path)
        .toSet();
    expect(topLevelPaths, containsAll(detailPaths));

    final shell = router.configuration.routes
        .whereType<StatefulShellRoute>()
        .single;
    for (final branch in shell.branches) {
      final branchPaths = branch.routes
          .whereType<GoRoute>()
          .map((route) => route.path)
          .toSet();
      expect(
        branchPaths.intersection(detailPaths),
        isEmpty,
        reason: '详情类页面不能放进 tab 分支，否则会占住分支栈底',
      );
    }
  });

  testWidgets('保存后进入详情，返回回到题库列表而不是停在详情', (tester) async {
    final router = _router();
    await tester.pumpWidget(_app(router));
    await tester.pumpAndSettle();

    router.go('/questions/create');
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存并打开详情'));
    await tester.pumpAndSettle();

    expect(find.text('错题详情'), findsOneWidget);
    expect(find.text('详情占位 7'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();

    expect(find.text('题库列表占位'), findsOneWidget);
    expect(find.text('错题详情'), findsNothing);
  });

  testWidgets('详情压在根导航器上，题库分支始终停留在列表', (tester) async {
    final router = _router();
    await tester.pumpWidget(_app(router));
    await tester.pumpAndSettle();

    router.go('/questions/create');
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存并打开详情'));
    await tester.pumpAndSettle();
    expect(find.text('错题详情'), findsOneWidget);

    // 相当于用户切到别的 tab 再切回「题库」：分支栈底仍是列表。
    router.go('/dashboard');
    await tester.pumpAndSettle();
    router.go('/bank');
    await tester.pumpAndSettle();

    expect(find.text('题库列表占位'), findsOneWidget);
    expect(find.text('错题详情'), findsNothing);
  });
}
