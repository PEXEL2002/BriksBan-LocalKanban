/// Presentation models for the in-memory prototype. No database is opened.
enum TaskStatus { plan, inProgress, done }
enum TaskPriority { p0, p1, p2, p3, p4 }
enum CategoryIcon { work, home, shopping, study, mail, health, finance, sport, code, other }

/// Distinguishes an omitted nullable field from an explicit null in copyWith.
class Value<T> {
  const Value(this.value) : present = true;
  const Value.absent() : value = null, present = false;
  final T? value;
  final bool present;
}

class Task {
  const Task({required this.id, required this.title, this.description = '',
    this.status = TaskStatus.plan, this.priority = TaskPriority.p1,
    this.dueDate, this.categoryId, this.progress, required this.updatedAt,
    this.isDeleted = false, this.version = 0, this.isDirty = false,
    this.localRevision = 0, this.autoPurge = false});
  final String id, title, description;
  final TaskStatus status;
  final TaskPriority priority;
  final DateTime? dueDate;
  final String? categoryId;
  final int? progress;
  final DateTime updatedAt;
  final bool isDeleted, isDirty, autoPurge;
  final int version, localRevision;

  Task copyWith({String? id, String? title, String? description,
    TaskStatus? status, TaskPriority? priority,
    Value<DateTime?> dueDate = const Value.absent(),
    Value<String?> categoryId = const Value.absent(),
    Value<int?> progress = const Value.absent(), DateTime? updatedAt,
    bool? isDeleted, int? version, bool? isDirty, int? localRevision, bool? autoPurge}) => Task(
      id: id ?? this.id, title: title ?? this.title,
      description: description ?? this.description, status: status ?? this.status,
      priority: priority ?? this.priority,
      dueDate: dueDate.present ? dueDate.value : this.dueDate,
      categoryId: categoryId.present ? categoryId.value : this.categoryId,
      progress: progress.present ? progress.value : this.progress,
      updatedAt: updatedAt ?? this.updatedAt, isDeleted: isDeleted ?? this.isDeleted,
      version: version ?? this.version, isDirty: isDirty ?? this.isDirty,
      localRevision: localRevision ?? this.localRevision, autoPurge: autoPurge ?? this.autoPurge);
}

class Category {
  const Category({required this.id, required this.name, required this.icon,
    this.color, required this.updatedAt, this.isDeleted = false,
    this.version = 0, this.isDirty = false, this.localRevision = 0});
  final String id, name;
  final CategoryIcon icon;
  final String? color;
  final DateTime updatedAt;
  final bool isDeleted, isDirty;
  final int version, localRevision;
  Category copyWith({String? name, CategoryIcon? icon,
    Value<String?> color = const Value.absent(), DateTime? updatedAt,
    bool? isDeleted, int? localRevision}) => Category(
      id: id, name: name ?? this.name, icon: icon ?? this.icon,
      color: color.present ? color.value : this.color,
      updatedAt: updatedAt ?? this.updatedAt, isDeleted: isDeleted ?? this.isDeleted,
      version: version, isDirty: isDirty, localRevision: localRevision ?? this.localRevision);
}
