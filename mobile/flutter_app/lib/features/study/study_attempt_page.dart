import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import '../../shared/widgets/question_structure.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:go_router/go_router.dart';
import '../../shared/widgets/latex_block.dart';
import '../../shared/widgets/remote_image_card.dart';
import 'study_repository.dart';
import 'practice_flow.dart';
import '../../shared/models/classification.dart';
import '../../core/network/api_exception.dart';
import 'study_ink.dart';
import 'study_scroll.dart';

String _gradeTitle(StudyMap grade) {
  final label = studyVerdicts[grade['verdict']]!;
  if (grade['verdict'] == 'pending') return label;
  return '$label · ${grade['score']}/${grade['max_score']}';
}

class StudyAttemptPage extends ConsumerStatefulWidget {
  const StudyAttemptPage({super.key, required this.id});
  final int id;
  @override
  ConsumerState<StudyAttemptPage> createState() => _StudyAttemptPageState();
}

class _StudyAttemptPageState extends ConsumerState<StudyAttemptPage>
    with WidgetsBindingObserver {
  final Map<int, int> sheetSelected = {};
  StudyMap? data;
  StudyRepository? repository;
  String error = '', saveStatus = '正在加载';
  bool busy = false, whole = false, dirty = false, syncing = false;
  int index = 0;
  Timer? tick;
  final inkVisibility = <int, bool>{};
  bool polling = false;
  Map<int, StudyMap> gradeJobs = {};
  final sending = <int>{};
  int gradeEpoch = 0;
  bool delayed = false;
  int? submitting;
  bool active(int id) =>
      sending.contains(id) ||
      const {'pending', 'running'}.contains(gradeJobs[id]?['status']);
  Set<int> get waiting {
    final graded = studyList(
      data?['grades'],
    ).map((g) => g['question_id']).toSet();
    return {
      for (final q in items)
        if (active(q['id']) ||
            (locked(q['id']) &&
                !graded.contains(q['id']) &&
                gradeJobs[q['id']]?['status'] != 'failed'))
          q['id'] as int,
    };
  }

  final questionScroll = ScrollController();
  final multiTouch = ValueNotifier<bool>(false);

  Future<void> saves = Future.value();
  StudyRepository get repo => repository!;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(load);
  }

  Future<void> load() async {
    try {
      repository = ref.read(studyRepositoryProvider);
      final a = await repo.loadAttempt(widget.id);
      final cached = await repo.cachedAttempts();
      dirty = cached.any((e) => e['id'] == widget.id && e['_dirty'] == true);
      if (!mounted) return;
      setState(() {
        data = a;
        saveStatus = a['status'] == 'draft' ? '自动保存' : '已交卷';
      });
      if (items.any((q) => locked(q['id']))) unawaited(pollGrades(force: true));
      tick = Timer.periodic(const Duration(seconds: 1), (t) {
        if (WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        if (t.tick % (delayed ? 12 : 3) == 0 &&
            (delayed || waiting.isNotEmpty)) {
          unawaited(pollGrades());
        }
        if (!busy && data?['status'] == 'draft') {
          data!['elapsed_seconds'] = (data!['elapsed_seconds'] as int) + 1;
          if (mounted) setState(() {});
          if (t.tick % 10 == 0) {
            changed();
            if (t.tick % 30 == 0) unawaited(sync());
          }
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && data != null && dirty) {
      final a = cloneStudy(data!);
      saves = saves.then((_) => repo.saveLocal(a));
    }
  }

  @override
  void dispose() {
    tick?.cancel();
    questionScroll.dispose();
    multiTouch.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  List<StudyMap> get items => studyList(data?['paper']['items']);
  StudyMap answer(int id) {
    final answers = data!['answers'] as Map;
    answers.putIfAbsent('$id', () {
      final a = emptyStudyAnswer();
      final q = items.firstWhere((q) => q['id'] == id);
      if (isMathSubject(Classification.fromJson(q))) a['confidence'] = '';
      // Original sheets create their own ink page on demand in sourceSheets().
      return a;
    });
    return answers['$id'] as StudyMap;
  }

  bool locked(int id) =>
      data!['status'] != 'draft' || answer(id)['submitted'] == true;
  void changed() {
    if (data == null) return;
    dirty = true;
    final snapshot = cloneStudy(data!);
    saves = saves
        .then((_) => repo.saveLocal(snapshot))
        .then((_) {
          if (mounted) setState(() => saveStatus = '本机草稿已保存');
        })
        .catchError((Object e) {
          if (mounted) setState(() => error = '保存失败：$e，请暂勿退出');
        });
    setState(() {});
  }

  Future<void> sync() async {
    if (data == null || syncing || busy || !dirty) return;
    syncing = true;
    final snapshot = cloneStudy(data!);
    dirty = false;
    try {
      await saves;
      final a = await repo.sync(snapshot);
      if (!mounted) return;
      if (dirty) {
        data!['revision'] = a['revision'];
        if (studyList(a['conflicts']).isNotEmpty) {
          data!['conflicts'] = a['conflicts'];
        }
        await repo.saveLocal(cloneStudy(data!));
      } else {
        setState(() => data = a);
      }
      setState(
        () => saveStatus = studyList(a['conflicts']).isEmpty
            ? (repo.server.startsWith('relay:') ? '已保存到电脑' : '已同步')
            : '存在多设备冲突，请选择版本',
      );
    } catch (_) {
      dirty = true;
      if (mounted) setState(() => saveStatus = '已保留本机草稿，联网后可同步');
    } finally {
      syncing = false;
    }
  }

  bool hasAnswer(StudyMap a) =>
      (a['text'] as String? ?? '').trim().isNotEmpty ||
      [
        'choices',
        'image_ids',
        '_local_images',
      ].any((key) => (a[key] as List?)?.isNotEmpty == true) ||
      studyList(a['pages']).any((p) => studyList(p['strokes']).isNotEmpty);

  // Only merge grading fields. The next answer may be edited while the network
  // request is in flight, including local photo paths unknown to the server.
  Future<void> pollGrades({bool force = false}) async {
    if ((!force && polling) ||
        busy ||
        syncing ||
        data == null ||
        sending.isNotEmpty) {
      return;
    }
    final current = data!;
    final epoch = ++gradeEpoch;
    final before = waiting;
    bool stale() =>
        !mounted ||
        epoch != gradeEpoch ||
        busy ||
        syncing ||
        !identical(current, data);
    polling = true;
    try {
      final jobs = studyList(
        await repo.get('jobs', query: {'attempt_id': widget.id}),
      );
      if (stale()) return;
      final next = <int, StudyMap>{};
      for (final j in jobs) {
        if (j['kind'] == 'grade' && j['resource_id'] == widget.id) {
          next.putIfAbsent(j['question_id'] as int, () => j);
        }
      }
      // Read the result after observing completion, even when the grade count is unchanged.
      final finished = before.where(
        (id) => next[id] == null || next[id]?['status'] == 'done',
      );
      StudyMap? latest;
      if (finished.isNotEmpty ||
          (force && next.values.any((j) => j['status'] == 'done'))) {
        latest = studyMap(await repo.get('attempts/${widget.id}'));
        if (stale() || current['revision'] != latest['revision']) return;
      }
      setState(() {
        delayed = false;
        gradeJobs = next;
        if (latest != null) {
          for (final key in ['grades', 'grade_history', 'paper']) {
            current[key] = latest[key];
          }
        }
      });
      if (finished.isNotEmpty &&
          waiting.isEmpty &&
          !gradeJobs.values.any((j) => j['status'] == 'failed')) {
        notice('批改完成', Icons.check_circle_outline);
      }
      if (latest != null && current['status'] != 'draft') {
        await repo.cache('attempt:${widget.id}', current);
      }
    } catch (_) {
      if (!stale() && !delayed && before.isNotEmpty) {
        setState(() => delayed = true);
      }
    } finally {
      if (epoch == gradeEpoch) polling = false;
    }
  }

  void notice(String text, IconData icon) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Row(
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.onInverseSurface),
              const SizedBox(width: 10),
              Expanded(child: Text(text)),
            ],
          ),
        ),
      );
  }

  Future<void> requestGrade(int id, {int? retry}) async {
    if (busy || active(id)) return;
    setState(() {
      sending.add(id);
      gradeEpoch++;
      polling = false;
    });
    try {
      if (retry != null) {
        await repo.post('jobs/$retry/retry');
      } else {
        await repo.post('attempts/${widget.id}/regrade', {'question_id': id});
      }
      if (mounted) setState(() => gradeJobs[id] = {'status': 'pending'});
    } catch (e) {
      if (mounted) notice(describeError(e), Icons.error_outline);
    } finally {
      if (mounted) setState(() => sending.remove(id));
    }
    if (mounted) unawaited(pollGrades(force: true));
  }

  Widget gradeProgress() {
    final pending = waiting;
    final failed = gradeJobs.entries
        .where((e) => e.value['status'] == 'failed' && !sending.contains(e.key))
        .length;
    if (submitting == null && pending.isEmpty && failed == 0 && !delayed) {
      return const SizedBox.shrink();
    }
    final running = pending.any((id) => gradeJobs[id]?['status'] == 'running');
    final working = submitting != null || sending.isNotEmpty || running;
    final colors = Theme.of(context).colorScheme;
    final warning = delayed || (failed > 0 && pending.isEmpty);
    final label = submitting != null
        ? '正在提交答案'
        : sending.isNotEmpty
        ? '正在提交批改请求'
        : delayed
        ? '暂时无法更新批改进度，正在重连'
        : pending.isEmpty
        ? '$failed 题批改失败'
        : [
            running ? '正在批改' : '等待批改',
            '剩余 ${pending.length} 题',
            if (failed > 0) '$failed 题失败',
          ].join(' · ');
    return Semantics(
      liveRegion: true,
      child: Material(
        color: warning ? colors.errorContainer : colors.primaryContainer,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: IconTheme.merge(
                data: IconThemeData(
                  color: warning
                      ? colors.onErrorContainer
                      : colors.onPrimaryContainer,
                ),
                child: Row(
                  children: [
                    Icon(
                      warning
                          ? Icons.error_outline
                          : working
                          ? Icons.rate_review_outlined
                          : Icons.schedule,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: warning
                              ? colors.onErrorContainer
                              : colors.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (working && !delayed)
              const LinearProgressIndicator(minHeight: 3),
          ],
        ),
      ),
    );
  }

  Future<void> followUp(int id, {required bool similar}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final next = await startPractice(repo, {
        'mode': 'practice',
        if (similar) ...{
          'strategy': 'similar',
          'source_question_id': id,
          'count': 1,
        } else
          'question_ids': [id],
      });
      if (mounted) await context.push('/practice/$next');
    } catch (e) {
      if (mounted) {
        notice(practiceError(e), Icons.error_outline);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void jump(int next) {
    FocusScope.of(context).unfocus();
    if (questionScroll.hasClients) questionScroll.jumpTo(0);
    setState(() {
      index = next;
      whole = false;
    });
  }

  Future<void> submit([int qid = 0]) async {
    if (data == null || busy || submitting != null) return;
    if (syncing) {
      setState(() => error = '正在同步，请稍后再提交');
      return;
    }
    final wholePaper = qid == 0;
    final blank = items
        .where((q) => !locked(q['id']) && !hasAnswer(answer(q['id'])))
        .length;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(wholePaper ? '交卷并批改' : '提交本题'),
        content: Text(
          wholePaper
              ? '${blank > 0 ? "还有 $blank 题未作答。" : ""}交卷后本次答案将锁定。'
              : '提交后本题答案将锁定，重做会另存为新练习。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('继续作答'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(wholePaper ? '交卷' : '确认提交'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || busy || syncing || submitting != null) {
      return;
    }
    setState(() => submitting = qid);
    try {
      await sync();
      if (!mounted) return;
      if (dirty) throw StateError('请连接学习服务后提交，离线作答已保留');
      if (studyList(data!['conflicts']).isNotEmpty) {
        throw StateError('请先处理作答冲突');
      }
      setState(() {
        busy = true;
        error = '';
      });
      for (final q in items) {
        final id = (q['id'] as num).toInt();
        if ((qid != 0 && id != qid) || locked(id)) continue;
        final a = answer(id);
        for (final path in List<String>.from(
          a['_local_images'] as List? ?? [],
        )) {
          final imageId = await repo.uploadBytes(
            await File(path).readAsBytes(),
            'photo-answer.jpg',
          );
          (a['image_ids'] as List).add(imageId);
        }
        a.remove('_local_images');
        final images = <int>[];
        for (final page in studyList(a['pages'])) {
          if (studyList(page['strokes']).isEmpty) continue;
          final fid = page['source_file_id'];
          final urls = data!['_file_urls'] as Map? ?? {};
          final url = fid == null ? null : urls['$fid'] as String?;
          images.add(
            await repo.uploadBytes(
              await renderStudyInk(
                page,
                backgroundBytes: url == null
                    ? null
                    : await repo.imageBytes(url),
              ),
              'answer-$id.png',
            ),
          );
        }
        a['ink_image_ids'] = images;
      }
      await saves;
      data = await repo.sync(data!);
      if (studyList(data!['conflicts']).isNotEmpty) {
        throw StateError('发现另一设备的答案，请先处理冲突');
      }
      final beforeSubmit = data!;
      data = studyMap(
        await repo.post('attempts/${widget.id}/submit', {'question_id': qid}),
      );
      keepLocalAssets(beforeSubmit, data!);
      await repo.cache('attempt:${widget.id}', data);
      dirty = false;
      if (mounted) {
        setState(() {
          saveStatus = data!['status'] == 'draft' ? '本题已提交' : '已交卷';
        });
        if (waiting.isEmpty) notice('批改完成', Icons.check_circle_outline);
      }
    } catch (e) {
      if (data != null) {
        await repo.saveLocal(cloneStudy(data!));
        dirty = true;
      }
      if (mounted) {
        setState(() => error = describeError(e));
        if (questionScroll.hasClients) questionScroll.jumpTo(0);
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          submitting = null;
        });
      }
    }
  }

  Future<void> refresh() async {
    if (dirty) {
      await sync();
      if (dirty) return;
    }
    if (!mounted || syncing || busy) return;
    setState(() => busy = true);
    try {
      final a = studyMap(await repo.get('attempts/${widget.id}'));
      if (data != null) keepLocalAssets(data!, a);
      await repo.prepareFileURLs(a);
      await repo.cache('attempt:${widget.id}', a);
      if (mounted) {
        setState(() {
          data = a;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await pollGrades(force: true);
  }

  Future<void> download() async {
    if (dirty) {
      await sync();
      if (dirty) return;
    }
    setState(() => busy = true);
    try {
      await repo.download(data!);
      if (mounted) setState(() => saveStatus = '完整下载，可离线答题');
    } catch (e) {
      if (mounted) setState(() => error = '下载未完成：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> attach(int id) async {
    try {
      final files = await ImagePicker().pickMultiImage();
      for (final f in files) {
        final path = await repo.stageImage(await f.readAsBytes());
        answer(id).putIfAbsent('_local_images', () => <String>[]);
        (answer(id)['_local_images'] as List).add(path);
      }
      changed();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> conflict(StudyMap c, bool incoming) async {
    try {
      if (incoming) data!['answers'] = c['answers'];
      data = await repo.sync(
        data!,
        resolveConflictId: (c['id'] as num).toInt(),
      );
      if (mounted && data!['id'] != widget.id) {
        context.pushReplacement('/practice/${data!['id']}');
        return;
      }
      dirty = false;
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> correct(StudyMap q, StudyMap grade) async {
    var verdict = grade['verdict'] as String;
    final score = TextEditingController(text: '${grade['score']}'),
        feedback = TextEditingController(text: '${grade['feedback']}'),
        recognized = TextEditingController(text: '${grade['recognized_text']}');
    final reasons = List<String>.from(grade['reasons'] as List? ?? []);
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: const Text('修正批改'),
          content: SizedBox(
            width: 550,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppDropdown<String>(
                    value: verdict,
                    items: studyVerdicts.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => update(() => verdict = v!),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: score,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: '得分（满分 ${q['max_score']}）',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: studyReasons
                        .map(
                          (r) => FilterChip(
                            label: Text(r),
                            selected: reasons.contains(r),
                            onSelected: (v) => update(() {
                              if (v) {
                                reasons.add(r);
                              } else {
                                reasons.remove(r);
                              }
                            }),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: recognized,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: '识别文本'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: feedback,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: '说明与改进建议'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('保存并更新统计'),
            ),
          ],
        ),
      ),
    );
    if (yes == true) {
      try {
        await repo.put('attempts/${widget.id}/grades/${q['id']}', {
          ...grade,
          'verdict': verdict,
          'score': double.tryParse(score.text) ?? -1,
          'feedback': feedback.text,
          'recognized_text': recognized.text,
          'reasons': reasons,
        });
        await refresh();
      } catch (e) {
        if (mounted) setState(() => error = '$e');
      }
    }
    score.dispose();
    feedback.dispose();
    recognized.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = data;
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && data != null && dirty) {
          final snapshot = cloneStudy(data!);
          saves = saves.then((_) => repo.saveLocal(snapshot));
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(a?['paper']['title'] ?? '答题工作区'),
          actions: [
            if (a != null)
              PopupMenuButton<String>(
                tooltip: '试卷操作',
                enabled: !busy,
                onSelected: (value) {
                  if (value == 'download') {
                    download();
                  } else {
                    sync();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'download', child: Text('下载离线试卷')),
                  PopupMenuItem(
                    value: 'sync',
                    enabled: dirty && !syncing,
                    child: const Text('同步答案'),
                  ),
                ],
              ),
            IconButton(
              tooltip: '刷新批改',
              onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: whole ? '逐题模式' : '整卷模式',
              onPressed: () => setState(() => whole = !whole),
              icon: Icon(whole ? Icons.view_sidebar : Icons.description),
            ),
          ],
        ),
        bottomNavigationBar:
            a != null &&
                !whole &&
                items.length > 1 &&
                MediaQuery.viewInsetsOf(context).bottom == 0
            ? SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: TextButton(
                          onPressed: index > 0 ? () => jump(index - 1) : null,
                          child: const Text('上一题'),
                        ),
                      ),
                      Text('${index + 1} / ${items.length}'),
                      Flexible(
                        child: TextButton(
                          onPressed: index < items.length - 1
                              ? () => jump(index + 1)
                              : null,
                          child: const Text('下一题'),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : null,
        body: a == null
            ? Center(
                child: error.isEmpty
                    ? const CircularProgressIndicator()
                    : Text(error),
              )
            : StudyTwoFingerScroll(
                controller: questionScroll,
                multiTouch: multiTouch,
                child: SafeArea(
                  child: Column(
                    children: [
                      if (MediaQuery.viewInsetsOf(context).bottom == 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  [
                                    saveStatus,
                                    '已用 ${(a['elapsed_seconds'] as int) ~/ 60} 分钟',
                                    if ((a['paper']['duration_minutes']
                                            as int) >
                                        0)
                                      '限时 ${a['paper']['duration_minutes']} 分钟',
                                  ].join(' · '),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              if (a['status'] == 'draft')
                                TextButton(
                                  onPressed: busy ? null : () => submit(),
                                  child: const Text('交卷并批改'),
                                ),
                            ],
                          ),
                        ),
                      if (busy && submitting == null)
                        const LinearProgressIndicator(),
                      gradeProgress(),
                      if (MediaQuery.viewInsetsOf(context).bottom == 0)
                        const StudyTwoFingerHint(),
                      for (final c in studyList(a['conflicts']))
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              const Text('发现另一设备的作答版本'),
                              TextButton(
                                onPressed: () => conflict(c, true),
                                child: const Text('采用传入版本'),
                              ),
                              TextButton(
                                onPressed: () => conflict(c, false),
                                child: const Text('保留当前版本'),
                              ),
                            ],
                          ),
                        ),
                      if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
                          items.length > 1)
                        SizedBox(
                          height: 56,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            children: items
                                .asMap()
                                .entries
                                .map(
                                  (e) => Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      avatar: active(e.value['id'])
                                          ? const Icon(Icons.schedule, size: 16)
                                          : gradeJobs[e
                                                    .value['id']]?['status'] ==
                                                'failed'
                                          ? Icon(
                                              Icons.error_outline,
                                              size: 16,
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.error,
                                            )
                                          : null,
                                      label: Text(
                                        '${e.key + 1}${answer(e.value['id'])['flagged'] == true ? ' · 待查' : ''}',
                                      ),
                                      selected: e.key == index,
                                      onSelected: (_) => jump(e.key),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      Expanded(
                        child: IgnorePointer(
                          ignoring: busy,
                          child: ListView(
                            controller: questionScroll,
                            physics: const NeverScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(16),
                            children: [
                              if (error.isNotEmpty)
                                MaterialBanner(
                                  content: Text(error),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          setState(() => error = ''),
                                      child: const Text('关闭'),
                                    ),
                                  ],
                                ),
                              if (whole) ...[
                                ...sourceSheets(),
                                ...items.map(question),
                              ] else if (items.isNotEmpty)
                                question(items[index]),
                            ],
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

  List<Widget> sourceSheets() {
    final sheets = <int, Set<int>>{};
    for (final q in items) {
      for (final r in studyList(q['source_regions'])) {
        if ((r['document_id'] ?? 0) == 0) continue;
        sheets.putIfAbsent(r['file_id'] as int, () => {}).add(q['id'] as int);
      }
    }
    return sheets.entries.map((entry) {
      final fid = entry.key, owner = sheetSelected[fid] ?? entry.value.first;
      final a = answer(owner);
      final pages = a['pages'] as List;
      var pi = pages.indexWhere((p) => p['source_file_id'] == fid);
      if (pi < 0) {
        pages.add(<String, dynamic>{
          'source_file_id': fid,
          'strokes': <StudyMap>[],
        });
        pi = pages.length - 1;
      }
      final pageIndex = pi;
      final other = <StudyMap>[];
      for (final qid in entry.value) {
        if (qid == owner) continue;
        for (final page in studyList(answer(qid)['pages'])) {
          if (page['source_file_id'] == fid) {
            other.addAll(studyList(page['strokes']));
          }
        }
      }
      final url = (data!['_file_urls'] as Map? ?? {})['$fid'] as String?;
      return Card(
        margin: const EdgeInsets.only(bottom: 24),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppDropdown<int>(
                key: ValueKey('sheet-owner:$fid:$owner'),
                value: owner,
                decoration: const InputDecoration(labelText: '原卷书写：当前笔迹归属'),
                items: entry.value
                    .map(
                      (id) => DropdownMenuItem(
                        value: id,
                        child: Text(
                          '第 ${items.indexWhere((q) => q['id'] == id) + 1} 题',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => sheetSelected[fid] = v!),
              ),
              const SizedBox(height: 12),
              StudyInk(
                key: ValueKey('sheet:$fid:$owner'),
                page: studyMap(pages[pi]),
                backgroundURL: url,
                repository: repo,
                otherStrokes: other,
                readOnly: locked(owner),
                multiTouch: multiTouch,
                onChanged: (page) {
                  pages[pageIndex] = page;
                  changed();
                },
              ),
            ],
          ),
        ),
      );
    }).toList();
  }

  Widget question(StudyMap q) {
    final id = (q['id'] as num).toInt(), ans = answer(id);
    final math = isMathSubject(Classification.fromJson(q));
    final pages = studyList(ans['pages']);
    final hasInk = pages.any((p) => studyList(p['strokes']).isNotEmpty);
    final inkOpen = inkVisibility[id] ?? hasInk;
    final grades = studyList(data!['grades']);
    final matches = grades.where((g) => g['question_id'] == id);
    final grade = matches.isEmpty ? null : matches.first;
    final failed =
        gradeJobs[id]?['status'] == 'failed' && !sending.contains(id);
    final processing = active(id) || (grade == null && locked(id) && !failed);
    final prompt = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '第 ${items.indexWhere((e) => e['id'] == id) + 1} 题 · ${studyTypeLabels[q['question_type']]} · ${q['max_score']} 分',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 12),
        LatexBlock(q['question_core'] as String),
        QuestionParts(value: q, files: data!['_file_urls'] as Map?),
        if (!whole && (q['source_image_url'] ?? '') != '')
          ExpansionTile(
            title: const Text('查看原图'),
            children: [
              StudySourceImage(
                repo: repo,
                url: q['source_image_url'] as String,
              ),
            ],
          ),
        if ((q['source_name'] ?? '') != '') Text(q['source_name'] as String),
      ],
    );
    final response = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (['single', 'multiple'].contains(q['question_type']))
          Wrap(
            spacing: 8,
            children: (q['options'] as List).asMap().keys.map((i) {
              final label = String.fromCharCode(65 + i),
                  choices = List<String>.from(ans['choices'] as List? ?? []);
              return FilterChip(
                label: Text(label),
                selected: choices.contains(label),
                onSelected: locked(id)
                    ? null
                    : (v) {
                        if (q['question_type'] == 'single') {
                          ans['choices'] = [label];
                        } else {
                          if (v) {
                            choices.add(label);
                          } else {
                            choices.remove(label);
                          }
                          ans['choices'] = choices;
                        }
                        changed();
                      },
              );
            }).toList(),
          ),
        if (locked(id) && (ans['text'] ?? '') != '') ...[
          Text('我的作答', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          LatexBlock(ans['text'] as String),
          const SizedBox(height: 12),
        ] else if (!locked(id))
          TextFormField(
            key: ValueKey('text:$id'),
            initialValue: ans['text'] as String? ?? '',
            readOnly: busy,
            minLines: math ? (q['question_type'] == 'solution' ? 5 : 2) : 3,
            maxLines: 12,
            decoration: InputDecoration(
              labelText: math ? '解题过程与结论' : '文字答案',
              alignLabelWithHint: true,
            ),
            onChanged: (v) {
              ans['text'] = v;
              changed();
            },
          ),
        Wrap(
          spacing: 8,
          children: [
            if (!math)
              for (final e in {
                'certain': '确定',
                'unsure': '不确定',
                'guess': '猜的',
              }.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: ans['confidence'] == e.key,
                  onSelected: locked(id)
                      ? null
                      : (_) {
                          ans['confidence'] = e.key;
                          changed();
                        },
                ),
            if ((!locked(id) || hasInk) &&
                !(whole &&
                    studyList(
                      q['source_regions'],
                    ).any((r) => (r['document_id'] ?? 0) > 0)))
              FilterChip(
                avatar: const Icon(Icons.draw_outlined, size: 18),
                label: Text(hasInk ? '手写过程' : '手写解题'),
                selected: inkOpen,
                onSelected: (v) => setState(() => inkVisibility[id] = v),
              ),
            if (!locked(id) || ans['flagged'] == true)
              FilterChip(
                label: const Text('标记疑问'),
                selected: ans['flagged'] == true,
                onSelected: locked(id)
                    ? null
                    : (v) {
                        ans['flagged'] = v;
                        changed();
                      },
              ),
          ],
        ),
        if (inkOpen)
          for (var pi = 0; pi < pages.length; pi++)
            if (!(whole && pages[pi]['source_file_id'] != null) &&
                (!locked(id) || studyList(pages[pi]['strokes']).isNotEmpty))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: StudyInk(
                  key: ValueKey('ink:$id:$pi'),
                  page: studyMap(ans['pages'][pi]),
                  backgroundURL: !whole
                      ? null
                      : (data!['_file_urls'] as Map? ??
                                {})['${ans['pages'][pi]['source_file_id']}']
                            as String?,
                  repository: repo,
                  readOnly: locked(id),
                  multiTouch: multiTouch,
                  onChanged: (page) {
                    ans['pages'][pi] = page;
                    changed();
                  },
                ),
              ),
        if (!locked(id))
          Wrap(
            spacing: 8,
            children: [
              if (inkOpen || whole)
                TextButton.icon(
                  onPressed: () {
                    inkVisibility[id] = true;
                    (ans['pages'] as List).add({'strokes': <StudyMap>[]});
                    changed();
                  },
                  icon: const Icon(Icons.note_add_outlined),
                  label: const Text('增加手写页'),
                ),
              TextButton.icon(
                onPressed: () => attach(id),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(
                  (ans['_local_images'] as List? ?? []).isEmpty
                      ? '上传作答图片'
                      : '已选 ${ans['_local_images'].length} 张图片',
                ),
              ),
              if (data!['paper']['mode'] == 'practice')
                FilledButton(
                  onPressed: busy || !hasAnswer(ans) ? null : () => submit(id),
                  child: const Text('提交本题'),
                ),
            ],
          ),
        if (failed)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    gradeJobs[id]?['error'] as String? ?? '批改失败',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => requestGrade(
                            id,
                            retry: gradeJobs[id]!['id'] as int,
                          ),
                    icon: const Icon(Icons.refresh),
                    label: const Text('重试批改'),
                  ),
                ],
              ),
            ),
          ),
        if (grade != null)
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    processing || failed
                        ? '上次结果 · ${_gradeTitle(grade)}'
                        : _gradeTitle(grade),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if ((grade['feedback'] ?? '') != '')
                    LatexBlock(grade['feedback'] as String),
                  if ((grade['evidence'] ?? '') != '')
                    LatexBlock('依据：${grade['evidence']}'),
                  if ((grade['reasons'] as List? ?? []).isNotEmpty)
                    Text("错因 · ${(grade['reasons'] as List).join('、')}"),
                  if ([
                    'recognized_text',
                    'reference_answer',
                    'standard_solution',
                  ].any(
                    (key) =>
                        ((key == 'recognized_text' ? grade : q)[key] ?? '') !=
                        '',
                  ))
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('识别文本与参考解答'),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if ((grade['recognized_text'] ?? '') != '')
                          LatexBlock(grade['recognized_text'] as String),
                        if ((q['reference_answer'] ?? '') != '')
                          LatexBlock(q['reference_answer'] as String),
                        if ((q['standard_solution'] ?? '') != '')
                          LatexBlock(q['standard_solution'] as String),
                      ],
                    ),
                  _GradeActions(
                    children: [
                      if (math && locked(id)) ...[
                        FilledButton.tonal(
                          onPressed: busy
                              ? null
                              : () => followUp(id, similar: false),
                          child: const Text('重做本题'),
                        ),
                        if ((q['chapter'] ?? '') != '' ||
                            (q['knowledge_points'] as List? ?? []).isNotEmpty)
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => followUp(id, similar: true),
                            child: const Text('再练同类题'),
                          ),
                      ],
                      OutlinedButton(
                        onPressed: processing || busy
                            ? null
                            : () => correct(q, grade),
                        child: const Text('修正批改'),
                      ),
                      if (!failed)
                        FilledButton.tonalIcon(
                          style: processing
                              ? FilledButton.styleFrom(
                                  disabledBackgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.primaryContainer,
                                  disabledForegroundColor: Theme.of(
                                    context,
                                  ).colorScheme.onPrimaryContainer,
                                )
                              : null,
                          onPressed: processing || busy
                              ? null
                              : () => requestGrade(id),
                          icon: Icon(
                            processing ? Icons.schedule : Icons.refresh,
                            size: 18,
                          ),
                          label: Text(
                            processing
                                ? (sending.contains(id)
                                      ? '正在提交'
                                      : gradeJobs[id]?['status'] == 'running'
                                      ? '正在重新批改'
                                      : '排队中')
                                : '重新批改',
                          ),
                        ),
                    ],
                  ),
                  ExpansionTile(
                    title: const Text('批改历史'),
                    children: studyList(data!['grade_history'])
                        .where((g) => g['question_id'] == id)
                        .map(
                          (g) => ListTile(
                            title: Text(_gradeTitle(g)),
                            subtitle: Text('${g['source']} · ${g['feedback']}'),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
            ),
          ),
        if (grade == null && processing)
          TextButton.icon(
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh),
            label: Text(
              gradeJobs[id]?['status'] == 'running' ? '批改中 · 刷新' : '等待批改 · 刷新',
            ),
          ),
      ],
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 24),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: LayoutBuilder(
          builder: (c, constraints) {
            if (!whole && constraints.maxWidth >= 800) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: prompt),
                  const SizedBox(width: 24),
                  Expanded(child: response),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [prompt, const SizedBox(height: 24), response],
            );
          },
        ),
      ),
    );
  }
}

class StudySourceImage extends StatelessWidget {
  const StudySourceImage({super.key, required this.repo, required this.url});
  final StudyRepository repo;
  final String url;
  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: repo.assetPath(url),
    builder: (context, snapshot) {
      if (snapshot.data != null) {
        return Image.file(File(snapshot.data!), fit: BoxFit.contain);
      }
      return RemoteImageCard(imageUrl: url);
    },
  );
}

class _GradeActions extends StatelessWidget {
  const _GradeActions({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 4 * 148 + 24
            ? 4
            : constraints.maxWidth >= 288
            ? 2
            : 1;
        final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final button in children)
              SizedBox(width: width, height: 48, child: button),
          ],
        );
      },
    ),
  );
}
