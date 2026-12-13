import 'package:flutter/foundation.dart';

enum SyncPhase { idle, syncing, ok, offline, error }
class SyncStatus {
  const SyncStatus({this.phase = SyncPhase.idle, this.lastSyncAt,
    this.message, this.lastConflicts = 0});
  final SyncPhase phase;
  final DateTime? lastSyncAt;
  final String? message;
  final int lastConflicts;
}
class SyncResult {
  const SyncResult({this.pushed = 0, this.pulled = 0, this.conflicts = 0});
  final int pushed, pulled, conflicts;
}

/// Local UI adapter; deliberately performs no HTTP requests and starts no timers.
class SyncService {
  SyncService();
  final _status = ValueNotifier(const SyncStatus(phase: SyncPhase.offline,
    message: 'Dane zapisane na urządzeniu. Synchronizacja nie jest jeszcze dostępna.'));
  ValueListenable<SyncStatus> get status => _status;
  Future<SyncResult> syncNow() async => const SyncResult();
  Future<Duration> testConnection() => Future.error(
    StateError('Synchronizacja nie jest jeszcze dostępna'));
  void start() {}
  void dispose() => _status.dispose();
}
