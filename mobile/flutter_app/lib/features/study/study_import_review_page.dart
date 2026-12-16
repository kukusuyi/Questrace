import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import '../../shared/widgets/latex_block.dart';
import '../../shared/widgets/question_structure.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/models/classification.dart';
import 'study_repository.dart';
import 'study_pages.dart';
import 'study_attempt_page.dart';

class StudyImportReviewPage extends ConsumerStatefulWidget {
  const StudyImportReviewPage({
    super.key,
    required this.jobs,
    required this.initial,
    required this.classification,
    required this.chapter,
    required this.collection,
  });
  final List<StudyMap> jobs;
  final StudyMap initial;
  final Classification classification;
  final String chapter, collection;
  @override
  ConsumerState<StudyImportReviewPage> createState() =>
      _StudyImportReviewPageState();
}

class _StudyImportReviewPageState extends ConsumerState<StudyImportReviewPage> {
  final warnings = <StudyMap, String>{};
  final drafts = <StudyMap>[],
      selected = <int>{},
      saved = <int>{},
      loaded = <int>{};
  List<StudyMap> bank = [];
  String error = '', sourceURL = '', answerText = '';
  int? answerJob;
  bool busy = false;
  StudyRepository get repo => ref.read(studyRepositoryProvider);
  @override
  void initState() {
    super.initState();
    addJob(widget.initial);
    Future.microtask(() async {
      try {
        bank = studyList(await repo.get('questions', query: {'limit': 1000}));
        final result = studyMap(widget.initial['result']);
        final file = studyMap(await repo.get('files/${result['file_id']}'));
        if (mounted) setState(() => sourceURL = file['url'] as String);
      } catch (e) {
        if (mounted) setState(() => error = '$e');
      }
    });
  }

  void addJob(StudyMap job) {
    if (loaded.contains(job['id'])) return;
    loaded.add(job['id'] as int);
    final result = studyMap(job['result']);
    if (result['role'] == 'answer') {
      answerText = result['answer_text'] as String? ?? '';
      return;
    }
    for (final raw in studyList(result['questions'])) {
      drafts.add(<String, dynamic>{
        'id': 0,
        'revision': 0,
        'subject_id': widget.classification.subjectId,
        'subject': widget.classification.subjectName,
        'course_id': widget.classification.courseId,
        'chapter': widget.chapter,
        'question_core': raw['question_core'] ?? '',
        'standard_solution': raw['standard_solution'] ?? '',
        'question_type': raw['question_type'] ?? 'solution',
        'options': raw['options'] ?? [],
        'reference_answer': raw['reference_answer'] ?? '',
        'answer_source': 'imported',
        'answer_confirmed': false,
        'max_score': 10,
        'difficulty_level': 3,
        'collection_name': widget.collection,
        'source_name':
            '资料 ${job['resource_id']} 第 ${result['page']} 页 · ${raw['number'] ?? ''}',
        'source_regions': [
          {
            'document_id': job['resource_id'],
            'page': result['page'],
            'file_id': result['file_id'],
            'figures': raw['figures'] ?? [],
            'x': raw['x'] ?? 0,
            'y': raw['y'] ?? 0,
            'width': raw['width'] ?? 1,
            'height': raw['height'] ?? 1,
          },
        ],
        'knowledge_points': <String>[],
        'source_image_id': result['file_id'],
        'source_image_url': '',
        'mastery_status': 'unmastered',
        'legacy_wrong': false,
      });
      warnings[drafts.last] = (raw['uncertain_parts'] as List? ?? []).join('；');
    }
  }

  void merge() {
    final indices = selected.toList()..sort();
    if (indices.length < 2) return;
    final q = drafts[indices.first];
    for (final i in indices.skip(1)) {
      q['question_core'] =
          '${q['question_core']}\n\n${drafts[i]['question_core']}';
      final offset = (q['options'] as List).length;
      final part = drafts[i];
      if ((part['options'] as List).isNotEmpty) {
        if (offset == 0) q['question_type'] = part['question_type'];
        for (final region in part['source_regions'] as List) {
          for (final f in (region['figures'] as List? ?? [])) {
            final label = f['option'] as String? ?? '';
            if (label.isNotEmpty) {
              f['option'] = String.fromCharCode(label.codeUnitAt(0) + offset);
            }
          }
        }
        (q['options'] as List).addAll(part['options'] as List);
      }
      q['answer_confirmed'] = false;
      (q['source_regions'] as List).addAll(drafts[i]['source_regions'] as List);
    }
    for (final i in indices.skip(1).toList().reversed) {
      drafts.removeAt(i);
    }
    selected.clear();
    saved.clear();
    setState(() {});
  }

  void split(int i) {
    final q = drafts[i],
        parts = (q['question_core'] as String)
            .split(RegExp(r'\n\s*\n'))
            .where((s) => s.trim().isNotEmpty)
            .toList();
    if (parts.length < 2) {
      setState(() => error = '请编辑题干，先用空行分隔各道题。');
      return;
    }
    drafts.removeAt(i);
    drafts.insertAll(
      i,
      parts.map((core) => cloneStudy(q)..['question_core'] = core),
    );
    selected.clear();
    saved.clear();
    setState(() {});
  }

