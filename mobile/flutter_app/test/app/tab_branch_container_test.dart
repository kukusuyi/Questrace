import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/app/tab_branch_container.dart';

class TabHarness extends StatefulWidget {
  const TabHarness({super.key, this.reduceMotion = false});
  final bool reduceMotion;
  @override
  State<TabHarness> createState() => TabHarnessState();
}

class TabHarnessState extends State<TabHarness> {
  int index = 0;
  final navigators = List.generate(5, (_) => GlobalKey<NavigatorState>());
  void select(int next) => setState(() => index = next);
  @override
  Widget build(BuildContext context) => MaterialApp(
    home: MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(disableAnimations: widget.reduceMotion),
      child: TabBranchContainer(
        currentIndex: index,
        children: [
          for (var i = 0; i < 5; i++)
            Navigator(
              key: navigators[i],
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: SizedBox.expand(
                    key: ValueKey('page-$i'),
                    child: TextField(key: ValueKey('input-$i')),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets(
    'right and left tab switches have opposite entry and exit directions',
    (tester) async {
      final key = GlobalKey<TabHarnessState>();
      await tester.pumpWidget(TabHarness(key: key));
      await tester.pumpAndSettle();
      key.currentState!.select(3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('page-0'))).dx,
        lessThan(0),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('page-3'))).dx,
        greaterThan(0),
      );
      await tester.pumpAndSettle();
      key.currentState!.select(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('page-1'))).dx,
        lessThan(0),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('page-3'))).dx,
        greaterThan(0),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'rapid reversals never duplicate Navigators or discard tab input',
    (tester) async {
      final key = GlobalKey<TabHarnessState>();
      await tester.pumpWidget(TabHarness(key: key));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('input-0')), '保留我的练习设置');
      final original = key.currentState!.navigators[0].currentState;
      for (final index in [4, 1, 3, 0]) {
        key.currentState!.select(index);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 35));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      expect(key.currentState!.navigators[0].currentState, same(original));
      expect(find.text('保留我的练习设置'), findsOneWidget);
      expect(find.byType(Navigator, skipOffstage: false), findsNWidgets(6));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'reduced motion changes tabs immediately',
    (tester) async {
      final key = GlobalKey<TabHarnessState>();
      await tester.pumpWidget(TabHarness(key: key, reduceMotion: true));
      await tester.pumpAndSettle();
      key.currentState!.select(4);
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('page-4'))).dx, 0);
      expect(find.byKey(const ValueKey('page-0')), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
