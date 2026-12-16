import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/features/question_upload/question_image_crop_page.dart';

void main() {
  test('左右旋转保持同一框选内容，按转正后的方向导出原始像素', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    // An asymmetric crop with a red left half and a blue right half.
    canvas.drawRect(
      const ui.Rect.fromLTWH(2, 1, 2, 2),
      ui.Paint()..color = const ui.Color(0xffff0000),
    );
    canvas.drawRect(
      const ui.Rect.fromLTWH(4, 1, 2, 2),
      ui.Paint()..color = const ui.Color(0xff0000ff),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(10, 4);
    picture.dispose();
    addTearDown(image.dispose);
    const original = ui.Rect.fromLTRB(.2, .25, .6, .75);
    var selection = original;
    for (var turns = 0; turns < 4; turns++) {
      final result = await cropQuestionImage(image, selection, turns);
      addTearDown(result.dispose);
      expect(result.width, turns.isOdd ? 2 : 4);
      expect(result.height, turns.isOdd ? 4 : 2);
      final pixels = (await result.toByteData())!;
      for (var i = 0; i < 8; i++) {
        final firstHalf = turns.isOdd ? i < 4 : i % 4 < 2;
        final red = turns < 2 ? firstHalf : !firstHalf;
        expect(
          pixels.getUint32(i * 4),
          red ? 0xff0000ff : 0x0000ffff,
          reason: 'turns=$turns pixel=$i',
        );
      }
      final rotated = rotateCropSelection(selection, clockwise: true);
      final restored = rotateCropSelection(rotated, clockwise: false);
      expect((restored.topLeft - selection.topLeft).distance, lessThan(1e-9));
      expect(
        (restored.bottomRight - selection.bottomRight).distance,
        lessThan(1e-9),
      );
      selection = rotated;
    }
  });
}
