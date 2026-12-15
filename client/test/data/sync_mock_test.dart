import 'dart:convert';

import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const url = 'http://test';

void main() {
  late AppDatabase db;
  late TaskRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = TaskRepository(db);
  });
  tearDown(() => db.close());

  Future<void> setKv(String k, String v) =>
      db.into(db.keyValues).insertOnConflictUpdate(KeyValuesCompanion.insert(key: k, value: v));

  Future<void> markSynced() async {
    await setKv('cursor_url', url);
    await setKv('cursor', '5');
    await setKv('db_epoch', 'e1');
  }

  http.Response json(Map<String, dynamic> m) =>
      http.Response(jsonEncode(m), 200, headers: {'content-type': 'application/json'});

  Map<String, dynamic> resp({List applied = const [], List changes = const [], bool full = false}) => {
        'category_applied': [],
        'category_conflicts': [],
        'category_changes': [],
        'applied': applied,
        'conflicts': [],
        'changes': changes,
        'cursor': 9,
        'db_epoch': 'e1',
        'full_resync': full,
      };

  test('K02: edycja w trakcie HTTP zostaje dirty z nową treścią', () async {
    await markSynced();
    final id = await repo.createTask(title: 'stary');
    final sync = SyncService(db, repo,
        serverUrl: url,
        client: MockClient((req) async {
          await repo.updateTask((await repo.getTask(id))!.copyWith(title: 'nowy'));
          return json(resp(applied: [
            {'id': id, 'version': 1}
          ]));
        }));
    addTearDown(sync.dispose);
    await sync.syncNow();
    final t = (await repo.getTask(id))!;
    expect((t.title, t.isDirty, t.version), ('nowy', true, 1));
  });

  test('K02: bez edycji applied czyści dirty', () async {
    await markSynced();
    final id = await repo.createTask(title: 'a');
    final sync = SyncService(db, repo,
        serverUrl: url,
        client: MockClient((_) async => json(resp(applied: [
              {'id': id, 'version': 1}
            ]))));
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect((await repo.getTask(id))!.isDirty, isFalse);
  });

  test('K05: full_resync oznacza brakujące rekordy jako dirty, version 0, i wysyła je od razu', () async {
    await markSynced();
    final id = await repo.createTask(title: 'lokalne');
    await (db.update(db.tasks)..where((t) => t.id.equals(id)))
        .write(const TasksCompanion(isDirty: Value(false), version: Value(4)));
    final bodies = <Map<String, dynamic>>[];
    final sync = SyncService(db, repo,
        serverUrl: url,
        client: MockClient((req) async {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          bodies.add(b);
          if (bodies.length == 1) return json(resp(full: true));
          return json(resp(applied: [
            for (final c in b['changes'] as List) {'id': c['id'], 'version': 1}
          ]));
        }));
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect(bodies.length, 2);
    expect(bodies[0]['db_epoch'], 'e1');
    final sent = (bodies[1]['changes'] as List).single as Map;
    expect((sent['id'], sent['base_version']), (id, 0));
    final t = (await repo.getTask(id))!;
    expect((t.version, t.isDirty), (1, false));
  });

  test('K05: zmiana adresu wysyła since 0 bez db_epoch', () async {
    await markSynced();
    Map<String, dynamic>? body;
    final sync = SyncService(db, repo,
        serverUrl: 'http://inny',
        client: MockClient((req) async {
          body ??= jsonDecode(req.body) as Map<String, dynamic>;
          return json(resp());
        }));
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect((body!['since'], body!['db_epoch']), (0, null));
  });

  test('purge po sync także offline; dispose nie pisze do notifiera', () async {
    await markSynced();
    final id = await repo.createTask(title: 'd', status: TaskStatus.done);
    await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(TasksCompanion(
        updatedAt: Value(DateTime.now().toUtc().subtract(const Duration(hours: 80)))));
    final sync = SyncService(db, repo,
        serverUrl: url, client: MockClient((_) async => throw http.ClientException('offline')));
    await sync.syncNow();
    expect(sync.status.value.phase, SyncPhase.offline);
    final t = (await repo.getTask(id))!;
    expect((t.isDeleted, t.autoPurge), (true, true));
    sync.dispose();
    await sync.syncNow(); // po dispose bez wyjątku
  });
}
