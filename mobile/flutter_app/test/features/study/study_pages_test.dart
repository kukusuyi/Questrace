import 'package:questrace_flutter/core/config/effective_api_base_url.dart';
import 'package:questrace_flutter/features/settings/settings_page.dart';
import 'package:questrace_flutter/features/profile/profile_card.dart';
import 'package:questrace_flutter/features/study/study_ink.dart';
import 'package:questrace_flutter/features/study/study_attempt_page.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:questrace_flutter/app/app_router.dart';
import 'package:questrace_flutter/app/appearance.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';
import 'package:questrace_flutter/features/auth/auth_controller.dart';
import 'package:questrace_flutter/shared/models/auth_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/core/network/api_exception.dart';
import 'package:questrace_flutter/features/study/study_pages.dart';
import 'package:questrace_flutter/features/study/study_repository.dart';
import 'package:questrace_flutter/shared/widgets/subject_picker.dart';
import 'package:questrace_flutter/features/study/practice_flow.dart';
import 'package:questrace_flutter/app/app_theme.dart';

class PageStudyRepository extends StudyRepository {
  PageStudyRepository() : super(Dio(), 'test', 1);
  final Map<String, dynamic> values = {
    'report': null,
    'attempts': <StudyMap>[],
    'questions': <StudyMap>[],
    'papers': <StudyMap>[],
    'jobs': <StudyMap>[],
  };
  final Map<String, Object> errors = {};
  final Map<String, dynamic> stored = {};
  final List<String> requests = [];
  final List<int> deleted = [];
  List<StudyMap> local = [];
  bool failCache = false;
  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    requests.add(path);
    if (errors.containsKey(path)) throw errors[path]!;
    return values[path];
  }

  @override
  Future<void> renamePaper(int paperId, String title) async {
    requests.add('papers/$paperId/title');
    for (final a in values['attempts']) {
      if (a['paper_id'] == paperId) a['title'] = title;
    }
  }

  @override
  Future<void> deleteAttempt(int id) async {
    deleted.add(id);
    requests.add('attempts/$id');
    values['attempts'] = (values['attempts'] as List)
        .where((a) => a['id'] != id)
        .toList();
    local = local.where((a) => a['id'] != id).toList();
  }

  @override
  Future<void> cache(
    String slot,
    dynamic data, {
    bool dirty = false,
    bool? ready,
  }) async {
    if (failCache) throw StateError('local storage unavailable');
    stored[slot] = data;
  }

  @override
  Future<dynamic> cached(String slot) async {
    if (failCache) throw StateError('local storage unavailable');
    return stored[slot];
  }

  @override
  Future<List<StudyMap>> cachedAttempts() async => local;
}

class AttemptRepo extends PageStudyRepository {
  final StudyMap attempt = {
    'id': 1,
    'revision': 1,
    'status': 'draft',
    'elapsed_seconds': 0,
    'answers': <String, dynamic>{},
    'grades': [],
    'paper': {
      'title': '函数与导数',
      'mode': 'practice',
      'duration_minutes': 0,
      'items': [
        for (final id in [1, 2])
          <String, dynamic>{
            'id': id,
            'subject_id': 'math_grad',
            'chapter': '导数',
            'max_score': 10,
            'question_type': 'solution',
            'question_core': '求函数的导数：\$f(x)=x^$id+3x\$',
            'options': [],
          },
      ],
    },
  };
  StudyMap? sent;
  @override
  Future<StudyMap> loadAttempt(int id) async => cloneStudy(attempt);
  @override
  Future<StudyMap> sync(StudyMap a, {int resolveConflictId = 0}) async {
    attempt.addAll(cloneStudy(a));
    return cloneStudy(attempt);
  }

  @override
  Future<dynamic> post(String path, [dynamic data]) async {
    if (path == 'papers') {
      sent = studyMap(data);
      throw const ApiException(message: '题库中暂无同知识点或同章节的其他题目');
    }
    if (path == 'attempts/1/regrade' || path == 'jobs/8/retry') {
      requests.add(path);
      return null;
    }
    expect(path, 'attempts/1/submit');
    expect(data['question_id'], 1);
    attempt['answers']['1']['submitted'] = true;
    final graded = cloneStudy(attempt);
    graded['grades'] = [
      {
        'question_id': 1,
        'verdict': 'partial',
        'score': 5,
        'max_score': 10,
        'reasons': ['计算'],
      },
    ];
    graded['paper']['items'][0]['reference_answer'] = '标准结果';
    values['attempts/1'] = graded;
    return cloneStudy(attempt);
  }
}

