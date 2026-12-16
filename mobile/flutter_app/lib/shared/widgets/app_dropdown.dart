import 'dart:math' as math;
import 'package:flutter/material.dart';

/// A value picker whose menu always starts below the field, even for a
/// selection in the middle of a long list.
class AppDropdown<T> extends StatefulWidget {
  const AppDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.decoration = const InputDecoration(),
    this.hint,
    this.compact = false,
    this.searchLabel,
  });

  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final InputDecoration decoration;
  final Widget? hint;
  final bool compact;
  final String? searchLabel;

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

class _AppDropdownState<T> extends State<AppDropdown<T>> {
  bool open = false;
  static const gap = 4.0;
  static const radius = BorderRadius.all(Radius.circular(8));

  Rect anchor(RenderBox overlay) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  }

  Future<void> show() async {
    if (open) return;
    setState(() => open = true);
    FocusScope.of(context).unfocus();
    final overlay =
        Navigator.of(
              context,
              rootNavigator: true,
            ).overlay!.context.findRenderObject()!
            as RenderBox;
    final space =
        overlay.size.height -
        MediaQuery.paddingOf(context).bottom -
        anchor(overlay).bottom;
    // Leave room for the software keyboard when filtering subjects.
    if (space < math.min(240, widget.items.length * 48 + 16) ||
        (widget.searchLabel != null && space < overlay.size.height * .65)) {
      await Scrollable.ensureVisible(
        context,
        alignment: .15,
        duration: const Duration(milliseconds: 160),
      );
      if (!mounted) return;
    }
    final items = widget.items;
    final searchLabel = widget.searchLabel;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    String query = '';
    // Return the item itself: a null value can be a valid "all" option.
    final picked = await showGeneralDialog<DropdownMenuItem<T>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (dialog, _, _) => StatefulBuilder(
        builder: (ctx, update) {
          if (!mounted) return const SizedBox.shrink();
          final rect = anchor(overlay);
          final media = MediaQuery.of(ctx);
          final top = rect.bottom + gap;
          final available =
              media.size.height -
              top -
              math.max(media.padding.bottom, media.viewInsets.bottom) -
              8;
          final visible = items.where((item) {
            if (query.isEmpty || item.child is! Text) return true;
            return ((item.child as Text).data ?? '').toLowerCase().contains(
              query,
            );
          }).toList();
          return Stack(
            children: [
              Positioned(
                left: rect.left,
                top: top,
                width: rect.width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: available.clamp(0.0, 320.0),
                  ),
                  child: Material(
                    borderRadius: radius,
                    clipBehavior: Clip.antiAlias,
                    elevation: 5,
                    color: colors.surface,
                    surfaceTintColor: Colors.transparent,
                    child: ListView(
                      primary: false,
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: [
                        if (searchLabel != null)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: TextField(
                              decoration: InputDecoration(
                                hintText: searchLabel,
                                prefixIcon: const Icon(Icons.search),
                              ),
                              onChanged: (text) => update(
                                () => query = text.trim().toLowerCase(),
                              ),
                            ),
                          ),
                        if (visible.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('没有匹配项'),
                          ),
                        for (final item in visible) option(item, theme, dialog),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    setState(() => open = false);
    if (picked != null) widget.onChanged?.call(picked.value);
  }

  Widget option(
    DropdownMenuItem<T> item,
    ThemeData theme,
    BuildContext dialog,
  ) {
    final selected = item.value == widget.value;
    final colors = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Ink(
        color: selected ? colors.secondaryContainer : null,
        child: InkWell(
          onTap: item.enabled ? () => Navigator.pop(dialog, item) : null,
          child: Container(
            alignment: AlignmentDirectional.centerStart,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: DefaultTextStyle(
              style: theme.textTheme.bodyLarge!.copyWith(
                color: selected
                    ? colors.onSecondaryContainer
                    : colors.onSurface,
              ),
              child: item.child,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.items
        .where((i) => i.value == widget.value)
        .firstOrNull;
    final enabled = widget.onChanged != null && widget.items.isNotEmpty;
    final theme = Theme.of(context);
    final style = theme.textTheme.titleMedium!;
    final iconColor = theme.brightness == Brightness.dark
        ? Colors.white70
        : Colors.grey.shade700;
    final field = InputDecorator(
      isFocused: open,
      isEmpty: selected == null && widget.hint == null,
      decoration: widget.decoration.copyWith(
        enabled: enabled,
        suffixIconConstraints: const BoxConstraints(
          minWidth: 36,
          minHeight: 24,
        ),
        suffixIcon: Padding(
          padding: const EdgeInsetsDirectional.only(end: 12),
          child: Icon(
            open ? Icons.arrow_drop_up : Icons.arrow_drop_down,
            size: 24,
            color: enabled ? iconColor : theme.disabledColor,
          ),
        ),
        isDense: widget.compact ? true : null,
        contentPadding: widget.compact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 12)
            : null,
      ),
      child: SizedBox(
        height: math.max(
          24,
          MediaQuery.textScalerOf(
            context,
          ).scale(style.fontSize! * (style.height ?? 1)),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: DefaultTextStyle(
            style: enabled ? style : style.copyWith(color: theme.disabledColor),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: selected?.child ?? widget.hint ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      expanded: open,
      enabled: enabled,
      child: InkWell(
        onTap: enabled ? show : null,
        borderRadius: radius,
        child: widget.compact ? SizedBox(width: 112, child: field) : field,
      ),
    );
  }
}
