import 'package:material_ui/material_ui.dart';
import '../data/task_repository.dart';
import '../data/sync_service.dart';
import 'theme.dart';
import 'board_screen.dart';
import 'list_screen.dart';
import 'settings_screen.dart';

class BriksBanApp extends StatefulWidget {
  const BriksBanApp({super.key, required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;
  @override
  State<BriksBanApp> createState() => _BriksBanAppState();
}
class _BriksBanAppState extends State<BriksBanApp> {
  int _index = 0;
  @override
  Widget build(BuildContext context) => MaterialApp(title: 'BriksBan',
    debugShowCheckedModeBanner: false, theme: buildTheme(),
    home: Scaffold(body: IndexedStack(index: _index, children: [BoardScreen(repo: widget.repo, sync: widget.sync), ListScreen(repo: widget.repo, sync: widget.sync), SettingsScreen(repo: widget.repo, sync: widget.sync)]), bottomNavigationBar: NavigationBar(selectedIndex: _index, onDestinationSelected: (i) => setState(() => _index = i), destinations: [const NavigationDestination(icon: Icon(Icons.view_kanban), label: 'Tablica'), const NavigationDestination(icon: Icon(Icons.list), label: 'Lista'), const NavigationDestination(icon: Icon(Icons.settings), label: 'Ustawienia')])));
}
