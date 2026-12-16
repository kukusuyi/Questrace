import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Each tab owns a distinct Navigator. Only its position changes during a tab
/// switch, so a transition never mounts the same Navigator under two parents.
class TabBranchContainer extends StatefulWidget {
  const TabBranchContainer({
    super.key,
    required this.currentIndex,
    required this.children,
  });
  final int currentIndex;
  final List<Widget> children;

  @override
  State<TabBranchContainer> createState() => _TabBranchContainerState();
}

class _TabBranchContainerState extends State<TabBranchContainer>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller;
  int? outgoingIndex;
  double direction = 1;

  @override
  void initState() {
    super.initState();
    controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 280),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => outgoingIndex = null);
          }
        });
  }

  @override
  void didUpdateWidget(covariant TabBranchContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex == widget.currentIndex) return;
    final animate =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        !MediaQuery.disableAnimationsOf(context);
    if (!animate) {
      controller.stop();
      outgoingIndex = null;
      return;
    }
    outgoingIndex = oldWidget.currentIndex;
    direction = widget.currentIndex > oldWidget.currentIndex ? 1 : -1;
    controller.forward(from: 0);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final progress = Curves.easeOutCubic.transform(controller.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              Offstage(
                key: ValueKey('tab-branch-$i'),
                offstage: i != widget.currentIndex && i != outgoingIndex,
                child: TickerMode(
                  enabled: i == widget.currentIndex || i == outgoingIndex,
                  child: ExcludeSemantics(
                    excluding: i != widget.currentIndex,
                    child: IgnorePointer(
                      ignoring:
                          i != widget.currentIndex || controller.isAnimating,
                      child: FractionalTranslation(
                        translation: Offset(
                          outgoingIndex == null
                              ? 0
                              : i == widget.currentIndex
                              ? direction * (1 - progress)
                              : i == outgoingIndex
                              ? -direction * progress
                              : 0,
                          0,
                        ),
                        child: TabActivity(
                          active: i == widget.currentIndex,
                          child: widget.children[i],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class TabActivity extends InheritedWidget {
  const TabActivity({super.key, required this.active, required super.child});
  final bool active;
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabActivity>()?.active ?? true;
  @override
  bool updateShouldNotify(TabActivity oldWidget) => active != oldWidget.active;
}
