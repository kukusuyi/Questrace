import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/features/study/study_ink.dart';
import 'package:questrace_flutter/features/study/study_repository.dart';

void main() {
  testWidgets(
    'stylus strokes survive rebuild, undo and redo with original page association',
    (tester) async {
      StudyMap page = {'source_file_id': 42, 'strokes': <StudyMap>[]};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, update) => StudyInk(
                  page: page,
                  onChanged: (value) => update(() => page = value),
                ),
              ),
            ),
          ),
        ),
      );
      final canvas = find
          .descendant(
            of: find.byType(StudyInk),
            matching: find.byType(CustomPaint),
          )
          .last;
      final rect = tester.getRect(canvas);
      final gesture = await tester.startGesture(
        rect.topLeft + const Offset(40, 40),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(40, 30));
      await gesture.up();
      await tester.pump();
      expect(page['source_file_id'], 42);
      expect(studyList(page['strokes']), hasLength(1));
      expect(
        studyList(studyList(page['strokes']).first['points']).length,
        greaterThanOrEqualTo(2),
      );
      await tester.tap(find.byTooltip('撤销'));
      await tester.pump();
      expect(studyList(page['strokes']), isEmpty);
      await tester.tap(find.byTooltip('重做'));
      await tester.pump();
      expect(studyList(page['strokes']), hasLength(1));
      expect(page['source_file_id'], 42);
      final bytes = (await tester.runAsync(() => renderStudyInk(page)))!;
      expect(bytes.length, greaterThan(100));
      expect(bytes.take(4), [137, 80, 78, 71]);
      await tester.tap(find.text('橡皮'));
      await tester.pump();
      final eraser = await tester.startGesture(
        rect.topLeft + const Offset(40, 40),
        kind: PointerDeviceKind.stylus,
      );
      await eraser.up();
      await tester.pump();
      expect(studyList(page['strokes']), isEmpty);
      await tester.tap(find.byTooltip('撤销'));
      await tester.pump();
      expect(studyList(page['strokes']), hasLength(1));
    },
  );
  for (final size in [
    const Size(375, 812),
    const Size(834, 1194),
    const Size(1194, 834),
  ]) {
    testWidgets('handwriting toolbar fits $size with large text', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StudyInk(
                page: const {'strokes': <StudyMap>[]},
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('a finger does not draw until finger writing is enabled', (
    tester,
  ) async {
    StudyMap page = {'strokes': <StudyMap>[]};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StudyInk(page: page, onChanged: (p) => page = p),
          ),
        ),
      ),
    );
    final canvas = find
        .descendant(
          of: find.byType(StudyInk),
          matching: find.byType(CustomPaint),
        )
        .last;
    final gesture = await tester.startGesture(tester.getCenter(canvas));
    await gesture.moveBy(const Offset(25, 15));
    await gesture.up();
    await tester.pump();
    expect(studyList(page['strokes']), isEmpty);
  });
  testWidgets('two-finger mode cancels the in-progress stroke', (tester) async {
    StudyMap page = {'strokes': <StudyMap>[]};
    final multiTouch = ValueNotifier(false);
    addTearDown(multiTouch.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, update) => StudyInk(
                page: page,
                multiTouch: multiTouch,
                onChanged: (value) => update(() => page = value),
              ),
            ),
          ),
        ),
      ),
    );
    final canvas = find
        .descendant(
          of: find.byType(StudyInk),
          matching: find.byType(CustomPaint),
        )
        .last;
    final rect = tester.getRect(canvas);
    final gesture = await tester.startGesture(
      rect.topLeft + const Offset(40, 40),
      kind: PointerDeviceKind.stylus,
    );
    await gesture.moveBy(const Offset(40, 30));
    multiTouch.value = true;
    await tester.pump();
    await gesture.moveBy(const Offset(20, 20));
    await gesture.up();
    await tester.pump();
    expect(studyList(page['strokes']), isEmpty);

    multiTouch.value = false;
    await tester.pump();
    final again = await tester.startGesture(
      rect.topLeft + const Offset(60, 60),
      kind: PointerDeviceKind.stylus,
    );
    await again.moveBy(const Offset(30, 20));
    await again.up();
    await tester.pump();
    expect(studyList(page['strokes']), hasLength(1));
  });
}
