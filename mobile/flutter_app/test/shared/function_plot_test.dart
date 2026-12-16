import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/shared/models/plot_layout.dart';
import 'package:questrace_flutter/shared/widgets/function_plot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'five diagram sketches render separately and switch back to the source',
    (tester) async {
      final json = jsonDecode(
        File('../../docs/examples/function-choices.json').readAsStringSync(),
      );
      final figures = json['figures'] as List;
      expect(figures.length, 5);
      for (final f in figures) {
        final plot = FunctionPlot.parse(f['plot'])!;
        expect(plot.open.length, {'': 2, 'B': 1}[f['option']] ?? 0);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 280,
                child: PlotPreview(
                  plot: plot,
                  label: f['description'],
                  original: const Text('裁剪图'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('重绘示意图'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter == plot),
          findsOneWidget,
        );
        await tester.tap(find.text('查看原图'));
        await tester.pumpAndSettle();
        expect(find.text('裁剪图'), findsOneWidget);
      }
      expect(
        FunctionPlot.parse({
          'segments': [
            [1, 2, 3],
          ],
        }),
        isNull,
      );
    },
  );
  test(
    'only replace image placeholders without overwriting another answer',
    () {
      const core = '例 3.26(2009–1/2/3) 如图（ ）';
      final legacy =
          core +
          [
            'A',
            'B',
            'C',
            'D',
          ].map((v) => '\n($v) [图像：坐标系中曲线，x轴范围约-1到3，y轴标记 F(x)]').join();
      expect(graphRecoveryStem(legacy, []), '(2009–1/2/3) 如图（ ）');
      expect(graphRecoveryStem('$legacy\n下一题', []), isNull);
      expect(
        graphRecoveryStem(legacy.replaceFirst('例 3.26', r'例 $3.26$'), []),
        '(2009–1/2/3) 如图（ ）',
      );
      expect(graphRecoveryStem(legacy, ['已有答案']), isNull);
      expect(graphRecoveryStem(core, ['', '', '', '']), core);
      final nested =
          core +
          [
            'A',
            'B',
            'C',
            'D',
          ].map((v) => '\n($v) [图像描述：区间 x ∈ [-1,0]，最大值 $v]').join();
      expect(graphRecoveryStem(nested, []), '(2009–1/2/3) 如图（ ）');
      expect(graphRecoveryStem('$nested\n下一题', []), isNull);
      final nestedOptions = [
        'A',
        'B',
        'C',
        'D',
      ].map((v) => '[图片说明：区间 [-1,0] 内的图像 $v]').toList();
      expect(
        graphRecoveryStem('如图 (A)(B)(C)(D)', nestedOptions),
        '如图 (A)(B)(C)(D)',
      );
    },
  );
  final photo = Platform.environment['OCR_LOCAL_GRID_PHOTO'];
  test(
    'quarter turns keep source bounds and the reading order of A–D',
    () async {
      for (final turns in [0, 1, 2, 3]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(Colors.white, BlendMode.src);
        canvas.translate(400, 400);
        canvas.rotate(turns * 1.5707963267948966);
        final ink = Paint()..strokeWidth = 2;
        const centers = [
          Offset(0, -240),
          Offset(-155, 0),
          Offset(155, 0),
          Offset(-155, 205),
          Offset(155, 205),
        ];
        for (final center in centers) {
          canvas.drawLine(
            center - const Offset(100, 0),
            center + const Offset(100, 0),
            ink,
          );
          canvas.drawLine(
            center - const Offset(20, 75),
            center + const Offset(-20, 55),
            ink,
          );
        }
        final photo = await recorder.endRecording().toImage(800, 800);
        final bytes = await photo.toByteData(format: ui.ImageByteFormat.png);
        photo.dispose();
        final grid = await locateGraphGrid(bytes!.buffer.asUint8List());
        expect(grid?.quarterTurns, (4 - turns) % 4);
        for (final (i, center) in centers.indexed) {
          var expected = center;
          for (var n = 0; n < turns; n++) {
            expected = Offset(-expected.dy, expected.dx);
          }
          expect(
            grid!.boxes[i].contains(expected / 800 + const Offset(.5, .5)),
            isTrue,
          );
        }
      }
    },
  );
  if (photo != null) {
    test('locate five plots in an optional local photo', () async {
      final grid = await locateGraphGrid(File(photo).readAsBytesSync());
      expect(grid, isNotNull);
      final rects = grid!.boxes;
      expect(rects.length, 5);
      final reference = jsonDecode(
        File('../../docs/examples/function-choices.json').readAsStringSync(),
      )['figures'];
      for (int i = 0; i < 5; i++) {
        final f = reference[i];
        final expected = Rect.fromLTWH(f['x'], f['y'], f['width'], f['height']);
        double area(Rect r) => r.width * r.height;
        var r = rects[i];
        for (int turn = 0; turn < grid.quarterTurns; turn++) {
          r = Rect.fromLTRB(1 - r.bottom, r.left, 1 - r.top, r.right);
        }
        final overlap = area(r.intersect(expected));
        expect(
          overlap / (area(expected) + area(r) - overlap),
          greaterThan(.85),
        );
      }
    });
  }
}
