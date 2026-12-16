import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/features/question_detail/question_detail_page.dart';
import 'package:questrace_flutter/features/question_list/question_repository.dart';
import 'package:questrace_flutter/features/study/study_pages.dart';
import 'package:questrace_flutter/features/study/study_repository.dart';
import 'package:questrace_flutter/shared/widgets/latex_block.dart';
import 'package:questrace_flutter/shared/widgets/subject_picker.dart';

Finder field(String name) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == name,
);

Future<void> tap(WidgetTester tester, String name) async {
  final target = find.text(name).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder fieldIn(String key, String label) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: field(label));

Future<void> toggleSource(WidgetTester tester, String key, String label) async {
  final button = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.text(label),
  );
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<List<RequestOptions>> openEditor(
  WidgetTester tester, {
  StudyMap? question,
  void Function(StudyMap?)? saved,
  Map<String, String> aiResponse = const {
    'reference_answer': 'B',
    'standard_solution': 'AI 初稿',
  },
}) async {
  final requests = <RequestOptions>[];
  final api = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response(
              requestOptions: options,
              data: options.path.endsWith('solve-question')
                  ? aiResponse
                  : options.data,
            ),
          );
        },
      ),
    );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        studyRepositoryProvider.overrideWithValue(
          StudyRepository(api, 'test', 1),
        ),
        subjectCatalogProvider.overrideWith((ref) async => []),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (c, ref, _) => TextButton(
              onPressed: () async {
                final edited = await showStudyQuestionEditor(
                  c,
                  ref,
                  question: question,
                  saveToBank: saved == null,
                );
                saved?.call(edited);
              },
              child: const Text('打开编辑器'),
            ),
          ),
        ),
      ),
    ),
  );
  await tap(tester, '打开编辑器');
  return requests;
}

