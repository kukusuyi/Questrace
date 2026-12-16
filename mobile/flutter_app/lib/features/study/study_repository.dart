import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/network/api_client.dart';
import '../auth/auth_controller.dart';
import '../../core/config/effective_api_base_url.dart';
import '../../core/storage/auth_session_repository.dart';

typedef StudyMap = Map<String, dynamic>;
StudyMap studyMap(dynamic value) => Map<String, dynamic>.from(value as Map);
List<StudyMap> studyList(dynamic value) =>
    (value as List? ?? []).map(studyMap).toList();
StudyMap cloneStudy(StudyMap value) => studyMap(jsonDecode(jsonEncode(value)));
String studyClientId() => '${DateTime.now().microsecondsSinceEpoch}-$pid';
StudyMap emptyStudyAnswer() => {
  'text': '',
  'choices': <String>[],
  'pages': <StudyMap>[
    {'strokes': <StudyMap>[]},
  ],
  'image_ids': <int>[],
  'confidence': 'certain',
  'hinted': false,
  'flagged': false,
  'submitted': false,
};
const studyTypeLabels = {
  'single': '单选题',
  'multiple': '多选题',
  'fill': '填空题',
  'solution': '解答题',
};
const studyVerdicts = {
  'correct': '正确',
  'partial': '部分正确',
  'incorrect': '错误',
  'pending': '待复核',
};
const studyReasons = ['概念理解', '方法选择', '推理过程', '计算', '审题', '表达', '其他'];

/// 单题的题库字段（含答案确认状态）；读取失败时返回 null，不阻塞详情页渲染。
final studyQuestionProvider = FutureProvider.autoDispose.family<StudyMap?, int>(
  (ref, questionId) async {
    try {
      return studyMap(
        await ref.read(studyRepositoryProvider).get('questions/$questionId'),
      );
    } catch (_) {
      return null;
    }
  },
);

final studyRepositoryProvider = Provider<StudyRepository>((ref) {
  final auth = ref.watch(authSessionRepositoryProvider);
  final session = ref.watch(
    authControllerProvider.select((state) => state.session),
  );
  return StudyRepository(
    ref.watch(apiClientProvider),
    ref.watch(serverStorageKeyProvider),
    session?.userId ?? 0,
    isCurrent: () => auth.readSession()?.userId == session?.userId,
  );
});

// Photos on other questions are still local after submitting a single answer.
void keepLocalAssets(StudyMap current, StudyMap response) {
  response['_file_urls'] = current['_file_urls'];
  for (final entry in studyMap(current['answers']).entries) {
    final paths = (entry.value as Map)['_local_images'];
    final next = response['answers'][entry.key] as Map?;
    if (paths != null && next != null && next['submitted'] != true) {
      next['_local_images'] = paths;
    }
  }
}

class StudyRepository {
  StudyRepository(
    this.api,
    this.server,
    this.userId, {
    Future<Database>? testDatabase,
    this.isCurrent,
  }) : _testDatabase = testDatabase;
  final bool Function()? isCurrent;
  void checkAccount() {
    if (isCurrent != null && !isCurrent!()) throw StateError('学习账户已切换，请重新打开练习');
  }

