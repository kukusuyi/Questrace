import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 答题页滚动容器：单指拖动不会滚动页面（避免手写、擦除时误拖页面），
/// 只有双指上下拖动（或桌面端鼠标滚轮）才会滚动。
///
/// 配合 `ListView(physics: const NeverScrollableScrollPhysics())` 使用。
class StudyTwoFingerScroll extends StatefulWidget {
  const StudyTwoFingerScroll({
    super.key,
    required this.controller,
    required this.multiTouch,
    required this.child,
  });

  final ScrollController controller;

  /// 两个及以上手指同时按在页面上时为 true；手写组件据此取消进行中的笔画。
  final ValueNotifier<bool> multiTouch;

  final Widget child;

  @override
  State<StudyTwoFingerScroll> createState() => _StudyTwoFingerScrollState();
}

class _StudyTwoFingerScrollState extends State<StudyTwoFingerScroll> {
  /// 只跟踪触摸指针（手指）；手写笔与鼠标不参与「双指滚动」判定，
  /// 这样手掌或笔身贴在屏幕上不会打断手写笔迹。
  final Map<int, Offset> _touch = {};

  void _sync() {
    final multi = _touch.length >= 2;
    if (widget.multiTouch.value != multi) widget.multiTouch.value = multi;
  }

  void _down(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _touch[event.pointer] = event.position;
    _sync();
  }

  void _move(PointerMoveEvent event) {
    final previous = _touch[event.pointer];
    if (previous == null) return;
    _touch[event.pointer] = event.position;
    if (_touch.length < 2) return;
    _scrollBy(previous.dy - event.position.dy);
  }

  void _up(PointerEvent event) {
    if (_touch.remove(event.pointer) == null) return;
    _sync();
  }

  void _signal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) _scrollBy(event.scrollDelta.dy);
  }

  void _scrollBy(double delta) {
    if (delta == 0 || !widget.controller.hasClients) return;
    final position = widget.controller.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != position.pixels) position.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      onPointerSignal: _signal,
      child: widget.child,
    );
  }
}

/// 答题页提示：手写时单指不滚动页面，需要滚动页面时用双指上下滑动。
class StudyTwoFingerHint extends StatelessWidget {
  const StudyTwoFingerHint({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Row(
        children: [
          Icon(
            Icons.swipe_vertical_rounded,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '手写时单指不会滚动页面；需要滚动页面时请双指上下滑动',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
