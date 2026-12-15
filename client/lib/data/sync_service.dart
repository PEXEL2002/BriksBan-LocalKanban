import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'database.dart';
import 'task_repository.dart';

/// Faza synchronizacji pokazywana w UI.
enum SyncPhase { idle, syncing, ok, offline, error }

/// Stan synchronizacji: faza, czas ostatniego udanego sync, komunikat błędu i liczba konfliktów.
class SyncStatus {
  /// Domyślnie [SyncPhase.idle], bez komunikatu i konfliktów.
  const SyncStatus({
    this.phase = SyncPhase.idle,
    this.lastSyncAt,
    this.message,
    this.lastConflicts = 0,
  });
  /// Bieżąca faza.
  final SyncPhase phase;

  /// Czas ostatniego udanego sync albo null, jeśli jeszcze nie było.
  final DateTime? lastSyncAt;

  /// Komunikat dla użytkownika przy [SyncPhase.offline] i [SyncPhase.error].
  final String? message;

  /// Liczba konfliktów z ostatniego udanego sync.
  final int lastConflicts;
}

/// Wynik jednego sync: ile rekordów wysłano, pobrano i ile było konfliktów.
class SyncResult {
  /// Domyślnie same zera.
  const SyncResult({this.pushed = 0, this.pulled = 0, this.conflicts = 0});
  /// Liczba rekordów przyjętych przez serwer.
  final int pushed;

  /// Liczba rekordów pobranych z serwera.
  final int pulled;

  /// Liczba konfliktów zgłoszonych przez serwer.
  final int conflicts;
}

/// Synchronizuje lokalną bazę z serwerem: co 30 s, 2 s po lokalnej zmianie i na żądanie.
///
/// Po każdej próbie sync (także nieudanej) woła [TaskRepository.purgeOldDone].
class SyncService {
  /// Tworzy usługę; [client] pozwala podstawić klienta HTTP w testach.
  SyncService(this._db, this._repo, {http.Client? client, this.serverUrl = defaultServerUrl})
      : _api = ApiClient(client);

  /// Adres używany, gdy konfiguracja go nie podaje.
  static const defaultServerUrl = 'http://localhost:8000';

  /// Adres API z konfiguracji środowiska ([loadApiBaseUrl]), bez edycji w UI.
  String serverUrl;

  final AppDatabase _db;
  final TaskRepository _repo;
  final ApiClient _api;
  final _status = ValueNotifier(const SyncStatus());
  bool _running = false, _started = false, _disposed = false;
  Timer? _periodic, _debounce;
  StreamSubscription<void>? _sub;

  /// Bieżący stan synchronizacji do obserwowania w UI.
  ValueListenable<SyncStatus> get status => _status;

  /// Publikuje stan [s], chyba że usługa jest już zamknięta.
  void _emit(SyncStatus s) {
    if (!_disposed) _status.value = s;
  }

  /// Czyta wartość klucza [key] z tabeli `KeyValues` (null, gdy brak).
  Future<String?> _get(String key) async => (await (_db.select(_db.keyValues)
            ..where((k) => k.key.equals(key)))
          .getSingleOrNull())
      ?.value;

  /// Zapisuje [value] pod kluczem [key] w tabeli `KeyValues`.
  Future<void> _set(String key, String value) => _db
      .into(_db.keyValues)
      .insertOnConflictUpdate(KeyValuesCompanion.insert(key: key, value: value));

  /// Sprawdza połączenie z serwerem ([url] albo [serverUrl]) i zwraca czas odpowiedzi.
  ///
  /// Błędy sieci i nieprawidłowy adres zamienia na [SyncException] z komunikatem po polsku.
  Future<Duration> testConnection([String? url]) async {
    final base = (url ?? serverUrl).trim().replaceAll(RegExp(r'/+$'), '');
    try {
      return await _api.health(base);
    } on SyncException {
      rethrow;
    } on TimeoutException {
      throw SyncException('przekroczono czas oczekiwania');
    } on SocketException catch (e) {
      throw SyncException(e.message);
    } on http.ClientException catch (e) {
      throw SyncException(e.message);
    } on FormatException {
      throw SyncException('nieprawidłowy adres');
    }
  }

