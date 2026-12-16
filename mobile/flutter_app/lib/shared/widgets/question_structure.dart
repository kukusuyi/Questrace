import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../features/question_upload/question_image_crop_page.dart';
import '../../features/study/study_repository.dart';
import '../models/json_helpers.dart';
import '../models/plot_layout.dart';
import '../models/question_models.dart';
import 'latex_block.dart';
import 'function_plot.dart';

List<StudyMap> questionFigures(StudyMap q) => [
  for (final r in studyList(q['source_regions'])) ...studyList(r['figures']),
];

/// Only repair unambiguous image-only choices on a single source page.
String? recoverableStem(QuestionJson question, int imageId) {
  final regions = studyList(question.structure['source_regions']);
  if (imageId <= 0 ||
      regions.length > 1 ||
      (regions.isNotEmpty && asInt(regions.single['file_id']) != imageId) ||
      questionFigures(question.structure).isNotEmpty) {
    return null;
  }
  return graphRecoveryStem(
    question.questionCore,
    asStringList(question.structure['options']),
  );
}

Future<QuestionJson?> recoverGraphChoices(
  StudyRepository repo,
  QuestionJson question,
  int imageId,
  String imageUrl,
) async {
  final stem = recoverableStem(question, imageId);
  if (stem == null) return null;
  final url = imageUrl.isNotEmpty
      ? imageUrl
      : studyMap(await repo.get('files/$imageId'))['url'] as String;
  final grid = await locateGraphGrid(await repo.imageBytes(url));
  if (grid == null) return null;
  final regions = studyList(question.structure['source_regions']);
  final region = regions.isEmpty
      ? <String, dynamic>{
          'document_id': 0,
          'page': 1,
          'file_id': imageId,
          'x': 0,
          'y': 0,
          'width': 1,
          'height': 1,
        }
      : regions.single;
  region['figures'] = [
    for (final (i, box) in grid.boxes.indexed)
      <String, dynamic>{
        'type': 'coordinate_system',
        'option': i == 0 ? '' : String.fromCharCode(64 + i),
        'x': box.left,
        'y': box.top,
        'width': box.width,
        'height': box.height,
        if (grid.quarterTurns != 0) 'quarter_turns': grid.quarterTurns,
      },
  ];
  final multiple =
      question.structure['question_type'] == 'multiple' ||
      RegExp('多选|多项选择|不定项选择').hasMatch(stem);
  return question.copyWith(
    questionCore: stem,
    structure: {
      ...question.structure,
      'question_type': multiple ? 'multiple' : 'single',
      'options': ['', '', '', ''],
      'source_regions': [region],
    },
  );
}

typedef _Source = ({int id, String url});
final _file = FutureProvider.autoDispose.family<String, _Source>((
  ref,
  source,
) async {
  final repo = ref.watch(studyRepositoryProvider);
  final url = source.url.isNotEmpty
      ? source.url
      : studyMap(await repo.get('files/${source.id}'))['url'] as String;
  final cached = await repo.assetPath(url);
  if (cached != null) return cached;
  await repo.imageBytes(url);
  return (await repo.assetPath(url))!;
});

Rect _rect(StudyMap f) => Rect.fromLTWH(
  asDouble(f['x']),
  asDouble(f['y']),
  asDouble(f['width']),
  asDouble(f['height']),
);

