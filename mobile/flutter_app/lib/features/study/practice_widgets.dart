import 'package:flutter/material.dart';

import '../../core/network/api_exception.dart';
import '../../shared/models/classification.dart';
import 'practice_flow.dart';
import 'study_repository.dart';

Future<String?> askPracticeTitle(
  BuildContext context, {
  String? current,
  DateTime? created,
}) {
  var value = current ?? '';
  return showDialog<String>(
    context: context,
    builder: (dialog) {
      void save() => Navigator.pop(dialog, practiceTitle(value, at: created));
      return AlertDialog(
        title: Text(current == null ? '自选练习' : '重命名练习'),
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          maxLength: 72,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: '试卷名称（可选）',
            hintText: practiceTitle(null, at: created),
            counterText: '',
          ),
          onChanged: (text) => value = text,
          onFieldSubmitted: (_) => save(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: save,
            child: Text(current == null ? '开始练习' : '保存'),
          ),
        ],
      );
    },
  );
}

class PracticeModePicker extends StatelessWidget {
  const PracticeModePicker({
    super.key,
    required this.mode,
    required this.onChanged,
  });
  final String mode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final large = MediaQuery.textScalerOf(context).scale(14) > 19;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (key, name, icon) in const [
              ('practice', '自由练习', Icons.edit_note_rounded),
              ('exam', '模拟考试', Icons.assignment_outlined),
            ])
              Expanded(
                child: Semantics(
                  selected: mode == key,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 12,
                      ),
                      backgroundColor: mode == key ? colors.surface : null,
                      foregroundColor: mode == key
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      textStyle: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    onPressed: () => onChanged(key),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!large) ...[
                          Icon(icon, size: 20),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(name, textAlign: TextAlign.center),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PracticeRecords extends StatefulWidget {
  const PracticeRecords({
    super.key,
    required this.sessions,
    required this.local,
    required this.loading,
    required this.open,
    required this.rename,
    this.delete,
  });

  final List<StudyMap> sessions, local;
  final bool loading;
  final ValueChanged<int> open;
  final void Function(int, String, DateTime?)? rename;
  final void Function(int, String)? delete;

  @override
  State<PracticeRecords> createState() => _PracticeRecordsState();
}

class _PracticeRecordsState extends State<PracticeRecords> {
  bool localOnly = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final local = {for (final a in widget.local) a['id'] as int: a};
    final remote = {for (final a in widget.sessions) a['id'] as int: a};
    final ids = {...local.keys, if (!localOnly) ...remote.keys}.toList()
      ..sort((a, b) => b.compareTo(a));

    Widget entry(int id) {
      final cached = local[id];
      final online = remote[id];
      final paper = cached?['paper'] as Map?;
      final paperId =
          (online?['paper_id'] ?? cached?['paper_id'] ?? paper?['id']) as int?;
      final title = (online?['title'] ?? paper?['title']) as String;
      final created = (paper?['created_at'] ?? online?['created_at']) as int?;
      final dirty = cached?['_dirty'] == true;
      final draft =
          (dirty
              ? (cached?['status'])
              : online?['status'] ?? cached?['status']) ==
          'draft';
      final secondary = [
        if (draft) '继续作答' else '查看批改',
        if (dirty)
          '待同步'
        else if (cached?['_offline_ready'] == true)
          '可离线'
        else if (cached != null)
          '配图需联网',
      ].join(' · ');
      return ListTile(
        contentPadding: const EdgeInsets.only(left: 14, right: 4),
        leading: CircleAvatar(
          radius: 19,
          backgroundColor: draft
              ? colors.primaryContainer
              : colors.surfaceContainer,
          foregroundColor: draft ? colors.primary : colors.onSurfaceVariant,
          child: Icon(
            draft ? Icons.edit_note_rounded : Icons.task_alt_rounded,
            size: 21,
          ),
        ),
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          secondary,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (paperId != null)
              IconButton(
                tooltip: '重命名练习',
                icon: const Icon(Icons.drive_file_rename_outline, size: 21),
                onPressed: widget.rename == null
                    ? null
                    : () => widget.rename!(
                        paperId,
                        title,
                        created == null
                            ? null
                            : DateTime.fromMillisecondsSinceEpoch(
                                created * 1000,
                              ),
                      ),
              ),
            IconButton(
              tooltip: '删除练习记录',
              icon: const Icon(Icons.delete_outline, size: 21),
              onPressed: widget.delete == null
                  ? null
                  : () => widget.delete!(id, title),
            ),
          ],
        ),
        onTap: () => widget.open(id),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '练习记录',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            FilterChip(
              selected: localOnly,
              label: const Text('仅本机'),
              onSelected: (v) => setState(() => localOnly = v),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ids.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    widget.loading
                        ? '正在读取…'
                        : localOnly
                        ? '暂无本机练习'
                        : '暂无练习记录',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                )
              : Column(
                  children: [
                    for (final id in ids) ...[
                      if (id != ids.first) const Divider(height: 1, indent: 68),
                      entry(id),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

String studyMasteryLabel(String? status) => switch (status) {
  'unmastered' => '未掌握',
  'learning' => '学习中',
  'mastered' => '已掌握',
  _ => '--',
};

String studyTimestamp(int seconds) {
  if (seconds <= 0) return '未知';
  final at = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}';
}

String studyQuestionSummary(String? value) {
  final clean = (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return '（无题干）';
  return clean.length > 80 ? '${clean.substring(0, 80)}…' : clean;
}

/// 手动选题弹层：按当前学科、课程、章节、关键词加载题库，勾选后按勾选顺序出题。
Future<List<int>?> showManualQuestionPicker(
  BuildContext context, {
  required StudyRepository repo,
  required Classification classification,
  required String chapter,
  required List<int> selected,
}) {
  return showModalBottomSheet<List<int>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.92,
        child: ManualQuestionPicker(
          repo: repo,
          classification: classification,
          chapter: chapter,
          selected: selected,
        ),
      ),
    ),
  );
}

class ManualQuestionPicker extends StatefulWidget {
  const ManualQuestionPicker({
    super.key,
    required this.repo,
    required this.classification,
    required this.chapter,
    required this.selected,
  });

  final StudyRepository repo;
  final Classification classification;
  final String chapter;
  final List<int> selected;

  @override
  State<ManualQuestionPicker> createState() => _ManualQuestionPickerState();
}

class _ManualQuestionPickerState extends State<ManualQuestionPicker> {
  final keyword = TextEditingController();
  late final List<int> draft = [...widget.selected];
  List<StudyMap> questions = [];
  bool loading = true;
  String error = '';
  int generation = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    keyword.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = '';
    });
    final query = <String, dynamic>{'limit': 200};
    final subject = widget.classification.subjectId;
    final course = widget.classification.courseId;
    final chapter = widget.chapter.trim();
    if (subject.isNotEmpty) query['subject_id'] = subject;
    if (course.isNotEmpty) query['course_id'] = course;
    if (chapter.isNotEmpty) query['chapter'] = chapter;
    final term = keyword.text.trim();
    if (term.isNotEmpty) query['keyword'] = term;
    try {
      final items = studyList(await widget.repo.get('questions', query: query));
      if (!mounted || request != generation) return;
      setState(() {
        questions = items;
        loading = false;
      });
    } catch (e) {
      if (!mounted || request != generation) return;
      setState(() {
        loading = false;
        questions = [];
        error = describeError(e, fallback: '加载题目失败，请稍后重试');
      });
    }
  }

  void toggle(int id) => setState(() {
    if (draft.contains(id)) {
      draft.remove(id);
    } else {
      draft.add(id);
    }
  });

  void selectAll() => setState(() {
    final seen = draft.toSet();
    for (final q in questions) {
      final id = (q['id'] as num).toInt();
      if (seen.add(id)) draft.add(id);
    }
  });

  void confirm() {
    if (draft.length > 100) {
      setState(() => error = '一次最多选择 100 道题目');
      return;
    }
    Navigator.pop(context, [...draft]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: Text('手动勾选题目', style: theme.textTheme.titleLarge),
              ),
              IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '按当前学科、课程、章节筛选题目（最多显示 200 题，可按关键词搜索）。确认后按勾选顺序出题。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: keyword,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '搜索题干、来源或知识点',
                  ),
                  onSubmitted: (_) => load(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: loading ? null : load,
                child: const Text('搜索'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: questions.isEmpty ? null : selectAll,
                child: const Text('全选当前列表'),
              ),
              TextButton(
                onPressed: draft.isEmpty ? null : () => setState(draft.clear),
                child: const Text('清空'),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text('已选 ${draft.length} 题'),
              ),
            ],
          ),
        ),
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(error, style: TextStyle(color: colors.error)),
          ),
        const Divider(height: 1),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : questions.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '当前筛选下没有题目，请调整筛选或关键词。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: questions.length,
                  itemBuilder: (context, i) {
                    final q = questions[i];
                    final id = (q['id'] as num).toInt();
                    final meta = [
                      '录入时间：${studyTimestamp((q['created_at'] as num?)?.toInt() ?? 0)}',
                      '掌握程度：${studyMasteryLabel(q['mastery_status'] as String?)}',
                      if ((q['subject'] ?? '') != '') q['subject'],
                      if ((q['chapter'] ?? '') != '') q['chapter'],
                      studyTypeLabels[q['question_type']] ??
                          '${q['question_type'] ?? ''}',
                    ];
                    return CheckboxListTile(
                      key: ValueKey('manual-question-$id'),
                      value: draft.contains(id),
                      onChanged: (_) => toggle(id),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        studyQuestionSummary(q['question_core'] as String?),
                      ),
                      subtitle: Text(meta.join(' · ')),
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(child: Text('已选 ${draft.length} 题')),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: confirm, child: const Text('确定选择')),
            ],
          ),
        ),
      ],
    );
  }
}
