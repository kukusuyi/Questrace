import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:questrace_flutter/app/app_theme.dart';
import 'package:questrace_flutter/features/question_detail/question_detail_page.dart';
import 'package:questrace_flutter/features/question_list/question_repository.dart';
import 'package:questrace_flutter/shared/models/common_models.dart';
import 'package:questrace_flutter/shared/models/question_models.dart';

void main() {
  testWidgets('栈底详情页显示回首页入口，点击可回到首页', (tester) async {
    await tester.pumpWidget(_app(_router()));
    await tester.pumpAndSettle();

    expect(find.text('错题详情'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byTooltip('返回首页'), findsOneWidget);

    await tester.tap(find.byTooltip('返回首页'));
    await tester.pumpAndSettle();

    expect(find.text('首页占位'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('栈底详情页系统返回键回到首页而不是退出应用', (tester) async {
    await tester.pumpWidget(_app(_router()));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('首页占位'), findsOneWidget);
  });

  testWidgets('保存后 go 落到详情页时提供回首页入口', (tester) async {
    final router = _router(initialLocation: '/dashboard');
    await tester.pumpWidget(_app(router));
    await tester.pumpAndSettle();

    router.go('/questions/1');
    await tester.pumpAndSettle();

    expect(find.text('错题详情'), findsOneWidget);
    expect(find.byTooltip('返回首页'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('首页占位'), findsOneWidget);
  });

  testWidgets('底部 tab 分支内 go 到详情时同样显示回首页入口', (tester) async {
    final router = _shellRouter();
    await tester.pumpWidget(_app(router));
    await tester.pumpAndSettle();

    router.go('/questions/1');
    await tester.pumpAndSettle();

    expect(find.text('错题详情'), findsOneWidget);
    expect(find.byTooltip('返回首页'), findsOneWidget);
  });

  testWidgets('从其它页面推入的详情页保留普通返回箭头', (tester) async {
    final router = _router(initialLocation: '/dashboard');
    await tester.pumpWidget(_app(router));
    await tester.pumpAndSettle();

    router.push('/questions/1');
    await tester.pumpAndSettle();

    expect(find.text('错题详情'), findsOneWidget);
    expect(find.byTooltip('返回首页'), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('首页占位'), findsOneWidget);
  });
}

GoRouter _router({String initialLocation = '/questions/1'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/dashboard',
        builder: (context, state) => const Scaffold(body: Text('首页占位')),
      ),
      GoRoute(
        path: '/questions/:id',
        builder: (context, state) => QuestionDetailPage(
          questionId: int.parse(state.pathParameters['id']!),
        ),
      ),
    ],
  );
}

GoRouter _shellRouter() {
  return GoRouter(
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
            routes: [
              GoRoute(
                path: '/dashboard',
                builder: (context, state) => const Scaffold(body: Text('首页占位')),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/bank',
                builder: (context, state) => const Scaffold(body: Text('题库占位')),
              ),
              GoRoute(
                path: '/questions/:id',
                builder: (context, state) => QuestionDetailPage(
                  questionId: int.parse(state.pathParameters['id']!),
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

Widget _app(GoRouter router) {
  return ProviderScope(
    overrides: [
      questionRepositoryProvider.overrideWithValue(_FakeQuestionRepository()),
    ],
    child: MaterialApp.router(routerConfig: router, theme: buildAppTheme()),
  );
}

class _FakeQuestionRepository extends QuestionRepository {
  _FakeQuestionRepository() : super(Dio());

  @override
  Future<QuestionDetail> getQuestionDetail(int questionId) async {
    return const QuestionDetail(
      questionId: 1,
      questionCore: '题目主干',
      sourceImageUrl: '',
      subject: 'math',
      chapter: 'algebra',
      tags: TagGroups(),
      difficultyLevel: 3,
      masteryStatus: MasteryStatus.unmastered,
      createdAt: '2026-05-22T00:00:00Z',
      standardSolution: '标准解',
      wrongSolution: '错误解',
      semanticSummary: '语义总结',
      mistakeSummary: '错误总结',
      sourceType: SourceType.manual,
      updatedAt: '2026-05-22T00:00:00Z',
    );
  }
}
