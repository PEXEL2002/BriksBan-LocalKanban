import 'package:material_ui/material_ui.dart';
import 'data/database.dart';
import 'data/task_repository.dart';
import 'data/sync_service.dart';
import 'ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.open();
  runApp(BriksBanApp(repo: TaskRepository(db), sync: SyncService()));
}
