import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

class QuestionImageCropPage extends StatefulWidget {
  const QuestionImageCropPage({
    super.key,
    required this.image,
    this.regionOnly = false,
    this.initial,
  });

  final XFile image;
  final bool regionOnly;
  final Rect? initial;

  @override
  State<QuestionImageCropPage> createState() => _QuestionImageCropPageState();
}

class _QuestionImageCropPageState extends State<QuestionImageCropPage> {
  double get _minCropEdge {
    final crop = _dragStartRect ?? _cropRect;
    if (crop == null) return 1;
    return crop.shortestSide.clamp(0.0, widget.regionOnly ? 14.0 : 72.0);
  }

  static const double _handleTouchRadius = 24;

  ui.Image? _image;
  int _turns = 0;
  Rect get _initialCrop =>
      widget.initial ?? const Rect.fromLTRB(.08, .12, .92, .88);
  late Rect _selection = _initialCrop;
  Rect? _cropRect;
  bool _failed = false;
  _CropDragMode? _dragMode;
  Offset? _dragAnchor;
  Rect? _dragStartRect;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;

    return Scaffold(
      appBar: AppBar(title: Text(widget.regionOnly ? '框选配图' : '框选题目区域')),
      body: _failed
          ? const Center(child: Text('图片读取失败，请重新选择'))
          : image == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Column(
                  children: [
                    Expanded(
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final imageRect = _computeImageRect(
                              containerSize: Size(
                                constraints.maxWidth,
                                constraints.maxHeight,
                              ),
                              imageSize: _turns.isOdd
                                  ? Size(
                                      image.height.toDouble(),
                                      image.width.toDouble(),
                                    )
                                  : Size(
                                      image.width.toDouble(),
                                      image.height.toDouble(),
                                    ),
                            );
                            final cropRect = Rect.fromLTRB(
                              imageRect.left +
                                  _selection.left * imageRect.width,
                              imageRect.top + _selection.top * imageRect.height,
                              imageRect.left +
                                  _selection.right * imageRect.width,
                              imageRect.top +
                                  _selection.bottom * imageRect.height,
                            ).intersect(imageRect);
                            _cropRect = cropRect;

                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanStart: (details) =>
                                  _handlePanStart(details.localPosition),
                              onPanUpdate: (details) => _handlePanUpdate(
                                details.localPosition,
                                imageRect,
                              ),
                              onPanEnd: (_) => _clearDragState(),
                              onPanCancel: _clearDragState,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Container(color: const Color(0xFF11161A)),
                                  Positioned.fromRect(
                                    rect: imageRect,
                                    child: RotatedBox(
                                      quarterTurns: _turns,
                                      child: RawImage(
                                        image: image,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                  CustomPaint(
                                    painter: _CropOverlayPainter(
                                      imageRect: imageRect,
                                      cropRect: cropRect,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!widget.regionOnly)
                      Row(
                        children: [
                          const Expanded(child: Text('先将题目转正，再拖动四角框选。')),
                          IconButton(
                            tooltip: '向左旋转 90°',
                            icon: const Icon(Icons.rotate_left),
                            onPressed: _saving ? null : () => _rotate(-1),
                          ),
                          IconButton(
                            tooltip: '向右旋转 90°',
                            icon: const Icon(Icons.rotate_right),
                            onPressed: _saving ? null : () => _rotate(1),
                          ),
                        ],
                      ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _saving ? null : _resetCropRect,
                            icon: const Icon(Icons.refresh_outlined),
                            label: const Text('重置框选'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _confirmCrop,
                            icon: _saving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.check_circle_outline),
                            label: Text(_saving ? '裁剪中...' : '使用当前区域'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Future<void> _loadImage() async {
    try {
      final codec = await ui.instantiateImageCodec(
        await widget.image.readAsBytes(),
      );
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        setState(() => _image = frame.image);
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  void _rotate(int delta) {
    _clearDragState();
    setState(() {
      _turns = (_turns + delta) % 4;
      _selection = rotateCropSelection(_selection, clockwise: delta > 0);
    });
  }

  void _resetCropRect() {
    _clearDragState();
    setState(() => _selection = _initialCrop);
  }

  void _handlePanStart(Offset position) {
    final cropRect = _cropRect;
    if (cropRect == null) {
      return;
    }

    final mode = _resolveDragMode(position, cropRect);
    if (mode == null) {
      return;
    }

    _dragMode = mode;
    _dragAnchor = position;
    _dragStartRect = cropRect;
  }

  void _handlePanUpdate(Offset position, Rect imageRect) {
    final dragMode = _dragMode;
    final dragAnchor = _dragAnchor;
    final dragStartRect = _dragStartRect;
    if (dragMode == null || dragAnchor == null || dragStartRect == null) {
      return;
    }

    final delta = position - dragAnchor;
    final nextRect = switch (dragMode) {
      _CropDragMode.move => _moveRect(dragStartRect, delta, imageRect),
      _CropDragMode.topLeft => _resizeFromTopLeft(
        dragStartRect,
        delta,
        imageRect,
      ),
      _CropDragMode.topRight => _resizeFromTopRight(
        dragStartRect,
        delta,
        imageRect,
      ),
      _CropDragMode.bottomLeft => _resizeFromBottomLeft(
        dragStartRect,
        delta,
        imageRect,
      ),
      _CropDragMode.bottomRight => _resizeFromBottomRight(
        dragStartRect,
        delta,
        imageRect,
      ),
    };

    setState(() {
      _selection = Rect.fromLTRB(
        (nextRect.left - imageRect.left) / imageRect.width,
        (nextRect.top - imageRect.top) / imageRect.height,
        (nextRect.right - imageRect.left) / imageRect.width,
        (nextRect.bottom - imageRect.top) / imageRect.height,
      ).intersect(const Rect.fromLTWH(0, 0, 1, 1));
    });
  }

  void _clearDragState() {
    _dragMode = null;
    _dragAnchor = null;
    _dragStartRect = null;
  }

  _CropDragMode? _resolveDragMode(Offset position, Rect cropRect) {
    if (_isNear(position, cropRect.topLeft)) {
      return _CropDragMode.topLeft;
    }
    if (_isNear(position, cropRect.topRight)) {
      return _CropDragMode.topRight;
    }
    if (_isNear(position, cropRect.bottomLeft)) {
      return _CropDragMode.bottomLeft;
    }
    if (_isNear(position, cropRect.bottomRight)) {
      return _CropDragMode.bottomRight;
    }
    if (cropRect.contains(position)) {
      return _CropDragMode.move;
    }
    return null;
  }

  bool _isNear(Offset point, Offset target) {
    return (point - target).distance <= _handleTouchRadius;
  }

  Rect _moveRect(Rect rect, Offset delta, Rect bounds) {
    final maxDx = bounds.right - rect.right;
    final minDx = bounds.left - rect.left;
    final maxDy = bounds.bottom - rect.bottom;
    final minDy = bounds.top - rect.top;

    final clampedDelta = Offset(
      delta.dx.clamp(minDx, maxDx).toDouble(),
      delta.dy.clamp(minDy, maxDy).toDouble(),
    );

    return rect.shift(clampedDelta);
  }

  Rect _resizeFromTopLeft(Rect rect, Offset delta, Rect bounds) {
    final left = (rect.left + delta.dx)
        .clamp(bounds.left, rect.right - _minCropEdge)
        .toDouble();
    final top = (rect.top + delta.dy)
        .clamp(bounds.top, rect.bottom - _minCropEdge)
        .toDouble();
    return Rect.fromLTRB(left, top, rect.right, rect.bottom);
  }

  Rect _resizeFromTopRight(Rect rect, Offset delta, Rect bounds) {
    final right = (rect.right + delta.dx)
        .clamp(rect.left + _minCropEdge, bounds.right)
        .toDouble();
    final top = (rect.top + delta.dy)
        .clamp(bounds.top, rect.bottom - _minCropEdge)
        .toDouble();
    return Rect.fromLTRB(rect.left, top, right, rect.bottom);
  }

  Rect _resizeFromBottomLeft(Rect rect, Offset delta, Rect bounds) {
    final left = (rect.left + delta.dx)
        .clamp(bounds.left, rect.right - _minCropEdge)
        .toDouble();
    final bottom = (rect.bottom + delta.dy)
        .clamp(rect.top + _minCropEdge, bounds.bottom)
        .toDouble();
    return Rect.fromLTRB(left, rect.top, rect.right, bottom);
  }

  Rect _resizeFromBottomRight(Rect rect, Offset delta, Rect bounds) {
    final right = (rect.right + delta.dx)
        .clamp(rect.left + _minCropEdge, bounds.right)
        .toDouble();
    final bottom = (rect.bottom + delta.dy)
        .clamp(rect.top + _minCropEdge, bounds.bottom)
        .toDouble();
    return Rect.fromLTRB(rect.left, rect.top, right, bottom);
  }

  Size _computeFittedImageSize({
    required Size containerSize,
    required Size imageSize,
  }) {
    final imageAspectRatio = imageSize.width / imageSize.height;
    final containerAspectRatio = containerSize.width / containerSize.height;

    if (imageAspectRatio > containerAspectRatio) {
      return Size(containerSize.width, containerSize.width / imageAspectRatio);
    }

    return Size(containerSize.height * imageAspectRatio, containerSize.height);
  }

  Rect _computeImageRect({
    required Size containerSize,
    required Size imageSize,
  }) {
    final fittedSize = _computeFittedImageSize(
      containerSize: containerSize,
      imageSize: imageSize,
    );
    final dx = (containerSize.width - fittedSize.width) / 2;
    final dy = (containerSize.height - fittedSize.height) / 2;
    return Rect.fromLTWH(dx, dy, fittedSize.width, fittedSize.height);
  }

  Future<void> _confirmCrop() async {
    final image = _image;
    if (image == null || _saving) return;
    if (widget.regionOnly) {
      Navigator.pop(context, _selection);
      return;
    }

    setState(() => _saving = true);
    try {
      final cropped = await cropQuestionImage(image, _selection, _turns);
      final ByteData? byteData;
      try {
        byteData = await cropped.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        cropped.dispose();
      }
      if (byteData == null) throw StateError('裁剪后的图片生成失败');
      final croppedPath = await _writeCroppedFile(byteData);

      if (!mounted) {
        return;
      }

      Navigator.of(context).pop(XFile(croppedPath));
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('裁剪失败，请重试')));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  Future<String> _writeCroppedFile(ByteData byteData) async {
    final directory = await getTemporaryDirectory();
    final file = File(
      '${directory.path}/question_crop_${DateTime.now().millisecondsSinceEpoch}.png',
    );

    await file.writeAsBytes(Uint8List.view(byteData.buffer), flush: true);
    return file.path;
  }
}

enum _CropDragMode { move, topLeft, topRight, bottomLeft, bottomRight }

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({required this.imageRect, required this.cropRect});

  final Rect imageRect;
  final Rect cropRect;

  @override
  void paint(Canvas canvas, Size size) {
    final overlayPaint = Paint()..color = Colors.black.withValues(alpha: 0.55);
    final clearPaint = Paint()..blendMode = BlendMode.clear;

    final layerBounds = Offset.zero & size;
    canvas.saveLayer(layerBounds, Paint());
    canvas.drawRect(imageRect, overlayPaint);
    canvas.drawRect(cropRect, clearPaint);
    canvas.restore();

    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(cropRect, borderPaint);

    final guidePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 1;
    final thirdWidth = cropRect.width / 3;
    final thirdHeight = cropRect.height / 3;

    for (var index = 1; index <= 2; index++) {
      final dx = cropRect.left + thirdWidth * index;
      final dy = cropRect.top + thirdHeight * index;
      canvas.drawLine(
        Offset(dx, cropRect.top),
        Offset(dx, cropRect.bottom),
        guidePaint,
      );
      canvas.drawLine(
        Offset(cropRect.left, dy),
        Offset(cropRect.right, dy),
        guidePaint,
      );
    }

    const handleRadius = 8.0;
    final handlePaint = Paint()..color = Colors.white;
    for (final point in [
      cropRect.topLeft,
      cropRect.topRight,
      cropRect.bottomLeft,
      cropRect.bottomRight,
    ]) {
      canvas.drawCircle(point, handleRadius, handlePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) {
    return oldDelegate.imageRect != imageRect ||
        oldDelegate.cropRect != cropRect;
  }
}

// Keep the selection in normalized coordinates of the upright preview.
Rect rotateCropSelection(Rect r, {required bool clockwise}) => clockwise
    ? Rect.fromLTRB(1 - r.bottom, r.left, 1 - r.top, r.right)
    : Rect.fromLTRB(r.top, 1 - r.right, r.bottom, 1 - r.left);

Future<ui.Image> cropQuestionImage(
  ui.Image image,
  Rect selection,
  int turns,
) async {
  final width = turns.isOdd ? image.height : image.width;
  final height = turns.isOdd ? image.width : image.height;
  final left = (selection.left * width).round().clamp(0, width - 1);
  final top = (selection.top * height).round().clamp(0, height - 1);
  final right = (selection.right * width).round().clamp(left + 1, width);
  final bottom = (selection.bottom * height).round().clamp(top + 1, height);
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..translate(width / 2 - left, height / 2 - top)
    ..rotate(turns * math.pi / 2)
    ..drawImage(image, Offset(-image.width / 2, -image.height / 2), Paint());
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(right - left, bottom - top);
  } finally {
    picture.dispose();
  }
}
