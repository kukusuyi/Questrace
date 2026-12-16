import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/shared/models/question_models.dart';
import 'package:questrace_flutter/shared/widgets/question_json_editor.dart';
import 'package:questrace_flutter/shared/widgets/question_structure.dart';

void main() {
  test(
    'draft, detail and advanced editor keep image-only options and their original pages',
    () {
      final input = {
        'question_core': '如图',
        'standard_solution': '',
        'wrong_solution': '',
        'question_type': 'single',
        'options': ['', '第二项\n续行'],
        'source_regions': [
          {
            'file_id': 42,
            'page': 2,
            'document_id': 8,
            'x': 0,
            'y': 0,
            'width': 1,
            'height': 1,
            'figures': [
              {
                'type': 'geometry',
                'option': 'A',
                'x': 0.2,
                'y': 0.1,
                'width': 0.2,
                'height': 0.3,
                'labels': ['A', 'B'],
              },
            ],
          },
        ],
      };
      final draft = QuestionJson.fromJson(input);
      final parsed = tryParseQuestionJson(formatQuestionJson(draft))!;
      expect(parsed.toJson(), input);
      expect(QuestionDetail.fromJson(input).structure, draft.structure);
      expect(questionFigures(parsed.structure).single['option'], 'A');
      expect(parsed.copyWith(questionCore: '题干').structure, draft.structure);
    },
  );
  test(
    'top-level figures become a full-page source region when imageId is known',
    () {
      final input = {
        'question_core': '如图',
        'question_type': 'single',
        'options': ['', '', '', ''],
        'figures': [
          {
            'type': 'coordinate_system',
            'option': 'A',
            'x': 0.2,
            'y': 0.3,
            'width': 0.3,
            'height': 0.2,
          },
        ],
      };
      final parsed = QuestionJson.fromJson(input, imageId: 42);
      final regions = parsed.structure['source_regions'] as List;
      expect(regions, hasLength(1));
      final region = regions.single as Map<String, dynamic>;
      expect(region['document_id'], 0);
      expect(region['page'], 1);
      expect(region['file_id'], 42);
      expect(region['x'], 0);
      expect(region['y'], 0);
      expect(region['width'], 1);
      expect(region['height'], 1);
      expect(questionFigures(parsed.structure).single['option'], 'A');
    },
  );
  test('question json keeps its structure when no top-level figures exist', () {
    const raw = {
      'question_core': '题干',
      'standard_solution': '',
      'wrong_solution': '',
      'question_type': 'solution',
      'options': [],
      'source_regions': [],
    };
    expect(QuestionJson.fromJson(raw, imageId: 9).toJson(), raw);
    final withoutRegions = Map<String, dynamic>.of(raw)
      ..remove('source_regions');
    final parsed = QuestionJson.fromJson(withoutRegions, imageId: 9);
    expect(parsed.structure.containsKey('source_regions'), isFalse);
  });
  testWidgets(
    'switching to choice adds blank options and switching back clears them',
    (tester) async {
      Map<String, dynamic> value = {
        'question_type': 'solution',
        'options': <String>[],
      };
      Future<void> pickType(String label) async {
        await tester.tap(find.byType(AppDropdown<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) => QuestionParts(
                  value: value,
                  showType: true,
                  onChanged: (next) => update(() => value = next),
                ),
              ),
            ),
          ),
        ),
      );
      await pickType('单选题');
      expect(value['options'], ['', '']);
      await pickType('多选题');
      expect(value['options'], ['', '']);
      await pickType('填空题');
      expect(value['options'], isEmpty);
    },
  );
  testWidgets(
    'switching to solution keeps real text or figure-backed options',
    (tester) async {
      Future<Map<String, dynamic>> switchToSolution(
        Map<String, dynamic> initial,
      ) async {
        Map<String, dynamic> value = initial;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, update) => QuestionParts(
                    value: value,
                    showType: true,
                    onChanged: (next) => update(() => value = next),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byType(AppDropdown<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('解答题').last);
        await tester.pumpAndSettle();
        return value;
      }

      final withText = await switchToSolution({
        'question_type': 'single',
        'options': ['甲', ''],
      });
      expect(withText['options'], ['甲', '']);

      final withFigure = await switchToSolution({
        'question_type': 'single',
        'options': ['', ''],
        'source_regions': [
          {
            'file_id': 3,
            'page': 1,
            'document_id': 0,
            'x': 0,
            'y': 0,
            'width': 1,
            'height': 1,
            'figures': [
              {
                'type': 'other',
                'option': 'A',
                'x': 0.1,
                'y': 0.1,
                'width': 0.2,
                'height': 0.2,
              },
            ],
          },
        ],
      });
      expect(withFigure['options'], ['', '']);
      expect(questionFigures(withFigure).single['option'], 'A');
    },
  );
  testWidgets(
    'edit one multiline option without renumbering the remaining choices',
    (tester) async {
      Map<String, dynamic> value = {
        'question_type': 'multiple',
        'options': ['甲', '乙', '丙'],
      };
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) => QuestionParts(
                  value: value,
                  onChanged: (next) => update(() => value = next),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextFormField).at(1), '第一行\n第二行');
      await tester.pump();
      expect(value['options'], ['甲', '第一行\n第二行', '丙']);
      await tester.tap(find.text('添加选项'));
      await tester.pump();
      expect(find.byType(TextFormField), findsNWidgets(4));
    },
  );
  testWidgets(
    'normalized figure clips only selected pixels at their original aspect ratio',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final provider = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(Colors.white, BlendMode.src);
        final image = await recorder.endRecording().toImage(200, 100);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final provider = MemoryImage(data!.buffer.asUint8List());
        await precacheImage(
          provider,
          tester.element(find.byType(ScaffoldMessenger)),
        );
        image.dispose();
        return provider;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: FigureImage(
              image: provider!,
              rect: const Rect.fromLTWH(.25, .1, .5, .4),
              label: '坐标系',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final clip = find.descendant(
        of: find.byType(FigureImage),
        matching: find.byType(ClipRect),
      );
      expect(tester.getSize(clip), const Size(100, 40));
      expect(
        tester.getTopLeft(clip) - tester.getTopLeft(find.byType(Image)),
        const Offset(50, 10),
      );
    },
  );
}
