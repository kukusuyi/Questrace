import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/features/study/study_scroll.dart';

Widget _host(ScrollController controller, ValueNotifier<bool> multiTouch) {
  return MaterialApp(
    home: Scaffold(
      body: StudyTwoFingerScroll(
        controller: controller,
        multiTouch: multiTouch,
        child: ListView(
          controller: controller,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < 60; i++)
              SizedBox(height: 60, child: Text('row $i')),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('single finger drag does not scroll; two fingers scroll', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final multiTouch = ValueNotifier(false);
    addTearDown(multiTouch.dispose);
    await tester.pumpWidget(_host(controller, multiTouch));

    final single = await tester.startGesture(const Offset(200, 400));
    await single.moveBy(const Offset(0, -120));
    await tester.pump();
    expect(controller.offset, 0);
    expect(multiTouch.value, isFalse);
    await single.up();
    await tester.pump();

    final first = await tester.startGesture(const Offset(150, 400));
    final second = await tester.startGesture(const Offset(250, 400));
    await tester.pump();
    expect(multiTouch.value, isTrue);
    await first.moveBy(const Offset(0, -60));
    await second.moveBy(const Offset(0, -60));
    await tester.pump();
    expect(controller.offset, 120);
    expect(tester.takeException(), isNull);

    await first.up();
    await tester.pump();
    expect(multiTouch.value, isFalse);
    // A remaining finger still must not drag the page.
    await second.moveBy(const Offset(0, -60));
    await tester.pump();
    expect(controller.offset, 120);
    await second.up();
    await tester.pump();
    expect(multiTouch.value, isFalse);
  });

  testWidgets('mouse wheel still scrolls the page', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final multiTouch = ValueNotifier(false);
    addTearDown(multiTouch.dispose);
    await tester.pumpWidget(_host(controller, multiTouch));

    final pointer = TestPointer(7, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(const Offset(200, 300)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await tester.pump();
    expect(controller.offset, 120);
    expect(multiTouch.value, isFalse);
  });

  testWidgets('the two-finger hint explains how to scroll', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: StudyTwoFingerHint())),
    );
    expect(find.text('手写时单指不会滚动页面；需要滚动页面时请双指上下滑动'), findsOneWidget);
  });
}
