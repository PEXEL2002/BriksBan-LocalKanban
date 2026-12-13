import 'package:material_ui/material_ui.dart';
import 'data/task_repository.dart';
import 'data/sync_service.dart';
import 'ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(BriksBanApp(repo: TaskRepository(), sync: SyncService()));
}
