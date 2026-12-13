import 'package:flutter/foundation.dart';
import 'api_client.dart';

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
  SyncService(Object database, Object repository, {this.serverUrl = defaultServerUrl});
  static const defaultServerUrl = 'http://localhost:8000';
  final String serverUrl;
  final _api = ApiClient();
  final _status = ValueNotifier(const SyncStatus(phase: SyncPhase.offline,
    message: 'Dane zapisane na urządzeniu. Synchronizacja nie jest jeszcze dostępna.'));
  ValueListenable<SyncStatus> get status => _status;
  Future<SyncResult> syncNow() async => const SyncResult();
  Future<Duration> testConnection() => _api.health(serverUrl);
  void start() {}
  void dispose() { _api.close(); _status.dispose(); }
}
