import 'package:briksban/data/database.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/progress_flow.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/category_tag.dart';
import 'package:briksban/ui/widgets/priority_badge.dart';
import 'package:briksban/ui/widgets/progress_bar.dart';
import 'package:material_ui/material_ui.dart';

/// Karta zadania: termin, kategoria, priorytet, tytuł i opcjonalny pasek postępu.
///
/// Używana na Tablicy i w Liście; dodatkowe elementy włączają parametry
/// [onMove], [editRepo], [statusDot] i [dragging].
class TaskCard extends StatefulWidget {
  const TaskCard({
    super.key,
    required this.task,
    this.category,
    this.onTap,
    this.onMove,
    this.editRepo,
    this.statusDot = false,
    this.dragging = false,
  });
  /// Zadanie do pokazania.
  final Task task;

  /// Null = brak lub usunięta kategoria (nic nie rysujemy).
  final Category? category;
  /// Wywoływane po dotknięciu karty.
  final VoidCallback? onTap;

  /// Gdy ustawione, karta ma przycisk „Przenieś do…” (układ telefonu).
  final VoidCallback? onMove;

  /// Gdy ustawione, wskaźnik postępu jest interaktywny (In Progress na Tablicy).
  final TaskRepository? editRepo;

  /// Kropka koloru statusu (Lista).
  final bool statusDot;

  /// Karta przeciągana: obrys neon i poświata.
  final bool dragging;

  @override
  State<TaskCard> createState() => _TaskCardState();
}

/// Stan karty; śledzi fokus klawiatury (obrys neon) i obsługuje zmianę postępu.
class _TaskCardState extends State<TaskCard> {
  var _focused = false;

  /// Zapisuje postęp [v] (obcięty do 0-100) przez [TaskCard.editRepo].
  ///
  /// Dojście do 100 w zadaniu jeszcze nie ukończonym najpierw pyta o
  /// potwierdzenie i przenosi je do Done. Anulowanie niczego nie zapisuje.
  Future<void> _set(int v) async {
    final t = widget.task, repo = widget.editRepo!;
    v = v.clamp(0, 100);
    if (v == 100 && t.status != TaskStatus.done) {
      if (await confirmDone100(context)) {
        await repo.moveTask(t.id, TaskStatus.done, progress: 100);
      }
      return; // Anulowano: wskaźnik zostaje przy poprzedniej wartości.
    }
    await repo.setProgress(t.id, v);
  }

  /// Pokazuje wybór postępu i zapisuje go, jeśli różni się od obecnego.
  Future<void> _pick() async {
    final v = await pickProgress(context, widget.task.progress!);
    if (v != null && v != widget.task.progress) await _set(v);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final th = Theme.of(context);
    final due = t.dueDate;
    final open = t.status != TaskStatus.done;
    final n = today();
    // UTC, żeby zmiana czasu nie psuła różnicy w dniach.
    final days = due == null
        ? null
        : DateTime.utc(
            due.year,
            due.month,
            due.day,
          ).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
    final overdue = open && days != null && days < 0;
    final soon = open && days != null && days >= 0 && days <= 1;
    final dueColor = overdue || soon ? alert : muted;
    final p = t.progress;
    final edit = widget.editRepo != null && p != null;
    final bar = p == null ? null : ProgressBar(value: p, status: t.status);
    Widget iconBtn(IconData i, String tip, VoidCallback? f) => IconButton(
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      tooltip: tip,
      icon: Icon(i),
      onPressed: f,
    );
    return Container(
      decoration: bento(
        border: widget.dragging || _focused ? neon : rule,
        shadow: widget.dragging ? glow() : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (f) => setState(
            () => _focused =
                f &&
                FocusManager.instance.highlightMode ==
                    FocusHighlightMode.traditional,
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // Expanded zamiast Flexible+Spacer: inaczej wolne miejsce dzieli się na pół i priorytet nie stoi przy krawędzi.
                    Expanded(
                      child: Row(
                        children: [
                          if (due != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: ShapeDecoration(
                                color: overdue
                                    ? alert.withValues(alpha: 0.12)
                                    : track,
                                shape: const StadiumBorder(),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    overdue
                                        ? Icons.warning_amber_rounded
                                        : soon
                                        ? Icons.schedule
                                        : Icons.event_outlined,
                                    size: 14,
                                    color: dueColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${formatDate(due)}${soon ? (days == 0 ? ' dziś' : ' jutro') : ''}',
                                    style: mono.copyWith(
                                      color: dueColor,
                                      fontWeight: overdue
                                          ? FontWeight.w700
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (widget.category != null)
                            Flexible(child: CategoryTag(widget.category!)),
                        ],
                      ),
                    ),
                    if (t.description.isNotEmpty) ...[
                      const Tooltip(
                        message: 'Ma notatkę',
                        child: Icon(Icons.notes, size: 14, color: muted),
                      ),
                      const SizedBox(width: 6),
                    ],
                    PriorityBadge(t.priority),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (widget.statusDot) ...[
                      Tooltip(
                        message: statusLabel(t.status),
                        child: Icon(
                          Icons.circle,
                          size: 10,
                          color: statusColor(t.status),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        t.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: th.textTheme.titleMedium,
                      ),
                    ),
                    if (widget.onMove != null && bar == null)
                      iconBtn(Icons.more_horiz, 'Przenieś do…', widget.onMove),
                  ],
                ),
                if (bar != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: edit
                            ? Tooltip(
                                message: 'Ustaw postęp',
                                child: InkWell(onTap: _pick, child: bar),
                              )
                            : bar,
                      ),
                      if (edit) ...[
                        iconBtn(
                          Icons.remove,
                          'Zmniejsz postęp o 10%',
                          p > 0 ? () => _set(p - 10) : null,
                        ),
                        iconBtn(
                          Icons.add,
                          'Zwiększ postęp o 10%',
                          p < 100 ? () => _set(p + 10) : null,
                        ),
                      ],
                      if (widget.onMove != null)
                        iconBtn(
                          Icons.more_horiz,
                          'Przenieś do…',
                          widget.onMove,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
