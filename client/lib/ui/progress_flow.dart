import 'package:briksban/data/database.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Suwak 0..100 (krok 5) i przyciski 0/25/50/75/100%.
///
/// [onChanged] wywoływane jest w trakcie zmiany, [onCommit] po puszczeniu suwaka lub kliknięciu przycisku.
/// Przy [enabled] = false kontrolki są nieaktywne.
class ProgressControls extends StatelessWidget {
  const ProgressControls({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onCommit,
    this.enabled = true,
  });
  final int value;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onCommit;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(
            child: Slider(
              value: value.toDouble(),
              max: 100,
              divisions: 20,
              onChanged: enabled ? (d) => onChanged(d.round()) : null,
              onChangeEnd: enabled ? (d) => onCommit(d.round()) : null,
            ),
          ),
          SizedBox(
            width: 48,
            child: Text('$value%', textAlign: TextAlign.right, style: mono),
          ),
        ],
      ),
      for (final row in const [
        [0, 25, 50],
        [75, 100],
      ])
        Padding(
          padding: EdgeInsets.only(top: row.first == 0 ? 0 : 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final p in row)
                Padding(
                  padding: EdgeInsets.only(left: p == row.first ? 0 : 8),
                  child: SizedBox(
                    width: 64,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                      onPressed: enabled
                          ? () {
                              onChanged(p);
                              onCommit(p);
                            }
                          : null,
                      child: Text('$p%'),
                    ),
                  ),
                ),
            ],
          ),
        ),
    ],
  );
}

/// Dialog potwierdzenia z przyciskami „Anuluj” i [yes]; zamknięcie bez wyboru daje `false`.
Future<bool> _confirm(BuildContext context, String text, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// R1: pytanie po osiągnięciu 100% postępu, czy przenieść zadanie do Done.
Future<bool> confirmDone100(BuildContext context) => _confirm(
  context,
  'Postęp wynosi 100%. Czy zadanie jest wykonane w całości? Przenieść je do Done?',
  'Przenieś do Done',
);

/// R2: pytanie przy przenoszeniu do Done z postępem [progress] poniżej 100%.
Future<bool> confirmMoveDone(BuildContext context, int progress) => _confirm(
  context,
  'Postęp wynosi $progress%. Oznaczyć zadanie jako wykonane w 100% i przenieść do Done?',
  'Oznacz i przenieś',
);

/// Dialog z suwakiem postępu; zwraca wybraną wartość albo `null` po anulowaniu.
Future<int?> _progressDialog(
  BuildContext context,
  String title,
  int initial,
  String cancel,
  String ok,
) {
  var v = initial;
  return showDialog<int>(
    context: context,
    builder: (ctx) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: StatefulBuilder(
          builder: (ctx, setState) => Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 12),
                ProgressControls(
                  value: v,
                  onChanged: (x) => setState(() => v = x),
                  onCommit: (x) => setState(() => v = x),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(cancel),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, v),
                      child: Text(ok),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// R3: pytanie o aktualny postęp PRZED wyjściem z Done.
///
/// `null` (Cofnij, Esc, tap obok) oznacza, że zadanie zostaje w Done.
Future<int?> askProgress(BuildContext context) => _progressDialog(
  context,
  'Cofnięto do realizacji. Jaki jest aktualny postęp?',
  100,
  'Cofnij',
  'Zatwierdź',
);

/// Dialog postępu z karty zadania, startuje od [initial]; wartość zapisuje dopiero „Zapisz”.
Future<int?> pickProgress(BuildContext context, int initial) => _progressDialog(
  context,
  'Zaktualizuj postęp zadania',
  initial,
  'Anuluj',
  'Zapisz',
);

/// Jedna decyzja przejścia statusu z [from] do [to]: R2 przy wejściu do Done z postępem poniżej 100, R3 przy wyjściu z Done.
///
/// Zwraca docelowy status z postępem albo `null`, gdy użytkownik anulował.
/// R1 (dojście suwakiem do 100%) zostaje w kartach i formularzu.
Future<({TaskStatus status, int? progress})?> decideTransition(
  BuildContext context, {
  required TaskStatus from,
  required TaskStatus to,
  int? progress,
}) async {
  if (to == TaskStatus.done &&
      from != to &&
      progress != null &&
      progress < 100) {
    if (!await confirmMoveDone(context, progress)) return null;
    return (status: to, progress: 100);
  }
  if (from == TaskStatus.done && to != from && progress != null) {
    if (!context.mounted) return null;
    final v = await askProgress(context);
    return v == null ? null : (status: to, progress: v);
  }
  return (status: to, progress: progress);
}

/// Przenosi zadanie [t] do statusu [to] z regułami R2 i R3 (przeciągnięcie, „Przenieś do…”).
///
/// Postęp trafia do [repo] tylko, gdy decyzja go zmieniła.
Future<void> moveWithRules(
  BuildContext context,
  TaskRepository repo,
  Task t,
  TaskStatus to,
) async {
  if (to == t.status) return;
  final d = await decideTransition(
    context,
    from: t.status,
    to: to,
    progress: t.progress,
  );
  if (d == null) return;
  await repo.moveTask(
    t.id,
    d.status,
    progress: d.progress == t.progress ? null : d.progress,
  );
}
