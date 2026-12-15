import 'package:drift/drift.dart' show Value;
import 'package:briksban/data/database.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = TaskRepository(db);
  });
  tearDown(() => db.close());

  test('create ustawia isDirty, version 0 i updatedAt w UTC', () async {
    final id = await repo.createTask(title: ' A ', dueDate: DateTime(2026, 12, 9, 15));
    final t = (await repo.getTask(id))!;
    expect(t.title, 'A');
    expect(t.isDirty, isTrue);
    expect(t.version, 0);
    expect(t.updatedAt.isUtc || t.updatedAt.difference(DateTime.now()).abs().inMinutes < 1, isTrue);
    expect(t.dueDate, DateTime(2026, 12, 9));
  });

  test('update, move, delete podbijają updatedAt i isDirty', () async {
    final id = await repo.createTask(title: 'A');
    Future<void> clean() => (db.update(db.tasks)
          ..where((t) => t.id.equals(id)))
        .write(const TasksCompanion(isDirty: Value(false)));
    var prev = (await repo.getTask(id))!.updatedAt;
    Future<Task> step(Future<void> Function() f) async {
      await clean();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await f();
      final t = (await repo.getTask(id))!;
      expect(t.isDirty, isTrue);
      expect(t.updatedAt.isAfter(prev), isTrue);
      prev = t.updatedAt;
      return t;
    }

    final t = await step(() async => repo.updateTask(
        (await repo.getTask(id))!.copyWith(title: 'B', priority: TaskPriority.p1)));
    expect(t.title, 'B');
    expect((await step(() => repo.moveTask(id, TaskStatus.done))).status, TaskStatus.done);
    expect((await step(() => repo.deleteTask(id))).isDeleted, isTrue);
  });

  test('watchTasks pomija usunięte i sortuje; pendingCount', () async {
    final a = await repo.createTask(title: 'b', priority: TaskPriority.p4);
    await repo.createTask(title: 'a', priority: TaskPriority.p1, dueDate: DateTime(2026, 1, 2));
    await repo.createTask(title: 'z', priority: TaskPriority.p1);
    final gone = await repo.createTask(title: 'x');
    await repo.deleteTask(gone);
    expect((await repo.watchTasks().first).map((t) => t.title), ['a', 'z', 'b']);
    expect(await repo.watchPendingCount().first, 4); // usunięte też czeka na sync
    await repo.deleteTask(a);
    expect((await repo.watchTasks().first).length, 2);
  });

  test('localChanges emituje po zapisie', () async {
    final f = expectLater(repo.localChanges, emits(null));
    await repo.createTask(title: 'A');
    await f;
  });

  test('świeża baza ma 3 czyste kategorie startowe', () async {
    final cats = await repo.watchCategories().first;
    expect(cats.map((c) => c.name), ['Dom', 'Praca', 'Zakupy']);
    expect(cats.every((c) => !c.isDirty && c.version == 0), isTrue);
    expect(cats.map((c) => c.id), containsAll([seedCategoryIds.dom, seedCategoryIds.praca, seedCategoryIds.zakupy]));
    expect(await repo.watchPendingCount().first, 0);
  });

  test('CRUD kategorii; pendingCount i localChanges obejmują kategorie', () async {
    final f = expectLater(repo.localChanges, emits(null));
    final id = await repo.createCategory(name: ' sport ', icon: CategoryIcon.sport, color: '#FF4D8D');
    await f;
    expect(await repo.watchPendingCount().first, 1);
    final c = (await repo.watchCategories().first).firstWhere((c) => c.id == id);
    expect(c.name, 'sport');
    expect(c.isDirty, isTrue);
    await repo.updateCategory(c.copyWith(name: ' Ćwiczenia ', color: const Value(null)));
    final u = (await repo.watchCategories().first).firstWhere((c) => c.id == id);
    expect((u.name, u.color), ('Ćwiczenia', null));
    await repo.deleteCategory(id);
    expect((await repo.watchCategories().first).any((c) => c.id == id), isFalse);
  });

  test('deleteCategory czyści categoryId i brudzi zadania (także usunięte)', () async {
    final cat = await repo.createCategory(name: 'X', icon: CategoryIcon.code);
    final a = await repo.createTask(title: 'a', categoryId: cat);
    final gone = await repo.createTask(title: 'gone', categoryId: cat);
    await repo.deleteTask(gone);
    final other = await repo.createTask(title: 'o', categoryId: seedCategoryIds.dom);
    expect(await repo.countTasksInCategory(cat), 1);
    await (db.update(db.tasks)).write(const TasksCompanion(isDirty: Value(false)));
    await repo.deleteCategory(cat);
    for (final id in [a, gone]) {
      final t = (await repo.getTask(id))!;
      expect((t.categoryId, t.isDirty), (null, true));
    }
    final o = (await repo.getTask(other))!;
    expect((o.categoryId, o.isDirty), (seedCategoryIds.dom, false));
  });

  test('niezmiennik postępu', () async {
    final done = await repo.createTask(title: 'd', status: TaskStatus.done, progress: 40);
    expect((await repo.getTask(done))!.progress, 100);
    expect((await repo.getTask(await repo.createTask(title: 'n', status: TaskStatus.done)))!.progress, isNull);
    await expectLater(repo.setProgress(done, 50), throwsStateError);
    await repo.setProgress(done, 100);
    expect((await repo.getTask(done))!.status, TaskStatus.done);
    await expectLater(repo.setProgress(done, 101), throwsA(isA<ValidationException>()));
    await expectLater(repo.createTask(title: 'x', progress: -1), throwsA(isA<ValidationException>()));

    final id = await repo.createTask(title: 'p', progress: 40);
    await repo.setProgress(id, 100); // status bez zmian
    expect((await repo.getTask(id))!.status, TaskStatus.plan);
    await repo.setProgress(id, 40);
    await repo.moveTask(id, TaskStatus.inProgress);
    await repo.moveTask(id, TaskStatus.plan);
    expect((await repo.getTask(id))!.progress, 40);
    await repo.moveTask(id, TaskStatus.done);
    expect((await repo.getTask(id))!.progress, 100);
    await repo.moveTask(id, TaskStatus.inProgress, progress: 70);
    expect((await repo.getTask(id))!.progress, 70);
    await repo.updateTask((await repo.getTask(id))!.copyWith(status: TaskStatus.done));
    expect((await repo.getTask(id))!.progress, 100);
  });

  test('updateTask zapisuje categoryId i progress', () async {
    final id = await repo.createTask(title: 'a');
    await repo.updateTask((await repo.getTask(id))!
        .copyWith(categoryId: Value(seedCategoryIds.praca), progress: const Value(30)));
    final t = (await repo.getTask(id))!;
    expect((t.categoryId, t.progress), (seedCategoryIds.praca, 30));
  });

  test('purgeOldDone: soft delete tylko Done starszych niż 72 h', () async {
    final now = DateTime.utc(2026, 12, 10, 12);
    Future<String> mk(TaskStatus st, Duration age) async {
      final id = await repo.createTask(title: '$st $age', status: st);
      await (db.update(db.tasks)..where((t) => t.id.equals(id)))
          .write(TasksCompanion(updatedAt: Value(now.subtract(age)), isDirty: const Value(false)));
      return id;
    }

    final oldDone = await mk(TaskStatus.done, const Duration(hours: 73));
    final freshDone = await mk(TaskStatus.done, const Duration(hours: 71));
    final oldPlan = await mk(TaskStatus.plan, const Duration(days: 10));
    final oldProgress = await mk(TaskStatus.inProgress, const Duration(days: 10));

    var emitted = 0;
    final sub = repo.localChanges.listen((_) => emitted++);
    expect(await repo.purgeOldDone(now: now), 1);
    await Future<void>.delayed(Duration.zero);
    expect(emitted, 1);

    final purged = (await repo.getTask(oldDone))!;
    expect((purged.isDeleted, purged.isDirty, purged.updatedAt), (true, true, now));
    for (final id in [freshDone, oldPlan, oldProgress]) {
      final t = (await repo.getTask(id))!;
      expect((t.isDeleted, t.isDirty), (false, false), reason: t.title);
    }

    expect(await repo.purgeOldDone(now: now), 0); // drugi raz nic, bez emisji
    await Future<void>.delayed(Duration.zero);
    expect(emitted, 1);
    await sub.cancel();
  });

  test('migracja v2 -> v3 mapuje stare priorytety (E5.2)', () async {
    final id = await repo.createTask(title: 'stary');
    for (final (old, want) in [('high', TaskPriority.p1), ('medium', TaskPriority.p3), ('low', TaskPriority.p4)]) {
      await db.customStatement('UPDATE tasks SET priority = ? WHERE id = ?', [old, id]);
      await db.customStatement(legacyPriorityMigration);
      expect((await repo.getTask(id))!.priority, want, reason: old);
    }
    await db.customStatement("UPDATE tasks SET priority = 'p5' WHERE id = ?", [id]);
    await db.customStatement(dropP5Migration);
    expect((await repo.getTask(id))!.priority, TaskPriority.p4); // E6.1
  });

  test('K01: zmiana w tle -> TaskConflict; usunięte -> current.isDeleted; base null nadpisuje', () async {
    final id = await repo.createTask(title: 'a');
    final base = (await repo.getTask(id))!;
    await repo.updateTask(base.copyWith(title: 'w tle'));
    await expectLater(repo.updateTask(base.copyWith(title: 'moje'), base: base),
        throwsA(isA<TaskConflict>().having((e) => e.current!.title, 'title', 'w tle')));
    expect((await repo.getTask(id))!.title, 'w tle');

    // sama zmiana version/rewizji (np. potwierdzenie sync) nie jest konfliktem
    final fresh = (await repo.getTask(id))!;
    await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(const TasksCompanion(version: Value(7)));
    await repo.updateTask(fresh.copyWith(title: 'ok'), base: fresh);
    expect((await repo.getTask(id))!.title, 'ok');

    final b2 = (await repo.getTask(id))!;
    await repo.deleteTask(id);
    await expectLater(repo.updateTask(b2.copyWith(title: 'x'), base: b2),
        throwsA(isA<TaskConflict>().having((e) => e.current!.isDeleted, 'isDeleted', true)));
    await repo.updateTask(b2.copyWith(title: 'wskrzeszone'), base: null); // przywraca tombstone
    final t = (await repo.getTask(id))!;
    expect((t.title, t.isDeleted), ('wskrzeszone', false));
  });

  test('K01: kategorie', () async {
    final id = await repo.createCategory(name: 'k', icon: CategoryIcon.code);
    final base = (await repo.watchCategories().first).firstWhere((c) => c.id == id);
    await repo.updateCategory(base.copyWith(name: 'w tle'));
    await expectLater(repo.updateCategory(base.copyWith(name: 'moje'), base: base),
        throwsA(isA<CategoryConflict>()));
    await repo.updateCategory(base.copyWith(name: 'nadpis'), base: null);
    final cur = (await repo.watchCategories().first).firstWhere((c) => c.id == id);
    await repo.deleteCategory(id);
    await expectLater(repo.updateCategory(cur.copyWith(name: 'x'), base: cur),
        throwsA(isA<CategoryConflict>().having((e) => e.current!.isDeleted, 'isDeleted', true)));
  });

  test('K04: CHECK Drift odrzuca done z progress 50; setProgress na done <100 to StateError', () async {
    final id = await repo.createTask(title: 'd', status: TaskStatus.done);
    await expectLater(
        db.customStatement('UPDATE tasks SET progress = 50 WHERE id = ?', [id]), throwsA(anything));
    await expectLater(db.customStatement('UPDATE tasks SET progress = 101, status = ? WHERE id = ?', ['plan', id]),
        throwsA(anything));
    await expectLater(repo.setProgress(id, 50), throwsStateError);
  });

  test('S01: walidacja', () async {
    Matcher bad() => throwsA(isA<ValidationException>());
    await expectLater(repo.createTask(title: '   '), bad());
    await expectLater(repo.createTask(title: 'x' * 201), bad());
    final id = await repo.createTask(title: 'x' * 200);
    await expectLater(repo.updateTask((await repo.getTask(id))!.copyWith(title: '')), bad());
    await expectLater(repo.createCategory(name: '', icon: CategoryIcon.code), bad());
    await expectLater(repo.createCategory(name: 'x' * 41, icon: CategoryIcon.code), bad());
    await expectLater(repo.createCategory(name: 'k', icon: CategoryIcon.code, color: 'red'), bad());
    await expectLater(repo.createCategory(name: 'k', icon: CategoryIcon.code, color: '#12345'), bad());
    final c = (await repo.watchCategories().first).first;
    await expectLater(repo.updateCategory(c.copyWith(color: const Value('#GGGGGG'))), bad());
    expect(ValidationException('abc').toString(), 'abc');
  });

  test('K03: purge ustawia autoPurge, każda późniejsza edycja je zdejmuje', () async {
    final now = DateTime.utc(2026, 12, 10, 12);
    final id = await repo.createTask(title: 'd', status: TaskStatus.done);
    await (db.update(db.tasks)..where((t) => t.id.equals(id)))
        .write(TasksCompanion(updatedAt: Value(now.subtract(const Duration(hours: 80)))));
    expect(await repo.purgeOldDone(now: now), 1);
    expect((await repo.getTask(id))!.autoPurge, isTrue);
    await repo.updateTask((await repo.getTask(id))!.copyWith(isDeleted: false));
    final t = (await repo.getTask(id))!;
    expect((t.autoPurge, t.isDeleted), (false, false));
  });

  test('dispose zamyka localChanges', () async {
    final done = expectLater(repo.localChanges, emitsDone);
    await repo.dispose();
    await done;
    await repo.createTask(title: 'po dispose'); // bez wyjątku
  });

  test('migracja v4 -> v5 dodaje kolumny i CHECK-i', () async {
    final old = AppDatabase(NativeDatabase.memory(setup: (raw) {
      raw.execute('CREATE TABLE categories (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, color TEXT NULL, '
          'updated_at TEXT NOT NULL, is_deleted INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 0, is_dirty INTEGER NOT NULL DEFAULT 1)');
      raw.execute('CREATE TABLE tasks (id TEXT NOT NULL PRIMARY KEY, title TEXT NOT NULL, description TEXT NOT NULL DEFAULT \'\', '
          'status TEXT NOT NULL, priority TEXT NOT NULL, due_date TEXT NULL, category_id TEXT NULL REFERENCES categories(id), progress INTEGER NULL, '
          'updated_at TEXT NOT NULL, is_deleted INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 0, is_dirty INTEGER NOT NULL DEFAULT 1)');
      raw.execute('CREATE TABLE key_values (key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL)');
      raw.execute("INSERT INTO tasks (id, title, status, priority, progress, updated_at) VALUES ('t', 'T', 'done', 'p1', 50, '2026-01-01T00:00:00.000Z')");
      raw.execute('PRAGMA user_version = 4');
    }));
    addTearDown(old.close);
    final t = await (old.select(old.tasks)).getSingle();
    expect((t.progress, t.localRevision, t.autoPurge), (100, 0, false));
    await expectLater(old.customStatement("UPDATE tasks SET progress = 50 WHERE id = 't'"), throwsA(anything));
  });
}
