import 'package:briksban/data/config.dart';
import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/app.dart';
import 'package:material_ui/material_ui.dart';

/// Punkt wejścia: ładuje adres API, otwiera bazę, buduje repozytorium i synchronizację, uruchamia UI.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized(); // rootBundle musi działać przed runApp
  final serverUrl = await loadApiBaseUrl();
  final db = AppDatabase.open();
  final repo = TaskRepository(db);
  final sync = SyncService(db, repo, serverUrl: serverUrl)..start();
  runApp(BriksBanApp(repo: repo, sync: sync));
}