  final Future<Database>? _testDatabase;
  final Dio api;
  final String server;
  final int userId;
  static Future<Database>? _database;
  String get scope => jsonEncode([server, userId]);
  Future<Database> get database => _testDatabase ?? (_database ??= _open());
  static Future<Database> _open() async {
    final dir = await getApplicationSupportDirectory();
    return openDatabase(
      '${dir.path}/study-offline.db',
      version: 1,
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE cache(scope TEXT NOT NULL,slot TEXT NOT NULL,data TEXT NOT NULL,dirty INTEGER NOT NULL DEFAULT 0,ready INTEGER NOT NULL DEFAULT 0,PRIMARY KEY(scope,slot))',
        );
        await db.execute(
          'CREATE TABLE asset(scope TEXT NOT NULL,url TEXT NOT NULL,path TEXT NOT NULL,PRIMARY KEY(scope,url))',
        );
      },
    );
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    checkAccount();
    return (await api.get('/api/v1/study/$path', queryParameters: query)).data;
  }

  Future<dynamic> post(String path, [dynamic data]) async {
    checkAccount();
    return (await api.post('/api/v1/study/$path', data: data ?? {})).data;
  }

  Future<StudyMap> solveQuestion(
    StudyMap input,
    CancelToken cancelToken,
  ) async {
    checkAccount();
    final response = await api.post(
      '/api/v1/ai/solve-question',
      data: input,
      cancelToken: cancelToken,
      options: Options(receiveTimeout: const Duration(minutes: 3)),
    );
    checkAccount();
    return studyMap(response.data);
  }

  Future<StudyMap> confirmAnswer(int questionId) async =>
      studyMap(await post('questions/$questionId/confirm-answer'));

  /// 软删除已选题，返回实际删除数量。
  Future<int> deleteQuestions(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final data = studyMap(await post('questions/delete', {'ids': ids}));
    return (data['deleted'] as num?)?.toInt() ?? 0;
  }

  Future<dynamic> put(String path, dynamic data) async {
    checkAccount();
    return (await api.put('/api/v1/study/$path', data: data)).data;
  }

  Future<void> renamePaper(int paperId, String title) async {
    final response = studyMap(
      await put('papers/$paperId/title', {'title': title}),
    );
    // Change only the title, including on unsynced attempts. Never replace
    // locally edited answers or clear dirty / downloaded flags.
    await (await database).transaction((tx) async {
      final rows = await tx.query(
        'cache',
        columns: ['slot', 'data'],
        where: 'scope=? AND slot LIKE ?',
        whereArgs: [scope, 'attempt:%'],
      );
      for (final row in rows) {
        final attempt = studyMap(jsonDecode(row['data'] as String));
        final paper = attempt['paper'] as Map?;
        if (paper == null || (attempt['paper_id'] ?? paper['id']) != paperId) {
          continue;
        }
        paper['title'] = response['title'];
        await tx.update(
          'cache',
          {'data': jsonEncode(attempt)},
          where: 'scope=? AND slot=?',
          whereArgs: [scope, row['slot']],
        );
      }
    });
  }

  /// 删除一条练习记录：服务端会连同作答、批改和空试卷一起清理，
  /// 同时移除本机缓存（包括离线下载）。
  Future<void> deleteAttempt(int id) async {
    checkAccount();
    await api.delete('/api/v1/study/attempts/$id');
    await (await database).delete(
      'cache',
      where: 'scope=? AND slot=?',
      whereArgs: [scope, 'attempt:$id'],
    );
  }

  Future<void> cache(
    String slot,
    dynamic data, {
    bool dirty = false,
    bool? ready,
  }) async {
    final db = await database;
    await db.transaction((tx) async {
      final old = await tx.query(
        'cache',
        where: 'scope=? AND slot=?',
        whereArgs: [scope, slot],
      );
      await tx.insert('cache', {
        'scope': scope,
        'slot': slot,
        'data': jsonEncode(data),
        'dirty': dirty ? 1 : 0,
        'ready': ready == null
            ? (old.isEmpty ? 0 : old.first['ready'])
            : ready
            ? 1
            : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<dynamic> cached(String slot) async {
    final rows = await (await database).query(
      'cache',
      where: 'scope=? AND slot=?',
      whereArgs: [scope, slot],
    );
    return rows.isEmpty ? null : jsonDecode(rows.first['data'] as String);
  }

  Future<List<StudyMap>> cachedAttempts() async {
    final rows = await (await database).query(
      'cache',
      where: 'scope=? AND slot LIKE ?',
      whereArgs: [scope, 'attempt:%'],
    );
    return rows.map((row) {
      final a = studyMap(jsonDecode(row['data'] as String));
      a['_offline_ready'] = row['ready'] == 1;
      a['_dirty'] = row['dirty'] == 1;
      return a;
    }).toList();
  }

  Future<List<StudyMap>> reconcileAttempts(
    List<StudyMap> remote,
    List<StudyMap> local,
  ) async {
    // The API returns at most 100 rows. An omitted older ID may still exist.
    if (remote.length >= 100 || remote.any((a) => a['id'] is! int)) {
      return local;
    }
    final ids = remote.map((a) => a['id']).toSet();
    final stale = local.where(
      (a) => a['_dirty'] == false && !ids.contains(a['id']),
    );
    if (stale.isEmpty) return local;
    checkAccount();
    final batch = (await database).batch();
    for (final a in stale) {
      batch.delete(
        'cache',
        where: 'scope=? AND slot=? AND dirty=0',
        whereArgs: [scope, "attempt:${a['id']}"],
      );
    }
    await batch.commit(noResult: true);
    return cachedAttempts();
  }

  Future<StudyMap> loadAttempt(int id) async {
    final local = await cached('attempt:$id');
    if (local != null) {
      final rows = await (await database).query(
        'cache',
        where: 'scope=? AND slot=?',
        whereArgs: [scope, 'attempt:$id'],
      );
      if (rows.isNotEmpty && rows.first['dirty'] == 1) return studyMap(local);
    }
    try {
      final a = studyMap(await get('attempts/$id'));
      if (local != null) a['_file_urls'] = studyMap(local)['_file_urls'];
      await prepareFileURLs(a);
      await cache('attempt:$id', a);
      return a;
    } catch (e) {
      if (e is DioException &&
          e.requestOptions.path == '/api/v1/study/attempts/$id' &&
          e.response?.statusCode == 404) {
        await (await database).delete(
          'cache',
          where: 'scope=? AND slot=? AND dirty=0',
          whereArgs: [scope, 'attempt:$id'],
        );
        rethrow;
      }
      if (local != null) return studyMap(local);
      rethrow;
    }
  }

  Future<void> saveLocal(StudyMap a) async =>
      cache('attempt:${a['id']}', a, dirty: true);
  Future<StudyMap> sync(StudyMap a, {int resolveConflictId = 0}) async {
    final answers = cloneStudy(studyMap(a['answers']));
    for (final entry in answers.values) {
      (entry as Map).remove('_local_images');
    }
    final response = studyMap(
      await put('attempts/${a['id']}', {
        'revision': a['revision'],
        'answers': answers,
        'elapsed_seconds': a['elapsed_seconds'],
        'resolve_conflict_id': resolveConflictId,
      }),
    );
    keepLocalAssets(a, response);
    final slot = 'attempt:${response['id']}';
    await (await database).transaction((tx) async {
      final rows = await tx.query(
        'cache',
        where: 'scope=? AND slot=?',
        whereArgs: [scope, slot],
      );
      final local = rows.isEmpty
          ? null
          : studyMap(jsonDecode(rows.first['data'] as String));
      final newer =
          local != null &&
          local['status'] == 'draft' &&
          jsonEncode(local['answers']) != jsonEncode(a['answers']);
      final saved = newer ? local : response;
      if (newer) {
        saved['revision'] = response['revision'];
        saved['conflicts'] = response['conflicts'];
        saved['grades'] = response['grades'];
        saved['grade_history'] = response['grade_history'];
      }
      await tx.insert('cache', {
        'scope': scope,
        'slot': slot,
        'data': jsonEncode(saved),
        'dirty': newer ? 1 : 0,
        'ready': rows.isEmpty ? 0 : rows.first['ready'],
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return response;
  }

  Future<void> download(StudyMap a) async {
    // Mark complete only after every asset has been persisted successfully.
    final slot = 'attempt:${a['id']}';
    if (await cached(slot) == null) await cache(slot, a);
    await (await database).update(
      'cache',
      {'ready': 0},
      where: 'scope=? AND slot=?',
      whereArgs: [scope, slot],
    );
    await prepareFileURLs(a);
    for (final q in studyList(a['paper']['items'])) {
      final url = (q['source_image_url'] ?? '') as String;
      if (url.isNotEmpty) await _downloadAsset(url);
      for (final region in studyList(q['source_regions'])) {
        final url = studyMap(a['_file_urls'])['${region['file_id']}'] as String;
        await _downloadAsset(url);
      }
    }
    await (await database).transaction((tx) async {
      final rows = await tx.query(
        'cache',
        where: 'scope=? AND slot=?',
        whereArgs: [scope, slot],
      );
      final current = studyMap(jsonDecode(rows.first['data'] as String));
      current['_file_urls'] = a['_file_urls'];
      await tx.update(
        'cache',
        {'data': jsonEncode(current), 'ready': 1},
        where: 'scope=? AND slot=?',
        whereArgs: [scope, slot],
      );
    });
  }

  Future<void> prepareFileURLs(StudyMap a) async {
    final urls = a['_file_urls'] == null
        ? <String, dynamic>{}
        : studyMap(a['_file_urls']);
    for (final q in studyList(a['paper']['items'])) {
      for (final r in studyList(q['source_regions'])) {
        final id = '${r['file_id']}';
        if (!urls.containsKey(id)) {
          final f = studyMap(await get('files/$id'));
          urls[id] = f['url'];
        }
      }
    }
    a['_file_urls'] = urls;
  }

  Future<void> _downloadAsset(String url) async {
    checkAccount();
    if (await assetPath(url) != null) return;
    final base = Uri.parse(api.options.baseUrl), resolved = base.resolve(url);
    if (base.scheme != resolved.scheme ||
        base.host != resolved.host ||
        base.port != resolved.port) {
      throw StateError('资料地址与当前学习服务不一致');
    }
    final response = await api.get<List<int>>(
      resolved.toString(),
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty) throw StateError('资料图片下载不完整');
    final dir = await getApplicationSupportDirectory();
    final assets = Directory('${dir.path}/study-assets');
    await assets.create(recursive: true);
    final target = File('${assets.path}/${studyClientId()}.img');
    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(target.path);
    final db = await database;
    final old = await db.query(
      'asset',
      where: 'scope=? AND url=?',
      whereArgs: [scope, url],
    );
    await db.insert('asset', {
      'scope': scope,
      'url': url,
      'path': target.path,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (old.isNotEmpty) {
      final f = File(old.first['path'] as String);
      if (await f.exists()) await f.delete();
    }
  }

  Future<String?> assetPath(String url) async {
    final rows = await (await database).query(
      'asset',
      where: 'scope=? AND url=?',
      whereArgs: [scope, url],
    );
    if (rows.isEmpty) return null;
    final path = rows.first['path'] as String;
    return await File(path).exists() ? path : null;
  }

  Future<String> stageImage(Uint8List bytes) async {
    final dir = await getApplicationSupportDirectory();
    final assets = Directory('${dir.path}/study-photos');
    await assets.create(recursive: true);
    final file = File('${assets.path}/${studyClientId()}.jpg');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<int> uploadBytes(
    Uint8List bytes,
    String name, {
    bool document = false,
  }) async {
    checkAccount();
    final data = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: name),
    });
    final response = await api.post(
      document ? '/api/v1/files/documents' : '/api/v1/files/images',
      data: data,
      options: Options(
        sendTimeout: const Duration(minutes: 3),
        receiveTimeout: const Duration(minutes: 3),
      ),
    );
    return (response.data['image_id'] as num).toInt();
  }

  Future<Uint8List> imageBytes(String url) async {
    var path = await assetPath(url);
    if (path == null) {
      await _downloadAsset(url);
      path = await assetPath(url);
    }
    return File(path!).readAsBytes();
  }

  Future<void> removeDownload(int id) async {
    final a = await cached('attempt:$id');
    if (a == null) return;
    final rows = await (await database).query(
      'cache',
      where: 'scope=? AND slot=?',
      whereArgs: [scope, 'attempt:$id'],
    );
    if (rows.isNotEmpty && rows.first['dirty'] == 1) {
      throw StateError('请先同步本机答案，再移除下载');
    }
    await (await database).delete(
      'cache',
      where: 'scope=? AND slot=?',
      whereArgs: [scope, 'attempt:$id'],
    );
  }
}
