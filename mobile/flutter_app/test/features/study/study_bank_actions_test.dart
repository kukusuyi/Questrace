import 'package:shared_preferences/shared_preferences.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/app/app_theme.dart';
import 'package:questrace_flutter/features/question_detail/question_detail_page.dart';
import 'package:questrace_flutter/features/question_list/question_repository.dart';
import 'package:questrace_flutter/features/study/study_pages.dart';
import 'package:questrace_flutter/features/study/study_repository.dart';
import 'package:questrace_flutter/shared/models/question_models.dart';
import 'package:questrace_flutter/shared/widgets/latex_block.dart';
import 'package:questrace_flutter/shared/widgets/subject_picker.dart';

class _FakeStudyRepository extends StudyRepository {
  _FakeStudyRepository() : super(Dio(), 'test', 1);

  List<StudyMap> questions = [
    {
      'id': 1,
      'subject': '考研数学',
      'subject_id': 'math_grad',
      'question_type': 'solution',
      'question_core': r'求 $\int_0^1 x\,dx$',
      'max_score': 10,
      'answer_confirmed': false,
      'reference_answer': r'$\frac{1}{2}$',
      'difficulty_level': 2,
    },
  ];
  final Map<int, StudyMap> byId = {};
  final Map<String, dynamic> posted = {};
  final List<String> requests = [];
  final List<Map<String, dynamic>> queries = [];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    requests.add(path);
    if (path == 'questions') {
      queries.add(Map.of(query ?? {}));
      return questions;
    }
    if (path.startsWith('questions/')) {
      final id = int.parse(path.split('/')[1]);
      for (final q in questions) {
        if (q['id'] == id) return q;
      }
      final saved = byId[id];
      if (saved != null) return saved;
      throw StateError('题目不存在');
    }
    return <StudyMap>[];
  }

  @override
  Future<dynamic> post(String path, [dynamic data]) async {
    posted[path] = data;
    if (path == 'questions/delete') {
      final ids = (studyMap(data)['ids'] as List).cast<int>();
      questions = questions.where((q) => !ids.contains(q['id'])).toList();
      return {'deleted': ids.length};
    }
    if (path.endsWith('/confirm-answer')) {
      final id = int.parse(path.split('/')[1]);
      for (final q in questions) {
        if (q['id'] == id) q['answer_confirmed'] = true;
      }
      return {'id': id, 'answer_confirmed': true};
    }
    return <String, dynamic>{};
  }

  @override
  Future<void> cache(
    String slot,
    dynamic data, {
    bool dirty = false,
    bool? ready,
  }) async {}

  @override
  Future<dynamic> cached(String slot) async => null;
}

class _FakeQuestionRepository extends QuestionRepository {
  _FakeQuestionRepository() : super(Dio());

