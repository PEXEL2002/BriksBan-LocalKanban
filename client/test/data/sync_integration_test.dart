import 'dart:io';

import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

final apiUrl = Platform.environment['API_URL'] ?? 'http://localhost:8000';

class Device {
  Device() {
    db = AppDatabase(NativeDatabase.memory());
    repo = TaskRepository(db);
    sync = SyncService(db, repo);
  }
  late final AppDatabase db;
  late final TaskRepository repo;
  late final SyncService sync;

  void useServer() => sync.serverUrl = apiUrl;
  Future<void> close() => db.close();
}

Future<bool> serverUp() async {
  try {
    final r = await http.get(Uri.parse('$apiUrl/health')).timeout(const Duration(seconds: 3));
    return r.statusCode == 200;
  } catch (_) {
    return false;
  }
}

Future<void> pause() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late bool up;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true; // in-memory, osobne bazy
  setUpAll(() async => up = await serverUp());

  void live(String name, Future<void> Function() body) =>
      test(name, () async {
        if (!up) markTestSkipped('API $apiUrl nie odpowiada');
        if (up) await body();
      });

  live('offline -> pending > 0 -> sync -> pending 0', () async {
    final d = Device();
    addTearDown(d.close);
    d.sync.serverUrl = 'http://127.0.0.1:1';
    final id = await d.repo.createTask(title: 'offline ${DateTime.now().microsecondsSinceEpoch}');
    final r = await d.sync.syncNow();
    expect(d.sync.status.value.phase, SyncPhase.offline);
    expect(r.pushed, 0);
    expect(await d.repo.watchPendingCount().first, greaterThan(0));

    d.useServer();
    await d.sync.syncNow();
    expect(d.sync.status.value.phase, SyncPhase.ok);
    // Serwer jest wspólny: pełne pobranie może dać tombstone'y auto-purge cudzych starych Done (K03),
    // więc sprawdzamy własny rekord, nie globalny licznik oczekujących.
    expect((await d.repo.getTask(id))!.isDirty, isFalse);
    expect((await d.repo.getTask(id))!.version, 1);
  });

  Future<(Device, Device, String)> twoDevices() async {
    final a = Device(), b = Device();
    addTearDown(a.close);
    addTearDown(b.close);
    a.useServer();
    b.useServer();
    final id = await a.repo.createTask(title: 'start ${DateTime.now().microsecondsSinceEpoch}');
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect((await b.repo.getTask(id))!.title, startsWith('start'));
    return (a, b, id);
  }

  Future<void> expectSame(Device a, Device b, String id) async {
    await a.sync.syncNow();
    await b.sync.syncNow();
    await a.sync.syncNow();
    final ta = (await a.repo.getTask(id))!, tb = (await b.repo.getTask(id))!;
    expect(ta, tb.copyWith(localRevision: ta.localRevision)); // rewizja jest lokalna
    expect(ta.isDirty, isFalse);
  }

  live('konflikt: nowszy updated_at (B) wygrywa, bazy zbieżne', () async {
    final (a, b, id) = await twoDevices();
    await a.repo.updateTask((await a.repo.getTask(id))!.copyWith(title: 'od A'));
    await pause();
    await b.repo.updateTask((await b.repo.getTask(id))!.copyWith(title: 'od B'));
    await a.sync.syncNow();
    final r = await b.sync.syncNow();
    expect(r.conflicts, greaterThanOrEqualTo(1)); // + ewentualne konflikty purge cudzych rekordów
    expect((await b.repo.getTask(id))!.title, 'od B');
    await expectSame(a, b, id);
    expect((await a.repo.getTask(id))!.title, 'od B');
  });

  live('konflikt: nowszy updated_at (A) wygrywa mimo późniejszej sync B', () async {
    final (a, b, id) = await twoDevices();
    await b.repo.updateTask((await b.repo.getTask(id))!.copyWith(title: 'od B'));
    await pause();
    await a.repo.updateTask((await a.repo.getTask(id))!.copyWith(title: 'od A'));
    await a.sync.syncNow();
    final r = await b.sync.syncNow();
    expect(r.conflicts, greaterThanOrEqualTo(1)); // + ewentualne konflikty purge cudzych rekordów
    expect((await b.repo.getTask(id))!.title, 'od A'); // server_won nadpisuje B
    await expectSame(a, b, id);
    expect((await a.repo.getTask(id))!.title, 'od A');
  });

  live('usunięcie propaguje się na drugie urządzenie', () async {
    final (a, b, id) = await twoDevices();
    await a.repo.deleteTask(id);
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect((await b.repo.getTask(id))!.isDeleted, isTrue);
    expect((await b.repo.watchTasks().first).any((t) => t.id == id), isFalse);
  });

  live('seed: dwie świeże bazy po sync mają 3 kategorie startowe, version 1', () async {
    final a = Device(), b = Device();
    addTearDown(a.close);
    addTearDown(b.close);
    for (final d in [a, b]) {
      d.useServer();
      await d.sync.syncNow();
      final ids = [seedCategoryIds.dom, seedCategoryIds.praca, seedCategoryIds.zakupy];
      final seeds = (await d.db.select(d.db.categories).get()).where((c) => ids.contains(c.id));
      expect(seeds.length, 3);
      expect(seeds.every((c) => c.version >= 1 && !c.isDirty), isTrue);
      expect(await d.repo.watchPendingCount().first, 0);
    }
  });

  live('kategoria + zadanie z category_id i progress: A -> B', () async {
    final a = Device(), b = Device();
    addTearDown(a.close);
    addTearDown(b.close);
    a.useServer();
    b.useServer();
    final cat = await a.repo.createCategory(name: 'k${DateTime.now().microsecondsSinceEpoch}', icon: CategoryIcon.study, color: '#5B8CFF');
    final id = await a.repo.createTask(title: 'z kategorią', categoryId: cat, progress: 45);
    await a.sync.syncNow(); // kategoria i zadanie w jednym żądaniu
    expect(await a.repo.watchPendingCount().first, 0);
    await b.sync.syncNow();
    final t = (await b.repo.getTask(id))!;
    expect((t.categoryId, t.progress), (cat, 45));
    final c = (await b.repo.watchCategories().first).firstWhere((c) => c.id == cat);
    expect((c.icon, c.color), (CategoryIcon.study, '#5B8CFF'));
  });

  live('usunięcie kategorii na A: tombstone i zadanie bez kategorii na B', () async {
    final a = Device(), b = Device();
    addTearDown(a.close);
    addTearDown(b.close);
    a.useServer();
    b.useServer();
    final cat = await a.repo.createCategory(name: 'del${DateTime.now().microsecondsSinceEpoch}', icon: CategoryIcon.mail);
    final id = await a.repo.createTask(title: 'w kategorii', categoryId: cat);
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect((await b.repo.getTask(id))!.categoryId, cat);
    await a.repo.deleteCategory(cat);
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect((await b.repo.getTask(id))!.categoryId, isNull);
    expect((await b.repo.watchCategories().first).any((c) => c.id == cat), isFalse);
    expect((await b.db.select(b.db.categories).get()).firstWhere((c) => c.id == cat).isDeleted, isTrue);
    expect(await b.repo.watchPendingCount().first, 0);
  });
}

