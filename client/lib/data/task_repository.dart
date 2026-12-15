import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'database.dart';

/// Błąd walidacji danych; [toString] zwraca sam [message] (po polsku).
class ValidationException implements Exception {
  ValidationException(this.message);

  /// Komunikat dla użytkownika.
  final String message;
  @override
  String toString() => message;
}

/// Zapis zadania z `base` trafił na wiersz zmieniony w tle.
///
/// [current] to aktualny wiersz, albo null lub tombstone, gdy zadanie usunięto.
class TaskConflict implements Exception {
  TaskConflict(this.current);

  /// Aktualny stan zadania w bazie.
  final Task? current;
}

/// Odpowiednik [TaskConflict] dla kategorii.
class CategoryConflict implements Exception {
  CategoryConflict(this.current);

  /// Aktualny stan kategorii w bazie.
  final Category? current;
}

/// Operacje na zadaniach i kategoriach w lokalnej bazie z walidacją.
///
/// Każda lokalna mutacja ustawia `isDirty`, podbija `localRevision` i emituje zdarzenie w [localChanges].
class TaskRepository {
  /// Tworzy repozytorium na bazie [_db].
  TaskRepository(this._db);

  final AppDatabase _db;
  final _changes = StreamController<void>.broadcast();

  /// Powiadamia [localChanges] o zmianie, o ile strumień nie jest zamknięty.
  void _emit() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Zamyka strumień [localChanges].
  Future<void> dispose() => _changes.close();

  /// Zdarzenie przy każdej lokalnej zmianie; SyncService używa go do wyzwalania sync.
  Stream<void> get localChanges => _changes.stream;

  /// Obserwuje niewykasowane zadania posortowane według [compareTasks].
  Stream<List<Task>> watchTasks() {
    final q = _db.select(_db.tasks)..where((t) => t.isDeleted.equals(false));
    return q.watch().map((rows) => rows..sort(compareTasks));
  }

  /// Porządek zadań na liście: z terminem przed bez terminu, termin rosnąco (po dniu),
  /// potem priorytet od P0, na końcu tytuł i id (stabilnie, bez skakania po edycji).
  static int compareTasks(Task a, Task b) {
    final x = a.dueDate, y = b.dueDate;
    if ((x == null) != (y == null)) return x == null ? 1 : -1;
    if (x != null && y != null) {
      final d = DateTime(x.year, x.month, x.day).compareTo(DateTime(y.year, y.month, y.day));
      if (d != 0) return d;
    }
    final p = a.priority.index.compareTo(b.priority.index);
    if (p != 0) return p;
    final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return t != 0 ? t : a.id.compareTo(b.id);
  }

  /// Obserwuje zadanie o [id]; emituje null, gdy go nie ma.
  Stream<Task?> watchTask(String id) =>
      (_db.select(_db.tasks)..where((t) => t.id.equals(id))).watchSingleOrNull();

  /// Zwraca zadanie o [id] (także usunięte) albo null.
  Future<Task?> getTask(String id) =>
      (_db.select(_db.tasks)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Bieżący czas UTC obcięty do milisekund, bo tyle niesie wire; inaczej porównanie updated_at przy sync by zawodziło.
  static DateTime _now() => DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
      isUtc: true);

  /// Obcina [d] do lokalnej północy (termin to sama data).
  static DateTime? _dateOnly(DateTime? d) =>
      d == null ? null : DateTime(d.year, d.month, d.day);

  /// Tworzy zadanie i zwraca jego nowe id (UUID v4).
  ///
  /// Rzuca [ValidationException] dla złego tytułu lub postępu.
  Future<String> createTask({
    required String title,
    String description = '',
    TaskStatus status = TaskStatus.plan,
    TaskPriority priority = TaskPriority.p1,
    DateTime? dueDate,
    String? categoryId,
    int? progress,
  }) async {
    final id = const Uuid().v4();
    await _db.into(_db.tasks).insert(TasksCompanion.insert(
          id: id,
          title: _title(title),
          description: Value(description),
          status: status,
          priority: priority,
          dueDate: Value(_dateOnly(dueDate)),
          categoryId: Value(categoryId),
          progress: Value(_progress(progress, status)),
          updatedAt: _now(),
          localRevision: const Value(1),
        ));
    _emit();
    return id;
  }

  /// Zapisuje zmianę [c] wiersza [t]: nowy updatedAt, dirty, rewizja +1 i zdjęty autoPurge (chyba że [autoPurge]).
  ///
  /// Wołać w transakcji, z wierszem odczytanym w niej.
  Future<int> _write(Task t, TasksCompanion c, {bool autoPurge = false}) =>
      (_db.update(_db.tasks)..where((x) => x.id.equals(t.id))).write(c.copyWith(
          updatedAt: Value(_now()),
          isDirty: const Value(true),
          localRevision: Value(t.localRevision + 1),
          autoPurge: Value(autoPurge)));