void main() {
  testWidgets(
    'new question only takes an edited AI answer after explicit confirmation',
    (tester) async {
      final requests = await openEditor(tester);
      await tester.enterText(field('题干'), '1+1');
      await tester.pumpAndSettle();
      await tap(tester, 'AI 解题');
      expect(requests.single.path, '/api/v1/ai/solve-question');
      expect(requests.single.data, {
        'question_core': '1+1',
        'question_type': 'solution',
        'options': [],
        'subject': '',
        'reference_answer': '',
      });
      await toggleSource(tester, 'ai-reference-answer', '编辑源码');
      await tester.enterText(fieldIn('ai-reference-answer', 'AI 参考答案'), '2');
      await toggleSource(tester, 'ai-standard-solution', '编辑源码');
      await tester.enterText(fieldIn('ai-standard-solution', 'AI 解析'), ' ');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确认采用'))
            .onPressed,
        isNull,
      );
      await tester.enterText(
        fieldIn('ai-standard-solution', 'AI 解析'),
        '一步一步得到 2',
      );
      await tester.pumpAndSettle();
      await tap(tester, '确认采用');
      expect(requests, hasLength(1));
      expect(find.text('AI 解题'), findsNothing);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await tap(tester, '保存题目');
      expect(requests.last.path, '/api/v1/study/questions');
      expect(requests.last.data['answer_source'], 'ai');
      expect(requests.last.data['answer_confirmed'], true);
      expect(requests.last.data['reference_answer'], '2');
      expect(requests.last.data['standard_solution'], '一步一步得到 2');
    },
  );

  testWidgets(
    'renders AI answer and solution with LaTeX by default and keeps source editable',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = await openEditor(
        tester,
        aiResponse: const {
          'reference_answer': r'\(n=2,\ a=7\)',
          'standard_solution': r'\(\cos x = 1 - \frac{x^2}{2} + o(x^2)\)',
        },
      );
      await tester.enterText(field('题干'), '1+1');
      await tester.pumpAndSettle();
      await tap(tester, 'AI 解题');

      final answerField = find.byKey(const ValueKey('ai-reference-answer'));
      final solutionField = find.byKey(const ValueKey('ai-standard-solution'));
      expect(
        find.descendant(of: answerField, matching: find.byType(LatexBlock)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: solutionField, matching: find.byType(LatexBlock)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: solutionField, matching: find.byType(Math)),
        findsWidgets,
      );
      expect(
        find.descendant(of: answerField, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.descendant(of: solutionField, matching: find.byType(TextField)),
        findsNothing,
      );

      await toggleSource(tester, 'ai-standard-solution', '编辑源码');
      expect(fieldIn('ai-standard-solution', 'AI 解析'), findsOneWidget);
      expect(
        find.descendant(of: solutionField, matching: find.text('预览公式')),
        findsOneWidget,
      );

      await toggleSource(tester, 'ai-standard-solution', '预览公式');
      expect(
        find.descendant(of: solutionField, matching: find.byType(LatexBlock)),
        findsOneWidget,
      );
      expect(requests, hasLength(1));
    },
  );

  testWidgets(
    'import review preserves existing answer, cancel leaves draft unchanged',
    (tester) async {
      final original = {
        'id': 0,
        'revision': 0,
        'subject': '数学',
        'question_type': 'single',
        'question_core': '1+1',
        'options': ['2', '3'],
        'reference_answer': 'A',
        'answer_source': 'imported',
        'answer_confirmed': false,
        'standard_solution': '',
        'max_score': 5,
      };
      StudyMap? saved;
      final requests = await openEditor(
        tester,
        question: original,
        saved: (q) => saved = q,
      );
      await tap(tester, 'AI 解题');
      expect(find.text('AI 答案与原答案不同'), findsOneWidget);
      expect(requests.single.data['options'], ['2', '3']);
      expect(requests.single.data['reference_answer'], 'A');
      await tap(tester, '取消');
      expect(tester.widget<TextField>(field('解析')).controller!.text, isEmpty);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await tap(tester, 'AI 解题');
      await toggleSource(tester, 'ai-standard-solution', '编辑源码');
      await tester.enterText(fieldIn('ai-standard-solution', 'AI 解析'), '选择 A');
      await tester.pumpAndSettle();
      await tap(tester, '确认采用');
      await tap(tester, '确认修改');
      expect(requests, hasLength(2));
      expect(saved!['reference_answer'], 'A');
      expect(saved!['answer_source'], 'imported');
      expect(saved!['answer_confirmed'], true);
      expect(saved!['standard_solution'], '选择 A');
      expect(original['standard_solution'], '');
    },
  );

  testWidgets(
    'detail only saves after review and keeps edits if saving fails',
    (tester) async {
      final requests = <RequestOptions>[];
      final data = <String, dynamic>{
        'id': 42,
        'question_id': 42,
        'revision': 7,
        'question_type': 'solution',
        'question_core': '1+1',
        'reference_answer': '2',
        'standard_solution': '',
      };
      var saves = 0;
      final api = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              if (options.path.endsWith('solve-question')) {
                handler.resolve(
                  Response(
                    requestOptions: options,
                    data: {'reference_answer': '2', 'standard_solution': '原解析'},
                  ),
                );
                return;
              }
              if (options.path.endsWith('confirm-solution')) {
                if (saves++ == 0) {
                  handler.reject(
                    DioException(requestOptions: options, message: '保存失败'),
                  );
                  return;
                }
                data['standard_solution'] = options.data['standard_solution'];
              }
              handler.resolve(Response(requestOptions: options, data: data));
            },
          ),
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            studyRepositoryProvider.overrideWithValue(
              StudyRepository(api, 'test', 1),
            ),
            questionRepositoryProvider.overrideWithValue(
              QuestionRepository(api),
            ),
          ],
          child: const MaterialApp(home: QuestionDetailPage(questionId: 42)),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'AI 解题');
      expect(saves, 0);
      await toggleSource(tester, 'ai-standard-solution', '编辑源码');
      await tester.enterText(
        fieldIn('ai-standard-solution', 'AI 解析'),
        '修订后的解析',
      );
      await tester.pumpAndSettle();
      await tap(tester, '确认并保存');
      expect(find.text('保存失败'), findsOneWidget);
      expect(find.text('修订后的解析'), findsOneWidget);
      expect(requests.last.path, '/api/v1/study/questions/42/confirm-solution');
      expect(requests.last.data, {
        'revision': 7,
        'reference_answer': '2',
        'standard_solution': '修订后的解析',
      });
      await tap(tester, '确认并保存');
      expect(saves, 2);
      expect(
        requests.where((r) => r.path.endsWith('solve-question')),
        hasLength(1),
      );
      expect(find.text('AI 解题'), findsNothing);
      expect(find.text('修订后的解析'), findsOneWidget);
    },
  );
}
