import 'dart:io';

import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/board_screen.dart';
import 'package:briksban/ui/list_screen.dart';
import 'package:briksban/ui/progress_flow.dart';
import 'package:briksban/ui/task_detail_screen.dart';
import 'package:briksban/ui/widgets/priority_badge.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/category_tag.dart';
import 'package:briksban/ui/widgets/empty_column.dart';
import 'package:briksban/ui/widgets/progress_bar.dart';
import 'package:briksban/ui/widgets/stats_strip.dart';
import 'package:briksban/ui/widgets/sync_indicator.dart';
import 'package:briksban/ui/widgets/task_card.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

Widget host(Widget child) => MaterialApp(
  theme: buildTheme(),
  home: Scaffold(body: SizedBox(width: 400, child: child)),
);

Task task(
  String id,
  TaskStatus s, {
  TaskPriority p = TaskPriority.p4,
  DateTime? due,
  int? progress,
  String? categoryId,
}) => Task(
  id: id,
  title: id,
  description: '',
  status: s,
  priority: p,
  dueDate: due,
  progress: progress,
  categoryId: categoryId,
  updatedAt: DateTime.utc(2026),
  isDeleted: false,
  version: 0,
  isDirty: false,
  localRevision: 0,
  autoPurge: false,
);

void main() {
  testWidgets('ProgressBar: szerokość wypełnienia dla 0/45/100', (
    tester,
  ) async {
    for (final (v, f) in [(0, 0.0), (45, 0.45), (100, 1.0)]) {
      await tester.pumpWidget(
        host(ProgressBar(value: v, status: TaskStatus.inProgress)),
      );
      final fill = tester.widget<FractionallySizedBox>(
        find.byKey(const ValueKey('fill')),
      );
      expect(fill.widthFactor, closeTo(f, 1e-9));
      expect(find.text('$v%'), findsOneWidget);
    }
  });

  testWidgets(
    'CategoryTag: ikona i nazwa; karta bez kategorii nie rysuje znacznika',
    (tester) async {
      final cat = Category(
        id: 'c',
        name: 'Dom',
        icon: CategoryIcon.home,
        updatedAt: DateTime.utc(2026),
        isDeleted: false,
        version: 0,
        isDirty: false,
        localRevision: 0,
      );
      await tester.pumpWidget(host(CategoryTag(cat)));
      expect(find.byIcon(Icons.home_outlined), findsOneWidget);
      expect(find.text('Dom'), findsOneWidget);

      await tester.pumpWidget(
        host(TaskCard(task: task('Zadanie', TaskStatus.plan))),
      );
      expect(find.byType(CategoryTag), findsNothing);
    },
  );

  testWidgets('StatsStrip: tylko aktywne, Pilne = P0 lub po terminie', (
    tester,
  ) async {
    final past = today().subtract(const Duration(days: 2));
    final tasks = [
      task('a', TaskStatus.plan, p: TaskPriority.p0),
      task('b', TaskStatus.inProgress, due: past),
      task('c', TaskStatus.inProgress),
      task('d', TaskStatus.done, p: TaskPriority.p1, due: past),
    ];
    await tester.pumpWidget(host(StatsStrip(tasks: tasks)));
    Finder tile(String label) => find
        .ancestor(of: find.text(label), matching: find.byType(Column))
        .first;
    expect(
      find.descendant(of: tile('Plan'), matching: find.text('1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tile('In Progress'), matching: find.text('2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tile('Pilne'), matching: find.text('2')),
      findsOneWidget,
    );
  });

  testWidgets('EmptyColumn: Done bez przycisku, Plan z przyciskiem', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(EmptyColumn(status: TaskStatus.done, onAdd: () {})),
    );
    expect(
      find.text('Ukończone zadania znikają stąd po 3 dniach'),
      findsOneWidget,
    );
    expect(find.byType(OutlinedButton), findsNothing);
    await tester.pumpWidget(
      host(EmptyColumn(status: TaskStatus.plan, onAdd: () {})),
    );
    expect(find.text('+ Dodaj zadanie'), findsOneWidget);
    await tester.pumpWidget(
      host(EmptyColumn(status: TaskStatus.inProgress, onAdd: () {})),
    );
    expect(find.text('Nic nie jest w toku'), findsOneWidget);
    expect(find.textContaining('Dodaj zadanie'), findsNothing);
  });

  testWidgets('PriorityBadge: szerokość 44 dla P0 i P4', (tester) async {
    for (final p in [TaskPriority.p0, TaskPriority.p4]) {
      await tester.pumpWidget(host(Center(child: PriorityBadge(p))));
      expect(tester.getSize(find.byType(PriorityBadge)).width, 44);
    }
  });

  for (final confirm in [false, true]) {
    testWidgets(
      'R3: ${confirm ? 'Zatwierdź przenosi z wybranym postępem' : 'Cofnij zostawia w Done'}',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        final repo = TaskRepository(db);
        late Task t;
        await tester.runAsync(() async {
          final id = await repo.createTask(
            title: 'X',
            status: TaskStatus.done,
            progress: 100,
          );
          t = (await repo.getTask(id))!;
        });
        await tester.pumpWidget(
          host(
            Builder(
              builder: (ctx) => TextButton(
                onPressed: () =>
                    moveWithRules(ctx, repo, t, TaskStatus.inProgress),
                child: const Text('go'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        expect(
          find.text('Cofnięto do realizacji. Jaki jest aktualny postęp?'),
          findsOneWidget,
        );
        if (confirm) {
          await tester.tap(find.text('50%'));
          await tester.pump();
        }
        await tester.tap(find.text(confirm ? 'Zatwierdź' : 'Cofnij'));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final after = (await repo.getTask(t.id))!;
          expect((
            after.status,
            after.progress,
          ), confirm ? (TaskStatus.inProgress, 50) : (TaskStatus.done, 100));
          await db.close();
        });
      },
    );
  }

  testWidgets('Chmura: ok, oczekujące z plakietką, offline', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = TaskRepository(db);
    final sync = SyncService(
      db,
      repo,
      client: MockClient(
        (_) async => throw const SocketException('brak sieci'),
      ),
    );
    await tester.pumpWidget(host(SyncIndicator(repo: repo, sync: sync)));
    await tester.pump();
    expect(find.byIcon(Icons.cloud_done_outlined), findsOneWidget);

    await tester.runAsync(() => repo.createTask(title: 'X'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.runAsync(sync.syncNow);
    await tester.pump();
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await tester.pumpWidget(
      const SizedBox(),
    ); // drift zamyka strumień przez Timer
    await tester.pump(Duration.zero);
  });

  testWidgets('R1: + z 90 do 100, Anuluj zostawia 90', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = TaskRepository(db);
    late Task t;
    await tester.runAsync(() async {
      final id = await repo.createTask(
        title: 'X',
        status: TaskStatus.inProgress,
        progress: 90,
      );
      t = (await repo.getTask(id))!;
    });
    await tester.pumpWidget(host(TaskCard(task: t, editRepo: repo)));
    await tester.tap(find.byTooltip('Zwiększ postęp o 10%'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Przenieść je do Done?'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(find.text('90%'), findsOneWidget);
    await tester.runAsync(() async {
      final after = (await repo.getTask(t.id))!;
      expect((after.progress, after.status), (90, TaskStatus.inProgress));
      await db.close();
    });
  });

  testWidgets(
    'Karta: pigułka terminu przed kategorią, bez terminu kategoria pierwsza',
    (tester) async {
      final cat = Category(
        id: 'c',
        name: 'Dom',
        icon: CategoryIcon.home,
        updatedAt: DateTime.utc(2026),
        isDeleted: false,
        version: 0,
        isDirty: false,
        localRevision: 0,
      );
      final due = today().add(const Duration(days: 5));
      await tester.pumpWidget(
        host(
          TaskCard(
            task: task('A', TaskStatus.plan, due: due),
            category: cat,
          ),
        ),
      );
      final dateX = tester.getTopLeft(find.text(formatDate(due))).dx;
      expect(dateX, lessThan(tester.getTopLeft(find.byType(CategoryTag)).dx));

      await tester.pumpWidget(
        host(TaskCard(task: task('A', TaskStatus.plan), category: cat)),
      );
      // bez terminu pigułka kategorii zaczyna się przy lewym paddingu karty (14)
      final left = tester.getTopLeft(find.byType(TaskCard)).dx;
      expect(tester.getTopLeft(find.byType(CategoryTag)).dx - left, 15);
    },
  );

  testWidgets(
    'Tablica: tap w „Pilne” filtruje do pilnych, drugi tap przywraca',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase(NativeDatabase.memory());
      final repo = TaskRepository(db);
      final sync = SyncService(
        db,
        repo,
        client: MockClient((_) async => throw const SocketException('x')),
      );
      await tester.runAsync(() async {
        await repo.createTask(
          title: 'Pilne zadanie',
          priority: TaskPriority.p0,
        );
        await repo.createTask(title: 'Zwykle zadanie');
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: BoardScreen(repo: repo, sync: sync),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Zwykle zadanie'), findsOneWidget);
      await tester.tap(find.text('Pilne'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Pilne, filtr włączony'), findsOneWidget);
      expect(find.text('Zwykle zadanie'), findsNothing);
      expect(find.text('Pilne zadanie'), findsOneWidget);
      await tester.tap(find.text('Pilne, filtr włączony'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Zwykle zadanie'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );

  test('D03: „7 dni” = dziś..dziś+6', () {
    final n = DateTime(2026, 12, 8);
    bool week(DateTime d) => dueMatches(DueFilter.week, d, n);
    expect(week(n), isTrue);
    expect(week(DateTime(2026, 12, 14)), isTrue);
    expect(week(DateTime(2026, 12, 15)), isFalse);
    expect(week(DateTime(2026, 12, 7)), isFalse);
    expect(dueMatches(DueFilter.week, null, n), isFalse);
  });

  group('Szczegóły', () {
    late AppDatabase db;
    late TaskRepository repo;
    late SyncService sync;

    Future<void> open(
      WidgetTester tester, [
      Future<String> Function(TaskRepository)? seed,
    ]) async {
      tester.view.physicalSize = const Size(600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      db = AppDatabase(NativeDatabase.memory());
      repo = TaskRepository(db);
      sync = SyncService(
        db,
        repo,
        client: MockClient((_) async => throw const SocketException('x')),
      );
      final id = seed == null ? null : await tester.runAsync(() => seed(repo));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: TaskDetailScreen(repo: repo, sync: sync, taskId: id),
        ),
      );
      await settle(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    }

    testWidgets('S03: podwójny tap Zapisz tworzy jedno zadanie', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(find.byType(TextFormField).first, 'Nowe');
      final save = find.text('Zapisz zadanie');
      await tester.tap(save);
      await tester.tap(save, warnIfMissed: false);
      await settle(tester);
      final all = await tester.runAsync(() => repo.watchTasks().first);
      expect(all!.length, 1);
      await close(tester);
    });

    testWidgets('S04: Done -> In Progress z postępem pyta R3', (tester) async {
      await open(
        tester,
        (r) => r.createTask(title: 'X', status: TaskStatus.done, progress: 100),
      );
      await tester.tap(find.text('In Progress'));
      await tester.pumpAndSettle();
      expect(
        find.text('Cofnięto do realizacji. Jaki jest aktualny postęp?'),
        findsOneWidget,
      );
      await close(tester);
    });

    testWidgets('K01: zmiana w tle przed zapisem pokazuje dialog konfliktu', (
      tester,
    ) async {
      await open(tester, (r) => r.createTask(title: 'Stary'));
      await tester.runAsync(() async {
        final t = (await repo.watchTasks().first).single;
        await repo.updateTask(t.copyWith(title: 'Z tła'));
      });
      await tester.tap(find.text('Zapisz zadanie'));
      await settle(tester);
      expect(find.text('Zadanie zmieniło się w tle'), findsOneWidget);
      await tester.tap(find.text('Odrzuć i wczytaj aktualną'));
      await tester.pumpAndSettle();
      expect(find.text('Z tła'), findsOneWidget);
      await close(tester);
    });
  });
}

/// Czeka na prawdziwe future bazy (drift) i dopiero potem przetwarza klatki.
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pumpAndSettle();
}
