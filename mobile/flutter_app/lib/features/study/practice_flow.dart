import '../../core/network/api_exception.dart';
import '../../shared/models/classification.dart';
import 'study_repository.dart';

bool isMathSubject(Classification subject) {
  if (const {
    'math_grad',
    'highschool_math',
    'math',
  }.contains(subject.subjectId)) {
    return true;
  }
  final name = subject.subjectName.trim().toLowerCase();
  return name.contains('数学') ||
      const {
        '高数',
        '微积分',
        '线性代数',
        '概率论',
        '解析几何',
        'math',
        'mathematics',
      }.contains(name);
}

const practiceStrategies = {
  'targeted': '错题优先，再练新题',
  'sequential': '顺序练习',
  'random': '随机练习',
  'recent': '按录入时间',
  'mastery': '按错题掌握程度',
  'manual': '手动勾选题目',
  'chapter': '章节专项',
  'wrong': '错题重做',
  'due': '到期复习',
  'weak': '薄弱点专项',
};

String practiceStrategy(String requested, Classification subject) {
  final math = isMathSubject(subject);
  if (math && const {'sequential', 'due', 'weak'}.contains(requested)) {
    return 'targeted';
  }
  return practiceStrategies.containsKey(requested) ? requested : 'sequential';
}

String practiceError(Object e) {
  final message = describeError(e);
  if (message.contains('选题方式无效')) {
    return '当前电脑端不支持此选题方式，请更新电脑端或选择顺序练习。';
  }
  return message;
}

String practiceTitle(String? value, {DateTime? at}) {
  final title = value?.trim() ?? '';
  if (title.isNotEmpty) return title;
  final now = at ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(now.year % 100)}-${two(now.month)}.${two(now.day)}-${two(now.hour)}:${two(now.minute)}';
}

Future<int> startPractice(StudyRepository repo, StudyMap paper) async {
  final paperId =
      studyMap(
            await repo.post('papers', {
              ...paper,
              'title': practiceTitle(paper['title'] as String?),
            }),
          )['id']
          as int;
  final attempt = studyMap(
    await repo.post('attempts', {
      'paper_id': paperId,
      'client_id': studyClientId(),
    }),
  );
  await repo.cache("attempt:${attempt['id']}", attempt);
  return attempt['id'] as int;
}
