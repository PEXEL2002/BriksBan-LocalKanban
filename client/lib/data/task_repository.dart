import 'dart:async';
import 'package:uuid/uuid.dart';
import 'database.dart';

class ValidationException implements Exception {
  ValidationException(this.message);
  final String message;
  @override
  String toString() => message;
}
class TaskConflict implements Exception {
  TaskConflict(this.current);
  final Task? current;
}
class CategoryConflict implements Exception {
  CategoryConflict(this.current);
  final Category? current;
}

/// Session-only storage. Restarting the process discards tasks and categories.
class TaskRepository {
  final _tasks = <String, Task>{};
  final _categories = <String, Category>{};
  final _changes = StreamController<void>.broadcast();
  Stream<void> get localChanges => _changes.stream;
  Future<void> dispose() => _changes.close();
  void _emit() { if (!_changes.isClosed) _changes.add(null); }

  // Subscribe before publishing the initial value so mutations cannot be missed.
  Stream<T> _watch<T>(T Function() read) => Stream<T>.multi((sink) {
    final sub = _changes.stream.listen((_) => sink.add(read()),
      onError: sink.addError, onDone: sink.close);
    sink.onCancel = sub.cancel;
    sink.add(read());
  });
  Stream<List<Task>> watchTasks() => _watch(() => _tasks.values
    .where((t) => !t.isDeleted).toList()..sort(compareTasks));
  Stream<Task?> watchTask(String id) => _watch(() => _tasks[id]);
  Future<Task?> getTask(String id) async => _tasks[id];
  Stream<List<Category>> watchCategories() => _watch(() => _categories.values
    .where((c) => !c.isDeleted).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
  Stream<int> watchPendingCount() => _watch(() => 0);

  static int compareTasks(Task a, Task b) {
    final x = a.dueDate, y = b.dueDate;
    if ((x == null) != (y == null)) return x == null ? 1 : -1;
    if (x != null && y != null) {
      final d = x.compareTo(y); if (d != 0) return d;
    }
    final p = a.priority.index.compareTo(b.priority.index); if (p != 0) return p;
    final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return t != 0 ? t : a.id.compareTo(b.id);
  }
  static String _title(String text) {
    final value = text.trim();
    if (value.isEmpty || value.length > 200) throw ValidationException('Tytuł musi mieć od 1 do 200 znaków');
    return value;
  }
  static int? _progress(int? value, TaskStatus status) {
    if (value != null && (value < 0 || value > 100)) throw ValidationException('Postęp musi być w zakresie 0–100');
    return status == TaskStatus.done && value != null ? 100 : value;
  }
  static DateTime? _dateOnly(DateTime? d) =>
    d == null ? null : DateTime(d.year, d.month, d.day);

  Future<String> createTask({required String title, String description = '',
    TaskStatus status = TaskStatus.plan, TaskPriority priority = TaskPriority.p1,
    DateTime? dueDate, String? categoryId, int? progress}) async {
    final id = const Uuid().v4();
    _tasks[id] = Task(id: id, title: _title(title), description: description,
      status: status, priority: priority, dueDate: _dateOnly(dueDate),
      categoryId: categoryId, progress: _progress(progress, status), updatedAt: DateTime.now().toUtc());
    _emit();
    return id;
  }
  
  static Object _content(Task t) =>
    (t.title, t.description, t.status, t.priority, t.dueDate, t.categoryId, t.progress);
  Future<void> updateTask(Task task, {Task? base}) async {
    final current = _tasks[task.id];
    if (base != null && (current == null || current.isDeleted || _content(current) != _content(base))) throw TaskConflict(current);
    if (current == null) return;
    _tasks[task.id] = task.copyWith(title: _title(task.title),
      dueDate: Value(_dateOnly(task.dueDate)), progress: Value(_progress(task.progress, task.status)),
      updatedAt: DateTime.now().toUtc(), localRevision: current.localRevision + 1);
    _emit();
  }
  Future<void> moveTask(String id, TaskStatus status, {int? progress}) async {
    final t = _tasks[id];
    if (t != null) await updateTask(t.copyWith(status: status,
      progress: Value(_progress(progress ?? t.progress, status))));
  }
  Future<void> setProgress(String id, int? progress) async {
    final t = _tasks[id];
    if (t == null) return;
    if (t.status == TaskStatus.done && progress != null && progress < 100) throw StateError('Zadanie w Done ma postęp 100%');
    await updateTask(t.copyWith(progress: Value(_progress(progress, t.status))));
  }
  Future<void> deleteTask(String id) async {
    final t = _tasks[id];
    if (t != null) await updateTask(t.copyWith(isDeleted: true));
  }

  
  static String _name(String text) {
    final value = text.trim();
    if (value.isEmpty || value.length > 40) throw ValidationException('Nazwa kategorii musi mieć od 1 do 40 znaków');
    return value;
  }
  static String? _color(String? value) {
    if (value != null && !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value)) throw ValidationException('Kolor musi mieć postać #RRGGBB');
    return value;
  }
  Future<String> createCategory({required String name, required CategoryIcon icon, String? color}) async {
    final id = const Uuid().v4();
    _categories[id] = Category(id: id, name: _name(name), icon: icon,
      color: _color(color), updatedAt: DateTime.now().toUtc());
    _emit();
    return id;
  }
  Future<void> updateCategory(Category category, {Category? base}) async {
    final current = _categories[category.id];
    Object content(Category c) => (c.name, c.icon, c.color);
    if (base != null && (current == null || current.isDeleted || content(current) != content(base))) throw CategoryConflict(current);
    if (current == null) return;
    _categories[category.id] = category.copyWith(name: _name(category.name),
      color: Value(_color(category.color)), updatedAt: DateTime.now().toUtc(),
      localRevision: current.localRevision + 1);
    _emit();
  }
  Future<int> countTasksInCategory(String id) async => _tasks.values
    .where((t) => !t.isDeleted && t.categoryId == id).length;
  Future<void> deleteCategory(String id) async {
    final category = _categories[id];
    if (category == null) return;
    for (final t in _tasks.values.toList()) {
      if (t.categoryId == id) {
        _tasks[t.id] = t.copyWith(categoryId: const Value(null));
      }
    }
    _categories[id] = category.copyWith(isDeleted: true);
    _emit();
  }

}