  /// Uruchamia jeden cykl synchronizacji i zwraca jego wynik.
  ///
  /// Gdy cykl już trwa albo usługa jest zamknięta, zwraca pusty [SyncResult]. Błędy trafiają do [status], nie są rzucane.
  Future<SyncResult> syncNow() async {
    if (_running || _disposed) return const SyncResult();
    _running = true;
    _emit(SyncStatus(
        phase: SyncPhase.syncing,
        lastSyncAt: _status.value.lastSyncAt,
        lastConflicts: _status.value.lastConflicts));
    try {
      var result = const SyncResult();
      try {
        var (r, reset) = await _sync();
        // Po resecie rekordy oznaczone jako brakujące na serwerze wysyłamy od razu drugim przebiegiem.
        if (reset) {
          final (r2, _) = await _sync();
          r = SyncResult(
              pushed: r.pushed + r2.pushed,
              pulled: r.pulled + r2.pulled,
              conflicts: r.conflicts + r2.conflicts);
        }
        result = r;
        _emit(SyncStatus(
            phase: SyncPhase.ok, lastSyncAt: DateTime.now(), lastConflicts: r.conflicts));
      } catch (e) {
        final offline = e is SocketException ||
            e is TimeoutException ||
            e is http.ClientException;
        _emit(SyncStatus(
            phase: offline ? SyncPhase.offline : SyncPhase.error,
            lastSyncAt: _status.value.lastSyncAt,
            lastConflicts: _status.value.lastConflicts,
            message: offline ? 'Brak połączenia z serwerem' : e.toString()));
      }
      // Purge dopiero po próbie sync (najpierw pull), także offline.
      if (!_disposed) await _repo.purgeOldDone();
      return result;
    } finally {
      _running = false;
    }
  }