  StudyMap? duplicate(StudyMap q) {
    final text = (q['question_core'] as String).replaceAll(RegExp(r'\s'), '');
    for (final b in bank) {
      if ((b['question_core'] as String).replaceAll(RegExp(r'\s'), '') ==
              text &&
          listEquals(b['options'] as List?, q['options'] as List?) &&
          questionFigures(q).isEmpty &&
          questionFigures(b).isEmpty) {
        return b;
      }
    }
    return null;
  }

  bool isSaved(int i) =>
      saved.contains(i) || (drafts[i]['id'] as int? ?? 0) > 0;
  Future<void> save(int i) async {
    setState(() => busy = true);
    try {
      final existing = duplicate(drafts[i]);
      var reuse = false;
      if (existing != null) {
        if (!mounted) return;
        reuse =
            await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('发现相同题干'),
                content: Text('题库已有题目 #${existing['id']}，是否复用？'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('仍然新建'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('复用已有题'),
                  ),
                ],
              ),
            ) ??
            false;
      }
      if (!reuse) {
        final q = studyMap(await repo.post('questions', drafts[i]));
        bank.add(q);
        drafts[i] = q;
      }
      if (mounted) {
        setState(() {
          saved.add(i);
          selected.remove(i);
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final answerJobs = widget.jobs
        .where(
          (j) =>
              j['status'] == 'done' &&
              studyMap(j['result'])['role'] == 'answer',
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('核对拆题与答案')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (error.isNotEmpty)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (busy) const LinearProgressIndicator(),
          if (sourceURL.isNotEmpty)
            StudySourceImage(repo: repo, url: sourceURL),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: selected.length < 2 ? null : merge,
                child: const Text('合并所选跨页题'),
              ),
              PopupMenuButton<int>(
                tooltip: '加入另一页的识别结果',
                onSelected: (id) => setState(
                  () => addJob(widget.jobs.firstWhere((j) => j['id'] == id)),
                ),
                itemBuilder: (c) => widget.jobs
                    .where(
                      (j) => j['status'] == 'done' && !loaded.contains(j['id']),
                    )
                    .map(
                      (j) => PopupMenuItem(
                        value: j['id'] as int,
                        child: Text(
                          '资料 ${j['resource_id']} 第 ${j['question_id']} 页',
                        ),
                      ),
                    )
                    .toList(),
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('加入另一页'),
                ),
              ),
            ],
          ),
          if (answerJobs.isNotEmpty)
            AppDropdown<int>(
              value: answerJob,
              decoration: const InputDecoration(labelText: '关联答案页'),
              items: answerJobs
                  .map(
                    (j) => DropdownMenuItem(
                      value: j['id'] as int,
                      child: Text(
                        '资料 ${j['resource_id']} 第 ${j['question_id']} 页',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                answerJob = v;
                answerText =
                    studyMap(
                          answerJobs.firstWhere((j) => j['id'] == v)['result'],
                        )['answer_text']
                        as String? ??
                    '';
              }),
            ),
          if (answerText.isNotEmpty)
            ExpansionTile(
              initiallyExpanded: true,
              title: const Text('答案页文字，可复制到对应题目的参考答案'),
              children: [SelectableText(answerText)],
            ),
          for (var i = 0; i < drafts.length; i++)
            Card(
              margin: const EdgeInsets.only(top: 16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CheckboxListTile(
                      value: selected.contains(i),
                      title: Text(
                        '第 ${i + 1} 题${isSaved(i) ? ' · 已保存／复用' : ''}',
                      ),
                      onChanged: isSaved(i)
                          ? null
                          : (v) => setState(() {
                              if (v == true) {
                                selected.add(i);
                              } else {
                                selected.remove(i);
                              }
                            }),
                    ),
                    LatexBlock(
                      drafts[i]['question_core'] as String,
                      allowHorizontalScroll: false,
                    ),
                    QuestionParts(value: drafts[i]),
                    if ((warnings[drafts[i]] ?? '').isNotEmpty)
                      Text(warnings[drafts[i]]!),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: isSaved(i)
                              ? null
                              : () async {
                                  final edited = await showStudyQuestionEditor(
                                    context,
                                    ref,
                                    question: drafts[i],
                                    saveToBank: false,
                                  );
                                  if (edited != null && mounted) {
                                    setState(() => drafts[i] = edited);
                                  }
                                },
                          child: const Text('编辑与区域调整'),
                        ),
                        TextButton(
                          onPressed: isSaved(i) ? null : () => split(i),
                          child: const Text('按空行拆题'),
                        ),
                        FilledButton(
                          onPressed: busy || isSaved(i) ? null : () => save(i),
                          child: const Text('确认入库'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