  /// Stosuje [c] do zadania [id] w transakcji; nic nie robi, gdy zadania nie ma.
  Future<void> _touch(String id, TasksCompanion c) async {
    await _db.transaction(() async {
      final t = await getTask(id);
      if (t != null) await _write(t, c);
    });
    _emit();
  }

  /// Pola treści zadania do wykrywania zmian w tle; bez `version`, bo sync podbija ją bez zmiany treści.
  static Object _content(Task t) =>
      (t.title, t.description, t.status, t.priority, t.dueDate, t.categoryId, t.progress);

  /// Zapisuje pola edytowalne z [task].
  ///
  /// Nie zapisuje `version`, żeby nieaktualna kopia z UI nie cofnęła wersji nadanej przez sync.
  /// Gdy podano [base], rzuca [TaskConflict], jeśli wiersz zniknął, jest usunięty albo ma inną treść niż [base].
  /// Rzuca też [ValidationException] dla złego tytułu lub postępu.
  Future<void> updateTask(Task task, {Task? base}) async {
    final c = TasksCompanion(
      title: Value(_title(task.title)),
      description: Value(task.description),
      status: Value(task.status),
      priority: Value(task.priority),
      dueDate: Value(_dateOnly(task.dueDate)),
      categoryId: Value(task.categoryId),
      progress: Value(_progress(task.progress, task.status)),
      isDeleted: Value(task.isDeleted),
    );
    await _db.transaction(() async {
      final cur = await getTask(task.id);
      if (base != null && (cur == null || cur.isDeleted || _content(cur) != _content(base))) {
        throw TaskConflict(cur);
      }
      if (cur != null) await _write(cur, c);
    });
    _emit();
  }

  /// Przycina tytuł [v] i sprawdza długość 1..200; rzuca [ValidationException].
  static String _title(String v) {
    final t = v.trim();
    if (t.isEmpty || t.length > 200) {
      throw ValidationException('Tytuł musi mieć od 1 do 200 znaków');
    }
    return t;
  }

  /// Waliduje postęp [p] (0..100, inaczej [ValidationException]); dla [status] done i niepustego [p] zwraca 100.
  static int? _progress(int? p, TaskStatus status) {
    if (p != null && (p < 0 || p > 100)) {
      throw ValidationException('Postęp musi być w zakresie 0–100');
    }
    return status == TaskStatus.done && p != null ? 100 : p;
  }

  /// Zmienia status zadania [id]; bez [progress] zostaje dotychczasowy postęp.
  ///
  /// Rzuca [ValidationException] dla postępu poza 0..100.
  Future<void> moveTask(String id, TaskStatus status, {int? progress}) async {
    await _db.transaction(() async {
      final t = await getTask(id);
      if (t == null) return;
      final p = progress ?? t.progress; // bez progress zachowujemy wartość
      await _write(t, TasksCompanion(status: Value(status), progress: Value(_progress(p, status))));
    });
    _emit();
  }

  /// Ustawia postęp zadania [id] (null wyłącza pasek).
  ///
  /// Rzuca [ValidationException] poza 0..100 oraz [StateError], gdy zadanie jest w Done, a [progress] < 100.
  Future<void> setProgress(String id, int? progress) async {
    final p = _progress(progress, TaskStatus.plan); // tylko walidacja zakresu
    await _db.transaction(() async {
      final t = await getTask(id);
      if (t == null) return;
      if (t.status == TaskStatus.done && p != null && p < 100) {
        throw StateError('Zadanie w Done ma postęp 100%');
      }
      await _write(t, TasksCompanion(progress: Value(p)));
    });
    _emit();
  }

  /// Usuwa zadanie [id] (soft delete).
  Future<void> deleteTask(String id) =>
      _touch(id, const TasksCompanion(isDeleted: Value(true)));

  /// Usuwa (soft delete, z flagą autoPurge) zadania Done nieruszane od ponad 72 h (liczone od updatedAt).
  ///
  /// [now] pozwala podać czas w testach. Zwraca liczbę usuniętych zadań. Woła tylko [SyncService], po próbie synchronizacji.
  Future<int> purgeOldDone({DateTime? now}) async {
    final at = now?.toUtc() ?? _now();
    final cutoff = at.subtract(const Duration(hours: 72));
    var n = 0;
    await _db.transaction(() async {
      // Filtr dat w Darcie: w SQLite są tekstem, więc porównanie w SQL zależałoby od formatu.
      final old = (await (_db.select(_db.tasks)
                ..where((t) => t.status.equalsValue(TaskStatus.done) & t.isDeleted.equals(false)))
              .get())
          .where((t) => t.updatedAt.isBefore(cutoff));
      for (final t in old) {
        n += await (_db.update(_db.tasks)
              ..where((x) =>
                  x.id.equals(t.id) &
                  x.status.equalsValue(TaskStatus.done) &
                  x.isDeleted.equals(false)))
            .write(TasksCompanion(
                isDeleted: const Value(true),
                updatedAt: Value(at),
                isDirty: const Value(true),
                autoPurge: const Value(true),
                localRevision: Value(t.localRevision + 1)));
      }
    });
    if (n > 0) _emit(); // bez emisji przy 0, żeby nie zapętlić sync
    return n;
  }

