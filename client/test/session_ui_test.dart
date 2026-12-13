import 'package:flutter_test/flutter_test.dart';
import 'package:briksban/data/database.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/ui/app.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('session storage supports edits, categories, deletes and restart reset', () async {
    final repo = TaskRepository();
    final category = await repo.createCategory(name: 'Dom', icon: CategoryIcon.home);
    final id = await repo.createTask(title: '  Test  ', categoryId: category);
    final base = (await repo.getTask(id))!;
    expect(base.title, 'Test');
    await repo.updateTask(base.copyWith(title: 'Edited'), base: base);
    await expectLater(repo.updateTask(base.copyWith(title: 'Stale'), base: base), throwsA(isA<TaskConflict>()));
    await repo.moveTask(id, TaskStatus.done, progress: 50);
    expect((await repo.getTask(id))!.progress, 100);
    await expectLater(repo.setProgress(id, 20), throwsStateError);
    await repo.deleteCategory(category);
    expect((await repo.getTask(id))!.categoryId, isNull);
    await repo.deleteTask(id);
    expect(await repo.watchTasks().first, isEmpty);
    await expectLater(repo.createTask(title: ''), throwsA(isA<ValidationException>()));
    await expectLater(repo.createCategory(name: 'X', icon: CategoryIcon.home, color: 'red'),
      throwsA(isA<ValidationException>()));
    final restarted = TaskRepository();
    expect(await restarted.watchTasks().first, isEmpty);
    expect(await restarted.watchCategories().first, isEmpty);
    await restarted.dispose(); await repo.dispose();
  });
  test('watchers receive later mutations and sort by date then priority', () async {
    final repo = TaskRepository();
    final seen = <List<Task>>[];
    final sub = repo.watchTasks().listen(seen.add);
    await Future<void>.delayed(Duration.zero);
    await repo.createTask(title: 'Later', dueDate: DateTime(2026, 12, 20));
    await repo.createTask(title: 'Earlier', dueDate: DateTime(2026, 12, 19));
    await Future<void>.delayed(Duration.zero);
    expect(seen.first, isEmpty);
    expect(seen.last.first.title, 'Earlier');
    await sub.cancel(); await repo.dispose();
  });
  testWidgets('all primary screens can be opened without SQLite or HTTP', (tester) async {
    final repo = TaskRepository(); final sync = SyncService();
    await repo.createTask(title: 'Session task');
    await tester.pumpWidget(BriksBanApp(repo: repo, sync: sync));
    await tester.pumpAndSettle();
    expect(find.text('Session task'), findsWidgets);
    await tester.tap(find.text('Lista').last); await tester.pumpAndSettle();
    expect(find.text('Szukaj w tytule i opisie'), findsOneWidget);
    await tester.tap(find.text('Ustawienia').last); await tester.pumpAndSettle();
    expect(find.text('Dodaj kategorię'), findsOneWidget);
    expect(find.textContaining('dane są przechowywane tylko w pamięci'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    sync.dispose(); await repo.dispose();
  });
}
