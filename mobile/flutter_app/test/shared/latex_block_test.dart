import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/shared/widgets/latex_block.dart';

void main() {
  group('normalizeLatexContent', () {
    test('turns literal escaped line breaks into real line breaks', () {
      expect(
        normalizeLatexContent(r'斜渐近线 $y = x + 1$。\n因此无水平渐近线。'),
        '斜渐近线 \$y = x + 1\$。\n因此无水平渐近线。',
      );
      expect(normalizeLatexContent(r'第一行\r\n第二行\n\n第三行'), '第一行\n第二行\n\n第三行');
      expect(normalizeLatexContent(r'First\nSecond'), 'First\nSecond');
    });

    test('normalizes real CRLF and CR line breaks', () {
      expect(normalizeLatexContent('第一行\r\n第二行\r第三行'), '第一行\n第二行\n第三行');
    });

    test('keeps LaTeX commands and row breaks intact', () {
      const commands =
          r'\(x \neq y,\ \nu > 0,\ \nabla f,\ \rho,\ \rightarrow\)';
      const matrix = r'\(\begin{aligned}a &= 1\\b &= 2\end{aligned}\)';

      expect(normalizeLatexContent(commands), commands);
      expect(normalizeLatexContent(matrix), matrix);
    });

    test('keeps fill-in-the-blank underscores as plain text', () {
      const question =
          r'例24 若关于 $x$ 的不等式 $|a| \geqslant |x+1| + |x-2|$ 存在实数解，则实数 $a$ 的取值范围是 ______ .';

      expect(normalizeLatexContent(question), question);
    });

    test('still detects raw scripts attached to a math atom', () {
      expect(normalizeLatexContent(r'x_1 + x^2'), r'\(x_1 + x^2\)');
    });
  });

  testWidgets('renders escaped newlines as separate lines instead of math', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LatexBlock(r'斜渐近线 $y=x+1$。\n因此无水平渐近线。')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(r'\(\n\)'), findsNothing);
    expect(find.textContaining('因此无水平渐近线'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders trailing fill-in-the-blank underscores as plain text', (
    tester,
  ) async {
    const question =
        r'例24 若关于 $x$ 的不等式 $|a| \geqslant |x+1| + |x-2|$ 存在实数解，则实数 $a$ 的取值范围是 ______ .';
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LatexBlock(question))),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining(r'\(______'), findsNothing);
    expect(find.textContaining('______ .'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hides raw delimiters when math parsing fails', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LatexBlock(r'\(x^\)'))),
    );
    await tester.pumpAndSettle();

    expect(find.text(r'\(x^\)'), findsNothing);
    expect(find.text('x^'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wraps long formulas across lines without horizontal scrolling', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 160,
              child: LatexBlock(r'$a=b+c+d+e+f+g+h+i+j+k+l+m+n+o+p$'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mathWidgets = find.byType(Math);
    expect(mathWidgets, findsAtLeastNWidgets(2));
    final topOffsets = <int>{
      for (var i = 0; i < tester.widgetList(mathWidgets).length; i++)
        tester.getTopLeft(mathWidgets.at(i)).dy.round(),
    };
    expect(topOffsets.length, greaterThan(1));
    expect(
      tester.getSize(find.byType(LatexBlock)).width,
      lessThanOrEqualTo(160),
    );
    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