  /// Obserwuje liczbę zadań i kategorii czekających na wysłanie (isDirty).
  Stream<int> watchPendingCount() => _db
      .customSelect(
          'SELECT (SELECT count(*) FROM tasks WHERE is_dirty = 1) + '
          '(SELECT count(*) FROM categories WHERE is_dirty = 1) AS c',
          readsFrom: {_db.tasks, _db.categories})
      .map((r) => r.read<int>('c'))
      .watchSingle();

  /// Obserwuje niewykasowane kategorie posortowane po nazwie.
  Stream<List<Category>> watchCategories() {
    final q = _db.select(_db.categories)..where((c) => c.isDeleted.equals(false));
    return q.watch().map((rows) => rows
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
  }

  /// Przycina nazwę kategorii [v] i sprawdza długość 1..40; rzuca [ValidationException].
  static String _name(String v) {
    final t = v.trim();
    if (t.isEmpty || t.length > 40) {
      throw ValidationException('Nazwa kategorii musi mieć od 1 do 40 znaków');
    }
    return t;
  }

  /// Sprawdza, że [c] to null albo `#RRGGBB`; rzuca [ValidationException].
  static String? _color(String? c) {
    if (c != null && !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(c)) {
      throw ValidationException('Kolor musi mieć postać #RRGGBB');
    }
    return c;
  }

  /// Tworzy kategorię i zwraca jej nowe id.
  ///
  /// Rzuca [ValidationException] dla złej nazwy lub koloru.
  Future<String> createCategory(
      {required String name, required CategoryIcon icon, String? color}) async {
    final id = const Uuid().v4();
    await _db.into(_db.categories).insert(CategoriesCompanion.insert(
        id: id,
        name: _name(name),
        icon: icon,
        color: Value(_color(color)),
        updatedAt: _now(),
        localRevision: const Value(1)));
    _emit();
    return id;
  }

  /// Zapisuje zmianę [c] kategorii [cur]: nowy updatedAt, dirty i rewizja +1.
  Future<void> _writeCategory(Category cur, CategoriesCompanion c) =>
      (_db.update(_db.categories)..where((x) => x.id.equals(cur.id))).write(c.copyWith(
          updatedAt: Value(_now()),
          isDirty: const Value(true),
          localRevision: Value(cur.localRevision + 1)));

  /// Zwraca kategorię o [id] albo null.
  Future<Category?> _category(String id) =>
      (_db.select(_db.categories)..where((x) => x.id.equals(id))).getSingleOrNull();

  /// Zapisuje nazwę, ikonę i kolor z [c].
  ///
  /// Gdy podano [base], rzuca [CategoryConflict] na tych samych zasadach co [updateTask] (treść: name, icon, color).
  /// Rzuca też [ValidationException] dla złej nazwy lub koloru.
  Future<void> updateCategory(Category c, {Category? base}) async {
    final upd = CategoriesCompanion(
        name: Value(_name(c.name)), icon: Value(c.icon), color: Value(_color(c.color)));
    Object content(Category x) => (x.name, x.icon, x.color);
    await _db.transaction(() async {
      final cur = await _category(c.id);
      if (base != null && (cur == null || cur.isDeleted || content(cur) != content(base))) {
        throw CategoryConflict(cur);
      }
      if (cur != null) await _writeCategory(cur, upd);
    });
    _emit();
  }

  /// Zwraca liczbę niewykasowanych zadań w kategorii [id].
  Future<int> countTasksInCategory(String id) async {
    final n = _db.tasks.id.count();
    return (await (_db.selectOnly(_db.tasks)
              ..addColumns([n])
              ..where(_db.tasks.categoryId.equals(id) & _db.tasks.isDeleted.equals(false)))
            .map((r) => r.read(n)!)
            .getSingle());
  }

  /// Usuwa kategorię [id] (soft delete) i czyści ją w jej zadaniach.
  ///
  /// Czyszczenie robi klient, bo serwer przez `/sync` nie czyści kategorii w zadaniach.
  Future<void> deleteCategory(String id) async {
    await _db.transaction(() async {
      final tasks = await (_db.select(_db.tasks)..where((t) => t.categoryId.equals(id))).get();
      for (final t in tasks) {
        await _write(t, const TasksCompanion(categoryId: Value(null)));
      }
      final cur = await _category(id);
      if (cur != null) await _writeCategory(cur, const CategoriesCompanion(isDeleted: Value(true)));
    });
    _emit();
  }
}
