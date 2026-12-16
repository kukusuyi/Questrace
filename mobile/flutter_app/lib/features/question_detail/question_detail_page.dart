import '../../shared/widgets/question_structure.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/models/question_models.dart';
import '../../shared/widgets/async_value_view.dart';
import '../../shared/widgets/latex_block.dart';
import '../../shared/widgets/remote_image_card.dart';
import '../question_list/question_repository.dart';
import '../study/study_repository.dart';
import '../study/study_solution_dialog.dart';

class QuestionDetailPage extends ConsumerWidget {
  const QuestionDetailPage({super.key, required this.questionId});

  final int questionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(questionDetailProvider(questionId));
    final study = ref.watch(studyQuestionProvider(questionId));
    final answerPending = study.asData?.value?['answer_confirmed'] == false;
    // 深链/异常情况下本页可能是根导航器栈底，没有可回退的上一页；
    // 此时给一个明确的回首页入口，别让系统返回把应用退出。
    final canPop = Navigator.of(context).canPop();

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          context.go('/dashboard');
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: canPop
              ? null
              : IconButton(
                  onPressed: () => context.go('/dashboard'),
                  icon: const Icon(Icons.home_outlined),
                  tooltip: '返回首页',
                ),
          title: const Text('错题详情'),
          actions: [
            IconButton(
              onPressed: () => context.push('/questions/$questionId/edit'),
              icon: const Icon(Icons.edit_outlined),
              tooltip: '编辑错题',
            ),
            IconButton(
              onPressed: () => context.push('/questions/$questionId/similar'),
              icon: const Icon(Icons.hub_outlined),
              tooltip: '查看相似题',
            ),
          ],
        ),
        bottomNavigationBar: answerPending
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: FilledButton.icon(
                    onPressed: () =>
                        _confirmAnswer(context, ref, study.asData!.value!),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('答案待确认 · 核对答案'),
                  ),
                ),
              )
            : null,
        body: AsyncValueView(
          value: detail,
          builder: (data) {
            final question = study.asData?.value;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                _SectionCard(
                  title: '题目主干',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LatexBlock(
                        data.questionCore,
                        allowHorizontalScroll: false,
                      ),
                      QuestionParts(
                        value: question ?? data.structure,
                        imageId: data.sourceImageId,
                        imageUrl: data.sourceImageUrl,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  title: '基本信息',
                  child: _QuestionFacts(data, study.asData?.value),
                ),
                const SizedBox(height: 16),
                if (data.sourceImageUrl.isNotEmpty)
                  RemoteImageCard(imageUrl: data.sourceImageUrl),
                if (data.sourceImageUrl.isNotEmpty) const SizedBox(height: 16),
                _SectionCard(
                  title: '标准解',
                  child:
                      question != null &&
                          data.standardSolution.trim().isEmpty &&
                          (question['standard_solution'] as String? ?? '')
                              .trim()
                              .isEmpty &&
                          (question['question_core'] as String? ?? '')
                              .trim()
                              .isNotEmpty
                      ? TextButton.icon(
                          onPressed: () => _solve(context, ref, question),
                          icon: const Icon(Icons.auto_awesome_outlined),
                          label: const Text('AI 解题'),
                        )
                      : LatexBlock(
                          data.standardSolution,
                          allowHorizontalScroll: false,
                        ),
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  title: '错误解',
                  child: LatexBlock(
                    data.wrongSolution,
                    allowHorizontalScroll: false,
                  ),
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  title: 'AI 总结',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('语义总结：${data.semanticSummary}'),
                      const SizedBox(height: 12),
                      Text('错误总结：${data.mistakeSummary}'),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> _solve(
  BuildContext context,
  WidgetRef ref,
  StudyMap question,
) async {
  final id = question['id'] as int;
  final repo = ref.read(studyRepositoryProvider);
  final result = await showDialog<StudySolution>(
    context: context,
    barrierDismissible: false,
    builder: (_) => StudySolutionDialog(
      repo: repo,
      input: {
        'question_core': question['question_core'],
        'question_type': question['question_type'],
        'options': question['options'] ?? <String>[],
        if (questionFigures(question).isNotEmpty)
          'figures': questionFigures(question),
        'reference_answer': question['reference_answer'] ?? '',
        'subject': question['subject'] ?? '',
      },
      save: (proposal) async {
        await repo.post('questions/$id/confirm-solution', {
          'revision': question['revision'],
          'reference_answer': proposal.answer,
          'standard_solution': proposal.solution,
        });
      },
    ),
  );
  if (result == null || !context.mounted) return;
  ref.invalidate(studyQuestionProvider(id));
  ref.invalidate(questionDetailProvider(id));
}

class _QuestionFacts extends StatelessWidget {
  const _QuestionFacts(this.question, this.study);
  final QuestionDetail question;
  final StudyMap? study;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tags = question.tags;
    final format = studyTypeLabels[study?['question_type']];
    final classification = question.classification;
    Widget fact(String label, Iterable<String> values) {
      final text = values
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .toSet()
          .join('、');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(14) * 4 + 16,
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Text(
                text.isEmpty ? '未标注' : text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: text.isEmpty
                      ? theme.colorScheme.onSurfaceVariant
                      : null,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        fact('学科', [classification.label(question.subject, '')]),
        fact('章节', [
          question.chapter.trim().isEmpty
              ? (study?['chapter'] as String? ?? '')
              : question.chapter,
        ]),
        fact('知识点', [
          ...tags.knowledgePoints,
          ...?(study?['knowledge_points'] as List?)?.whereType<String>(),
        ]),
        fact('题型', [
          ...tags.problemType,
          if (format != null &&
              (study?['legacy_wrong'] != true || format != '解答题'))
            format,
        ]),
        fact('解题方法', tags.method),
        if (classification.statusLabel.isNotEmpty)
          Text(
            classification.statusLabel,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        const Divider(height: 24),
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: [
            Text('掌握状态：${question.masteryStatus.label}'),
            Text('难度：${question.difficultyLevel} / 5'),
          ],
        ),
      ],
    );
  }
}

/// 核对参考答案并标记「答案无误」，确认后本题才可用于评分。
Future<void> _confirmAnswer(
  BuildContext context,
  WidgetRef ref,
  StudyMap study,
) async {
  final questionId = (study['id'] as num?)?.toInt() ?? 0;
  final reference = (study['reference_answer'] as String? ?? '').trim();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('核对参考答案'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '参考答案',
              style: Theme.of(
                dialogContext,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (reference.isEmpty)
              const Text('暂无参考答案，可在「编辑」里补充后再核对。')
            else
              SizedBox(
                width: double.maxFinite,
                child: LatexBlock(reference, allowHorizontalScroll: false),
              ),
            const SizedBox(height: 12),
            Text(
              '确认答案无误后，本题会进入可评分状态。',
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('确认答案无误'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  try {
    await ref.read(studyRepositoryProvider).confirmAnswer(questionId);
    ref.invalidate(studyQuestionProvider(questionId));
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已确认答案无误')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('确认失败：$e')));
    }
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