  @override
  Future<QuestionDetail> getQuestionDetail(int questionId) async {
    return QuestionDetail.fromJson({
      'question_id': questionId,
      'question_core': r'求 $\int_0^1 x\,dx$',
      'source_image_url': '',
      'subject': '考研数学',
      'subject_id': 'math_grad',
      'chapter': '定积分',
      'tags': <String, dynamic>{
        'knowledge_points': ['积分上限函数'],
        'problem_type': ['定积分计算'],
        'method': ['换元法', '分部积分法'],
      },
      'difficulty_level': 2,
      'mastery_status': 'unmastered',
      'created_at': '',
      'standard_solution': r'$\frac{1}{2}$',
      'wrong_solution': '',
      'semantic_summary': '',
      'mistake_summary': '',
      'source_type': 'manual',
      'updated_at': '',
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  _FakeStudyRepository repo,
  Widget page,
) async {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        studyRepositoryProvider.overrideWithValue(repo),
        questionRepositoryProvider.overrideWithValue(_FakeQuestionRepository()),
        subjectCatalogProvider.overrideWith((ref) async => []),
      ],
      child: MaterialApp(theme: buildAppTheme(), home: page),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('bank requests one extra row and pages by ten', (tester) async {
    final repo = _FakeStudyRepository();
    repo.questions = List.generate(
      11,
      (i) => {...repo.questions.first, 'id': i + 1},
    );
    await _pump(tester, repo, const StudyBankPage());
    expect(repo.queries.last['limit'], 11);
    await tester.tap(find.byTooltip('全选本页'));
    await tester.pumpAndSettle();
    expect(find.text('本页 10 题，其他页 0 题'), findsOneWidget);
    repo.questions = repo.questions.sublist(10);
    await tester.scrollUntilVisible(
      find.text('下一页'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('下一页'));
    await tester.pumpAndSettle();
    expect(repo.queries.last['offset'], 10);
    expect(find.text('第 2 页'), findsOneWidget);
  });

  testWidgets(
    'equal-sized pages keep distinct selections and confirm exact IDs',
    (tester) async {
      final repo = _FakeStudyRepository();
      await _pump(tester, repo, const StudyBankPage());
      await tester.tap(find.byTooltip('全选本页'));
      await tester.pumpAndSettle();
      repo.questions = [
        {...repo.questions.first, 'id': 2},
      ];
      await tester
          .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
          .widget
          .onRefresh();
      await tester.pumpAndSettle();
      expect(find.text('本页 0 题，其他页 1 题'), findsOneWidget);
      await tester.tap(find.byTooltip('全选本页'));
      await tester.pumpAndSettle();
      expect(find.text('本页 1 题，其他页 1 题'), findsOneWidget);
      await tester.tap(find.byTooltip('取消全选本页'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除 1 题'));
      await tester.pumpAndSettle();
      expect(find.textContaining('题目 ID：1\n'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repo.posted, isEmpty);
    },
  );

  testWidgets(
    'search survives field recreation and clearing removes the filter',
    (tester) async {
      final repo = _FakeStudyRepository();
      await _pump(tester, repo, const StudyBankPage());
      Finder search() => find.widgetWithText(TextField, '搜索题干、来源和知识点');
      await tester.enterText(search(), '积分');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(repo.queries.last['keyword'], '积分');
      expect(tester.widget<TextField>(search()).controller!.text, '积分');
      await tester.tap(find.text('只看错题'));
      await tester.pumpAndSettle();
      expect(repo.queries.last['keyword'], '积分');
      // Lazy lists may dispose the search field once it scrolls off screen.
      await tester.drag(find.byType(ListView).first, const Offset(0, -1000));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search()).controller!.text, '积分');
      await tester.enterText(search(), '');
      await tester.pumpAndSettle();
      expect(repo.queries.last['keyword'], '');
      expect(repo.queries.last['offset'], 0);
      await tester.enterText(search(), '函数');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(repo.queries.last['keyword'], '函数');
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      expect(repo.queries.last['keyword'], '');
      expect(tester.widget<TextField>(search()).controller!.text, '');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bank card drops the score and keeps the answer badge', (
    tester,
  ) async {
    await _pump(tester, _FakeStudyRepository(), const StudyBankPage());
    expect(find.text('考研数学 · 解答题'), findsOneWidget);
    expect(find.textContaining('10 分'), findsNothing);
    expect(find.text('答案待确认'), findsOneWidget);
    expect(find.text('答案已确认'), findsNothing);
  });

  testWidgets('pending badge shares the line with the action buttons', (
    tester,
  ) async {
    final repo = _FakeStudyRepository();
    repo.questions.add({
      'id': 2,
      'subject': '待分类',
      'subject_id': 'math_grad',
      'question_type': 'solution',
      'question_core': r'求 $\lim_{n\to\infty}\frac{1}{n}$',
      'max_score': 5,
      'answer_confirmed': true,
      'difficulty_level': 2,
    });
    await _pump(tester, repo, const StudyBankPage());

    expect(find.text('答案已确认'), findsNothing);
    final badge = tester.getCenter(find.text('答案待确认'));
    final answerButton = tester.getCenter(find.text('历次作答').first);
    final editButton = tester.getCenter(find.text('编辑').first);
    expect(badge.dy, closeTo(answerButton.dy, 1));
    expect(badge.dy, closeTo(editButton.dy, 1));
  });

  testWidgets('filter and action buttons share one height, equal labels tie', (
    tester,
  ) async {
    await _pump(tester, _FakeStudyRepository(), const StudyBankPage());
    final onlyWrong = tester.getSize(
      find.ancestor(
        of: find.text('只看错题'),
        matching: find.byType(OutlinedButton),
      ),
    );
    final history = tester.getSize(
      find.ancestor(
        of: find.text('历史错题'),
        matching: find.byType(OutlinedButton),
      ),
    );
    final compose = tester.getSize(
      find.ancestor(
        of: find.text('用已选 0 题组卷'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(onlyWrong.width, history.width);
    expect(onlyWrong.height, history.height);
    expect(onlyWrong.height, compose.height);
    expect(compose.height, 48);
  });

  testWidgets('selecting keeps the compose and delete buttons in place', (
    tester,
  ) async {
    final repo = _FakeStudyRepository();
    await _pump(tester, repo, const StudyBankPage());

    Rect rectOf(String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(FilledButton)),
    );
    final composeBefore = rectOf('用已选 0 题组卷');
    final deleteBefore = tester.getRect(
      find.ancestor(of: find.text('删除'), matching: find.byType(OutlinedButton)),
    );

    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();

    expect(rectOf('用已选 1 题组卷'), composeBefore);
    expect(
      tester.getRect(
        find.ancestor(
          of: find.text('删除 1 题'),
          matching: find.byType(OutlinedButton),
        ),
      ),
      deleteBefore,
    );

    final compose = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('用已选 1 题组卷'),
        matching: find.byType(FilledButton),
      ),
    );
    final shape = compose.style!.shape!.resolve({})! as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.circular(8));
  });

  testWidgets('selecting and deleting questions removes them from the bank', (
    tester,
  ) async {
    final repo = _FakeStudyRepository();
    await _pump(tester, repo, const StudyBankPage());

    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除 1 题'));
    await tester.pumpAndSettle();
    expect(find.text('删除题目'), findsOneWidget);

    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await tester.pumpAndSettle();

    expect(repo.posted['questions/delete'], {
      'ids': [1],
    });
    expect(find.text('已删除 1 道题'), findsOneWidget);
    expect(find.text('暂无题目，导入一份资料开始学习吧。'), findsOneWidget);
    expect(find.text('删除 1 题'), findsNothing);
  });

  testWidgets(
    'detail separates chapter, deduplicated knowledge, type and methods',
    (tester) async {
      final repo = _FakeStudyRepository();
      repo.questions.first['knowledge_points'] = ['积分上限函数', '导数'];
      await _pump(tester, repo, const QuestionDetailPage(questionId: 1));
      for (final label in [
        '章节',
        '定积分',
        '知识点',
        '积分上限函数、导数',
        '题型',
        '定积分计算、解答题',
        '解题方法',
        '换元法、分部积分法',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
    },
  );

  testWidgets('bank lets users name a selection before composing', (
    tester,
  ) async {
    final repo = _FakeStudyRepository();
    await _pump(tester, repo, const StudyBankPage());
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('用已选 1 题组卷'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      ' 积分专项 ',
    );
    await tester.tap(find.text('开始练习'));
    await tester.pumpAndSettle();
    expect(repo.posted['papers'], {
      'title': '积分专项',
      'mode': 'practice',
      'question_ids': [1],
    });
  });

  testWidgets('pending answer shows a confirm bar on the detail page', (
    tester,
  ) async {
    final repo = _FakeStudyRepository();
    await _pump(tester, repo, const QuestionDetailPage(questionId: 1));

    expect(find.text('答案待确认 · 核对答案'), findsOneWidget);
    await tester.tap(find.text('答案待确认 · 核对答案'));
    await tester.pumpAndSettle();

    expect(find.text('核对参考答案'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(LatexBlock),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('确认答案无误'));
    await tester.pumpAndSettle();

    expect(repo.posted.containsKey('questions/1/confirm-answer'), isTrue);
    expect(find.text('已确认答案无误'), findsOneWidget);
    expect(find.text('答案待确认 · 核对答案'), findsNothing);
  });

  testWidgets('confirmed answers do not show the confirm bar', (tester) async {
    final repo = _FakeStudyRepository();
    repo.questions.first['answer_confirmed'] = true;
    await _pump(tester, repo, const QuestionDetailPage(questionId: 1));
    expect(find.text('答案待确认 · 核对答案'), findsNothing);
  });
}
