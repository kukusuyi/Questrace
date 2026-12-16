import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:questrace_flutter/features/study/study_repository.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late Dio api;
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute(
      'CREATE TABLE cache(scope TEXT,slot TEXT,data TEXT,dirty INTEGER,ready INTEGER,PRIMARY KEY(scope,slot))',
    );
    await db.execute(
      'CREATE TABLE asset(scope TEXT,url TEXT,path TEXT,PRIMARY KEY(scope,url))',
    );
    api = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
  });
  tearDown(() async {
    api.close();
    await db.close();
  });
  StudyRepository repository(String server, int user) =>
      StudyRepository(api, server, user, testDatabase: Future.value(db));
  StudyMap attempt() => {
    'id': 1,
    'paper_id': 1,
    'revision': 3,
    'status': 'draft',
    'elapsed_seconds': 60,
    'answers': <String, dynamic>{
      '12': {
        ...emptyStudyAnswer(),
        'text': '未联网的答案',
        'pages': [
          {
            'source_file_id': 9,
            'strokes': [
              {
                'width': 2,
                'color': '#000000',
                'points': [
                  {'x': .2, 'y': .3, 'pressure': .6},
                ],
              },
            ],
          },
        ],
      },
    },
    'paper': {'title': '离线试卷', 'items': <StudyMap>[]},
    'conflicts': <StudyMap>[],
  };
  test(
    'draft survives repository recreation and stays isolated by account and server',
    () async {
      final a = repository('server-a', 1);
      await a.saveLocal(attempt());
      final reopened = repository('server-a', 1);
      final restored = await reopened.loadAttempt(1);
      expect(restored['answers']['12']['text'], '未联网的答案');
      expect(
        restored['answers']['12']['pages'][0]['strokes'][0]['points'][0]['x'],
        .2,
      );
      expect((await reopened.cachedAttempts()).single['_dirty'], true);
      expect(await repository('server-a', 2).cached('attempt:1'), null);
      expect(await repository('server-b', 1).cached('attempt:1'), null);
    },
  );
  test(
    'reconciliation preserves drafts, other accounts and truncated history',
    () async {
      final repo = repository('server', 1), other = repository('server', 2);
      await repo.cache('attempt:1', attempt());
      await other.cache('attempt:1', attempt());
      await repo.saveLocal({...attempt(), 'id': 2});
      final local = await repo.cachedAttempts();
      final partial = List.generate(100, (i) => <String, dynamic>{'id': i + 3});
      expect(await repo.reconcileAttempts(partial, local), hasLength(2));
      final kept = await repo.reconcileAttempts([], local);
      expect(kept.single['id'], 2);
      expect(await repo.cached('attempt:1'), isNull);
      expect(await other.cached('attempt:1'), isNotNull);
    },
  );
  test('rename keeps offline answers and flags isolated by account', () async {
    final repo = repository('server', 1), other = repository('server', 2);
    await repo.cache('attempt:1', attempt(), dirty: true, ready: true);
    await other.cache('attempt:1', attempt());
    api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.method, 'PUT');
          expect(options.path, '/api/v1/study/papers/1/title');
          handler.resolve(
            Response(requestOptions: options, data: options.data),
          );
        },
      ),
    );
    await repo.renamePaper(1, '新名称');
    final saved = (await repo.cachedAttempts()).single;
    expect(saved['paper']['title'], '新名称');
    expect(saved['_dirty'], true);
    expect(saved['_offline_ready'], true);
    expect(saved['answers'], attempt()['answers']);
    expect((await other.cachedAttempts()).single['paper']['title'], '离线试卷');
  });
  test('only fully downloaded packages become offline ready', () async {
    final repo = repository('server', 1);
    final a = attempt();
    await repo.download(a);
    expect((await repo.cachedAttempts()).single['_offline_ready'], true);
    await repo.saveLocal(a);
    expect((await repo.cachedAttempts()).single['_offline_ready'], true);
    await expectLater(repo.removeDownload(1), throwsStateError);
  });
  test(
    'sync preserves local photo references while excluding them from server answers',
    () async {
      final repo = repository('server', 1), a = attempt();
      a['answers']['12']['_local_images'] = ['/local/photo.jpg'];
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final submitted = options.data as Map;
            expect(
              (submitted['answers']['12'] as Map).containsKey('_local_images'),
              false,
            );
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  ...jsonDecode(jsonEncode(a)) as Map<String, dynamic>,
                  'revision': 4,
                  'answers': submitted['answers'],
                },
              ),
            );
          },
        ),
      );
      final result = await repo.sync(a);
      expect(result['revision'], 4);
      expect(result['answers']['12']['_local_images'], ['/local/photo.jpg']);
    },
  );
  test('stale account cannot send any learning request', () async {
    final repo = StudyRepository(
      api,
      'server',
      1,
      testDatabase: Future.value(db),
      isCurrent: () => false,
    );
    await expectLater(repo.post('attempts', {}), throwsStateError);
  });
  test(
    'late sync never overwrites handwriting saved during the request',
    () async {
      final repo = repository('server', 1), sent = attempt();
      await repo.saveLocal(sent);
      api.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final newer = cloneStudy(sent);
            newer['answers']['12']['text'] = '新笔迹';
            await repo.saveLocal(newer);
            handler.resolve(
              Response(
                requestOptions: options,
                data: {...cloneStudy(sent), 'revision': 4},
              ),
            );
          },
        ),
      );
      await repo.sync(sent);
      final local = await repo.cached('attempt:1');
      expect(local['answers']['12']['text'], '新笔迹');
      expect(local['revision'], 4);
      expect((await repo.cachedAttempts()).single['_dirty'], true);
    },
  );
}
