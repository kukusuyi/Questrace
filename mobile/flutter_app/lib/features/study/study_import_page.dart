import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../shared/widgets/subject_picker.dart';
import '../../shared/models/classification.dart';
import 'study_repository.dart';
import 'study_import_review_page.dart';

class StudyImportPage extends ConsumerStatefulWidget {
  const StudyImportPage({super.key});
  @override
  ConsumerState<StudyImportPage> createState() => _StudyImportPageState();
}

class _StudyImportPageState extends ConsumerState<StudyImportPage> {
  final name = TextEditingController();
  Classification classification = const Classification();
  String chapter = '', role = 'question', error = '', progress = '';
  bool busy = false;
  List<StudyMap> jobs = [];
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final result = studyList(
        await ref.read(studyRepositoryProvider).get('jobs'),
      );
      if (mounted) {
        setState(
          () => jobs = result.where((j) => j['kind'] == 'import').toList(),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> pick() async {
    final files = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
      allowMultiple: true,
    );
    if (files == null) return;
    final repo = ref.read(studyRepositoryProvider);
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final pages = <StudyMap>[];
      int? original;
      await pdfrxFlutterInitialize();
      for (final file in files.files) {
        if (file.size > 90 * 1024 * 1024) throw StateError('文件超过 90 MB，请分批导入');
        if (file.path == null) throw StateError('无法读取文件');
        final bytes = await File(file.path!).readAsBytes();
        if (files.files.length == 1) {
          original = await repo.uploadBytes(bytes, file.name, document: true);
        }
        if (file.extension?.toLowerCase() == 'pdf') {
          final document = await PdfDocument.openFile(file.path!);
          try {
            if (pages.length + document.pages.length > 200) {
              throw StateError('超过 200 页，请拆分后导入');
            }
            for (final page in document.pages) {
              if (mounted) {
                setState(() => progress = '正在准备第 ${pages.length + 1} 页');
              }
              final rendered = await page.render(
                fullWidth: page.width * 1.8,
                fullHeight: page.height * 1.8,
              );
              if (rendered == null) throw StateError('PDF 页面渲染失败');
              try {
                final image = await rendered.createImage();
                try {
                  final data = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  if (data == null) throw StateError('页面转换失败');
                  final id = await repo.uploadBytes(
                    data.buffer.asUint8List(),
                    'page-${pages.length + 1}.png',
                  );
                  pages.add({
                    'file_id': id,
                    'page': pages.length + 1,
                    'role': role,
                  });
                } finally {
                  image.dispose();
                }
              } finally {
                rendered.dispose();
              }
            }
          } finally {
            await document.dispose();
          }
        } else {
          final id = await repo.uploadBytes(bytes, file.name);
          pages.add({'file_id': id, 'page': pages.length + 1, 'role': role});
        }
      }
      await repo.post('documents', {
        'name': name.text.trim().isEmpty
            ? files.files.first.name
            : name.text.trim(),
        'original_file_id': original,
        'pages': pages,
      });
      if (mounted) setState(() => progress = '上传完成，识别在后台继续。可刷新查看进度。');
      await load();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review(StudyMap job) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (c) => StudyImportReviewPage(
          jobs: jobs,
          initial: job,
          classification: classification,
          chapter: chapter,
          collection: name.text,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('导入学习资料'),
      actions: [
        IconButton(
          tooltip: '刷新识别进度',
          onPressed: load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SubjectPicker(
          value: classification,
          chapter: chapter,
          onChanged: (c, ch) => setState(() {
            classification = c;
            chapter = ch;
          }),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: '题集／资料名称'),
        ),
        const SizedBox(height: 12),
        AppDropdown<String>(
          value: role,
          decoration: const InputDecoration(labelText: '页面类型'),
          items: const [
            DropdownMenuItem(value: 'question', child: Text('题目页')),
            DropdownMenuItem(value: 'answer', child: Text('答案页')),
          ],
          onChanged: (v) => setState(() => role = v!),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: busy ? null : pick,
          icon: const Icon(Icons.file_upload_outlined),
          label: const Text('选择 PDF 或多张图片并识别'),
        ),
        if (busy) const LinearProgressIndicator(),
        Text(progress),
        if (error.isNotEmpty)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 24),
        Text('识别任务', style: Theme.of(context).textTheme.titleLarge),
        for (final job in jobs)
          Card(
            child: ListTile(
              title: Text(
                '任务 ${job['id']} · 资料 ${job['resource_id']} 第 ${job['question_id']} 页',
              ),
              subtitle: Text(
                '${const {'pending': '等待识别', 'running': '识别中', 'done': '识别完成', 'failed': '识别失败'}[job['status']]} ${job['error'] ?? ''}',
              ),
              trailing: job['status'] == 'done'
                  ? TextButton(
                      onPressed: () => review(job),
                      child: const Text('核对入库'),
                    )
                  : job['status'] == 'failed'
                  ? TextButton(
                      onPressed: () async {
                        await ref
                            .read(studyRepositoryProvider)
                            .post('jobs/${job['id']}/retry');
                        await load();
                      },
                      child: const Text('重试'),
                    )
                  : null,
            ),
          ),
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text('识别完成后，可在核对界面合并跨页题、拆分小题、关联答案并调整来源区域。'),
        ),
      ],
    ),
  );
}
