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
    
    final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return t != 0 ? t : a.id.compareTo(b.id);
  }
  static String _title(String text) {
    final value = text.trim();
    
    return value;
  }
  static int? _progress(int? value, TaskStatus status) {
    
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
  
  
}