  /// Wysyła zmiany lokalne, stosuje odpowiedź serwera w jednej transakcji i zwraca wynik oraz flagę resetu.
  ///
  /// Reset oznacza `full_resync` albo zmianę adresu serwera. Rzuca [SyncException] przy błędzie HTTP.
  Future<(SyncResult, bool)> _sync() async {
    final dirty = await (_db.select(_db.tasks)
          ..where((t) => t.isDirty.equals(true)))
        .get();
    final dirtyCats = await (_db.select(_db.categories)
          ..where((c) => c.isDirty.equals(true)))
        .get();
    // Rewizje z chwili wysyłki; edycja w trakcie HTTP je zmienia, więc taki wiersz zostaje dirty.
    final sent = {for (final t in dirty) t.id: t.localRevision};
    final sentCats = {for (final c in dirtyCats) c.id: c.localRevision};
    final url = serverUrl;
    final urlChanged = await _get('cursor_url') != url; // też pierwszy sync
    final since = urlChanged ? 0 : int.parse(await _get('cursor') ?? '0');
    final epoch = urlChanged ? null : await _get('db_epoch');
    final res = await _api.sync(url, since, dirtyCats, dirty, dbEpoch: epoch);
    final reset = urlChanged || res['full_resync'] == true;

    List<Map<String, dynamic>> list(String k) =>
        (res[k] as List).cast<Map<String, dynamic>>();
    final applied = list('applied');
    final conflicts = list('conflicts');
    final changes = list('changes');
    final catApplied = list('category_applied');
    final catConflicts = list('category_conflicts');
    final catChanges = list('category_changes');

    await _db.transaction(() async {
      // Kategorie przed zadaniami: klucz obcy (PRAGMA foreign_keys = ON).
      final cats = _db.categories;
      Future<Category?> catRow(String id) =>
          (_db.select(cats)..where((c) => c.id.equals(id))).getSingleOrNull();
      bool catUnchanged(Category? c) => c != null && sentCats[c.id] == c.localRevision;
      // Rewizja zostaje lokalna: companion bez localRevision jej nie nadpisuje.
      CategoriesCompanion up(Category s) =>
          s.toCompanion(false).copyWith(localRevision: const Value.absent()); // toCompanion(false), żeby null też nadpisał kolumnę

      for (final a in catApplied) {
        final c = await catRow(a['id'] as String);
        if (c == null) continue;
        await (_db.update(cats)..where((x) => x.id.equals(c.id))).write(
            CategoriesCompanion(
                version: Value(a['version'] as int),
                isDirty: catUnchanged(c) ? const Value(false) : const Value.absent()));
      }
      for (final c in catConflicts) {
        if (c['resolution'] != 'server_won') continue;
        final s = categoryFromWire(c['server_category'] as Map<String, dynamic>);
        if (catUnchanged(await catRow(s.id))) await _db.into(cats).insertOnConflictUpdate(up(s));
      }
      for (final j in catChanges) {
        final s = categoryFromWire(j);
        final c = await catRow(s.id);
        if (c != null && c.isDirty) continue;
        await _db.into(cats).insertOnConflictUpdate(up(s));
      }

      final tasks = _db.tasks;
      Future<Task?> row(String id) =>
          (_db.select(tasks)..where((t) => t.id.equals(id))).getSingleOrNull();
      bool unchanged(Task? t) => t != null && sent[t.id] == t.localRevision;
      TasksCompanion upT(Task s) =>
          s.toCompanion(false).copyWith(localRevision: const Value.absent());

      for (final a in applied) {
        final t = await row(a['id'] as String);
        if (t == null) continue;
        // Wersję zapisujemy zawsze, by następny push nie był fałszywym konfliktem.
        await (_db.update(tasks)..where((x) => x.id.equals(t.id))).write(
            TasksCompanion(
                version: Value(a['version'] as int),
                isDirty: unchanged(t) ? const Value(false) : const Value.absent()));
      }
      for (final c in conflicts) {
        if (c['resolution'] != 'server_won') continue;
        final s = taskFromWire(c['server_task'] as Map<String, dynamic>);
        if (unchanged(await row(s.id))) await _db.into(tasks).insertOnConflictUpdate(upT(s));
      }
      for (final j in changes) {
        final s = taskFromWire(j);
        final t = await row(s.id);
        if (t != null && t.isDirty) continue; // pójdzie w następnym cyklu
        await _db.into(tasks).insertOnConflictUpdate(upT(s));
      }

      if (reset) {
        // Serwer ich nie zna (nowa baza lub adres): od nowa jako nowe rekordy do wysłania.
        final haveCats = {for (final j in catChanges) j['id'], for (final a in catApplied) a['id']};
        for (final c in await _db.select(cats).get()) {
          if (haveCats.contains(c.id)) continue;
          await (_db.update(cats)..where((x) => x.id.equals(c.id))).write(CategoriesCompanion(
              version: const Value(0),
              isDirty: const Value(true),
              localRevision: Value(c.localRevision + 1)));
        }
        final have = {for (final j in changes) j['id'], for (final a in applied) a['id']};
        for (final t in await _db.select(tasks).get()) {
          if (have.contains(t.id)) continue;
          await (_db.update(tasks)..where((x) => x.id.equals(t.id))).write(TasksCompanion(
              version: const Value(0),
              isDirty: const Value(true),
              localRevision: Value(t.localRevision + 1)));
        }
      }
      await _set('cursor', '${res['cursor']}');
      final newEpoch = res['db_epoch'] as String?;
      if (newEpoch != null) await _set('db_epoch', newEpoch);
      await _set('cursor_url', url);
    });

    return (
      SyncResult(
          pushed: applied.length + catApplied.length,
          pulled: changes.length + catChanges.length,
          conflicts: conflicts.length + catConflicts.length),
      reset
    );
  }

  /// Uruchamia sync od razu, co 30 s i 2 s po każdej lokalnej zmianie; kolejne wywołania są ignorowane.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    syncNow();
    _periodic = Timer.periodic(const Duration(seconds: 30), (_) => syncNow());
    _sub = _repo.localChanges.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 2), syncNow);
    });
  }

  /// Zatrzymuje timery i subskrypcję oraz zamyka [status] i klienta HTTP.
  void dispose() {
    _disposed = true;
    _periodic?.cancel();
    _debounce?.cancel();
    _sub?.cancel();
    _status.dispose();
    _api.close();
  }
}
