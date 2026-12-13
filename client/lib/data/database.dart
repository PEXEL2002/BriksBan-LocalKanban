import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// Kolumna zadania na tablicy: plan, w toku, zrobione.
enum TaskStatus { plan, inProgress, done }

/// Priorytet zadania, skala jak na GitHubie: indeks 0 (`p0`) to najpilniejsze, `p1` to zwykłe (domyślne).
enum TaskPriority { p0, p1, p2, p3, p4 }

/// Ikona kategorii wybierana w UI.
enum CategoryIcon { work, home, shopping, study, mail, health, finance, sport, code, other }

/// Tabela kategorii zadań (lokalna kopia, synchronizowana z serwerem).
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get icon => textEnum<CategoryIcon>()();

  /// Kolor w postaci `#RRGGBB` albo null (wtedy UI używa neonowego domyślnego).
  TextColumn get color => text().nullable()();

  /// Czas ostatniej zmiany, zawsze UTC.
  DateTimeColumn get updatedAt => dateTime()();

  /// Znacznik usunięcia (soft delete); wiersz zostaje, by sync mógł go przekazać.
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  /// Wersja nadana przez serwer; 0 oznacza, że wiersz nigdy nie trafił na serwer.
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// True, gdy wiersz ma zmiany lokalne jeszcze niewysłane na serwer.
  BoolColumn get isDirty => boolean().withDefault(const Constant(true))();

  /// Licznik zwiększany o 1 przy każdej lokalnej mutacji; sync po nim poznaje edycję w trakcie żądania HTTP.
  IntColumn get localRevision => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Tabela zadań (lokalna kopia, synchronizowana z serwerem).
class Tasks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get status => textEnum<TaskStatus>()();
  TextColumn get priority => textEnum<TaskPriority>()();

  /// Termin: tylko data, zapisana jako lokalna północ.
  DateTimeColumn get dueDate => dateTime().nullable()();

  TextColumn get categoryId => text().nullable().references(Categories, #id)();

  /// Postęp 0..100 albo null (pasek postępu wyłączony).
  IntColumn get progress => integer()
      .nullable()
      // ignore: recursive_getters
      .check(progress.isBetweenValues(0, 100))();

  /// Czas ostatniej zmiany, zawsze UTC.
  DateTimeColumn get updatedAt => dateTime()();

  /// Znacznik usunięcia (soft delete); wiersz zostaje, by sync mógł go przekazać.
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  /// Wersja nadana przez serwer; 0 oznacza, że wiersz nigdy nie trafił na serwer.
  IntColumn get version => integer().withDefault(const Constant(0))();

  /// True, gdy wiersz ma zmiany lokalne jeszcze niewysłane na serwer.
  BoolColumn get isDirty => boolean().withDefault(const Constant(true))();

  /// Licznik zwiększany o 1 przy każdej lokalnej mutacji; sync po nim poznaje edycję w trakcie żądania HTTP.
  IntColumn get localRevision => integer().withDefault(const Constant(0))();

  /// True, gdy zadanie usunął automat [TaskRepository.purgeOldDone], a nie użytkownik.
  BoolColumn get autoPurge => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints =>
      ["CHECK (status <> 'done' OR progress IS NULL OR progress = 100)"];
}

/// Tabela klucz-wartość na stan synchronizacji (`cursor`, `cursor_url`, `db_epoch`).
class KeyValues extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Stałe UUID kategorii startowych (Dom, Praca, Zakupy), takie same jak na serwerze, więc seed się nie dubluje.
const seedCategoryIds = (
  dom: '00000000-0000-4000-8000-000000000001',
  praca: '00000000-0000-4000-8000-000000000002',
  zakupy: '00000000-0000-4000-8000-000000000003',
);

/// SQL migrujący stare priorytety (`high`, `medium`, `low`) na `p1`, `p3`, `p4`.
///
/// To samo mapowanie robi serwer (z podbiciem wersji).
const legacyPriorityMigration = "UPDATE tasks SET priority = CASE priority "
    "WHEN 'high' THEN 'p1' WHEN 'medium' THEN 'p3' WHEN 'low' THEN 'p4' END "
    "WHERE priority IN ('high', 'medium', 'low')";

/// SQL zamieniający usunięty priorytet `p5` na `p4`.
///
/// To samo mapowanie robi serwer (z podbiciem wersji).
const dropP5Migration = "UPDATE tasks SET priority = 'p4' WHERE priority = 'p5'";

/// Lokalna baza SQLite (Drift) z kategoriami, zadaniami i stanem synchronizacji.
@DriftDatabase(tables: [Categories, Tasks, KeyValues])
class AppDatabase extends _$AppDatabase {
  /// Tworzy bazę na podanym executorze (np. w pamięci w testach).
  AppDatabase(super.e);

  /// Otwiera plik bazy `briksban` w katalogu aplikacji.
  AppDatabase.open() : super(driftDatabase(name: 'briksban'));

  /// Numer schematu; zwiększany przy każdej zmianie tabel.
  @override
  int get schemaVersion => 5;

  /// Strategia migracji: włącza klucze obce, tworzy schemat z seedem i podnosi starsze wersje.
  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
        onCreate: (m) async {
          await m.createAll();
          await _seed();
        },
        // shortcut: dla wersji < 2 baza jest kasowana i tworzona od nowa (dane testowe); prawdziwa migracja, gdy pojawią się dane do zachowania.
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            for (final e in allSchemaEntities.toList().reversed) {
              await m.drop(e);
            }
            await m.createAll();
            return _seed();
          }
          if (from == 2) await customStatement(legacyPriorityMigration);
          if (from < 4) await customStatement(dropP5Migration);
          if (from < 5) {
            await m.addColumn(categories, categories.localRevision);
            await m.addColumn(tasks, tasks.localRevision);
            await m.addColumn(tasks, tasks.autoPurge);
            // Wiersze łamiące nowe CHECK-i przerwałyby kopiowanie tabeli w alterTable, więc najpierw je naprawiamy.
            await customStatement(
                "UPDATE tasks SET progress = CASE WHEN status = 'done' OR progress > 100 THEN 100 "
                "WHEN progress < 0 THEN 0 ELSE progress END WHERE progress IS NOT NULL");
            await m.alterTable(TableMigration(tasks)); // dodaje CHECK-i
          }
        },
      );

  /// Wstawia kategorie startowe jako już zsynchronizowane ([seedCategoryIds]).
  Future<void> _seed() async {
    final at = DateTime.utc(2026);
    await batch((b) => b.insertAll(categories, [
          for (final (id, name, icon) in [
            (seedCategoryIds.dom, 'Dom', CategoryIcon.home),
            (seedCategoryIds.praca, 'Praca', CategoryIcon.work),
            (seedCategoryIds.zakupy, 'Zakupy', CategoryIcon.shopping),
          ])
            CategoriesCompanion.insert(
                id: id, name: name, icon: icon, updatedAt: at, isDirty: const Value(false)),
        ]));
  }
}
