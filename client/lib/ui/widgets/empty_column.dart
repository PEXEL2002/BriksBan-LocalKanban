import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Pusta kolumna: przerywany kafel z ikoną i tekstem, a w Plan także z przyciskiem dodania zadania.
class EmptyColumn extends StatelessWidget {
  const EmptyColumn({
    super.key,
    required this.status,
    required this.onAdd,
    this.urgent = false,
  });
  /// Status kolumny; wybiera ikonę i tekst.
  final TaskStatus status;

  /// Czy włączony jest filtr „Pilne” (zmienia tekst kolumny In Progress).
  final bool urgent;

  /// Wywoływane przyciskiem „Dodaj zadanie” (tylko w kolumnie Plan).
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (status) {
      TaskStatus.plan => (Icons.inbox_outlined, 'Brak zadań w planie'),
      TaskStatus.inProgress => (
        Icons.bolt_outlined,
        urgent
            ? 'Zero pożarów na horyzoncie. Albo wszystko ogarnięte, albo jeszcze nie wiesz, co płonie.'
            : 'Nic nie jest w toku',
      ),
      TaskStatus.done => (
        Icons.task_alt,
        'Ukończone zadania znikają stąd po 3 dniach',
      ),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: CustomPaint(
          painter: const _DashedBorder(),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: capsule,
                    shape: BoxShape.circle,
                    boxShadow: glow(alpha: 0.2),
                  ),
                  child: Icon(icon, size: 24, color: muted),
                ),
                const SizedBox(height: 12),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, color: muted),
                ),
                if (status == TaskStatus.plan) ...[
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: onAdd,
                    child: const Text('+ Dodaj zadanie'),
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

/// Maluje zaokrąglony obrys z kresek (długość 6, odstęp 4); `CustomPaint` nie ma gotowej linii przerywanej.
class _DashedBorder extends CustomPainter {
  const _DashedBorder();
  @override
  void paint(Canvas canvas, Size s) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(16)),
      );
    final p = Paint()
      ..color = rule
      ..style = PaintingStyle.stroke;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 6), p);
      }
    }
  }

  @override
  bool shouldRepaint(_) => false;
}
