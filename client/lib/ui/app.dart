import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/board_screen.dart';
import 'package:briksban/ui/list_screen.dart';
import 'package:briksban/ui/settings_screen.dart';
import 'package:briksban/ui/task_detail_screen.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/glow_fab.dart';
import 'package:material_ui/material_ui.dart';

/// Korzeń aplikacji: ciemny motyw, tło z siatką i powłoka z nawigacją.
class BriksBanApp extends StatelessWidget {
  const BriksBanApp({super.key, required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'BriksBan',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    themeMode: ThemeMode.dark,
    builder: (context, child) => GridBackground(child: child!),
    home: _Shell(repo: repo, sync: sync),
  );
}

/// Powłoka: trzy ekrany w [IndexedStack] i nawigacja zależna od szerokości.
class _Shell extends StatefulWidget {
  const _Shell({required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;

  @override
  State<_Shell> createState() => _ShellState();
}

/// Stan powłoki: zapamiętuje wybraną zakładkę.
class _ShellState extends State<_Shell> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    // IndexedStack trzyma stan ekranów (filtry, przewinięcie) przy przełączaniu zakładek.
    final pages = IndexedStack(
      index: _i,
      children: [
        BoardScreen(repo: widget.repo, sync: widget.sync),
        ListScreen(repo: widget.repo, sync: widget.sync),
        SettingsScreen(repo: widget.repo, sync: widget.sync),
      ],
    );
    // Od 1100 px pionowy pasek z boku, poniżej dolny pasek telefonu.
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final nav = _NavBar(
      index: _i,
      vertical: wide,
      onSelect: (i) => setState(() => _i = i),
    );
    void add() => openTask(context, widget.repo, widget.sync);
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            Container(
              width: 80,
              decoration: const BoxDecoration(
                color: capsule,
                border: Border(right: BorderSide(color: rule)),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    GlowFab(onPressed: add),
                    const SizedBox(height: 24),
                    nav,
                  ],
                ),
              ),
            ),
            Expanded(child: pages),
          ],
        ),
      );
    }
    return Scaffold(
      body: pages,
      // Na Ustawieniach nie ma dodawania zadania.
      floatingActionButton: _i == 2 ? null : GlowFab(onPressed: add),
      bottomNavigationBar: Container(
        // Wysokość paska plus dolny inset (gest systemowy), żeby SafeArea nie ściskał zakładek.
        height: 64 + MediaQuery.paddingOf(context).bottom,
        decoration: const BoxDecoration(
          color: capsule,
          border: Border(top: BorderSide(color: rule)),
        ),
        child: SafeArea(child: nav),
      ),
    );
  }
}

/// Zakładki nawigacji: ikona nieaktywna, ikona aktywna, etykieta.
const _items = [
  (Icons.view_kanban_outlined, Icons.view_kanban, 'Tablica'),
  (Icons.list_alt_outlined, Icons.list_alt, 'Lista'),
  (Icons.settings_outlined, Icons.settings, 'Ustawienia'),
];

/// Smukły pasek nawigacji: poziomy na dole (telefon) albo pionowy z boku (desktop).
class _NavBar extends StatelessWidget {
  const _NavBar({
    required this.index,
    required this.vertical,
    required this.onSelect,
  });
  final int index;
  final bool vertical;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      for (final (i, (o, s, l)) in _items.indexed)
        _NavTile(
          icon: i == index ? s : o,
          label: l,
          active: i == index,
          onTap: () => onSelect(i),
        ),
    ];
    return vertical
        ? Column(children: tiles)
        : Row(children: [for (final t in tiles) Expanded(child: t)]);
  }
}

/// Pojedyncza zakładka z kreską aktywności, ikoną i podpisem.
class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = active ? neon : muted;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 64,
            width: 80,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 16,
                  height: 3,
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: active ? neon : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: active ? glow(alpha: 0.6, blur: 8) : null,
                  ),
                ),
                Icon(icon, size: 22, color: c),
                Text(label, style: TextStyle(fontSize: 11, color: c)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
