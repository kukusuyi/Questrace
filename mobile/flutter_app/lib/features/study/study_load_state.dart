import 'package:dio/dio.dart';
import '../../core/network/api_exception.dart';
import 'study_repository.dart';

enum StudyIssueKind {
  unsupported,
  authentication,
  permission,
  network,
  server,
  data,
}

class StudyLoadIssue {
  const StudyLoadIssue(this.kind, this.message);
  final StudyIssueKind kind;
  final String message;

  factory StudyLoadIssue.fromError(Object error) {
    final status = error is DioException
        ? error.response?.statusCode ??
              (error.error is ApiException
                  ? (error.error as ApiException).statusCode
                  : null)
        : error is ApiException
        ? error.statusCode
        : null;
    if (status == 404 || status == 405) {
      return const StudyLoadIssue(
        StudyIssueKind.unsupported,
        '当前服务尚未提供新版题库和练习接口，请更新电脑端或服务端后重试。',
      );
    }
    if (status == 401) {
      return const StudyLoadIssue(
        StudyIssueKind.authentication,
        '登录已过期，请重新登录。',
      );
    }
    if (status == 403) {
      return const StudyLoadIssue(StudyIssueKind.permission, '当前账户或设备没有访问权限。');
    }
    if (error is DioException &&
        [
          DioExceptionType.connectionError,
          DioExceptionType.connectionTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.sendTimeout,
        ].contains(error.type)) {
      return const StudyLoadIssue(
        StudyIssueKind.network,
        '暂时无法连接学习服务，请检查网络和服务地址后重试。',
      );
    }
    if (status != null && status >= 500) {
      return const StudyLoadIssue(StudyIssueKind.server, '学习服务暂时未能完成请求，请稍后重试。');
    }
    return const StudyLoadIssue(StudyIssueKind.data, '学习数据暂未读取完成，请重试。');
  }
}

class StudyFetch {
  const StudyFetch({this.value, this.issue});
  final dynamic value;
  final StudyLoadIssue? issue;
  bool get succeeded => issue == null;
  static Future<StudyFetch> capture(Future<dynamic> Function() request) async {
    try {
      return StudyFetch(value: await request());
    } catch (error) {
      return StudyFetch(issue: StudyLoadIssue.fromError(error));
    }
  }
}

StudyMap normalizeStudyReport(dynamic raw) {
  if (raw != null && raw is! Map) {
    throw const FormatException('Invalid study report');
  }
  final data = raw == null ? <String, dynamic>{} : studyMap(raw);
  return {
    for (final key in [
      'attempts',
      'correct',
      'partial',
      'incorrect',
      'pending',
      'due',
    ])
      key: (data[key] as num?)?.toInt() ?? 0,
    if (data['question_count'] is num)
      'question_count': (data['question_count'] as num).toInt(),
    for (final key in ['subjects', 'chapters', 'knowledge', 'trend'])
      key: studyList(data[key]),
    'reasons': data['reasons'] == null
        ? <String, dynamic>{}
        : studyMap(data['reasons']),
  };
}
