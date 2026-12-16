import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'study_repository.dart';

class StudyOverview extends StatelessWidget {
  const StudyOverview({
    super.key,
    required this.report,
    required this.bankSize,
    required this.home,
  });

  final StudyMap report;
  final String bankSize;
  final bool home;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final outcomes = [
      (
        '完全正确',
        report['correct'] as int,
        dark ? const Color(0xff68d8b4) : const Color(0xff148669),
      ),
      (
        '部分正确',
        report['partial'] as int,
        dark ? const Color(0xffffcb75) : const Color(0xffcb8113),
      ),
      ('错误', report['incorrect'] as int, colors.error),
      ('待复核', report['pending'] as int, colors.onSurfaceVariant),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    Widget total(
      String label,
      String value,
      IconData icon,
      bool primary,
      VoidCallback? open,
    ) {
      final ink = primary ? colors.onPrimary : colors.onPrimaryContainer;
      return Card(
        color: primary ? colors.primary : colors.primaryContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, color: ink, size: 21),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: ink,
                          ),
                        ),
                      ),
                      if (open != null)
                        Icon(Icons.chevron_right, color: ink, size: 18),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final bank = total(
      '题库题目',
      bankSize,
      Icons.auto_stories_outlined,
      true,
      () => context.go('/bank'),
    );
    final completed = total(
      '有效作答',
      '${report['attempts']}',
      Icons.edit_note_rounded,
      false,
      home ? () => context.go('/reports') : null,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760 * scale;
        final columns = wide || box.maxWidth - 24 >= 300 * scale ? 4 : 2;
        final breakdown = Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 8,
                    child: Row(
                      children: [
                        if (outcomes.every((o) => o.$2 == 0))
                          Expanded(
                            child: ColoredBox(
                              color: colors.outlineVariant,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        for (final o in outcomes)
                          if (o.$2 > 0)
                            Expanded(
                              flex: o.$2,
                              child: ColoredBox(
                                color: o.$3,
                                child: const SizedBox.expand(),
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  runSpacing: 16,
                  children: [
                    for (final o in outcomes)
                      FractionallySizedBox(
                        widthFactor: 1 / columns,
                        child: MergeSemantics(
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  CircleAvatar(
                                    radius: 4,
                                    backgroundColor: o.$3,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      o.$1,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${o.$2}',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
        final stack = box.maxWidth < 300 * scale;
        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              bank,
              const SizedBox(height: 12),
              completed,
              const SizedBox(height: 12),
              breakdown,
            ],
          );
        }
        final totals = IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: bank),
              const SizedBox(width: 12),
              Expanded(child: completed),
              if (wide) ...[
                const SizedBox(width: 12),
                Expanded(flex: 2, child: breakdown),
              ],
            ],
          ),
        );
        return wide
            ? totals
            : Column(children: [totals, const SizedBox(height: 12), breakdown]);
      },
    );
  }
}
