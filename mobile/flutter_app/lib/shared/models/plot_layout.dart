import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';

/// Local recovery for a centered source graph above a 2×2 grid of choices.
/// The whole layout is required. Do not infer the functions from the pixels.
typedef GraphGrid = ({List<ui.Rect> boxes, int quarterTurns});

Future<GraphGrid?> locateGraphGrid(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (w, h) => w > h
        ? ui.TargetImageSize(width: math.min(1280, w))
        : ui.TargetImageSize(height: math.min(1280, h)),
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  final pixels = await image.toByteData();
  final w = image.width, h = image.height;
  image.dispose();
  if (pixels == null || math.min(w, h) < 240 || math.max(w, h) < 320) {
    return null;
  }
  return compute(_detect, (pixels.buffer.asUint8List(), w, h));
}

GraphGrid? _detect((Uint8List, int, int) input) {
  final (rgba, w, h) = input;
  var luma = Uint8List(w * h);
  for (int i = 0; i < luma.length; i++) {
    luma[i] = (rgba[4 * i] + 2 * rgba[4 * i + 1] + rgba[4 * i + 2]) >> 2;
  }
  // Try each reading direction. Store crop bounds in the original file's
  // coordinate system so that editing never changes the underlying photo.
  for (var turns = 0; turns < 4; turns++) {
    final width = turns.isEven ? w : h, height = turns.isEven ? h : w;
    final boxes = _uprightGrid(luma, width, height);
    if (boxes.isNotEmpty) {
      for (var n = 0; n < turns; n++) {
        for (var i = 0; i < boxes.length; i++) {
          final r = boxes[i];
          boxes[i] = ui.Rect.fromLTRB(r.top, 1 - r.right, r.bottom, 1 - r.left);
        }
      }
      return (boxes: boxes, quarterTurns: turns);
    }
    if (turns == 3) break;
    final rotated = Uint8List(luma.length);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        rotated[x * height + height - 1 - y] = luma[y * width + x];
      }
    }
    luma = rotated;
  }
  return null;
}

List<ui.Rect> _uprightGrid(Uint8List luma, int w, int h) {
  // Compare to both sides of the stroke to ignore uneven lighting and shadows.
  final horizontal = Uint8List(w * h), vertical = Uint8List(w * h);
  for (int y = 5; y < h - 5; y++) {
    for (int x = 5; x < w - 5; x++) {
      final i = y * w + x, limit = luma[i] + 22;
      if (luma[i - 5 * w] > limit && luma[i + 5 * w] > limit) {
        for (int j = -2; j <= 2; j++) {
          horizontal[i + j * w] = 1;
        }
      }
      if (luma[i - 5] > limit && luma[i + 5] > limit) {
        for (int j = -2; j <= 2; j++) {
          vertical[i + j] = 1;
        }
      }
    }
  }
  // Bridge small gaps where a tick, a label or the other axis crosses.
  final candidates = <ui.Rect>[];
  for (int y = 0; y < h; y++) {
    int start = -1, last = -1;
    for (int x = 0; x <= w; x++) {
      if (x < w && horizontal[y * w + x] != 0) {
        if (start < 0) start = x;
        last = x;
        continue;
      }
      if (start < 0 || x < w && x - last < 9) continue;
      final left = start, right = last, span = right - left;
      start = -1;
      if (span < w * .115 || span > w * .48) continue;
      int top = y, bottom = y;
      for (int col = left + span ~/ 6; col < right - span ~/ 6; col++) {
        int t = y, b = y;
        for (int j = y - 1; j >= 0 && t - j < 10; j--) {
          if (vertical[j * w + col] != 0) t = j;
        }
        for (int j = y + 1; j < h && j - b < 10; j++) {
          if (vertical[j * w + col] != 0) b = j;
        }
        if (y - t > span * .14 && b - y > span * .07 && b - t > bottom - top) {
          top = t;
          bottom = b;
        }
      }
      if (bottom - top > span * .38 && bottom - top < span * 1.35) {
        candidates.add(
          ui.Rect.fromLTRB(
            left.toDouble(),
            top.toDouble(),
            right.toDouble(),
            bottom.toDouble(),
          ),
        );
      }
    }
  }
  candidates.sort((a, b) => b.width.compareTo(a.width));
  final graphs = <ui.Rect>[];
  for (final r in candidates) {
    if (!graphs.any((g) => g.contains(r.center))) graphs.add(r);
  }
  if (graphs.length != 5) return [];
  graphs.sort((a, b) => a.center.dy.compareTo(b.center.dy));
  final width = graphs.first.width;
  if (graphs.any((r) => (r.width - width).abs() > .25 * width)) return [];
  for (final i in [1, 3]) {
    if (graphs[i].left > graphs[i + 1].left) {
      final temp = graphs[i];
      graphs[i] = graphs[i + 1];
      graphs[i + 1] = temp;
    }
    if ((graphs[i].center.dy - graphs[i + 1].center.dy).abs() > width * .2 ||
        graphs[i].right >= graphs[i + 1].left ||
        graphs[i].top < graphs[i - 1].bottom - width * .12) {
      return [];
    }
  }
  if ((graphs[1].left - graphs[3].left).abs() > width * .15 ||
      (graphs[2].left - graphs[4].left).abs() > width * .15 ||
      graphs[0].center.dx < graphs[1].center.dx ||
      graphs[0].center.dx > graphs[2].center.dx) {
    return [];
  }
  return [
    for (int i = 0; i < 5; i++)
      ui.Rect.fromLTRB(
        math.max(0, (graphs[i].left - width * (i == 0 ? .055 : .028)) / w),
        math.max(
              i >= 3 ? (graphs[i - 2].bottom + graphs[i].top) / 2 : 0,
              graphs[i].top - width * .06,
            ) /
            h,
        math.min(1, (graphs[i].right + width * .105) / w),
        math.min(
              i == 1 || i == 2 ? (graphs[i].bottom + graphs[i + 2].top) / 2 : h,
              graphs[i].bottom + width * .03,
            ) /
            h,
      ),
  ];
}

