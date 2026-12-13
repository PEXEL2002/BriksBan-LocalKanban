import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Czy zadanie [t] jest pilne (licznik „Pilne” i filtr).
///
/// Pilne jest zadanie niezakończone, które ma priorytet P0 albo termin przed
/// dzisiaj. Zadania ze statusem Done nigdy nie są pilne.
bool isUrgent(Task t) =>
    t.status != TaskStatus.done &&
    (t.priority == TaskPriority.p0 || (t.dueDate?.isBefore(today()) ?? false));

/// Mini-dashboard z trzema kafelkami: Plan, In Progress i Pilne.
///
/// Liczy tylko zadania aktywne (status inny niż done). Kafel „Pilne” jest
/// przełącznikiem filtra, gdy podano [onUrgentTap].
class StatsStrip extends StatelessWidget {
  const StatsStrip({
    super.key,
    required this.tasks,
    this.onUrgentTap,
    this.urgentActive = false,
  });
  /// Wszystkie zadania; zakończone są pomijane przy liczeniu.
  final List<Task> tasks;

  /// Wywoływane po dotknięciu kafla „Pilne”; `null` wyłącza interakcję.
  final VoidCallback? onUrgentTap;

  /// Czy filtr „Pilne” jest włączony (kafel dostaje obrys i inną etykietę).
  final bool urgentActive;

  /// Buduje kafel z etykietą [label] i liczbą [n].
  ///
  /// [hot] zaznacza liczbę kolorem alarmu, gdy [n] > 0. Podanie [onTap]
  /// zamienia kafel w przełącznik, a [active] pokazuje jego stan.
  Widget _tile(
    BuildContext context,
    String label,
    int n, {
    bool hot = false,
    VoidCallback? onTap,
    bool active = false,
  }) {
    final phone = MediaQuery.sizeOf(context).width < 720;
    final tile = Container(
      decoration: bento(
        border: active ? neon : rule,
        shadow: active ? glow() : null,
      ),
      padding: EdgeInsets.all(phone ? 10 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 12, height: 2, color: neon),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '$n',
            style: mono.copyWith(
              fontSize: phone ? 22 : 28,
              fontWeight: FontWeight.w600,
              color: hot && n > 0 ? alert : ink,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return Expanded(child: tile);
    return Expanded(
      child: Semantics(
        button: true,
        toggled: active,
        child: Tooltip(
          message: active ? 'Pokaż wszystkie' : 'Pokaż tylko pilne',
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: tile,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = tasks.where((t) => t.status != TaskStatus.done).toList();
    final urgent = active.where(isUrgent).length;
    int count(TaskStatus s) => active.where((t) => t.status == s).length;
    return Row(
      children: [
        _tile(context, 'Plan', count(TaskStatus.plan)),
        const SizedBox(width: 12),
        _tile(context, 'In Progress', count(TaskStatus.inProgress)),
        const SizedBox(width: 12),
        _tile(
          context,
          urgentActive ? 'Pilne, filtr włączony' : 'Pilne',
          urgent,
          hot: true,
          onTap: onUrgentTap,
          active: urgentActive,
        ),
      ],
    );
  }
}
