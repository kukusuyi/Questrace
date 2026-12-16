import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Same math-space drawing commands as the web renderer. Never evaluate source
/// expressions or markup from a model or an imported question.
class FunctionPlot extends CustomPainter {
  FunctionPlot._(
    this.label,
    this.xt,
    this.yt,
    this.segments,
    this.guides,
    this.open,
    this.closed,
  );
  final String label;
  final List<double> xt, yt;
  final List<List<double>> segments, guides, open, closed;

  static FunctionPlot? parse(dynamic data) {
    if (data is! Map) return null;
    List<double> numbers(dynamic row) {
      if (row is! List || row.length > 16) throw const FormatException();
      return row.map((v) {
        if (v is! num || !v.isFinite || v.abs() > 1e6) {
          throw const FormatException();
        }
        return v.toDouble();
      }).toList();
    }

    List<List<double>> rows(String key, List<int> sizes) {
      final values = data[key] ?? [];
      if (values is! List || values.length > 64) throw const FormatException();
      return values.map((r) {
        final points = numbers(r);
        if (!sizes.contains(points.length)) throw const FormatException();
        return points;
      }).toList();
    }

    try {
      final segments = rows('segments', [4, 8]);
      if (segments.isEmpty) return null;
      final label = data['y_label'];
      return FunctionPlot._(
        label is String && RegExp(r"^[a-zA-Z0-9()']{1,10}$").hasMatch(label)
            ? label
            : 'y',
        numbers(data['x_ticks']),
        numbers(data['y_ticks']),
        segments,
        rows('guides', [4]),
        rows('open', [2]),
        rows('closed', [2]),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 332, size.height / 232);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 332, 232),
      Paint()..color = Colors.white,
    );
    final xs = <double>[0, ...xt], ys = <double>[0, ...yt];
    for (final row in [...segments, ...guides, ...open, ...closed]) {
      for (int i = 0; i < row.length; i += 2) {
        xs.add(row[i]);
        ys.add(row[i + 1]);
      }
    }
    final x0 = xs.reduce(math.min),
        x1 = xs.reduce(math.max),
        y0 = ys.reduce(math.min),
        y1 = ys.reduce(math.max);
    final k = math.min(244 / math.max(1, x1 - x0), 164 / math.max(1, y1 - y0));
    final a = 157 - (x1 + x0) * k / 2, b = 116 + (y1 + y0) * k / 2;
    Offset point(double x, double y) => Offset(a + x * k, b - y * k);
    const ink = Color(0xff394456), blue = Color(0xff104c86);
    final pen = Paint()
      ..color = ink
      ..strokeWidth = 1.35;
    void text(
      String s,
      double x,
      double y, {
      bool italic = false,
      double anchor = .5,
    }) {
      final t = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            color: ink,
            fontFamily: 'serif',
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            fontSize: italic ? 18 : 17,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, Offset(x - t.width * anchor, y - t.height / 2));
      t.dispose();
    }

    String tick(double n) =>
        n == n.truncate() ? n.toInt().toString() : n.toString();
    canvas.drawLine(Offset(10, b), Offset(308, b), pen);
    canvas.drawLine(Offset(a, 220), Offset(a, 12), pen);
    canvas.drawPath(
      Path()
        ..moveTo(308, b)
        ..relativeLineTo(-10, -4)
        ..relativeLineTo(2, 4)
        ..relativeLineTo(-2, 4)
        ..close()
        ..moveTo(a, 12)
        ..relativeLineTo(-4, 10)
        ..relativeLineTo(4, -2)
        ..relativeLineTo(4, 2)
        ..close(),
      pen,
    );
    for (final i in xt.where((i) => i != 0)) {
      final p = point(i, 0);
      canvas.drawLine(p, p.translate(0, -5), pen);
      text(tick(i), p.dx, b + 14);
    }
    for (final i in yt.where((i) => i != 0)) {
      final p = point(0, i);
      canvas.drawLine(p, p.translate(5, 0), pen);
      final overlap = segments.any(
        (s) => s[0] < 0 && s[1] == i && s[2] == 0 && s[3] == i,
      );
      text(tick(i), a - 8, p.dy - (overlap ? 12 : 0), anchor: 1);
    }
    text('x', 320, b, italic: true);
    text(
      label,
      a + (a > 245 ? -9 : 9),
      15,
      anchor: a > 245 ? 1 : 0,
      italic: true,
    );
    final above = segments.any(
      (s) => s[0] < 0 && s[1] < 0 && s[s.length - 2] == 0 && s.last == 0,
    );
    text('O', a - 12, b + (above ? -14 : 14), italic: true);
    for (final g in guides) {
      final p = point(g[0], g[1]), q = point(g[2], g[3]);
      final d = (q - p).distance;
      for (double l = 0; l < d; l += 6) {
        canvas.drawLine(
          Offset.lerp(p, q, l / d)!,
          Offset.lerp(p, q, math.min(l + 3, d) / d)!,
          pen,
        );
      }
    }
    pen
      ..color = blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round;
    for (final s in segments) {
      final p = point(s[0], s[1]), q = point(s[2], s[3]);
      if (s.length == 4) {
        canvas.drawLine(p, q, pen);
        continue;
      }
      final r = point(s[4], s[5]), t = point(s[6], s[7]);
      canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy)
          ..cubicTo(q.dx, q.dy, r.dx, r.dy, t.dx, t.dy),
        pen,
      );
    }
    pen.style = PaintingStyle.fill;
    for (final p in [...open, ...closed]) {
      canvas.drawCircle(point(p[0], p[1]), 5, pen);
    }
    pen.color = Colors.white;
    for (final p in open) {
      canvas.drawCircle(point(p[0], p[1]), 3, pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FunctionPlot oldDelegate) => oldDelegate != this;
}

class PlotPreview extends StatefulWidget {
  const PlotPreview({
    super.key,
    required this.plot,
    required this.label,
    required this.original,
    this.loadFailed = false,
  });
  final FunctionPlot plot;
  final String label;
  final Widget original;
  final bool loadFailed;
  @override
  State<PlotPreview> createState() => _PlotPreviewState();
}

class _PlotPreviewState extends State<PlotPreview> {
  bool redraw = false;
  @override
  Widget build(BuildContext context) {
    final shown = redraw || widget.loadFailed;
    return Column(
      children: [
        if (shown)
          Semantics(
            label: '重绘示意图 ${widget.label}',
            image: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: CustomPaint(
                size: const Size(332, 232),
                painter: widget.plot,
              ),
            ),
          )
        else
          widget.original,
        if (widget.loadFailed)
          widget.original
        else
          TextButton(
            onPressed: () => setState(() => redraw = !redraw),
            child: Text(shown ? '查看原图' : '重绘示意图'),
          ),
      ],
    );
  }
}
