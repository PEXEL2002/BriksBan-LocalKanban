import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Przełącznik kolumn w układzie telefonu (zamiast TabBar).
///
/// Segmenty przyjmują też upuszczone karty, więc zadanie można przenieść
/// do innej kolumny bez przełączania widoku.
class ColumnSwitcher extends StatelessWidget {
  const ColumnSwitcher({
    super.key,
    required this.index,
    required this.counts,
    required this.onSelect,
    required this.onDrop,
  });
  /// Indeks aktywnego segmentu w [TaskStatus.values].
  final int index;

  /// Liczba zadań w każdej kolumnie, pokazywana przy nazwie.
  final Map<TaskStatus, int> counts;

  /// Wywoływane z indeksem dotkniętego segmentu.
  final ValueChanged<int> onSelect;

  /// Wywoływane, gdy karta zostanie upuszczona na segment innego statusu.
  final void Function(Task, TaskStatus) onDrop;

  @override
  Widget build(BuildContext context) {
    // Wyłączone animacje systemu: zerowy czas trwania.
    final dur = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: const ShapeDecoration(
        color: capsule,
        shape: StadiumBorder(side: BorderSide(color: rule)),
      ),
      child: Row(
        children: [
          for (final (i, s) in TaskStatus.values.indexed)
            Expanded(
              child: DragTarget<Task>(
                onWillAcceptWithDetails: (d) => d.data.status != s,
                onAcceptWithDetails: (d) => onDrop(d.data, s),
                builder: (context, hover, _) {
                  final on = i == index;
                  return Semantics(
                    button: true,
                    selected: on,
                    label: '${statusLabel(s)}, ${counts[s]}',
                    excludeSemantics: true,
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: () => onSelect(i),
                      child: AnimatedContainer(
                        duration: dur,
                        alignment: Alignment.center,
                        decoration: ShapeDecoration(
                          gradient: on
                              ? LinearGradient(
                                  colors: [
                                    neon.withValues(alpha: 0.28),
                                    neon.withValues(alpha: 0.10),
                                  ],
                                )
                              : null,
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: on
                                  ? neon.withValues(alpha: 0.6)
                                  : hover.isNotEmpty
                                  ? neon
                                  : Colors.transparent,
                            ),
                          ),
                          shadows: on ? glow() : null,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                statusLabel(s),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: on ? ink : muted,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              decoration: const ShapeDecoration(
                                color: track,
                                shape: StadiumBorder(),
                              ),
                              child: Text(
                                '${counts[s]}',
                                style: mono.copyWith(color: on ? ink : muted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