class FigureImage extends StatelessWidget {
  const FigureImage({
    super.key,
    required this.image,
    required this.rect,
    required this.label,
    this.quarterTurns = 0,
  });
  final ImageProvider image;
  final Rect rect;
  final String label;
  final int quarterTurns;
  @override
  Widget build(BuildContext context) {
    double align(double origin, double size) =>
        size >= 1 ? 0 : (2 * origin / (1 - size) - 1).clamp(-1.0, 1.0);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 320),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: RotatedBox(
          quarterTurns: quarterTurns,
          child: ClipRect(
            child: Align(
              alignment: Alignment(
                align(rect.left, rect.width),
                align(rect.top, rect.height),
              ),
              widthFactor: rect.width,
              heightFactor: rect.height,
              child: Image(
                image: image,
                semanticLabel: label,
                errorBuilder: (_, _, _) => const Text('配图加载失败'),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Renders the parts following the stem. Omit onChanged for read-only use.
/// Changes are copied out so dialog cancellation and paper snapshots stay intact.
class QuestionParts extends ConsumerWidget {
  const QuestionParts({
    super.key,
    required this.value,
    this.imageId,
    this.imageUrl,
    this.files,
    this.onChanged,
    this.recoveryCore,
    this.showType = false,
  });
  final StudyMap value;
  final int? imageId;
  final String? imageUrl;
  final Map? files;
  final ValueChanged<StudyMap>? onChanged;
  final TextEditingController? recoveryCore;
  final bool showType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final editing = onChanged != null;
    final options = [...asStringList(value['options'])];
    final regions = studyList(value['source_regions']);
    var type = asString(value['question_type'], 'solution');
    final id = imageId ?? asInt(value['source_image_id']);
    final url = imageUrl ?? asString(value['source_image_url']);
    String letter(int i) => String.fromCharCode(65 + i);
    void changed() => onChanged!({
      'question_type': type,
      'options': options,
      'source_regions': regions,
    });
    final pages = <int, StudyMap>{
      for (final r in regions) asInt(r['file_id']): r,
    };
    if (id > 0) {
      pages.putIfAbsent(
        id,
        () => {
          'document_id': 0,
          'file_id': id,
          'page': 1,
          'x': 0,
          'y': 0,
          'width': 1,
          'height': 1,
        },
      );
    }
    _Source source(StudyMap r) {
      final fid = asInt(r['file_id']);
      return (
        id: fid,
        url: asString(files?[fid.toString()], fid == id ? url : ''),
      );
    }

    Future<void> crop(StudyMap r, String option, [StudyMap? old]) async {
      try {
        final path = await ref.read(_file(source(r)).future);
        if (!context.mounted) return;
        final box = await Navigator.of(context).push<Rect>(
          MaterialPageRoute(
            builder: (_) => QuestionImageCropPage(
              image: XFile(path),
              regionOnly: true,
              initial: old == null ? null : _rect(old),
            ),
          ),
        );
        if (box == null || !context.mounted) return;
        if (!regions.contains(r)) regions.add(r);
        final list = [...?r['figures'] as List?];
        final f = <String, dynamic>{
          'type': 'other',
          ...?old,
          'option': option,
          'x': box.left,
          'y': box.top,
          'width': box.width,
          'height': box.height,
        };
        if (old == null) {
          list.add(f);
        } else {
          f.remove('plot');
          list[list.indexOf(old)] = f;
        }
        r['figures'] = list;
        changed();
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('无法读取配图，请核对原图')));
        }
      }
    }

    Iterable<Widget> figures(String option) sync* {
      for (final r in regions) {
        for (final f in (r['figures'] as List? ?? []).whereType<StudyMap>()) {
          if (asString(f['option']) != option) continue;
          final box = _rect(f);
          if (box.isEmpty || !box.isFinite) continue;
          final file = ref.watch(_file(source(r)));
          final original = file.when(
            data: (path) => FigureImage(
              image: FileImage(File(path)),
              rect: box,
              quarterTurns: asInt(f['quarter_turns']),
              label: [
                asString(f['description'], '题目配图'),
                ...asStringList(f['labels']),
              ].join(' '),
            ),
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => TextButton(
              onPressed: () => ref.invalidate(_file(source(r))),
              child: const Text('重新加载配图'),
            ),
          );
          final plot = FunctionPlot.parse(f['plot']);
          yield Padding(
            padding: const EdgeInsets.only(top: 10),
            child: plot == null
                ? original
                : PlotPreview(
                    key: ObjectKey(f),
                    plot: plot,
                    original: original,
                    loadFailed: file.hasError,
                    label: asString(f['description'], option),
                  ),
          );
          if (editing) {
            yield Wrap(
              children: [
                TextButton(
                  onPressed: () => crop(r, option, f),
                  child: const Text('调整裁剪'),
                ),
                TextButton(
                  onPressed: () {
                    r['figures'] = [...r['figures'] as List]..remove(f);
                    changed();
                  },
                  child: const Text('移除配图'),
                ),
                TextButton(
                  onPressed: () async {
                    String description = asString(f['description']),
                        labels = asStringList(f['labels']).join('、');
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('配图标注'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextFormField(
                              initialValue: description,
                              onChanged: (v) => description = v,
                              decoration: const InputDecoration(
                                labelText: '图中条件',
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              initialValue: labels,
                              onChanged: (v) => labels = v,
                              decoration: const InputDecoration(
                                labelText: '图中标记',
                              ),
                            ),
                          ],
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('确定'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true || !context.mounted) return;
                    r['figures'] = [
                      for (final entry in r['figures'] as List)
                        if (entry == f)
                          {
                            ...f,
                            'description': description,
                            'labels': labels
                                .split('、')
                                .where((s) => s.isNotEmpty)
                                .toList(),
                          }
                        else
                          entry,
                    ];
                    changed();
                  },
                  child: const Text('标注'),
                ),
              ],
            );
          }
        }
      }
      if (editing && pages.isNotEmpty) {
        yield Wrap(
          children: [
            for (final r in pages.values)
              TextButton(
                onPressed: () => crop(r, option),
                child: Text(
                  (pages.length > 1 ? '第 ${r["page"]} 页 · ' : '') +
                      (option.isEmpty ? '添加配图' : '添加选项图'),
                ),
              ),
          ],
        );
      }
    }

    final controller = recoveryCore;
    final question = QuestionJson(
      questionCore: controller?.text ?? '',
      structure: value,
    );
    final parts = <Widget>[
      if (editing &&
          controller != null &&
          recoverableStem(question, id) != null)
        TextButton.icon(
          icon: const Icon(Icons.grid_view),
          label: const Text('从原图恢复四幅选项图'),
          onPressed: () async {
            try {
              final result = await recoverGraphChoices(
                ref.read(studyRepositoryProvider),
                question,
                id,
                source(pages[id]!).url,
              );
              if (!context.mounted ||
                  controller.text != question.questionCore ||
                  (context.widget as QuestionParts).value != value) {
                return;
              }
              if (result == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('未找到完整的两行两列选项图，请手动框选')),
                );
                return;
              }
              controller.text = result.questionCore;
              onChanged!(result.structure);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('请核对题图和 A、B、C、D 的顺序')),
              );
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('无法读取原图，请手动框选')));
              }
            }
          },
        ),
      if (editing && showType)
        AppDropdown<String>(
          key: ValueKey(type),
          value: studyTypeLabels.containsKey(type) ? type : 'solution',
          decoration: const InputDecoration(labelText: '题型'),
          items: [
            for (final e in studyTypeLabels.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) {
            if (v == null) return;
            type = v;
            if (['single', 'multiple'].contains(v) && options.isEmpty) {
              options.addAll(['', '']);
            } else if (v == 'solution' || v == 'fill') {
              final hasFigureOption = regions.any(
                (r) => studyList(
                  r['figures'],
                ).any((f) => asString(f['option']).isNotEmpty),
              );
              if (!hasFigureOption &&
                  options.every((option) => option.trim().isEmpty)) {
                options.clear();
              }
            }
            changed();
          },
        ),
      ...figures(''),
      for (int i = 0; i < options.length; i++) ...[
        if (editing) const SizedBox(height: 12),
        if (editing)
          TextFormField(
            key: ValueKey(letter(i)),
            initialValue: options[i],
            minLines: 1,
            maxLines: 6,
            decoration: InputDecoration(labelText: '选项 ${letter(i)}'),
            onChanged: (v) {
              options[i] = v;
              changed();
            },
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LatexBlock(
              '${letter(i)}. ${options[i]}',
              allowHorizontalScroll: false,
            ),
          ),
        ...figures(letter(i)),
      ],
      if (editing &&
          (['single', 'multiple'].contains(type) || options.isNotEmpty))
        Wrap(
          children: [
            TextButton(
              onPressed: options.length >= 26
                  ? null
                  : () {
                      options.add('');
                      changed();
                    },
              child: const Text('添加选项'),
            ),
            if (options.isNotEmpty)
              TextButton(
                onPressed: () {
                  options.removeLast();
                  for (final r in regions) {
                    if (r['figures'] != null) {
                      r['figures'] = studyList(r['figures'])
                          .where((f) => f['option'] != letter(options.length))
                          .toList();
                    }
                  }
                  changed();
                },
                child: const Text('移除末项'),
              ),
          ],
        ),
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: parts,
    );
  }
}
