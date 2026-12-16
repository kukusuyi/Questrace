import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import '../../core/storage/app_settings_controller.dart';
import '../../shared/widgets/question_structure.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/widgets/subject_picker.dart';
import '../../shared/widgets/new_question_sheet.dart';
import '../../shared/widgets/latex_block.dart';
import '../../shared/models/classification.dart';
import 'study_repository.dart';
import 'study_solution_dialog.dart';
import 'study_load_state.dart';
import 'study_widgets.dart';
import 'study_overview.dart';
import 'practice_flow.dart';
import 'practice_widgets.dart';
import '../../app/tab_branch_container.dart';
import '../../core/network/api_exception.dart';

class StudyBankPage extends ConsumerStatefulWidget {
  const StudyBankPage({super.key});
  @override
  ConsumerState<StudyBankPage> createState() => _StudyBankPageState();
}

class _StudyBankPageState extends ConsumerState<StudyBankPage> {
  final _searchController = TextEditingController();
  int _loadVersion = 0;

  @override
  void dispose() {
    scroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _search(String value) {
    keyword = value.trim();
    offset = 0;
    selected.clear();
    load();
  }

  bool wasActive = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TabActivity.of(context);
    if (active && !wasActive) Future.microtask(load);
    wasActive = active;
  }

  List<StudyMap> list = [];
  Classification classification = const Classification();
  String chapter = '', keyword = '', type = '', error = '';
  bool loading = true, wrong = false;
  int offset = 0;
  bool hasNext = false;
  final scroll = ScrollController();
  int get pageSize => ref.read(appSettingsControllerProvider).bankPageSize;

  void turnPage(int delta) {
    offset += delta * pageSize;
    if (scroll.hasClients) scroll.jumpTo(0);
    load();
  }

