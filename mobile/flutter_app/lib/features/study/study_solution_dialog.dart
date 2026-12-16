import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/network/api_exception.dart';
import '../../shared/widgets/latex_block.dart';
import 'study_repository.dart';

typedef StudySolution = ({String answer, String solution});

class StudySolutionDialog extends StatefulWidget {
  const StudySolutionDialog({
    super.key,
    required this.repo,
    required this.input,
    this.save,
    this.confirmLabel,
    this.questionPreview,
  });
  final String? confirmLabel;
  final Widget? questionPreview;
  final StudyRepository repo;
  final StudyMap input;
  final Future<void> Function(StudySolution)? save;

  @override
  State<StudySolutionDialog> createState() => _StudySolutionDialogState();
}

class _StudySolutionDialogState extends State<StudySolutionDialog> {
  final token = CancelToken();
  final answerController = TextEditingController();
  final solutionController = TextEditingController();
  String get existing => (widget.input['reference_answer'] as String).trim();
  bool loading = true;
  String? error;
  String? saveError;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    solve();
  }

  @override
  void dispose() {
    token.cancel();
    answerController.dispose();
    solutionController.dispose();
    super.dispose();
  }

  Future<void> solve() async {
    if (!loading) {
      setState(() {
        loading = true;
        error = saveError = null;
      });
    }
    try {
      final data = await widget.repo.solveQuestion(widget.input, token);
      if (!mounted) return;
      answerController.text = (data['reference_answer'] as String? ?? '')
          .trim();
      solutionController.text = (data['standard_solution'] as String? ?? '')
          .trim();
      if (answerController.text.isEmpty || solutionController.text.isEmpty) {
        error = '未生成完整答案和解析，请重试。';
      }
    } catch (e) {
      error = describeError(e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> confirm(StudySolution result) async {
    if (saving) return;
    if (widget.save != null) {
      setState(() {
        saving = true;
        saveError = null;
      });
      try {
        await widget.save!(result);
      } catch (e) {
        if (mounted) {
          setState(() {
            saving = false;
            saveError = describeError(e);
          });
        }
        return;
      }
    }
    if (mounted) Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveAnswer = existing.isEmpty
        ? answerController.text.trim()
        : existing;
    final solution = solutionController.text.trim();
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        title: const Text('核对 AI 解答'),
        scrollable: true,
        content: SizedBox(
          width: 560,
          child: loading
              ? const LinearProgressIndicator()
              : error != null
              ? Text(error!)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.questionPreview != null) widget.questionPreview!,
                    if (existing.isNotEmpty) ...[
                      const Text('保留原参考答案'),
                      LatexBlock(existing),
                      if (answerController.text.trim() != existing) ...[
                        const SizedBox(height: 12),
                        Text(
                          'AI 答案与原答案不同',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                        LatexBlock(answerController.text),
                      ],
                    ] else
                      _SolutionField(
                        key: const ValueKey('ai-reference-answer'),
                        label: 'AI 参考答案',
                        controller: answerController,
                        enabled: !saving,
                        maxLines: 4,
                        onChanged: (_) => setState(() {}),
                      ),
                    const SizedBox(height: 16),
                    _SolutionField(
                      key: const ValueKey('ai-standard-solution'),
                      label: 'AI 解析',
                      controller: solutionController,
                      enabled: !saving,
                      minLines: 4,
                      maxLines: 12,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (saving) const LinearProgressIndicator(),
                    if (saveError != null)
                      Text(
                        saveError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          if (!loading && (error != null || widget.confirmLabel != null))
            TextButton(
              onPressed: saving ? null : solve,
              child: Text(error == null ? '重新解题' : '重试'),
            ),
          if (!loading && error == null)
            FilledButton(
              onPressed: saving || effectiveAnswer.isEmpty || solution.isEmpty
                  ? null
                  : () =>
                        confirm((answer: effectiveAnswer, solution: solution)),
              child: Text(
                widget.confirmLabel ?? (widget.save == null ? '确认采用' : '确认并保存'),
              ),
            ),
        ],
      ),
    );
  }
}

class _SolutionField extends StatefulWidget {
  const _SolutionField({
    super.key,
    required this.label,
    required this.controller,
    required this.enabled,
    required this.onChanged,
    this.minLines = 1,
    this.maxLines = 12,
  });

  final String label;
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final int minLines;
  final int maxLines;

  @override
  State<_SolutionField> createState() => _SolutionFieldState();
}

class _SolutionFieldState extends State<_SolutionField> {
  final focusNode = FocusNode();
  late bool editing;

  @override
  void initState() {
    super.initState();
    editing = widget.controller.text.trim().isEmpty;
  }

  @override
  void dispose() {
    focusNode.dispose();
    super.dispose();
  }

  void toggleEditing() {
    if (editing && widget.controller.text.trim().isEmpty) return;
    setState(() => editing = !editing);
    if (editing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focusNode.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canToggle =
        widget.enabled &&
        (!editing || widget.controller.text.trim().isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: canToggle ? toggleEditing : null,
            icon: Icon(
              editing ? Icons.visibility_outlined : Icons.edit_outlined,
              size: 18,
            ),
            label: Text(editing ? '预览公式' : '编辑源码'),
          ),
        ),
        if (editing)
          TextFormField(
            controller: widget.controller,
            focusNode: focusNode,
            enabled: widget.enabled,
            minLines: widget.minLines,
            maxLines: widget.maxLines,
            decoration: InputDecoration(
              labelText: widget.label,
              alignLabelWithHint: true,
            ),
            onChanged: widget.onChanged,
          )
        else
          InputDecorator(
            decoration: InputDecoration(labelText: widget.label),
            child: Semantics(
              label: '${widget.label}预览',
              container: true,
              child: LatexBlock(
                widget.controller.text,
                allowHorizontalScroll: false,
              ),
            ),
          ),
      ],
    );
  }
}
