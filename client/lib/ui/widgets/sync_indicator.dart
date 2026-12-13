import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/theme.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Gotowy do wyświetlenia stan synchronizacji: tekst, kolor, ikona, liczba oczekujących zmian i flaga trwającej synchronizacji.
typedef SyncView = ({
  String text,
  Color color,
  IconData icon,
  int pending,
  bool syncing,
});

/// Opisuje stan synchronizacji [s] przy [n] oczekujących zmianach.
///
/// Wspólne źródło tekstu, koloru i ikony dla chmury w nagłówku i ekranu Ustawienia.
SyncView describeSync(SyncStatus s, int n) {
  final pending = n > 0 ? '$n oczekujące' : null;
  final (text, color, icon) = switch (s.phase) {
    SyncPhase.syncing => ('Synchronizacja…', neon, Icons.cloud_sync_outlined),
    SyncPhase.offline => (
      pending == null ? 'Offline' : 'Offline, $pending',
      offline,
      Icons.cloud_off_outlined,
    ),
    SyncPhase.error => (
      'Błąd synchronizacji${s.message == null ? '' : ': ${s.message}'}',
      offline,
      Icons.cloud_off_outlined,
    ),
    _ when n > 0 => (pending!, neon, Icons.cloud_upload_outlined),
    _ when s.lastSyncAt != null => (
      'Zsynchronizowano ${DateFormat.Hm().format(s.lastSyncAt!.toLocal())}',
      ok,
      Icons.cloud_done_outlined,
    ),
    _ => ('Gotowe', ok, Icons.cloud_done_outlined),
  };
  return (
    text: text,
    color: color,
    icon: icon,
    pending: n,
    syncing: s.phase == SyncPhase.syncing,
  );
}

/// Łączy stan [SyncService] z liczbą oczekujących zmian i przekazuje [SyncView] do [builder].
class SyncBuilder extends StatefulWidget {
  const SyncBuilder({
    super.key,
    required this.repo,
    required this.sync,
    required this.builder,
  });

  /// Źródło strumienia liczby oczekujących zmian.
  final TaskRepository repo;

  /// Usługa synchronizacji, której stan jest obserwowany.
  final SyncService sync;

  /// Buduje widżet na podstawie aktualnego [SyncView].
  final Widget Function(BuildContext, SyncView) builder;

  @override
  State<SyncBuilder> createState() => _SyncBuilderState();
}

/// Stan [SyncBuilder]; trzyma strumień oczekujących zmian przez cały czas życia widżetu.
class _SyncBuilderState extends State<SyncBuilder> {
  // Jeden strumień na cały czas życia: nowy w build() zerowałby licznik przy każdej zmianie fazy.
  late final _pending = widget.repo.watchPendingCount();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<SyncStatus>(
    valueListenable: widget.sync.status,
    builder: (context, s, _) => StreamBuilder<int>(
      stream: _pending,
      initialData: 0,
      builder: (context, snap) =>
          widget.builder(context, describeSync(s, snap.data ?? 0)),
    ),
  );
}

/// Okrągła ikona chmury w nagłówku: pokazuje stan synchronizacji i licznik oczekujących zmian.
///
/// Dotknięcie uruchamia synchronizację i pokazuje wynik w SnackBarze.
class SyncIndicator extends StatelessWidget {
  const SyncIndicator({super.key, required this.repo, required this.sync});

  /// Repozytorium, z którego pochodzi liczba oczekujących zmian.
  final TaskRepository repo;

  /// Usługa synchronizacji uruchamiana dotknięciem.
  final SyncService sync;

  /// Synchronizuje od razu i pokazuje podsumowanie stanu w SnackBarze.
  Future<void> _tap(BuildContext context) async {
    final bar = ScaffoldMessenger.of(context);
    await sync.syncNow();
    final n = await repo.watchPendingCount().first;
    bar
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(describeSync(sync.status.value, n).text)),
      );
  }

  @override
  Widget build(BuildContext context) => SyncBuilder(
    repo: repo,
    sync: sync,
    builder: (context, v) => Tooltip(
      message: v.text,
      child: Semantics(
        button: true,
        label: v.text,
        excludeSemantics: true,
        child: InkResponse(
          onTap: () => _tap(context),
          radius: 24,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  decoration: const ShapeDecoration(
                    color: capsule,
                    shape: CircleBorder(side: BorderSide(color: rule)),
                  ),
                ),
                _Spin(
                  on: v.syncing,
                  child: Icon(v.icon, size: 20, color: v.color),
                ),
                if (v.pending > 0)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: ShapeDecoration(
                        color: v.color,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        v.pending > 99 ? '99+' : '${v.pending}',
                        style: mono.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: voidBg,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Obraca [child] tylko podczas synchronizacji i bez `disableAnimations`.
class _Spin extends StatefulWidget {
  const _Spin({required this.on, required this.child});

  /// Czy ikona ma się obracać.
  final bool on;

  /// Obracany widżet.
  final Widget child;

  @override
  State<_Spin> createState() => _SpinState();
}

/// Stan [_Spin]; kontroler animacji jest zwalniany w [dispose].
class _SpinState extends State<_Spin> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Spin old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// Uruchamia lub zatrzymuje obrót zależnie od [_Spin.on] i ustawień dostępności.
  void _sync() {
    final run = widget.on && !MediaQuery.disableAnimationsOf(context);
    if (run && !_c.isAnimating) {
      _c.repeat();
    } else if (!run && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _c, child: widget.child);
}
