import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/progress_flow.dart';
import 'package:briksban/ui/task_detail_screen.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/category_filter.dart';
import 'package:briksban/ui/widgets/column_switcher.dart';
import 'package:briksban/ui/widgets/empty_column.dart';
import 'package:briksban/ui/widgets/screen_header.dart';
import 'package:briksban/ui/widgets/stats_strip.dart';
import 'package:briksban/ui/widgets/task_card.dart';
import 'package:material_ui/material_ui.dart';

/// Tablica Kanban: trzy kolumny (Plan, In Progress, Done) z filtrami i przeciąganiem.
///
/// Poniżej 720 px układ telefonu: jedna kolumna na stronę [PageView] i przełącznik kolumn.
class BoardScreen extends StatefulWidget {
  const BoardScreen({super.key, required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

/// Stan tablicy: filtry kategorii i „Pilne” oraz bieżąca strona telefonu.
class _BoardScreenState extends State<BoardScreen> {
  late final _tasks = widget.repo.watchTasks();
  late final _cats = widget.repo.watchCategories();
  final _sel = <String>{}; // filtr tylko w pamięci ekranu
  var _urgent = false; // filtr „tylko pilne”, tylko w pamięci ekranu
  final _pages = PageController();
  var _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// Przełącza stronę kolumny; bez animacji, gdy system je wyłącza.
  void _select(int i) {
    setState(() => _page = i);
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(i);
    } else {
      _pages.animateToPage(
        i,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    // Poniżej 720 px układ telefonu.
    final phone = w < 720;
    final repo = widget.repo, sync = widget.sync;
    return StreamBuilder<List<Category>>(
      stream: _cats,
      initialData: const [],
      builder: (context, cs) => StreamBuilder<List<Task>>(
        stream: _tasks,
        initialData: const [],
        builder: (context, snap) {
          final cats = {for (final c in cs.data ?? const <Category>[]) c.id: c};
          final all = snap.data ?? const <Task>[];
          final shown = all
              .where(
                (t) =>
                    categoryMatches(_sel, cats[t.categoryId]) &&
                    (!_urgent || isUrgent(t)),
              )
              .toList();
          final by = {
            for (final s in TaskStatus.values)
              s: shown.where((t) => t.status == s).toList(),
          };
          // Karty przeciągane od razu myszą (desktop), na telefonie po przytrzymaniu.
          _Column col(TaskStatus s) => _Column(
            status: s,
            tasks: by[s]!,
            cats: cats,
            repo: repo,
            sync: sync,
            instant: !phone,
            headless: phone,
            urgent: _urgent,
          );
          return Column(
            children: [
              ScreenHeader('Tablica', repo: repo, sync: sync),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: StatsStrip(
                  tasks: all,
                  urgentActive: _urgent,
                  onUrgentTap: () => setState(() => _urgent = !_urgent),
                ),
              ),
              if (phone)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: ColumnSwitcher(
                    index: _page,
                    counts: {
                      for (final s in TaskStatus.values) s: by[s]!.length,
                    },
                    onSelect: _select,
                    onDrop: (t, s) => moveWithRules(context, repo, t, s),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: CategoryFilter(
                  categories: cs.data ?? const [],
                  selected: _sel,
                  onChanged: (s) => setState(
                    () => _sel
                      ..clear()
                      ..addAll(s),
                  ),
                ),
              ),
              Expanded(
                child: phone
                    ? PageView(
                        controller: _pages,
                        onPageChanged: (i) => setState(() => _page = i),
                        children: [
                          for (final s in TaskStatus.values)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                              child: col(s),
                            ),
                        ],
                      )
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final s in TaskStatus.values)
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    right: s == TaskStatus.done ? 0 : 12,
                                  ),
                                  child: col(s),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Karta przeciągalna: mysz od razu (desktop), dotyk po przytrzymaniu.
Widget _draggable(
  Task t,
  Widget card,
  Widget dragging, {
  required bool instant,
}) {
  final feedback = Material(
    type: MaterialType.transparency,
    child: SizedBox(width: 280, child: dragging),
  );
  final dim = Opacity(opacity: 0.4, child: card);
  return instant
      ? Draggable<Task>(
          data: t,
          feedback: feedback,
          childWhenDragging: dim,
          child: card,
        )
      : LongPressDraggable<Task>(
          data: t,
          feedback: feedback,
          childWhenDragging: dim,
          child: card,
        );
}

/// Arkusz „Przenieś do…” (telefon, zamiast przeciągania); ruch idzie przez [moveWithRules].
Future<void> _moveSheet(BuildContext context, TaskRepository repo, Task t) =>
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Przenieś do…')),
            for (final s in TaskStatus.values.where((s) => s != t.status))
              ListTile(
                leading: Icon(Icons.circle, color: statusColor(s), size: 14),
                title: Text(statusLabel(s)),
                onTap: () {
                  Navigator.pop(ctx);
                  moveWithRules(context, repo, t, s);
                },
              ),
          ],
        ),
      ),
    );

/// Kolumna statusu: cel upuszczenia, nagłówek (poza telefonem) i lista kart.
class _Column extends StatelessWidget {
  const _Column({
    required this.status,
    required this.tasks,
    required this.cats,
    required this.repo,
    required this.sync,
    required this.instant,
    required this.headless,
    required this.urgent,
  });
  final TaskStatus status;
  final List<Task> tasks;
  final Map<String, Category> cats;
  final TaskRepository repo;
  final SyncService sync;
  final bool instant;
  final bool urgent; // filtr „Pilne” na ekranie
  final bool headless; // układ telefonu: nagłówek jest w przełączniku kolumn

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) => d.data.status != status,
      onAcceptWithDetails: (d) => moveWithRules(context, repo, d.data, status),
      builder: (context, candidates, _) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: candidates.isEmpty ? Colors.transparent : neon,
          ),
          boxShadow: candidates.isEmpty ? null : glow(),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!headless) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                child: Row(
                  children: [
                    Text(statusLabel(status), style: th.textTheme.titleMedium),
                    const SizedBox(width: 8),
                    Text('${tasks.length}', style: mono.copyWith(color: muted)),
                  ],
                ),
              ),
              Container(
                height: 2,
                color: status == TaskStatus.inProgress ? neon : rule,
              ),
            ],
            Expanded(
              child: tasks.isEmpty
                  ? EmptyColumn(
                      status: status,
                      urgent: urgent,
                      onAdd: () => openTask(context, repo, sync, null, status),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        headless ? 4 : 0,
                        10,
                        headless ? 4 : 0,
                        88,
                      ),
                      itemCount: tasks.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final t = tasks[i];
                        TaskCard card({bool dragging = false}) => TaskCard(
                          task: t,
                          category: cats[t.categoryId],
                          dragging: dragging,
                          editRepo: status == TaskStatus.inProgress
                              ? repo
                              : null,
                          onTap: () => openTask(context, repo, sync, t.id),
                          onMove: headless
                              ? () => _moveSheet(context, repo, t)
                              : null,
                        );
                        return _draggable(
                          t,
                          card(),
                          card(dragging: true),
                          instant: instant,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
