import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/widgets/sync_indicator.dart';
import 'package:material_ui/material_ui.dart';

/// Nagłówek ekranu: tytuł po lewej, chmura synchronizacji po prawej ([actions] stoją przed chmurą).
class ScreenHeader extends StatelessWidget {
  const ScreenHeader(
    this.title, {
    super.key,
    required this.repo,
    required this.sync,
    this.actions = const [],
  });
  /// Tytuł ekranu.
  final String title;

  /// Repozytorium, z którego chmura bierze liczbę oczekujących zmian.
  final TaskRepository repo;

  /// Usługa synchronizacji, której stan pokazuje chmura.
  final SyncService sync;

  /// Dodatkowe przyciski między tytułem a chmurą.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
            ...actions,
            const SizedBox(width: 8),
            SyncIndicator(repo: repo, sync: sync),
          ],
        ),
      ),
    ),
  );
}