/// Only replace an entire contiguous A–D placeholder suffix, never text answers.
String? graphRecoveryStem(String core, List<String> options) {
  bool isBlankOrPlaceholder(String value) {
    final text = value.trim();
    if (text.isEmpty) return true;
    return _placeholderEnd(text, 0) == text.length;
  }

  if (options.length > 4 || options.any((s) => !isBlankOrPlaceholder(s))) {
    return null;
  }
  final marker = RegExp(r'(?:[（(]([A-D])[）)]|([A-D])[.．、])');
  final matches = <({int start, int end, String letter})>[];
  var cursor = 0;
  while (cursor < core.length) {
    final match = marker.firstMatch(core.substring(cursor));
    if (match == null) break;
    final start = cursor + match.start;
    final after = cursor + match.end;
    final letter = match[1] ?? match[2]!;
    final placeholderAt = _skipSpaces(core, after);
    final end = placeholderAt < core.length
        ? _placeholderEnd(core, placeholderAt)
        : -1;
    if (end < 0) {
      cursor = after;
      continue;
    }
    matches.add((start: start, end: end, letter: letter));
    cursor = end;
  }
  if (matches.isEmpty) {
    if (options.length == 4 && core.contains('图')) return core;
    return null;
  }
  if (matches.length != 4 || matches.map((m) => m.letter).join() != 'ABCD') {
    return null;
  }
  var tailIndex = matches.first.start;
  for (final match in matches) {
    if (core.substring(tailIndex, match.start).trim().isNotEmpty) return null;
    tailIndex = match.end;
  }
  if (core.substring(tailIndex).trim().isNotEmpty) return null;
  final stem = core.substring(0, matches.first.start).trim();
  if (stem.isEmpty) return null;
  final mathHeading = RegExp(
    r'^例题?\s*\$\s*\d+(?:[.．]\d+)*(?:\s*\$|\s*(?=\())',
  ).firstMatch(stem);
  if (mathHeading != null) {
    final rest = stem.substring(mathHeading.end).trim();
    return mathHeading[0]!.endsWith(r'$') ? rest : r'$' + rest;
  }
  return stem.replaceFirst(RegExp(r'^例题?\s*[0-9]+(?:[.．][0-9]+)*\s*'), '');
}

const _placeholderLabels = [
  '图像描述',
  '图像说明',
  '图片描述',
  '图片说明',
  '配图描述',
  '配图说明',
  '图形描述',
  '图形说明',
  '图描述',
  '图说明',
  '图像',
  '图片',
  '配图',
  '图形',
  '图',
];

bool _isOpeningBracket(String char) =>
    char == '[' || char == '［' || char == '【';

bool _isClosingBracket(String char) =>
    char == ']' || char == '］' || char == '】';

bool _isSpaceCode(int code) =>
    code == 0x20 ||
    code == 0x09 ||
    code == 0x0A ||
    code == 0x0D ||
    code == 0x3000;

int _skipSpaces(String text, int index) {
  var i = index;
  while (i < text.length && _isSpaceCode(text.codeUnitAt(i))) {
    i++;
  }
  return i;
}

/// Returns the exclusive end of an image placeholder starting at [start], or -1.
/// Brackets inside the description (such as an interval `[-1, 0]`) are balanced
/// so they never terminate the outer placeholder early.
int _placeholderEnd(String text, int start) {
  if (start >= text.length || !_isOpeningBracket(text[start])) return -1;
  var i = _skipSpaces(text, start + 1);
  String? label;
  for (final candidate in _placeholderLabels) {
    if (text.startsWith(candidate, i)) {
      label = candidate;
      break;
    }
  }
  if (label == null) return -1;
  i = _skipSpaces(text, i + label.length);
  if (i >= text.length) return -1;
  final next = text[i];
  if (_isClosingBracket(next)) return i + 1;
  if (next != ':' && next != '：') return -1;
  var depth = 1;
  i++;
  while (i < text.length) {
    final char = text[i];
    if (_isOpeningBracket(char)) {
      depth++;
    } else if (_isClosingBracket(char)) {
      depth--;
      if (depth == 0) return i + 1;
    }
    i++;
  }
  return -1;
}
