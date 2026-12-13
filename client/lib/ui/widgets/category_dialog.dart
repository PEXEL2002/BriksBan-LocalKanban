import 'package:briksban/data/database.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/theme.dart';
import 'package:drift/drift.dart' as drift show Value;
import 'package:material_ui/material_ui.dart';

/// Otwiera dialog dodawania (gdy [c] jest `null`) lub edycji kategorii i zapisuje wynik w [repo].
///
/// Edycja przekazuje do repozytorium stan wyjściowy `base`, więc zmiana
/// dokonana w tle (inne urządzenie) kończy się [CategoryConflict]. Użytkownik
/// wybiera wtedy: nadpisać swoją wersją albo odrzucić i wczytać aktualną.
/// Błędy walidacji i zapisu trafiają do SnackBara.
Future<void> showCategoryDialog(
  BuildContext context,
  TaskRepository repo, [
  Category? c,
]) async {
  final r = await showDialog<({String name, CategoryIcon icon, String? color})>(
    context: context,
    builder: (_) => _CategoryDialog(c),
  );
  if (r == null || !context.mounted) return;
  final msg = ScaffoldMessenger.of(context);
  Future<void> write(Category? base) => c == null
      ? repo.createCategory(name: r.name, icon: r.icon, color: r.color)
      : repo.updateCategory(
          c.copyWith(name: r.name, icon: r.icon, color: drift.Value(r.color)),
          base: base,
        );
  try {
    try {
      await write(c);
    } on CategoryConflict catch (e) {
      if (!context.mounted) return;
      final cur = e.current, deleted = cur == null || cur.isDeleted;
      final overwrite = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(
            deleted
                ? 'Kategoria została usunięta na innym urządzeniu'
                : 'Kategoria zmieniła się w tle',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Odrzuć i wczytaj aktualną'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Nadpisz moją wersją'),
            ),
          ],
        ),
      );
      if (overwrite == true) {
        await write(null);
      } else if (!deleted && context.mounted) {
        await showCategoryDialog(context, repo, cur);
      }
    }
  } catch (e) {
    msg.showSnackBar(
      SnackBar(
        content: Text(
          e is ValidationException ? e.message : 'Nie udało się zapisać: $e',
        ),
      ),
    );
  }
}

/// Formularz nazwy, ikony i koloru kategorii; zwraca wybrane wartości przez `Navigator.pop`.
class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog(this.c);

  /// Edytowana kategoria; `null` oznacza dodawanie nowej.
  final Category? c;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

/// Stan formularza kategorii; kontroler nazwy jest zwalniany w [dispose].
class _CategoryDialogState extends State<_CategoryDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.c?.name ?? '');
  late var icon = widget.c?.icon ?? CategoryIcon.other;
  late var color = widget.c?.color;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    return AlertDialog(
      title: Text(c == null ? 'Nowa kategoria' : 'Edytuj kategorię'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _name,
                autofocus: true,
                maxLength: 40,
                decoration: const InputDecoration(labelText: 'Nazwa'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Podaj nazwę kategorii' : null,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final i in CategoryIcon.values)
                    Tooltip(
                      message: categoryIconLabel(i),
                      child: ChoiceChip(
                        showCheckmark: false,
                        label: Icon(categoryIconData(i), size: 20),
                        selected: icon == i,
                        onSelected: (_) => setState(() => icon = i),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final hex in categoryPalette)
                    Tooltip(
                      message: hex ?? 'Domyślny',
                      child: Semantics(
                        button: true,
                        selected: color == hex,
                        label: hex ?? 'Domyślny',
                        excludeSemantics: true,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => setState(() => color = hex),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: categoryColor(hex, icon),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: color == hex ? ink : rule,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState!.validate()) {
              Navigator.pop(context, (
                name: _name.text,
                icon: icon,
                color: color,
              ));
            }
          },
          child: const Text('Zapisz kategorię'),
        ),
      ],
    );
  }
}
