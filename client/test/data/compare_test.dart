import 'package:briksban/data/database.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:flutter_test/flutter_test.dart';

Task t(String title, TaskPriority p, [DateTime? due]) => Task(
      id: title,
      title: title,
      description: '',
      status: TaskStatus.plan,
      priority: p,
      dueDate: due,
      updatedAt: DateTime.utc(2026),
      localRevision: 0,
      autoPurge: false,
      isDeleted: false,
      version: 0,
      isDirty: false,
    );

List<String> sorted(List<Task> ts) => (ts..sort(TaskRepository.compareTasks)).map((x) => x.title).toList();

void main() {
  final tomorrow = DateTime(2026, 12, 9);

  test('P2 na jutro przed P0 bez terminu', () {
    expect(sorted([t('p0 bez', TaskPriority.p0), t('p2 jutro', TaskPriority.p2, tomorrow)]),
        ['p2 jutro', 'p0 bez']);
  });

  test('ten sam dzień (inna godzina): P0 przed P2', () {
    expect(
        sorted([
          t('p2', TaskPriority.p2, tomorrow),
          t('p0', TaskPriority.p0, tomorrow.add(const Duration(hours: 15))),
        ]),
        ['p0', 'p2']);
  });

  test('bez terminu: P0 -> P4; wcześniejsza data przed późniejszą', () {
    expect(
        sorted([
          for (final p in TaskPriority.values.reversed) t(p.name, p),
          t('pojutrze', TaskPriority.p0, DateTime(2026, 12, 10)),
          t('wczoraj', TaskPriority.p4, DateTime(2026, 12, 7)),
        ]),
        ['wczoraj', 'pojutrze', 'p0', 'p1', 'p2', 'p3', 'p4']);
  });
}
