import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'study_repository.dart';

class StudyInk extends StatefulWidget {
  const StudyInk({
    super.key,
    required this.page,
    required this.onChanged,
    this.readOnly = false,
    this.backgroundURL,
    this.repository,
    this.otherStrokes = const [],
    this.multiTouch,
  });
  final String? backgroundURL;
  final StudyRepository? repository;
  final List<StudyMap> otherStrokes;
  final StudyMap page;
  final ValueChanged<StudyMap> onChanged;
  final bool readOnly;

  /// 页面进入「双指滚动」状态时为 true；此时取消正在进行的笔画并暂停
  /// 画布的缩放/平移手势，避免和页面滚动互相打扰。
  final ValueListenable<bool>? multiTouch;
  @override
  State<StudyInk> createState() => _StudyInkState();
}

class _StudyInkState extends State<StudyInk> {
  bool finger = false, eraser = false;
  double width = 2;
  int? pointer;
  StudyMap? active;
  final redo = <List<StudyMap>>[];
  final undoHistory = <List<StudyMap>>[];
  ui.Image? background;
  bool backgroundError = false;
  int loadVersion = 0;
  @override
  void initState() {
    super.initState();
    widget.multiTouch?.addListener(_onMultiTouch);
    loadBackground();
  }

  @override
  void didUpdateWidget(covariant StudyInk oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.multiTouch != widget.multiTouch) {
      oldWidget.multiTouch?.removeListener(_onMultiTouch);
      widget.multiTouch?.addListener(_onMultiTouch);
    }
    if (oldWidget.backgroundURL != widget.backgroundURL) {
      loadBackground();
      redo.clear();
    }
  }

  void _onMultiTouch() {
    if (!mounted) return;
    final multi = widget.multiTouch?.value ?? false;
    setState(() {
      if (multi) {
        // 双指开始滚动页面：丢弃还没落笔完成的这一笔（不进入撤销历史）。
        active = null;
        pointer = null;
      }
    });
  }

  Future<void> loadBackground() async {
    final version = ++loadVersion;
    final url = widget.backgroundURL;
    if (url == null || widget.repository == null) return;
    try {
      final codec = await ui.instantiateImageCodec(
        await widget.repository!.imageBytes(url),
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted || version != loadVersion) {
        image.dispose();
        return;
      }
      setState(() {
        background?.dispose();
        background = image;
      });
    } catch (_) {
      if (mounted) setState(() => backgroundError = true);
    }
  }

  @override
  void dispose() {
    widget.multiTouch?.removeListener(_onMultiTouch);
    background?.dispose();
    super.dispose();
  }

  void update(List<StudyMap> list) {
    undoHistory.add(strokes);
    if (undoHistory.length > 100) undoHistory.removeAt(0);
    redo.clear();
    widget.onChanged({...widget.page, 'strokes': list});
  }

  List<StudyMap> get strokes => studyList(widget.page['strokes']);
  StudyMap point(PointerEvent event, Size size) => {
    'x': (event.localPosition.dx / size.width).clamp(0.0, 1.0),
    'y': (event.localPosition.dy / size.height).clamp(0.0, 1.0),
    'pressure': event.pressure.clamp(0.0, 1.0),
  };
  void erase(StudyMap p) {
    final kept = strokes
        .where(
          (s) => !studyList(s['points']).any(
            (pt) =>
                (Offset(
                          (pt['x'] as num).toDouble(),
                          (pt['y'] as num).toDouble(),
                        ) -
                        Offset(
                          (p['x'] as num).toDouble(),
                          (p['y'] as num).toDouble(),
                        ))
                    .distance <
                .035,
          ),
        )
        .toList();
    if (kept.length != strokes.length) update(kept);
  }

  void commit() {
    if (active != null) {
      update([...strokes, active!]);
      redo.clear();
    }
    if (mounted) {
      setState(() {
        active = null;
        pointer = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.backgroundURL != null && background == null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              backgroundError ? '原卷页面尚未完整下载，请联网重新打开。笔迹仍然保留。' : '正在载入原卷页面…',
            ),
          ),
        if (!widget.readOnly)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: const Text('手指书写'),
                selected: finger,
                onSelected: (v) => setState(() => finger = v),
              ),
              FilterChip(
                label: const Text('橡皮'),
                selected: eraser,
                onSelected: (v) => setState(() => eraser = v),
              ),
              IconButton(
                tooltip: '撤销',
                onPressed: undoHistory.isEmpty
                    ? null
                    : () {
                        redo.add(strokes);
                        widget.onChanged({
                          ...widget.page,
                          'strokes': undoHistory.removeLast(),
                        });
                      },
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: '重做',
                onPressed: redo.isEmpty
                    ? null
                    : () {
                        undoHistory.add(strokes);
                        widget.onChanged({
                          ...widget.page,
                          'strokes': redo.removeLast(),
                        });
                      },
                icon: const Icon(Icons.redo),
              ),
              const Text('笔宽'),
              SizedBox(
                width: 100,
                child: Slider(
                  value: width,
                  min: 1,
                  max: 6,
                  onChanged: (v) => setState(() => width = v),
                ),
              ),
            ],
          ),
        Semantics(
          label: '手写答题区域，也可以在文字答案框输入',
          child: AspectRatio(
            aspectRatio: background == null
                ? 1.1
                : background!.width / background!.height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: InteractiveViewer(
                panEnabled: pointer == null && widget.multiTouch?.value != true,
                scaleEnabled:
                    pointer == null && widget.multiTouch?.value != true,
                minScale: 1,
                maxScale: 4,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    return Listener(
                      onPointerDown: (event) {
                        if ((widget.backgroundURL != null &&
                                background == null) ||
                            widget.readOnly ||
                            widget.multiTouch?.value == true ||
                            pointer != null ||
                            (!finger &&
                                event.kind == PointerDeviceKind.touch)) {
                          return;
                        }
                        setState(() => pointer = event.pointer);
                        final p = point(event, size);
                        if (eraser) {
                          erase(p);
                        } else {
                          setState(
                            () => active = {
                              'points': [p],
                              'color': '#202936',
                              'width': width,
                            },
                          );
                        }
                      },
                      onPointerMove: (event) {
                        if (event.pointer != pointer) return;
                        if (eraser) {
                          erase(point(event, size));
                        } else if (active != null) {
                          setState(() {
                            (active!['points'] as List).add(point(event, size));
                          });
                        }
                      },
                      onPointerUp: (event) {
                        if (event.pointer == pointer) commit();
                      },
                      onPointerCancel: (event) {
                        if (event.pointer == pointer) commit();
                      },
                      child: CustomPaint(
                        painter: StudyInkPainter([
                          ...widget.otherStrokes,
                          ...strokes,
                          if (active != null) active!,
                        ], background: background),
                        size: size,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class StudyInkPainter extends CustomPainter {
  StudyInkPainter(this.strokes, {this.background});
  final List<StudyMap> strokes;
  final ui.Image? background;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    if (background != null) {
      canvas.drawImageRect(
        background!,
        Rect.fromLTWH(
          0,
          0,
          background!.width.toDouble(),
          background!.height.toDouble(),
        ),
        Offset.zero & size,
        Paint(),
      );
    }
    final grid = Paint()
      ..color = const Color(0xffedf0f3)
      ..strokeWidth = 1;
    for (
      double y = background == null ? 32 : size.height;
      y < size.height;
      y += 32
    ) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    for (final stroke in strokes) {
      final points = studyList(stroke['points']);
      if (points.isEmpty) continue;
      final paint = Paint()
        ..color = const Color(0xff202936)
        ..strokeWidth =
            ((stroke['width'] as num?)?.toDouble() ?? 2) * size.width / 1000
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var i = 0; i < points.length; i++) {
        final x = (points[i]['x'] as num).toDouble() * size.width,
            y = (points[i]['y'] as num).toDouble() * size.height;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      if (points.length == 1) {
        final p = points.first;
        canvas.drawCircle(
          Offset(
            (p['x'] as num).toDouble() * size.width,
            (p['y'] as num).toDouble() * size.height,
          ),
          paint.strokeWidth / 2,
          Paint()..color = paint.color,
        );
      } else {
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant StudyInkPainter oldDelegate) => true;
}

Future<Uint8List> renderStudyInk(
  StudyMap page, {
  Uint8List? backgroundBytes,
}) async {
  ui.Image? background;
  int height = 900;
  if (backgroundBytes != null) {
    final codec = await ui.instantiateImageCodec(backgroundBytes);
    background = (await codec.getNextFrame()).image;
    codec.dispose();
    height = (1000 * background.height / background.width).round();
  }
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  StudyInkPainter(
    studyList(page['strokes']),
    background: background,
  ).paint(canvas, Size(1000, height.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(1000, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  background?.dispose();
  if (data == null) throw StateError('无法生成手写图片');
  return data.buffer.asUint8List();
}
