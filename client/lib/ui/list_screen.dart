import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/task_detail_screen.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/category_filter.dart';
import 'package:briksban/ui/widgets/screen_header.dart';
import 'package:briksban/ui/widgets/task_card.dart';
import 'package:material_ui/material_ui.dart';

/// Filtr terminu na Liście.
enum DueFilter { all, overdue, today, week, none }

/// Czy termin [d] pasuje do filtra [f], gdzie [n] to dzisiejsza data.
///
/// „7 dni” = dziś i 6 kolejnych dni.
bool dueMatches(DueFilter f, DateTime? d, DateTime n) => switch (f) {
  DueFilter.all => true,
  DueFilter.overdue => d != null && d.isBefore(n),
  DueFilter.today => d != null && d == n,
  DueFilter.week =>
    d != null &&
        !d.isBefore(n) &&
        d.isBefore(DateTime(n.year, n.month, n.day + 7)),
  DueFilter.none => d == null,
};

/// Etykiety filtrów terminu.
const _dueLabels = {
  DueFilter.all: 'Wszystkie',
  DueFilter.overdue: 'Po terminie',
  DueFilter.today: 'Dziś',
  DueFilter.week: '7 dni',
  DueFilter.none: 'Bez terminu',
};

/// Tryb sortowania Listy.
enum _Sort { due, priority, category, changed }

/// Etykiety trybów sortowania.
const _sortLabels = {
  _Sort.due: 'Termin i priorytet',
  _Sort.priority: 'Priorytet',
  _Sort.category: 'Kategoria',
  _Sort.changed: 'Ostatnia zmiana',
};

/// Lista zadań z wyszukiwaniem, filtrami (status, priorytet, termin, kategoria) i sortowaniem.
class ListScreen extends StatefulWidget {
  const ListScreen({super.key, required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;

  @override
  State<ListScreen> createState() => _ListScreenState();
}

/// Stan Listy: zapytanie, zbiory filtrów i tryb sortowania (tylko w pamięci ekranu).
class _ListScreenState extends State<ListScreen> {
  String _q = '';
  final _statuses = <TaskStatus>{};
  final _priorities = <TaskPriority>{};
  final _cats = <String>{};
  DueFilter _due = DueFilter.all;
  _Sort _sort = _Sort.due;
  late final _tasks = widget.repo.watchTasks();
  late final _catStream = widget.repo.watchCategories();

  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Czy [t] spełnia wszystkie aktywne filtry; pusty zbiór filtra oznacza „bez ograniczenia”.
  bool _matches(Task t, Map<String, Category> cats) {
    final q = _q.trim().toLowerCase();
    if (q.isNotEmpty &&
        !t.title.toLowerCase().contains(q) &&
        !t.description.toLowerCase().contains(q)) {
      return false;
    }
    if (_statuses.isNotEmpty && !_statuses.contains(t.status)) return false;
    if (_priorities.isNotEmpty && !_priorities.contains(t.priority)) {
      return false;
    }
    if (!categoryMatches(_cats, cats[t.categoryId])) return false;
    return dueMatches(_due, t.dueDate, today());
  }

  /// Zeruje wyszukiwanie i wszystkie filtry.
  void _clear() => setState(() {
    _q = '';
    _search.clear();
    _statuses.clear();
    _priorities.clear();
    _cats.clear();
    _due = DueFilter.all;
  });

  /// Pigułki wielokrotnego wyboru dla [values]; kliknięcie przełącza element w [sel].
  List<Widget> _pills<T>(
    Iterable<T> values,
    Set<T> sel,
    String Function(T) label,
  ) => [
    for (final v in values)
      FilterPill(
        label: label(v),
        active: sel.contains(v),
        onTap: () =>
            setState(() => sel.contains(v) ? sel.remove(v) : sel.add(v)),
      ),
  ];

  /// Porównanie wg wybranego sortowania; remisy rozstrzyga wspólny komparator Tablicy.
  int _compare(Task a, Task b, Map<String, Category> cats) {
    final c = switch (_sort) {
      _Sort.due => 0, // wspólny komparator niżej (ten sam co Tablica)
      _Sort.priority => a.priority.index.compareTo(b.priority.index),
      _Sort.category => () {
        final x = cats[a.categoryId]?.name.toLowerCase(),
            y = cats[b.categoryId]?.name.toLowerCase();
        if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
        return x.compareTo(y);
      }(),
      _Sort.changed => b.updatedAt.compareTo(a.updatedAt),
    };
    return c != 0 ? c : TaskRepository.compareTasks(a, b);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: StreamBuilder<List<Category>>(
        stream: _catStream,
        initialData: const [],
        builder: (context, cs) {
          final catList = cs.data ?? const <Category>[];
          final cats = {for (final c in catList) c.id: c};
          return Column(
            children: [
              ScreenHeader(
                'Lista',
                repo: widget.repo,
                sync: widget.sync,
                actions: [
                  PopupMenuButton<_Sort>(
                    tooltip: 'Sortuj',
                    icon: const Icon(Icons.sort),
                    initialValue: _sort,
                    onSelected: (v) => setState(() => _sort = v),
                    itemBuilder: (_) => [
                      for (final s in _Sort.values)
                        PopupMenuItem(value: s, child: Text(_sortLabels[s]!)),
                    ],
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SearchBar(
                  controller: _search,
                  hintText: 'Szukaj w tytule i opisie',
                  leading: const Icon(Icons.search),
                  elevation: const WidgetStatePropertyAll(0),
                  backgroundColor: const WidgetStatePropertyAll(capsule),
                  shape: const WidgetStatePropertyAll(
                    StadiumBorder(side: BorderSide(color: rule)),
                  ),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              PillRow([
                ..._pills(TaskStatus.values, _statuses, statusLabel),
                ..._pills(TaskPriority.values, _priorities, priorityLabel),
              ]),
              const SizedBox(height: 8),
              PillRow([
                for (final d in DueFilter.values)
                  FilterPill(
                    label: _dueLabels[d]!,
                    active: _due == d,
                    onTap: () => setState(() => _due = d),
                  ),
              ]),
              const SizedBox(height: 8),
              CategoryFilter(
                categories: catList,
                selected: _cats,
                onChanged: (s) => setState(
                  () => _cats
                    ..clear()
                    ..addAll(s),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: StreamBuilder<List<Task>>(
                  stream: _tasks,
                  initialData: const [],
                  builder: (context, snap) {
                    final tasks =
                        (snap.data ?? const <Task>[])
                            .where((t) => _matches(t, cats))
                            .toList()
                          ..sort((a, b) => _compare(a, b, cats));
                    if (tasks.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('Nic nie pasuje do filtrów'),
                            TextButton(
                              onPressed: _clear,
                              child: const Text('Wyczyść filtry'),
                            ),
                          ],
                        ),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                      itemCount: tasks.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final t = tasks[i];
                        return TaskCard(
                          task: t,
                          category: cats[t.categoryId],
                          statusDot: true,
                          onTap: () =>
                              openTask(context, widget.repo, widget.sync, t.id),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
