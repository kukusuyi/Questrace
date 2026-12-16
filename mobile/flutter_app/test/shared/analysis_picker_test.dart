import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:questrace_flutter/core/network/api_client.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';
import 'package:questrace_flutter/features/question_create/question_create_page.dart';
import 'package:questrace_flutter/features/question_create/question_draft_repository.dart';
import 'package:questrace_flutter/features/question_review/ocr_review_page.dart';
import 'package:questrace_flutter/features/study/study_repository.dart';
import 'package:questrace_flutter/shared/models/common_models.dart';
import 'package:questrace_flutter/shared/models/question_models.dart';
import 'package:questrace_flutter/shared/widgets/subject_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late List<Map<String, dynamic>> requests;
  late List<Map<String, dynamic>> solves;
  late List<String> modelCalls;
  late QuestionDraftRepository drafts;
  final generate = find.widgetWithText(FilledButton, '生成分析建议');
  final chooseModel = find.widgetWithText(OutlinedButton, '选择模型');
  final providerDropdown = find.descendant(
    of: find.byType(BottomSheet),
    matching: find.byType(AppDropdown<String>),
  );

  Future<void> open(
    WidgetTester tester,
    List<Map<String, String>> providers, {
    Map<String, List<String>> models = const {},
    bool ocr = false,
    String solution = '已有标准解',
    bool incomplete = false,
    String saved = '',
    bool failProviders = false,
    bool failModels = false,
    String? mismatchedProvider,
  }) async {
    requests = [];
    solves = [];
    modelCalls = [];
    var providerFails = failProviders;
    var modelFails = failModels;
    SharedPreferences.setMockInitialValues({});
    drafts = QuestionDraftRepository(
      KeyValueStore(await SharedPreferences.getInstance()),
    );
    await drafts.saveDraft(
      QuestionDraft(
        flowMode: ocr ? DraftFlowMode.upload : DraftFlowMode.manual,
        status: ocr ? DraftStatus.ocrReviewing : DraftStatus.draft,
        sourceType: ocr ? SourceType.image : SourceType.manual,
        providerName: saved,
        modelName: saved.isEmpty ? '' : 'obsolete',
        questionJson: QuestionJson(
          questionCore: '求导数',
          standardSolution: solution,
          wrongSolution: '学生的解法',
        ),
      ),
    );
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final path = options.path;
            if (path == '/api/v1/ai/model-providers') {
              if (providerFails) {
                providerFails = false;
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: <String, dynamic>{'list': providers},
                ),
              );
              return;
            }
            final modelsMatch = RegExp(
              r'^/api/v1/ai/model-providers/([^/]+)/models$',
            ).firstMatch(path);
            if (modelsMatch != null) {
              final provider = Uri.decodeComponent(modelsMatch.group(1)!);
              modelCalls.add(provider);
              if (modelFails) {
                modelFails = false;
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: <String, dynamic>{
                    'provider_name': mismatchedProvider ?? provider,
                    'list': [
                      for (final model in models[provider] ?? const <String>[])
                        {'model_name': model},
                    ],
                  },
                ),
              );
              return;
            }
            if (path == '/api/v1/ai/solve-question') {
              solves.add(options.data as Map<String, dynamic>);
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: <String, dynamic>{
                    'reference_answer': '2',
                    'standard_solution': incomplete && solves.length == 1
                        ? ''
                        : '求导步骤',
                  },
                ),
              );
              return;
            }
            expect(path, '/api/v1/ai/analyze-wrong-question');
            expect(options.method, 'POST');
            expect(options.receiveTimeout, const Duration(minutes: 5));
            requests.add(options.data as Map<String, dynamic>);
            handler.resolve(
              Response(
                requestOptions: options,
                data: <String, dynamic>{'semantic_summary': '已分析'},
              ),
            );
          },
        ),
      );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              ocr ? const OcrReviewPage() : const QuestionCreatePage(),
        ),
        GoRoute(
          path: '/questions/ai-review',
          builder: (_, _) => const Scaffold(body: Text('分析完成')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(dio),
          studyRepositoryProvider.overrideWithValue(
            StudyRepository(dio, 'test', 1),
          ),
          questionDraftRepositoryProvider.overrideWithValue(drafts),
          subjectCatalogProvider.overrideWith((ref) async => []),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    final action = find.text(ocr ? 'AI 辅助分析' : 'AI 辅助');
    if (ocr) {
      await tester.scrollUntilVisible(
        action,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(action);
    await tester.pumpAndSettle();
  }

  Future<void> pickProvider(WidgetTester tester, String provider) async {
    await tester.tap(providerDropdown.last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(provider).last);
    await tester.pumpAndSettle();
  }

  Future<void> pickModel(WidgetTester tester, String model) async {
    expect(chooseModel, findsOneWidget);
    await tester.tap(chooseModel);
    await tester.pumpAndSettle();
    await tester.tap(find.text(model).last);
    await tester.pumpAndSettle();
  }

  bool canGenerate(WidgetTester tester) =>
      tester.widget<FilledButton>(generate).onPressed != null;

  const qwen = {
    'provider_name': 'qwen',
    'provider_type': 'qwen',
    'configured_model': 'qwen3.6-flash',
  };
  const other = {
    'provider_name': 'other',
    'provider_type': 'openai_compatible',
    'configured_model': 'another-model',
  };
  const qwenModels = {
    'qwen': ['qwen3.6-flash', 'qwen3.7-max'],
    'other': ['another-model'],
  };

  Future<void> submit(
    WidgetTester tester,
    String provider,
    String model,
  ) async {
    expect(canGenerate(tester), isTrue);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    expect(solves, isEmpty);
    expect(requests, hasLength(1));
    expect(requests.single['provider_name'], provider);
    expect(requests.single['model_name'], model);
    expect(requests.single['question_json']['question_core'], '求导数');
    expect(drafts.readDraft()?.providerName, provider);
    expect(drafts.readDraft()?.modelName, model);
    expect(find.text('分析完成'), findsOneWidget);
  }

  testWidgets('OCR 题先独立解题，核对并修改答案后才分析', (tester) async {
    await open(tester, [qwen], models: qwenModels, ocr: true, solution: ' ');
    await pickModel(tester, 'qwen3.7-max');
    await tester.tap(find.text('先让 AI 解题'));
    await tester.pumpAndSettle();
    expect(solves.single['question_core'], '求导数');
    expect(solves.single['model_name'], 'qwen3.7-max');
    expect(solves.single.containsKey('wrong_solution'), isFalse);
    expect(requests, isEmpty);
    expect(drafts.readDraft()!.questionJson.standardSolution.trim(), isEmpty);
    await tester.tap(find.text('编辑源码').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ),
      '3',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认并分析'));
    await tester.pumpAndSettle();
    expect(requests.single['question_json']['standard_solution'], '3\n\n求导步骤');
    expect(requests.single['question_json']['wrong_solution'], '学生的解法');
    expect(drafts.readDraft()!.questionJson.standardSolution, '3\n\n求导步骤');
    expect(find.text('分析完成'), findsOneWidget);
  });

  testWidgets('手动录入解答不完整时可重试，取消不会写入或分析', (tester) async {
    await open(
      tester,
      [qwen],
      models: qwenModels,
      solution: '',
      incomplete: true,
    );
    await pickModel(tester, 'qwen3.6-flash');
    await tester.tap(find.text('先让 AI 解题'));
    await tester.pumpAndSettle();
    expect(find.text('确认并分析'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(solves, hasLength(2));
    expect(find.text('确认并分析'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(drafts.readDraft()!.questionJson.standardSolution, isEmpty);
    expect(drafts.readDraft()!.status, DraftStatus.draft);
  });

  testWidgets('single provider loads its models before any model is chosen', (
    tester,
  ) async {
    await open(tester, [qwen], models: qwenModels);
    expect(modelCalls, ['qwen']);
    expect(chooseModel, findsOneWidget);
    expect(canGenerate(tester), isFalse);

    await pickModel(tester, 'qwen3.6-flash');
    expect(find.text('qwen3.6-flash'), findsOneWidget);
    await submit(tester, 'qwen', 'qwen3.6-flash');
  });

  testWidgets('remembered provider is preselected and only its models load', (
    tester,
  ) async {
    await open(tester, [qwen, other], models: qwenModels, saved: 'qwen');
    expect(modelCalls, ['qwen']);
    expect(providerDropdown, findsOneWidget);
    expect(canGenerate(tester), isFalse);

    await pickModel(tester, 'qwen3.7-max');
    await submit(tester, 'qwen', 'qwen3.7-max');
  });

  testWidgets('switching provider refetches models and clears the old model', (
    tester,
  ) async {
    await open(tester, [qwen, other], models: qwenModels);
    expect(modelCalls, isEmpty);
    expect(canGenerate(tester), isFalse);

    await pickProvider(tester, 'qwen');
    expect(modelCalls, ['qwen']);
    await pickModel(tester, 'qwen3.6-flash');
    expect(canGenerate(tester), isTrue);

    await pickProvider(tester, 'other');
    expect(modelCalls, ['qwen', 'other']);
    expect(chooseModel, findsOneWidget);
    expect(canGenerate(tester), isFalse);

    await pickModel(tester, 'another-model');
    await submit(tester, 'other', 'another-model');
  });

  testWidgets('failed model list blocks analysis until retry succeeds', (
    tester,
  ) async {
    await open(tester, [qwen], models: qwenModels, failModels: true);
    expect(find.textContaining('无法连接电脑'), findsOneWidget);
    expect(chooseModel, findsNothing);
    expect(canGenerate(tester), isFalse);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await pickModel(tester, 'qwen3.6-flash');
    await submit(tester, 'qwen', 'qwen3.6-flash');
  });

  testWidgets('model list from another provider is rejected', (tester) async {
    await open(tester, [qwen], models: qwenModels, mismatchedProvider: 'other');
    expect(find.text('模型列表与服务商不匹配'), findsOneWidget);
    expect(chooseModel, findsNothing);
    expect(canGenerate(tester), isFalse);
    expect(requests, isEmpty);
  });

  testWidgets('empty provider list explains the missing configuration', (
    tester,
  ) async {
    await open(tester, const []);
    expect(find.textContaining('尚未配置'), findsOneWidget);
    expect(providerDropdown, findsNothing);
    expect(canGenerate(tester), isFalse);
    expect(requests, isEmpty);
  });

  testWidgets('OCR review uses the same two step picker', (tester) async {
    await open(tester, [qwen], models: qwenModels, ocr: true, saved: 'qwen');
    expect(modelCalls, ['qwen']);
    await pickModel(tester, 'qwen3.6-flash');
    await submit(tester, 'qwen', 'qwen3.6-flash');
  });
}