class SignedInController extends AuthController {
  @override
  AuthState build() => const AuthState(
    session: AuthSession(userId: 1, username: 'test', token: 'test'),
  );
}

Future<void> pumpStudy(
  WidgetTester tester,
  PageStudyRepository repo,
  Widget page, {
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        studyRepositoryProvider.overrideWithValue(repo),
        subjectCatalogProvider.overrideWith((ref) async => []),
      ],
      child: MaterialApp(
        theme: buildAppTheme(),
        debugShowCheckedModeBanner: false,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> reviewScreenshot(String name) async {
  if (!const bool.fromEnvironment('STUDY_REVIEW')) return;
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile(
      Uri.file('${Directory.current.path}/build/ui-screenshots/$name.png'),
    ),
  );
}

Future<GoRouter> pumpStudyRouter(
  WidgetTester tester,
  PageStudyRepository repo, {
  String material = 'plain',
}) async {
  SharedPreferences.setMockInitialValues({
    appearanceKey: jsonEncode({'version': 2, 'material': material}),
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      authControllerProvider.overrideWith(SignedInController.new),
      studyRepositoryProvider.overrideWithValue(repo),
      subjectCatalogProvider.overrideWith((ref) async => []),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: buildAppTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  setUpAll(() async {
    if (!const bool.fromEnvironment('STUDY_REVIEW')) return;
    Directory('build/ui-screenshots').createSync(recursive: true);
    final bytes = ByteData.sublistView(
      await File(
        '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
      ).readAsBytes(),
    );
    for (final family in ['Ahem', 'Roboto']) {
      await (FontLoader(family)..addFont(Future.value(bytes))).load();
    }
    for (final face in ['Main-Regular', 'Math-Italic']) {
      final font = File(
        'third_party/flutter_math_fork/lib/katex_fonts/fonts/KaTeX_$face.ttf',
      );
      await (FontLoader(
        "packages/flutter_math_fork/KaTeX_${face.split('-').first}",
      )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
    }
    const iconPath = String.fromEnvironment('QUESTRACE_ICON_FONT');
    if (iconPath.isNotEmpty) {
      await (FontLoader('MaterialIcons')
            ..addFont(File(iconPath).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  for (final material in ['plain', 'glass']) {
    testWidgets(
      'real $material tab navigation keeps roots transition-free and refreshes home',
      (tester) async {
        final repo = PageStudyRepository();
        final router = await pumpStudyRouter(tester, repo, material: material);
        final firstHome = repo.requests.where((p) => p == 'report').length;
        for (final label in ['题库', '练习', '报告', '概览']) {
          if (label == '概览') {
            repo.values['questions'] = [
              {'id': 1},
            ];
            repo.values['report'] = {'question_count': 1};
          }
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
          final branchNavigators = tester.widgetList<Navigator>(
            find.descendant(
              of: find.byType(StatefulNavigationShell),
              matching: find.byType(Navigator),
            ),
          );
          expect(branchNavigators, isNotEmpty);
          for (final navigator in branchNavigators) {
            expect(navigator.pages.every((p) => p is NoTransitionPage), isTrue);
          }
          expect(tester.takeException(), isNull);
        }
        expect(
          repo.requests.where((p) => p == 'report').length,
          greaterThan(firstHome + 1),
        );
        expect(find.text('题库还是空的'), findsNothing);
        expect(find.text('还没有练习记录'), findsOneWidget);
        router.go('/practice?strategy=due');
        await tester.pumpAndSettle();
        expect(find.text('到期复习'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets('import returns to the page it was opened from', (tester) async {
    final repo = PageStudyRepository();
    final router = await pumpStudyRouter(tester, repo);
    final importTitle = find.text('导入学习资料');
    final backButton = find.byType(BackButton);

    await tester.tap(find.text('导入题目'));
    await tester.pumpAndSettle();
    expect(importTitle, findsOneWidget);
    expect(backButton, findsOneWidget);
    await tester.tap(backButton);
    await tester.pumpAndSettle();
    expect(find.text('学习首页'), findsOneWidget);

    repo.values['report'] = {'question_count': 1};
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    final importAction = find.text('导入资料');
    await tester.scrollUntilVisible(
      importAction,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(importAction);
    await tester.pumpAndSettle();
    expect(importTitle, findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('学习首页'), findsOneWidget);

    router.go('/bank');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导入资料'));
    await tester.pumpAndSettle();
    expect(importTitle, findsOneWidget);
    await tester.tap(backButton);
    await tester.pumpAndSettle();
    expect(find.text('我的题库'), findsOneWidget);
  });

  testWidgets(
    'empty database loads questions and shows a normal welcome state',
    (tester) async {
      final repo = PageStudyRepository();
      await pumpStudy(tester, repo, const StudyReportPage(home: true));
      await reviewScreenshot('study-home-empty');
      expect(repo.requests, containsAll(['questions', 'report', 'attempts']));
      expect(find.text('题库还是空的'), findsOneWidget);
      expect(find.text('导入题目'), findsOneWidget);
      expect(find.textContaining('未连接'), findsNothing);
      expect(find.textContaining('无法连接'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'a bank with questions but no attempts offers the first practice',
    (tester) async {
      final repo = PageStudyRepository();
      repo.values['questions'] = [
        {'id': 1},
      ];
      repo.values['report'] = {'question_count': 4};
      await pumpStudy(tester, repo, const StudyReportPage(home: true));
      expect(find.text('题库还是空的'), findsNothing);
      expect(find.text('还没有练习记录'), findsOneWidget);
      expect(find.text('开始刷题'), findsOneWidget);
    },
  );
  testWidgets(
    'failure to write cache cannot misreport a healthy server as disconnected',
    (tester) async {
      final repo = PageStudyRepository()..failCache = true;
      await pumpStudy(tester, repo, const StudyReportPage(home: true));
      expect(find.text('题库还是空的'), findsOneWidget);
      expect(find.textContaining('无法连接'), findsNothing);
      expect(find.text('重试'), findsNothing);
    },
  );
  testWidgets(
    'missing study endpoints are distinguished from network failure',
    (tester) async {
      final repo = PageStudyRepository();
      for (final path in ['report', 'attempts', 'questions']) {
        repo.errors[path] = const ApiException(message: '404', statusCode: 404);
      }
      await pumpStudy(tester, repo, const StudyReportPage(home: true));
      expect(find.textContaining('尚未提供新版题库'), findsOneWidget);
      expect(find.textContaining('无法连接'), findsNothing);
      expect(find.text('题库还是空的'), findsNothing);
      expect(find.textContaining('上次同步'), findsNothing);
    },
  );
  testWidgets(
    'an expired session asks for login instead of claiming disconnection',
    (tester) async {
      final repo = PageStudyRepository();
      repo.errors['report'] = const ApiException(
        message: 'expired',
        statusCode: 401,
      );
      await pumpStudy(tester, repo, const StudyReportPage(home: true));
      expect(find.textContaining('登录已过期'), findsOneWidget);
      expect(find.textContaining('无法连接'), findsNothing);
    },
  );
  testWidgets(
    'a real network failure without cache does not claim cached data exists',
    (tester) async {
      final repo = PageStudyRepository();
      for (final path in ['report', 'attempts', 'questions']) {
        repo.errors[path] = DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.connectionError,
        );
      }
      await pumpStudy(tester, repo, const StudyReportPage(home: true));
      expect(find.textContaining('暂时无法连接学习服务'), findsOneWidget);
      expect(find.textContaining('上次同步'), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    },
  );
  test('practice titles use local time with zero padding', () {
    expect(
      practiceTitle('  ', at: DateTime(2026, 12, 14, 22, 1)),
      '26-12.14-22:01',
    );
    expect(
      practiceTitle(null, at: DateTime(2026, 1, 4, 0, 9)),
      '26-01.04-00:09',
    );
    expect(practiceTitle('  一元函数  '), '一元函数');
  });
  testWidgets('practice records no longer fetch or display saved papers', (
    tester,
  ) async {
    final repo = PageStudyRepository();
    await pumpStudy(tester, repo, const StudyPracticePage());
    expect(repo.requests, isNot(contains('papers')));
    expect(find.text('保存的试卷'), findsNothing);
    expect(find.text('暂无练习记录'), findsOneWidget);
    await reviewScreenshot('practice-empty');
    await tester.ensureVisible(find.text('仅本机'));
    await tester.tap(find.text('仅本机'));
    await tester.pumpAndSettle();
    expect(find.text('暂无本机练习'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('rename a practice from the combined history', (tester) async {
    final repo = PageStudyRepository();
    repo.values['attempts'] = [
      {'id': 1, 'paper_id': 9, 'title': '自选练习', 'status': 'draft'},
    ];
    repo.local = [
      {
        'id': 1,
        'paper_id': 9,
        'paper': {'title': '自选练习'},
        'status': 'draft',
        '_dirty': true,
      },
    ];
    await pumpStudy(tester, repo, const StudyPracticePage());
    expect(find.text('自选练习'), findsOneWidget);
    expect(find.textContaining('待同步'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('重命名练习'));
    await tester.tap(find.byTooltip('重命名练习'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '  导数复盘  ',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('导数复盘'), findsOneWidget);
    expect(repo.requests, contains('papers/9/title'));
  });
  for (final size in [
    const Size(390, 844),
    const Size(834, 1194),
    const Size(1194, 834),
  ]) {
    testWidgets('practice records fit $size at large text size', (
      tester,
    ) async {
      final repo = PageStudyRepository();
      repo.local = [
        {
          'id': 1,
          'paper': {'title': '一份标题很长的数学专项练习与阶段复习试卷'},
          'status': 'draft',
          '_offline_ready': true,
          '_dirty': true,
        },
      ];
      repo.values['attempts'] = [
        {'id': 1, 'title': '一份很长的最近作答记录用于检查平板布局和换行', 'status': 'draft'},
      ];
      repo.values['papers'] = [
        {'id': 1, 'title': '保存的试卷标题足够长时仍然应该正常换行', 'mode': 'exam'},
      ];
      await pumpStudy(
        tester,
        repo,
        const StudyPracticePage(),
        size: size,
        scale: 1.8,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('practice-records')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('practice-records')),
      );
      await tester.pumpAndSettle();
      await reviewScreenshot(
        'practice-${size.width.toInt()}-${size.height.toInt()}',
      );
      expect(find.textContaining('保存的试卷'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  test('single submission preserves photos for the next answer', () {
    final local = <String, dynamic>{
      'answers': {
        '1': {
          '_local_images': ['photo1'],
        },
        '2': {
          '_local_images': ['photo2'],
        },
      },
    };
    final remote = <String, dynamic>{
      'answers': {
        '1': <String, dynamic>{'submitted': true},
        '2': <String, dynamic>{'submitted': false},
      },
    };
    keepLocalAssets(local, remote);
    expect(remote['answers']['1']['_local_images'], isNull);
    expect(remote['answers']['2']['_local_images'], ['photo2']);
  });
  for (final (width, scale) in [(390, 1.0), (834, 1.0), (340, 1.8)]) {
    testWidgets('overview fits $width, scale $scale', (tester) async {
      final repo = PageStudyRepository();
      repo.values['report'] = {
        'question_count': 126,
        'attempts': 84,
        'correct': 63,
        'partial': 12,
        'incorrect': 9,
        'pending': 3,
        'chapters': [
          {
            'name': '一元函数微分学',
            'chapter': '一元函数微分学',
            'subject_id': 'math_grad',
            'attempts': 8,
            'incorrect': 2,
            'partial': 1,
            'error_rate': 0.375,
          },
        ],
      };
      repo.values['attempts'] = [
        {'id': 1, 'title': '考研数学 · 一元函数微分学', 'status': 'draft'},
        {'id': 2, 'title': '高中数学 · 三角函数', 'status': 'submitted'},
      ];
      await pumpStudy(
        tester,
        repo,
        const StudyReportPage(home: true),
        size: Size(width.toDouble(), 900),
        scale: scale,
      );
      expect(find.text('126'), findsOneWidget);
      expect(find.text('有效作答'), findsOneWidget);
      expect(find.text('待复核'), findsOneWidget);
      expect(find.text('重复错因'), findsNothing);
      if (scale == 1) {
        expect(
          tester.getTopLeft(find.text('完全正确')).dy,
          tester.getTopLeft(find.text('待复核')).dy,
        );
      }
      await reviewScreenshot('overview-$width');
      expect(tester.takeException(), isNull);
    });
    testWidgets('settings fits $width, scale $scale', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tester.view.physicalSize = Size(width.toDouble(), 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            effectiveApiBaseUrlProvider.overrideWithValue(
              'http://192.168.1.10:8080',
            ),
            userProfileProvider.overrideWith(
              (ref) async => {
                'username': '小林',
                'email': 'student@example.com',
                'education_stage': 'university',
              },
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('保存学习阶段'), findsNothing);
      expect(find.text('显示模式'), findsNothing);
      await reviewScreenshot('settings-$width');
      await tester.ensureVisible(find.text('外观'));
      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      expect(find.text('显示模式'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'math practice starts with unresolved questions and five problems',
    (tester) async {
      final repo = AttemptRepo();
      await pumpStudy(
        tester,
        repo,
        const StudyPracticePage(
          subjectId: 'math_grad',
          chapter: '导数',
          strategy: 'due',
        ),
      );
      expect(find.text('错题优先，再练新题'), findsOneWidget);
      expect(find.text('到期复习'), findsNothing);
      await tester.ensureVisible(find.text('开始练习'));
      await tester.tap(find.text('开始练习'));
      await tester.pumpAndSettle();
      expect(
        repo.sent?['title'],
        matches(RegExp(r'^\d{2}-\d{2}\.\d{2}-\d{2}:\d{2}$')),
      );
      expect(repo.sent?['strategy'], 'targeted');
      expect(repo.sent?['count'], 5);
      expect(repo.sent?['chapter'], '导数');
    },
  );
  testWidgets(
    'regrade tracks failed, retry and updated grade with unchanged count',
    (tester) async {
      final repo = AttemptRepo();
      repo.attempt['answers']['1'] = {...emptyStudyAnswer(), 'submitted': true};
      final old = {
        'question_id': 1,
        'verdict': 'partial',
        'score': 3,
        'max_score': 10,
        'feedback': '旧评语',
      };
      repo.attempt['grades'] = [old];
      final job = {
        'id': 8,
        'kind': 'grade',
        'resource_id': 1,
        'question_id': 1,
        'status': 'running',
      };
      await pumpStudy(
        tester,
        repo,
        const StudyAttemptPage(id: 1),
        size: const Size(1024, 1366),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      repo.values['jobs'] = [job];
      await tester.ensureVisible(find.text('重新批改'));
      await tester.tap(find.text('重新批改'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('正在重新批改'), findsOneWidget);
      expect(find.textContaining('上次结果'), findsOneWidget);
      await reviewScreenshot('ipad-regrade');
      await tester.pump(const Duration(seconds: 42));
      expect(find.text('正在重新批改'), findsOneWidget);
      job['status'] = 'failed';
      job['error'] = '识别中断';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('识别中断'), findsOneWidget);
      await reviewScreenshot('ipad-retry');
      job['status'] = 'pending';
      await tester.ensureVisible(find.text('重试批改'));
      await tester.tap(find.text('重试批改'));
      await tester.pumpAndSettle();
      expect(repo.requests, contains('jobs/8/retry'));
      job['status'] = 'done';
      repo.values['attempts/1'] = {
        ...repo.attempt,
        'grades': [
          {...old, 'feedback': '新评语'},
        ],
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('新评语'), findsOneWidget);
      expect(find.text('旧评语'), findsNothing);
      expect(find.text('批改完成'), findsOneWidget);
    },
  );
  testWidgets(
    'independent math solution, submit, poll during next answer and try another problem',
    (tester) async {
      final repo = AttemptRepo();
      await pumpStudy(tester, repo, const StudyAttemptPage(id: 1));
      expect(find.text('猜的'), findsNothing);
      expect(find.text('解题过程与结论'), findsOneWidget);
      expect(find.text('重做本题'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '提交本题'))
            .onPressed,
        isNull,
      );
      await reviewScreenshot('math-solve');
      await tester.tap(find.text('手写解题'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyInk), findsOneWidget);
      await tester.tap(find.text('手写解题'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('text:1')), '先用求导法则');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('提交本题'));
      await tester.tap(find.text('提交本题'));
      await tester.pumpAndSettle();
      expect(find.textContaining('锁定'), findsOneWidget);
      await tester.tap(find.text('确认提交'));
      await tester.pumpAndSettle();
      expect(find.text('等待批改 · 刷新'), findsOneWidget);
      expect(repo.attempt['answers']['1']['confidence'], isEmpty);
      await tester.tap(find.text('下一题'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('text:2')), '下一题的推导');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 4));
      expect(repo.requests, contains('attempts/1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('上一题'));
      await tester.pumpAndSettle();
      expect(find.text('错因 · 计算'), findsOneWidget);
      expect(find.text('标准结果'), findsNothing);
      await reviewScreenshot('math-graded');
      await tester.ensureVisible(find.text('再练同类题'));
      await tester.tap(find.text('再练同类题'));
      await tester.pumpAndSettle();
      expect(repo.sent?['source_question_id'], 1);
      expect(repo.sent?['strategy'], 'similar');
      expect(find.textContaining('题库中暂无同知识点'), findsOneWidget);
      await tester.tap(find.text('下一题'));
      await tester.pumpAndSettle();
      expect(find.text('下一题的推导'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'math at large scale and small screen keeps the answer reachable',
    (tester) async {
      await pumpStudy(
        tester,
        AttemptRepo(),
        const StudyAttemptPage(id: 1),
        size: const Size(340, 690),
        scale: 1.8,
      );
      await tester.ensureVisible(find.text('手写解题'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手写解题'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyInk), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'exam keeps single submit hidden and non-math practice retains confidence',
    (tester) async {
      final repo = AttemptRepo();
      repo.attempt['paper']['mode'] = 'exam';
      repo.attempt['paper']['items'][0]['subject_id'] = 'highschool_english';
      await pumpStudy(tester, repo, const StudyAttemptPage(id: 1));
      expect(find.text('提交本题'), findsNothing);
      expect(find.text('猜的'), findsOneWidget);
      expect(find.text('交卷并批改'), findsOneWidget);
    },
  );
  testWidgets('delete a practice record from the combined history', (
    tester,
  ) async {
    final repo = PageStudyRepository();
    repo.values['attempts'] = [
      {'id': 2, 'paper_id': 10, 'title': '保留的练习', 'status': 'submitted'},
      {'id': 1, 'paper_id': 9, 'title': '自选练习', 'status': 'draft'},
    ];
    repo.local = [
      {
        'id': 1,
        'paper_id': 9,
        'paper': {'title': '自选练习'},
        'status': 'draft',
      },
    ];
    await pumpStudy(tester, repo, const StudyPracticePage());
    expect(find.text('保留的练习'), findsOneWidget);
    expect(find.text('自选练习'), findsOneWidget);
    expect(find.byTooltip('删除练习记录'), findsNWidgets(2));

    await tester.ensureVisible(find.byTooltip('删除练习记录').first);
    await tester.tap(find.byTooltip('删除练习记录').first);
    await tester.pumpAndSettle();
    expect(find.text('删除练习记录'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repo.deleted, isEmpty);
    expect(find.text('保留的练习'), findsOneWidget);

    await tester.tap(find.byTooltip('删除练习记录').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(repo.deleted, [2]);
    expect(find.text('保留的练习'), findsNothing);
    expect(find.text('自选练习'), findsOneWidget);
    expect(find.text('练习记录已删除'), findsOneWidget);
  });
  testWidgets(
    'practice subject and strategy menus open below matching fields',
    (tester) async {
      await pumpStudy(
        tester,
        PageStudyRepository(),
        const StudyPracticePage(),
        size: const Size(820, 1180),
      );
      for (final label in ['学科', '选题方式']) {
        final field = find.widgetWithText(InputDecorator, label);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        final box = tester.getRect(field);
        final menu = find.byWidgetPredicate(
          (w) =>
              w is Material &&
              w.elevation == 5 &&
              w.clipBehavior == Clip.antiAlias,
        );
        final bounds = tester.getRect(menu);
        expect(bounds.top, closeTo(box.bottom + 4, .5));
        expect(bounds.left, closeTo(box.left, .5));
        expect(bounds.width, closeTo(box.width, .5));
        expect(
          tester.widget<Material>(menu).borderRadius,
          BorderRadius.circular(8),
        );
        await tester.tapAt(const Offset(2, 20));
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('practice offers recent, mastery and manual strategies', (
    tester,
  ) async {
    final repo = PageStudyRepository();
    await pumpStudy(
      tester,
      repo,
      const StudyPracticePage(subjectId: 'math_grad'),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('practice-strategy-targeted')),
    );
    await tester.tap(find.byKey(const ValueKey('practice-strategy-targeted')));
    await tester.pumpAndSettle();
    expect(find.text('按录入时间'), findsOneWidget);
    expect(find.text('按错题掌握程度'), findsOneWidget);
    expect(find.text('手动勾选题目'), findsOneWidget);
    await tester.tap(find.text('手动勾选题目').last);
    await tester.pumpAndSettle();
    expect(find.text('选择题目（已选 0 题）'), findsOneWidget);
  });
  testWidgets('manual practice picks questions in order and sends them', (
    tester,
  ) async {
    final repo = AttemptRepo();
    repo.values['questions'] = [
      {
        'id': 11,
        'question_core': '第一道手动勾选题目',
        'subject': '考研数学',
        'chapter': '导数',
        'question_type': 'solution',
        'created_at': 1765800000,
        'mastery_status': 'unmastered',
      },
      {
        'id': 12,
        'question_core': '第二道手动勾选题目',
        'subject': '考研数学',
        'chapter': '导数',
        'question_type': 'solution',
        'created_at': 1765800100,
        'mastery_status': 'learning',
      },
    ];
    await pumpStudy(
      tester,
      repo,
      const StudyPracticePage(
        subjectId: 'math_grad',
        chapter: '导数',
        strategy: 'manual',
      ),
    );
    await tester.ensureVisible(find.text('开始练习'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始练习'));
    await tester.pumpAndSettle();
    expect(find.text('请先手动勾选要练习的题目'), findsWidgets);
    expect(repo.sent, isNull);

    await tester.ensureVisible(find.text('选择题目（已选 0 题）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择题目（已选 0 题）'));
    await tester.pumpAndSettle();
    expect(find.text('第一道手动勾选题目'), findsOneWidget);
    expect(find.text('第二道手动勾选题目'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('manual-question-12')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('manual-question-11')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定选择'));
    await tester.pumpAndSettle();
    expect(find.text('选择题目（已选 2 题）'), findsOneWidget);

    await tester.ensureVisible(find.text('开始练习'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始练习'));
    await tester.pumpAndSettle();
    expect(repo.sent?['strategy'], 'manual');
    expect(repo.sent?['question_ids'], [12, 11]);
    expect(repo.sent?['count'], 2);
  });
  testWidgets(
    'attempt page hints two-finger scroll and blocks single finger drag',
    (tester) async {
      final repo = AttemptRepo();
      await pumpStudy(
        tester,
        repo,
        const StudyAttemptPage(id: 1),
        size: const Size(340, 690),
        scale: 1.8,
      );
      expect(find.textContaining('双指上下滑动'), findsOneWidget);
      final scroll = find.byWidgetPredicate(
        (w) => w is ListView && w.physics is NeverScrollableScrollPhysics,
      );
      expect(scroll, findsOneWidget);
      final controller = tester.widget<ListView>(scroll).controller!;
      final top = tester.getTopLeft(scroll);
      expect(controller.offset, 0);

      final single = await tester.startGesture(top + const Offset(160, 24));
      await single.moveBy(const Offset(0, -120));
      await single.up();
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      expect(find.textContaining('双指上下滑动'), findsOneWidget);

      final first = await tester.startGesture(top + const Offset(120, 32));
      final second = await tester.startGesture(top + const Offset(260, 32));
      await tester.pump();
      await first.moveBy(const Offset(0, -60));
      await second.moveBy(const Offset(0, -60));
      await tester.pump();
      expect(controller.offset, greaterThan(0));
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
