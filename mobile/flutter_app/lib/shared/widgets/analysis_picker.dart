import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/question_create/question_draft_controller.dart';
import '../../features/study/study_repository.dart';
import '../../features/study/study_solution_dialog.dart';
import 'ai_model_selector_card.dart';
import 'latex_block.dart';
import 'question_structure.dart';

Future<bool> showAnalysisPicker(BuildContext context) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final draft = ref.watch(questionDraftControllerProvider);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: AIModelSelectorCard(
                confirmLabel:
                    draft?.questionJson.standardSolution.trim().isEmpty == true
                    ? '先让 AI 解题'
                    : '生成分析建议',
                providerName: draft?.providerName ?? '',
                onConfirm: (provider, model) {
                  ref
                      .read(questionDraftControllerProvider.notifier)
                      .updateAIModelSelection(
                        providerName: provider,
                        modelName: model,
                      );
                  Navigator.pop(context, true);
                },
              ),
            ),
          );
        },
      ),
    ) ??
    false;

Future<bool> confirmSolutionForAnalysis(
  BuildContext context,
  WidgetRef ref,
  ValueChanged<String> onAccepted,
) async {
  final draft = ref.read(questionDraftControllerProvider);
  if (draft == null) return false;
  final question = draft.questionJson;
  if (question.standardSolution.trim().isNotEmpty) return true;

  final figures = questionFigures(question.structure);
  final result = await showDialog<StudySolution>(
    context: context,
    barrierDismissible: false,
    builder: (_) => StudySolutionDialog(
      repo: ref.read(studyRepositoryProvider),
      confirmLabel: '确认并分析',
      questionPreview: ExpansionTile(
        title: const Text('查看原题'),
        tilePadding: EdgeInsets.zero,
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LatexBlock(question.questionCore),
          QuestionParts(
            value: question.structure,
            imageId: draft.sourceImageId,
            imageUrl: draft.sourceImageUrl,
          ),
        ],
      ),
      input: {
        'provider_name': draft.providerName,
        'model_name': draft.modelName,
        'subject': draft.subject,
        'question_core': question.questionCore,
        'question_type': question.structure['question_type'] ?? 'solution',
        'options': question.structure['options'] ?? const <String>[],
        if (figures.isNotEmpty) 'figures': figures,
        'reference_answer': '',
      },
    ),
  );
  if (!context.mounted ||
      result == null ||
      ref.read(questionDraftControllerProvider) != draft) {
    return false;
  }
  onAccepted('${result.answer}\n\n${result.solution}');
  return true;
}
