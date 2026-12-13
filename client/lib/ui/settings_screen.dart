import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/category_dialog.dart';
import 'package:briksban/ui/widgets/category_tag.dart';
import 'package:briksban/ui/widgets/screen_header.dart';
import 'package:material_ui/material_ui.dart';

/// Ustawienia: zarządzanie kategoriami i stan synchronizacji z serwerem.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// Stan Ustawień: wynik ostatniego sprawdzenia połączenia.
class _SettingsScreenState extends State<SettingsScreen> {
  /// Polska odmiana „N zadań zostanie” do komunikatu o usuwaniu kategorii.
  static String _tasksText(int n) => n == 1
      ? '1 zadanie zostanie'
      : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14))
      ? '$n zadania zostaną'
      : '$n zadań zostanie';

  /// Usuwa kategorię po potwierdzeniu; zadania z niej zostają bez kategorii.
  Future<void> _deleteCategory(Category c) async {
    final n = await widget.repo.countTasksInCategory(c.id);
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Usunąć kategorię?'),
        content: Text(
          'Usunąć kategorię „${c.name}”?${n > 0 ? ' ${_tasksText(n)} bez kategorii.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Anuluj'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: danger),
            child: const Text('Usuń kategorię'),
          ),
        ],
      ),
    );
    if (yes == true) await widget.repo.deleteCategory(c.id);
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    Widget tile(List<Widget> children) => Container(
      decoration: bento(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
    final categories = tile([
      Text('Kategorie', style: th.textTheme.titleMedium),
      const SizedBox(height: 8),
      StreamBuilder<List<Category>>(
        stream: widget.repo.watchCategories(),
        initialData: const [],
        builder: (context, snap) => Column(
          children: [
            for (final c in snap.data ?? const <Category>[])
              Container(
                height: 44,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: track.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: CategoryTag(c),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edytuj kategorię',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () =>
                          showCategoryDialog(context, widget.repo, c),
                    ),
                    IconButton(
                      tooltip: 'Usuń kategorię',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _deleteCategory(c),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      OutlinedButton.icon(
        onPressed: () => showCategoryDialog(context, widget.repo),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Dodaj kategorię'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: const StadiumBorder(),
          side: const BorderSide(color: neon),
        ),
      ),
    ]);
    const syncTile = Padding(padding: EdgeInsets.all(16), child: Text(
      'Tryb lokalny: dane są zapisywane lokalnie na urządzeniu. Synchronizacja pojawi się w następnym etapie.'));
    return Scaffold(
      body: Column(
        children: [
          ScreenHeader('Ustawienia', repo: widget.repo, sync: widget.sync),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 800;
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: wide
                          ? [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: categories),
                                  const SizedBox(width: 12),
                                  Expanded(child: syncTile),
                                ],
                              ),
                            ]
                          : [categories, const SizedBox(height: 12), syncTile],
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