  final selected = <int>{};
  Future<void> load() async {
    if (!mounted) return;
    final version = ++_loadVersion;
    setState(() {
      loading = true;
      error = '';
    });
    final repo = ref.read(studyRepositoryProvider);
    try {
      final items = studyList(
        await repo.get(
          'questions',
          query: {
            'subject_id': classification.subjectId,
            'course_id': classification.courseId,
            'chapter': chapter,
            'keyword': keyword,
            'question_type': type,
            'wrong_only': wrong,
            'offset': offset,
            'limit': pageSize + 1,
          },
        ),
      );
      if (!mounted || version != _loadVersion) return;
      if (items.isEmpty && offset > 0) {
        offset = 0;
        return load();
      }
      setState(() {
        list = items.take(pageSize).toList();
        hasNext = items.length > pageSize;
      });
      await repo.cache('bank', list);
    } catch (e) {
      if (!mounted || version != _loadVersion) return;
      final items = await repo.cached('bank');
      if (mounted && version == _loadVersion) {
        setState(() {
          error = '无法更新题库，展示本机最近缓存';
          offset = 0;
          hasNext = false;
          list = items == null ? [] : studyList(items).take(pageSize).toList();
        });
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => loading = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Set<int> get pageIds => list.map((q) => q['id'] as int).toSet();
  String get selectionScope {
    final here = selected.intersection(pageIds).length;
    return '本页 $here 题，其他页 ${selected.length - here} 题';
  }

  Future<void> deleteSelected() async {
    if (selected.isEmpty || loading) return;
    final ids = selected.toList();
    final scope = selectionScope;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('删除题目'),
        scrollable: true,
        content: Text(
          '确定删除 ${ids.length} 道题？（$scope）\n题目 ID：${ids.join('、')}\n删除后将从题库和练习中移除，无法撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final count = await ref
          .read(studyRepositoryProvider)
          .deleteQuestions(ids);
      if (!mounted) return;
      setState(selected.clear);
      await load();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已删除 $count 道题')));
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  bool composing = false;
  Future<void> compose() async {
    final title = await askPracticeTitle(context);
    if (title == null || !mounted) return;
    setState(() => composing = true);
    try {
      final repo = ref.read(studyRepositoryProvider);
      final id = await startPractice(repo, {
        'title': title,
        'mode': 'practice',
        'question_ids': selected.toList(),
      });
      if (mounted) context.push('/practice/$id');
    } catch (e) {
      if (mounted) setState(() => error = practiceError(e));
    } finally {
      if (mounted) setState(() => composing = false);
    }
  }

  Future<void> history(StudyMap q) async {
    try {
      final items = studyList(
        await ref
            .read(studyRepositoryProvider)
            .get('questions/${q['id']}/history'),
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('历次作答'),
          content: SizedBox(
            width: 600,
            child: items.isEmpty
                ? const Text('暂无已批改的作答')
                : ListView(
                    shrinkWrap: true,
                    children: items
                        .map(
                          (a) => ListTile(
                            title: Text(
                              '${studyVerdicts[a['verdict']]} · ${a['score']}/${a['max_score']}',
                            ),
                            subtitle: Text(a['feedback'] as String? ?? ''),
                            onTap: () {
                              Navigator.pop(c);
                              context.push('/practice/${a['attempt_id']}');
                            },
                          ),
                        )
                        .toList(),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appSettingsControllerProvider.select((s) => s.bankPageSize), (
      _,
      _,
    ) {
      offset = 0;
      load();
    });
    final ids = pageIds;
    final allSelected = ids.isNotEmpty && selected.containsAll(ids);
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的题库'),
        actions: [
          IconButton(
            tooltip: allSelected ? '取消全选本页' : '全选本页',
            onPressed: loading || list.isEmpty
                ? null
                : () => setState(() {
                    if (allSelected) {
                      selected.removeAll(ids);
                    } else {
                      selected.addAll(ids);
                    }
                  }),
            icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
          ),
          IconButton(
            tooltip: '标签管理',
            onPressed: () => context.push('/tags'),
            icon: const Icon(Icons.label_outline),
          ),
          IconButton(
            tooltip: '导入资料',
            onPressed: () => context.push('/bank/import'),
            icon: const Icon(Icons.file_upload_outlined),
          ),
          IconButton(
            tooltip: '新增题目',
            onPressed: () async {
              await showStudyQuestionEditor(context, ref);
              await load();
            },
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.all(16),
          children: [
            SubjectPicker(
              value: classification,
              chapter: chapter,
              filter: true,
              onChanged: (c, ch) {
                selected.clear();
                classification = c;
                chapter = ch;
                offset = 0;
                load();
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: '搜索题干、来源和知识点',
                prefixIcon: IconButton(
                  tooltip: '搜索',
                  icon: const Icon(Icons.search),
                  onPressed: () => _search(_searchController.text),
                ),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空搜索',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          _search('');
                        },
                      ),
              ),
              onChanged: (value) {
                setState(() {});
                if (value.trim().isEmpty && keyword.isNotEmpty) _search('');
              },
              onSubmitted: _search,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _BankFilterButton(
                    label: '只看错题',
                    selected: wrong,
                    onPressed: () {
                      selected.clear();
                      wrong = !wrong;
                      offset = 0;
                      load();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _BankFilterButton(
                    label: '历史错题',
                    selected: false,
                    onPressed: () => context.push('/questions'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: _bankButtonHeight,
                    child: FilledButton(
                      onPressed: selected.isEmpty || composing ? null : compose,
                      style: _bankFilledStyle(context),
                      child: Text(
                        '用已选 ${selected.length} 题组卷',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: _bankButtonHeight,
                    child: OutlinedButton.icon(
                      onPressed: loading || selected.isEmpty
                          ? null
                          : deleteSelected,
                      style: _bankOutlineStyle(
                        context,
                        foreground: Theme.of(context).colorScheme.error,
                        side: BorderSide(
                          color: Theme.of(
                            context,
                          ).colorScheme.error.withValues(alpha: 0.45),
                        ),
                      ),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text(
                        selected.isEmpty ? '删除' : '删除 ${selected.length} 题',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (selected.isNotEmpty)
              Row(
                children: [
                  Expanded(child: Text(selectionScope)),
                  TextButton(
                    onPressed: () => setState(selected.clear),
                    child: const Text('清空选择'),
                  ),
                ],
              ),
            if (error.isNotEmpty) Text(error),
            if (loading) const LinearProgressIndicator(),
            if (!loading && list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('暂无题目，导入一份资料开始学习吧。'),
              ),
            for (final q in list)
              Card(
                margin: const EdgeInsets.only(top: 16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () async {
                    await context.push('/questions/${q['id']}');
                    await load();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${q['subject']} · ${studyTypeLabels[q['question_type']]}',
                          ),
                          value: selected.contains(q['id']),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              selected.add(q['id'] as int);
                            } else {
                              selected.remove(q['id']);
                            }
                          }),
                        ),
                        LatexBlock(
                          q['question_core'] as String,
                          allowHorizontalScroll: false,
                          selectableText: false,
                        ),
                        QuestionParts(value: q),
                        Row(
                          children: [
                            TextButton(
                              onPressed: () => history(q),
                              child: const Text('历次作答'),
                            ),
                            TextButton(
                              onPressed: () async {
                                await showStudyQuestionEditor(
                                  context,
                                  ref,
                                  question: q,
                                );
                                await load();
                              },
                              child: const Text('编辑'),
                            ),
                            if (q['answer_confirmed'] != true)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Text(
                                  '答案待确认',
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (offset > 0 || hasNext)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: !loading && offset > 0
                        ? () => turnPage(-1)
                        : null,
                    child: const Text('上一页'),
                  ),
                  Text('第 ${offset ~/ pageSize + 1} 页'),
                  TextButton(
                    onPressed: !loading && hasNext ? () => turnPage(1) : null,
                    child: const Text('下一页'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

Future<StudyMap?> showStudyQuestionEditor(
  BuildContext context,
  WidgetRef ref, {
  StudyMap? question,
  bool saveToBank = true,
}) async {
  final q = question == null
      ? <String, dynamic>{
          'id': 0,
          'revision': 0,
          'subject_id': '',
          'subject': '',
          'course_id': '',
          'chapter': '',
          'question_core': '',
          'standard_solution': '',
          'question_type': 'solution',
          'options': <String>[],
          'reference_answer': '',
          'answer_source': 'manual',
          'answer_confirmed': false,
          'max_score': 10,
          'difficulty_level': 3,
          'collection_name': '',
          'source_name': '',
          'source_regions': <StudyMap>[],
          'knowledge_points': <String>[],
          'source_image_url': '',
          'mastery_status': 'unmastered',
          'legacy_wrong': false,
        }
      : cloneStudy(question);
  var classification = Classification(
    subjectId: q['subject_id'] as String? ?? '',
    subjectName: q['subject'] as String? ?? '',
    courseId: q['course_id'] as String? ?? '',
  );
  var chapter = q['chapter'] as String? ?? '', error = '';
  bool busy = false;
  final controllers = <String, TextEditingController>{
    for (final key in [
      'question_core',
      'reference_answer',
      'standard_solution',
      'collection_name',
      'source_name',
    ])
      key: TextEditingController(text: q[key] as String? ?? ''),
  };
  final knowledge = TextEditingController(
        text: (q['knowledge_points'] as List? ?? []).join('，'),
      ),
      score = TextEditingController(text: '${q['max_score']}');
  final repo = ref.read(studyRepositoryProvider);

  final reference = controllers['reference_answer']!;
  final solution = controllers['standard_solution']!;
  final core = controllers['question_core']!;
  Future<void> solve(BuildContext c, StateSetter update) async {
    final input = {
      'question_core': core.text.trim(),
      'question_type': q['question_type'],
      'options': q['options'] ?? [],
      if (questionFigures(q).isNotEmpty) 'figures': questionFigures(q),
      'reference_answer': reference.text.trim(),
      'subject': classification.subjectName,
    };
    final proposal = await showDialog<StudySolution>(
      context: c,
      barrierDismissible: false,
      builder: (_) => StudySolutionDialog(repo: repo, input: input),
    );
    if (proposal == null || !c.mounted) return;
    update(() {
      if (reference.text.trim().isEmpty) {
        reference.text = proposal.answer;
        q['answer_source'] = 'ai';
      }
      solution.text = proposal.solution;
      q['answer_confirmed'] = true;
    });
  }

  final route = DialogRoute<StudyMap>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (c, update) => AlertDialog(
        title: const Text('题目编辑'),
        content: SizedBox(
          width: 750,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SubjectPicker(
                  value: classification,
                  chapter: chapter,
                  onChanged: (v, ch) => update(() {
                    classification = v;
                    chapter = ch;
                  }),
                ),
                const SizedBox(height: 16),
                AppDropdown<String>(
                  value: q['question_type'] as String,
                  decoration: const InputDecoration(labelText: '题型'),
                  items: studyTypeLabels.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => update(() {
                    q['question_type'] = v;
                    q['answer_confirmed'] = false;
                  }),
                ),
                for (final entry in {
                  'question_core': '题干',
                  'collection_name': '题集',
                  'reference_answer': '参考答案（选择题填 A 或 A,C）',
                  'standard_solution': '解析',
                  'source_name': '来源',
                }.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      controller: controllers[entry.key],
                      minLines: entry.key == 'question_core' ? 3 : 1,
                      maxLines: entry.key == 'question_core' ? 8 : 4,
                      decoration: InputDecoration(labelText: entry.value),
                      onChanged:
                          [
                            'question_core',
                            'reference_answer',
                            'standard_solution',
                          ].contains(entry.key)
                          ? (_) => update(() => q['answer_confirmed'] = false)
                          : null,
                    ),
                  ),
                  if (entry.key == 'question_core')
                    QuestionParts(
                      value: q,
                      onChanged: (next) => update(() {
                        q.addAll(next);
                        q['answer_confirmed'] = false;
                      }),
                    ),
                  if (entry.key == 'standard_solution' &&
                      solution.text.trim().isEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        icon: const Icon(Icons.auto_awesome_outlined),
                        onPressed: busy || core.text.trim().isEmpty
                            ? null
                            : () => solve(c, update),
                        label: const Text('AI 解题'),
                      ),
                    ),
                ],
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('已核对参考答案，可用于评分'),
                  value: q['answer_confirmed'] == true,
                  onChanged: (v) =>
                      update(() => q['answer_confirmed'] = v == true),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: score,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '分值'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: knowledge,
                  decoration: const InputDecoration(labelText: '知识点，用逗号分隔'),
                ),
                for (final region in studyList(q['source_regions']))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('第 ${region['page']} 页区域（0–1）'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: ['x', 'y', 'width', 'height']
                              .map(
                                (key) => SizedBox(
                                  width: 110,
                                  child: TextFormField(
                                    initialValue: '${region[key]}',
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(labelText: key),
                                    onChanged: (v) {
                                      final list = q['source_regions'] as List;
                                      final original = list.firstWhere(
                                        (r) =>
                                            r['file_id'] == region['file_id'] &&
                                            r['page'] == region['page'],
                                      );
                                      original[key] = double.tryParse(v) ?? -1;
                                    },
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                if (error.isNotEmpty)
                  Text(
                    error,
                    style: TextStyle(color: Theme.of(c).colorScheme.error),
                  ),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    update(() => busy = true);
                    try {
                      q.addAll({
                        for (final e in controllers.entries)
                          e.key: e.value.text,
                      });
                      q.addAll({
                        'subject_id': classification.subjectId,
                        'subject': classification.subjectName,
                        'course_id': classification.courseId,
                        'chapter': chapter,
                        'options': q['options'] ?? [],
                        'knowledge_points': knowledge.text
                            .split(RegExp('[,，]'))
                            .where((s) => s.trim().isNotEmpty)
                            .toList(),
                        'max_score': double.tryParse(score.text) ?? -1,
                      });
                      final saved = saveToBank
                          ? studyMap(
                              q['id'] == 0
                                  ? await repo.post('questions', q)
                                  : await repo.put('questions/${q['id']}', q),
                            )
                          : q;
                      if (c.mounted) Navigator.pop(c, saved);
                    } catch (e) {
                      if (c.mounted) {
                        update(() {
                          error = '$e';
                          busy = false;
                        });
                      }
                    }
                  },
            child: Text(saveToBank ? '保存题目' : '确认修改'),
          ),
        ],
      ),
    ),
  );
  final result = await Navigator.of(context, rootNavigator: true).push(route);
  // Text fields still listen to their controllers during the exit animation.
  await route.completed;
  for (final c in controllers.values) {
    c.dispose();
  }

  knowledge.dispose();
  score.dispose();
  return result;
}

class StudyPracticePage extends ConsumerStatefulWidget {
  const StudyPracticePage({
    super.key,
    this.strategy = 'sequential',
    this.subjectId = '',
    this.chapter = '',
  });
  final String strategy, subjectId, chapter;
  @override
  ConsumerState<StudyPracticePage> createState() => _StudyPracticePageState();
}

class _StudyPracticePageState extends ConsumerState<StudyPracticePage> {
  bool wasActive = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TabActivity.of(context);
    if (active && !wasActive) Future.microtask(load);
    wasActive = active;
  }

  List<StudyMap> sessions = [], offline = [], jobs = [];
  final titleController = TextEditingController();
  @override
  void dispose() {
    titleController.dispose();
    super.dispose();
  }

  StudyLoadIssue? issue;
  String actionError = '', localError = '';
  String strategy = 'sequential', mode = 'practice', chapter = '';
  List<int> manualSelected = [];
  int count = 10, duration = 0, generation = 0;
  bool customCount = false, timed = false, countChosen = false;
  Classification classification = const Classification();
  bool busy = false, loading = true;
  @override
  void initState() {
    super.initState();
    classification = Classification(subjectId: widget.subjectId);
    strategy = practiceStrategy(widget.strategy, classification);
    if (isMathSubject(classification)) count = 5;
    chapter = widget.chapter;
    Future.microtask(load);
  }

  @override
  void didUpdateWidget(covariant StudyPracticePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.strategy != widget.strategy ||
        oldWidget.subjectId != widget.subjectId ||
        oldWidget.chapter != widget.chapter) {
      classification = Classification(subjectId: widget.subjectId);
      strategy = practiceStrategy(widget.strategy, classification);
      if (!countChosen) count = isMathSubject(classification) ? 5 : 10;
      chapter = widget.chapter;
    }
  }

  Future<void> load() async {
    if (!mounted) return;
    final request = ++generation, repo = ref.read(studyRepositoryProvider);
    setState(() => loading = true);
    final values = await Future.wait([
      for (final path in ['attempts', 'jobs'])
        StudyFetch.capture(() async {
          final data = await repo.get(path);
          if (path == 'attempts' && data is! List) {
            throw const FormatException();
          }
          return studyList(data);
        }),
      StudyFetch.capture(repo.cachedAttempts),
    ]);
    if (!mounted || request != generation) return;
    if (values[0].succeeded && values[2].succeeded) {
      values[2] = await StudyFetch.capture(
        () => repo.reconcileAttempts(
          values[0].value as List<StudyMap>,
          values[2].value as List<StudyMap>,
        ),
      );
      if (!mounted || request != generation) return;
    }
    setState(() {
      if (values[0].succeeded) sessions = values[0].value as List<StudyMap>;
      if (values[1].succeeded) {
        jobs = (values[1].value as List<StudyMap>)
            .where((j) => j['status'] == 'failed')
            .toList();
      }
      if (values[2].succeeded) offline = values[2].value as List<StudyMap>;
      final remoteIssues = values.take(2).where((r) => r.issue != null);
      issue = remoteIssues.isEmpty ? null : remoteIssues.first.issue;
      localError = values[2].succeeded ? '' : '本机记录读取失败';
      loading = false;
    });
  }

  Future<void> rename(int paperId, String current, DateTime? created) async {
    final title = await askPracticeTitle(
      context,
      current: current,
      created: created,
    );
    if (!mounted || title == null || current == title) return;
    setState(() => busy = true);
    try {
      await ref.read(studyRepositoryProvider).renamePaper(paperId, title);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await load();
      }
    }
  }

  Future<void> begin() async {
    if (strategy == 'manual' && manualSelected.isEmpty) {
      const message = '请先手动勾选要练习的题目';
      setState(() => actionError = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(message)));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      actionError = '';
    });
    try {
      final repo = ref.read(studyRepositoryProvider);
      final id = await startPractice(repo, {
        'title': titleController.text,
        'subject_id': classification.subjectId,
        'course_id': classification.courseId,
        'chapter': chapter.trim(),
        'count': strategy == 'manual' ? manualSelected.length : count,
        'duration_minutes': timed ? duration : 0,
        'mode': mode,
        'strategy': strategy,
        if (strategy == 'manual') 'question_ids': [...manualSelected],
      });
      if (!mounted) return;
      titleController.clear();
      await context.push('/practice/$id');
      if (mounted) await load();
    } catch (e) {
      if (mounted) setState(() => actionError = practiceError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openAttempt(int id) async {
    await context.push('/practice/$id');
    if (mounted) await load();
  }

  Future<void> pickManual() async {
    FocusScope.of(context).unfocus();
    final selected = await showManualQuestionPicker(
      context,
      repo: ref.read(studyRepositoryProvider),
      classification: classification,
      chapter: chapter,
      selected: manualSelected,
    );
    if (!mounted || selected == null) return;
    setState(() {
      manualSelected = selected;
      actionError = '';
    });
  }

  Future<void> remove(int id, String title) async {
    if (busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('删除练习记录'),
        content: Text('删除“$title”后，该次作答和批改记录将被删除且无法恢复，相关题目的掌握度与复习计划会重新计算。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    try {
      await ref.read(studyRepositoryProvider).deleteAttempt(id);
      if (!mounted) return;
      setState(() {
        sessions.removeWhere((s) => s['id'] == id);
        offline.removeWhere((a) => a['id'] == id);
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('练习记录已删除')));
      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> retry(StudyMap job) async {
    setState(() => busy = true);
    try {
      await ref.read(studyRepositoryProvider).post('jobs/${job['id']}/retry');
      await load();
    } catch (e) {
      if (mounted) setState(() => actionError = describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('练习'),
      actions: [
        IconButton(
          tooltip: '历史自评复习',
          onPressed: () => context.push('/reviews'),
          icon: const Icon(Icons.history),
        ),
        TextButton.icon(
          onPressed: () => context.go('/bank'),
          icon: const Icon(Icons.playlist_add_check_rounded),
          label: const Text('自选组卷'),
        ),
        const SizedBox(width: 6),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: load,
      child: ListView(
        key: const PageStorageKey('study-practice-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (loading || busy)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: LinearProgressIndicator(),
            ),
          if (issue != null) StudyNotice(issue: issue!, onRetry: load),
          if (actionError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  actionError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PracticeModePicker(
                    mode: mode,
                    onChanged: (v) => setState(() => mode = v),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: titleController,
                    maxLength: 72,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: '试卷名称（可选）',
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      hintText: practiceTitle(null),
                      counterText: '',
                      prefixIcon: const Icon(Icons.drive_file_rename_outline),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SubjectPicker(
                    value: classification,
                    chapter: chapter,
                    filter: true,
                    onChanged: (c, ch) => setState(() {
                      if (c.subjectId != classification.subjectId ||
                          c.courseId != classification.courseId ||
                          ch != chapter) {
                        manualSelected = [];
                      }
                      if (c.subjectId != classification.subjectId) {
                        if (!countChosen) count = isMathSubject(c) ? 5 : 10;
                        if (isMathSubject(c)) {
                          strategy = practiceStrategy(strategy, c);
                        } else if (strategy == 'targeted') {
                          strategy = 'sequential';
                        }
                      }
                      classification = c;
                      chapter = ch;
                    }),
                  ),
                  const SizedBox(height: 16),
                  AppDropdown<String>(
                    key: ValueKey('practice-strategy-$strategy'),
                    value: strategy,
                    decoration: const InputDecoration(labelText: '选题方式'),
                    items: [
                      for (final e in practiceStrategies.entries)
                        if (!(e.key == 'due' && isMathSubject(classification)))
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => strategy = v!),
                  ),
                  if (strategy == 'manual') ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonalIcon(
                        onPressed: busy ? null : pickManual,
                        icon: const Icon(Icons.playlist_add_check_rounded),
                        label: Text('选择题目（已选 ${manualSelected.length} 题）'),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '按当前学科、课程、章节筛选题目，已选题目按勾选顺序组卷。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Divider(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final n in [3, 5, 10, 0])
                        ChoiceChip(
                          label: Text(n == 0 ? '自定义' : '$n 题'),
                          showCheckmark: false,
                          selected: n == 0
                              ? customCount
                              : !customCount && n == count,
                          selectedColor: Theme.of(
                            context,
                          ).colorScheme.primaryContainer,
                          onSelected: (_) => setState(() {
                            if (n != 0) count = n;
                            customCount = n == 0;
                            countChosen = true;
                          }),
                        ),
                    ],
                  ),
                  if (customCount) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: '$count',
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '题数',
                        errorText: count < 1 || count > 100
                            ? '请输入 1–100 的整数'
                            : null,
                      ),
                      onChanged: (v) =>
                          setState(() => count = int.tryParse(v) ?? 0),
                    ),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('限时'),
                    secondary: const Icon(Icons.timer_outlined),
                    value: timed,
                    onChanged: (v) => setState(() {
                      timed = v;
                      if (timed && duration <= 0) duration = 30;
                    }),
                  ),
                  if (timed) ...[
                    TextFormField(
                      initialValue: '$duration',
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '时长（分钟）',
                        errorText: duration < 1 || duration > 1440
                            ? '请输入 1–1440 的整数'
                            : null,
                      ),
                      onChanged: (v) =>
                          setState(() => duration = int.tryParse(v) ?? 0),
                    ),
                    const SizedBox(height: 16),
                  ],
                  const SizedBox(height: 4),
                  FilledButton.icon(
                    onPressed:
                        busy ||
                            loading ||
                            count < 1 ||
                            count > 100 ||
                            (timed && (duration < 1 || duration > 1440)) ||
                            issue?.kind == StudyIssueKind.unsupported
                        ? null
                        : begin,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(mode == 'exam' ? '开始考试' : '开始练习'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (localError.isNotEmpty) Text(localError),
          PracticeRecords(
            key: const ValueKey('practice-records'),
            sessions: sessions,
            local: offline,
            loading: loading,
            open: openAttempt,
            rename: busy ? null : rename,
            delete: busy ? null : remove,
          ),
          if (jobs.isNotEmpty) ...[
            const SizedBox(height: 20),
            StudySection(
              title: '待处理任务',
              icon: Icons.info_outline,
              count: jobs.length,
              child: Column(
                children: [
                  for (final j in jobs)
                    StudyEntry(
                      title:
                          '${j['kind'] == 'grade' ? '批改' : '导入'}任务 ${j['id']}',
                      subtitle: j['error'] as String? ?? '处理未完成',
                      icon: Icons.error_outline,
                      action: TextButton(
                        onPressed: busy ? null : () => retry(j),
                        child: const Text('重试'),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
        ],
      ),
    ),
  );
}

class StudyReportPage extends ConsumerStatefulWidget {
  const StudyReportPage({super.key, this.home = false});
  final bool home;
  @override
  ConsumerState<StudyReportPage> createState() => _StudyReportPageState();
}

class _StudyReportPageState extends ConsumerState<StudyReportPage> {
  bool wasActive = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TabActivity.of(context);
    if (active && !wasActive) Future.microtask(load);
    wasActive = active;
  }

  StudyMap? report;
  List<StudyMap> attempts = [];
  StudyLoadIssue? issue;
  bool loading = true, cached = false;
  bool? hasQuestions;
  int? questionCount;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Future<void> load() async {
    if (!mounted) return;
    final request = ++generation, repo = ref.read(studyRepositoryProvider);
    setState(() => loading = true);
    final values = await Future.wait([
      StudyFetch.capture(
        () async => normalizeStudyReport(await repo.get('report')),
      ),
      StudyFetch.capture(() async => studyList(await repo.get('attempts'))),
      StudyFetch.capture(
        () async => studyList(await repo.get('questions', query: {'limit': 1})),
      ),
    ]);
    if (!mounted || request != generation) return;
    if (values[0].succeeded) report = values[0].value as StudyMap;
    if (values[1].succeeded) attempts = values[1].value as List<StudyMap>;
    if (values[2].succeeded) {
      hasQuestions = (values[2].value as List<StudyMap>).isNotEmpty;
    }
    if (values[0].succeeded && report!['question_count'] is int) {
      questionCount = report!['question_count'] as int;
      hasQuestions = questionCount! > 0;
    }
    if (hasQuestions == false) questionCount = 0;
    final failures = values.where((v) => v.issue != null);
    issue = failures.isEmpty ? null : failures.first.issue;
    cached = !values[0].succeeded && report != null;
    if (!values[0].succeeded) {
      try {
        final old = await repo.cached('overview');
        if (old is Map) {
          report = normalizeStudyReport(old['report']);
          if (!values[1].succeeded) attempts = studyList(old['attempts']);
          if (!values[2].succeeded) {
            hasQuestions = old['has_questions'] as bool?;
            questionCount = old['question_count'] as int?;
          }
          cached = true;
        } else {
          final oldReport = await repo.cached('report');
          if (oldReport is Map) {
            report = normalizeStudyReport(oldReport);
            cached = true;
          }
        }
      } catch (_) {
        /* A local cache failure is not a server connection failure. */
      }
    }
    if (!mounted || request != generation) return;
    setState(() => loading = false);
    // Render successful responses even if local storage is unavailable.
    if (values[0].succeeded) {
      try {
        await repo.cache('report', report);
        await repo.cache('overview', {
          'report': report,
          'attempts': attempts,
          'has_questions': hasQuestions,
          'question_count': questionCount,
        });
      } catch (_) {}
    }
  }

  Future<void> addQuestion() async {
    await showStudyQuestionEditor(context, ref);
    if (mounted) await load();
  }

  Widget homeActions() => LayoutBuilder(
    builder: (context, box) {
      final buttons = [
        FilledButton.icon(
          onPressed: () => context.go('/practice'),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('开始刷题'),
        ),
        OutlinedButton.icon(
          onPressed: () => context.push('/bank/import'),
          icon: const Icon(Icons.file_upload_outlined),
          label: const Text('导入资料'),
        ),
      ];
      if (box.maxWidth < MediaQuery.textScalerOf(context).scale(300)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: buttons,
        );
      }
      return Row(
        spacing: 12,
        children: [for (final button in buttons) Expanded(child: button)],
      );
    },
  );

  Future<void> resume(int id) async {
    await context.push('/practice/$id');
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    final weak = studyList(
      r?['chapters'],
    ).where((s) => (s['error_rate'] as num) > 0).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.home ? '学习首页' : '学习报告'),
        actions: [
          if (widget.home)
            IconButton(
              tooltip: '新增错题',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => showNewQuestionSheet(context, ref),
            ),
          IconButton(
            tooltip: '刷新',
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          key: PageStorageKey(
            widget.home ? 'study-home-list' : 'study-report-list',
          ),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (loading)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: LinearProgressIndicator(),
              ),
            if (issue != null)
              StudyNotice(issue: issue!, onRetry: load, cached: cached),
            if (!loading && hasQuestions == false)
              StudySection(
                key: const ValueKey('empty-question-bank'),
                title: '题库还是空的',
                icon: Icons.menu_book_outlined,
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () => context.push('/bank/import'),
                      child: const Text('导入题目'),
                    ),
                    OutlinedButton(
                      onPressed: addQuestion,
                      child: const Text('手动录题'),
                    ),
                  ],
                ),
              ),
            if (r != null &&
                (hasQuestions != false ||
                    !widget.home ||
                    r['attempts'] > 0 ||
                    r['pending'] > 0)) ...[
              if (hasQuestions == false) const SizedBox(height: 16),
              StudyOverview(
                report: r,
                bankSize:
                    questionCount?.toString() ??
                    (hasQuestions == true ? '已有题目' : '—'),
                home: widget.home,
              ),
            ],
            if (widget.home && hasQuestions == true) ...[
              const SizedBox(height: 16),
              homeActions(),
              const SizedBox(height: 20),
              if (attempts.isEmpty && !loading && issue == null)
                Center(
                  child: Text(
                    '还没有练习记录',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              else if (attempts.isNotEmpty)
                StudySection(
                  title: '最近练习',
                  icon: Icons.history,
                  child: Column(
                    children: [
                      for (final a in attempts.take(3))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            a['title'] as String,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            a['status'] == 'draft' ? '继续作答' : '查看批改',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => resume(a['id'] as int),
                        ),
                    ],
                  ),
                ),
            ],
            if (!widget.home &&
                !loading &&
                r != null &&
                r['attempts'] == 0 &&
                r['pending'] == 0) ...[
              const SizedBox(height: 20),
              const StudySection(
                title: '学习分析',
                icon: Icons.insights_outlined,
                child: StudyEmptyState(
                  title: '还没有学习分析',
                  description: '完成练习并批改后，这里会显示知识点表现、重复错因和学习趋势。',
                ),
              ),
            ],
            if (r != null &&
                (r['attempts'] > 0 || r['pending'] > 0) &&
                (!widget.home || weak.isNotEmpty)) ...[
              const SizedBox(height: 20),
              StudySection(
                title: widget.home ? '薄弱章节专项练习' : '薄弱章节',
                icon: Icons.track_changes_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (weak.isEmpty)
                      const StudyEmptyState(
                        title: '暂无明显薄弱章节',
                        description: '继续练习后，可以在这里查看变化。',
                      ),
                    for (final s in widget.home ? weak.take(2) : weak)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s['name'] as String),
                        subtitle: Text(
                          "${s['attempts']} 次作答 · 错误 ${s['incorrect']} · 部分正确 ${s['partial']}",
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.go(
                          Uri(
                            path: '/practice',
                            queryParameters: {
                              'strategy': 'weak',
                              'subject_id': s['subject_id'] as String,
                              'chapter': s['chapter'] as String,
                            },
                          ).toString(),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (!widget.home &&
                r != null &&
                (r['attempts'] > 0 || r['pending'] > 0)) ...[
              const SizedBox(height: 20),
              StudySection(
                title: '重复错因',
                icon: Icons.fact_check_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (studyMap(r['reasons']).isEmpty)
                      const StudyEmptyState(
                        title: '暂无已确认错因',
                        description: '错因会随着批改记录逐渐汇总。',
                      ),
                    for (final e in studyMap(r['reasons']).entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(e.key),
                        trailing: Text('${e.value} 次'),
                      ),
                  ],
                ),
              ),
              for (final group in const {
                'subjects': '学科表现',
                'knowledge': '知识点表现',
                'trend': '每日变化',
              }.entries) ...[
                const SizedBox(height: 20),
                StudySection(
                  title: group.value,
                  icon: Icons.bar_chart_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (studyList(r[group.key]).isEmpty) const Text('暂无记录'),
                      for (final s in studyList(r[group.key]))
                        StudyEntry(
                          title: s['name'] as String,
                          subtitle:
                              '${s['attempts']} 次 · 正确 ${s['correct']} · 部分正确 ${s['partial']} · 错误 ${s['incorrect']}',
                          icon: Icons.bar_chart_outlined,
                        ),
                    ],
                  ),
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('待复核结果不计入正式错误率；历史自评独立保留。错因可在作答详情中修正。'),
              ),
            ],
            if (!loading && r == null && hasQuestions == null && issue == null)
              const StudyEmptyState(
                title: '暂无学习数据',
                description: '导入题目后开始第一次练习。',
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

const double _bankButtonHeight = 48;
const double _bankButtonRadius = 8;

ButtonStyle _bankFilledStyle(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    minimumSize: const Size(0, _bankButtonHeight),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(_bankButtonRadius),
    ),
    backgroundColor: scheme.primary,
    foregroundColor: scheme.onPrimary,
  );
}

ButtonStyle _bankOutlineStyle(
  BuildContext context, {
  required Color foreground,
  required BorderSide side,
}) {
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, _bankButtonHeight),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(_bankButtonRadius),
    ),
    foregroundColor: foreground,
    side: side,
  );
}

class _BankFilterButton extends StatelessWidget {
  const _BankFilterButton({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: _bankButtonHeight,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, _bankButtonHeight),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_bankButtonRadius),
          ),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
          ),
          foregroundColor: selected ? scheme.primary : scheme.onSurfaceVariant,
          backgroundColor: selected
              ? scheme.primary.withValues(alpha: 0.08)
              : null,
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}
