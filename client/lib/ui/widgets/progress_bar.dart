import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Pasek postępu z liczbą procent.
///
/// In Progress ma poświatę, Plan jest przygaszony, Done dostaje kolor „ok”.
class ProgressBar extends StatelessWidget {
  const ProgressBar({super.key, required this.value, required this.status});

  /// Postęp w procentach, 0 do 100.
  final int value;

  /// Status zadania; decyduje o wyglądzie wypełnienia.
  final TaskStatus status;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(99);
    final fill = status == TaskStatus.done
        ? BoxDecoration(color: ok, borderRadius: r)
        : BoxDecoration(
            gradient: LinearGradient(
              colors: [
                for (final c in const [flameA, flameB])
                  status == TaskStatus.plan ? c.withValues(alpha: 0.5) : c,
              ],
            ),
            borderRadius: r,
            boxShadow: status == TaskStatus.inProgress ? glow() : null,
          );
    return Semantics(
      label: 'Postęp: $value%',
      excludeSemantics: true,
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 6,
              decoration: BoxDecoration(color: track, borderRadius: r),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                key: const ValueKey('fill'),
                widthFactor: value / 100,
                heightFactor: 1,
                child: DecoratedBox(decoration: fill),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Stała szerokość etykiety, żeby paski w różnych kartach kończyły się w tym samym miejscu.
          SizedBox(
            width: 38,
            child: Text('$value%', textAlign: TextAlign.right, style: mono),
          ),
        ],
      ),
    );
  }
}
