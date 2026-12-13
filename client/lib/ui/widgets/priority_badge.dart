import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Plakietka priorytetu zadania; P0 ma pełne wypełnienie, pozostałe półprzezroczyste.
class PriorityBadge extends StatelessWidget {
  const PriorityBadge(this.priority, {super.key});

  /// Priorytet do pokazania.
  final TaskPriority priority;

  @override
  Widget build(BuildContext context) {
    final c = priorityColor(priority);
    return Semantics(
      label: 'Priorytet: ${priorityName(priority)}',
      excludeSemantics: true,
      child: Container(
        // Stała szerokość, żeby plakietki w kolejnych kartach były wyrównane.
        width: 44,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(vertical: 2),
        decoration: ShapeDecoration(
          color: priority == TaskPriority.p0 ? c : c.withValues(alpha: 0.16),
          shape: StadiumBorder(
            side: BorderSide(color: c.withValues(alpha: 0.6)),
          ),
        ),
        child: Text(
          priorityLabel(priority),
          style: mono.copyWith(
            color: priority == TaskPriority.p0 ? voidBg : c,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
