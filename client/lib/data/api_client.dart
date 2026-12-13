import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'database.dart';

/// Błąd synchronizacji z komunikatem po polsku; [toString] zwraca sam [message].
class SyncException implements Exception {
  SyncException(this.message);

  /// Komunikat pokazywany użytkownikowi.
  final String message;
  @override
  String toString() => message;
}

/// Mapowanie [TaskStatus] na nazwy statusów w JSON-ie serwera.
const _statusWire = {
  TaskStatus.plan: 'plan',
  TaskStatus.inProgress: 'in_progress',
  TaskStatus.done: 'done',
};

/// Zamienia zadanie [t] na JSON zmiany (`TaskChange`) wysyłany do serwera.
///
/// Termin trafia jako sama data `yyyy-MM-dd`, a `base_version` to wersja lokalna.
Map<String, dynamic> taskToWire(Task t) => {
      'id': t.id,
      'title': t.title,
      'description': t.description,
      'status': _statusWire[t.status],
      'priority': t.priority.name,
      'due_date':
          t.dueDate == null ? null : DateFormat('yyyy-MM-dd').format(t.dueDate!),
      'category_id': t.categoryId,
      'progress': t.progress,
      'updated_at': t.updatedAt.toUtc().toIso8601String(),
      'is_deleted': t.isDeleted,
      'base_version': t.version,
      'auto_purge': t.autoPurge,
    };

/// Zamienia kategorię [c] na JSON zmiany (`CategoryChange`) wysyłany do serwera.
Map<String, dynamic> categoryToWire(Category c) => {
      'id': c.id,
      'name': c.name,
      'icon': c.icon.name,
      'color': c.color,
      'updated_at': c.updatedAt.toUtc().toIso8601String(),
      'is_deleted': c.isDeleted,
      'base_version': c.version,
    };

/// Buduje z JSON-a serwera [j] lokalną kategorię, od razu oznaczoną jako zsynchronizowana.
Category categoryFromWire(Map<String, dynamic> j) => Category(
      id: j['id'] as String,
      name: j['name'] as String,
      icon: CategoryIcon.values.byName(j['icon'] as String),
      color: j['color'] as String?,
      updatedAt: DateTime.parse(j['updated_at'] as String).toUtc(),
      isDeleted: j['is_deleted'] as bool? ?? false,
      version: j['version'] as int,
      isDirty: false,
      localRevision: 0, // przy zapisie pomijane, zostaje wartość lokalna
    );

/// Buduje z JSON-a serwera [j] lokalne zadanie, od razu oznaczone jako zsynchronizowane.
///
/// Rzuca [StateError], gdy `status` nie jest znanym statusem, a [ArgumentError], gdy nieznany jest `priority`.
Task taskFromWire(Map<String, dynamic> j) {
  final due = j['due_date'] as String?;
  final d = due == null ? null : DateTime.parse(due); // lokalna północ
  return Task(
    id: j['id'] as String,
    title: j['title'] as String,
    description: j['description'] as String? ?? '',
    status: _statusWire.entries.firstWhere((e) => e.value == j['status']).key,
    priority: TaskPriority.values.byName(j['priority'] as String),
    dueDate: d,
    categoryId: j['category_id'] as String?,
    progress: j['progress'] as int?,
    updatedAt: DateTime.parse(j['updated_at'] as String).toUtc(),
    isDeleted: j['is_deleted'] as bool? ?? false,
    version: j['version'] as int,
    isDirty: false,
    localRevision: 0,
    autoPurge: false,
  );
}

/// Cienki klient HTTP do endpointów `/sync` i `/health` serwera.
class ApiClient {
  /// Używa podanego [client] albo tworzy własnego; [close] zamyka tylko własnego.
  ApiClient([http.Client? client])
      : _client = client ?? http.Client(),
        _owns = client == null;
  final http.Client _client;
  final bool _owns;

  /// Zamyka klienta HTTP, o ile został utworzony w tej klasie.
  void close() {
    if (_owns) _client.close();
  }

  /// Wysyła `POST /sync` ze zmianami [categories] i [tasks] oraz kursorem [since] i zwraca zdekodowaną `SyncResponse`.
  ///
  /// [dbEpoch] to identyfikator bazy serwera zapamiętany przy poprzednim sync (null przy pierwszym).
  /// Rzuca [SyncException] przy statusie innym niż 200; timeout to 10 s.
  Future<Map<String, dynamic>> sync(
      String baseUrl, int since, List<Category> categories, List<Task> tasks,
      {String? dbEpoch}) async {
    final res = await _client
        .post(Uri.parse('$baseUrl/sync'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'since': since,
              'db_epoch': dbEpoch,
              'category_changes': categories.map(categoryToWire).toList(),
              'changes': tasks.map(taskToWire).toList(),
            }))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw SyncException('Serwer odpowiedział ${res.statusCode}');
    }
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  /// Odpytuje `GET /health` i zwraca czas odpowiedzi.
  ///
  /// Rzuca [SyncException] przy statusie innym niż 200; timeout to 5 s.
  Future<Duration> health(String baseUrl) async {
    final sw = Stopwatch()..start();
    final res = await _client
        .get(Uri.parse('$baseUrl/health'))
        .timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) {
      throw SyncException('Serwer odpowiedział ${res.statusCode}');
    }
    return sw.elapsed;
  }
}
