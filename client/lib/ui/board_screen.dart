import 'package:material_ui/material_ui.dart';
import '../data/database.dart';
import '../data/task_repository.dart';
import '../data/sync_service.dart';
import 'task_detail_screen.dart';

class BoardScreen extends StatelessWidget {
  const BoardScreen({super.key, required this.repo, required this.sync});
  final TaskRepository repo;
  final SyncService sync;
  Future<void> _add(BuildContext context) async {
    final input = TextEditingController();
    final title = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Nowe zadanie'), content: TextField(controller: input, autofocus: true),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Anuluj')),
        FilledButton(onPressed: () => Navigator.pop(ctx, input.text), child: const Text('Dodaj'))]));
    // The dialog route may still be animating while its TextField is mounted.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
    if (title != null && title.trim().isNotEmpty) await repo.createTask(title: title);
  }
  Widget _list(BuildContext context, List<Task> tasks) => tasks.isEmpty
    ? const Center(child: Text('Brak zadań'))
    : ListView(children: [for (final task in tasks) ListTile(
        title: Text(task.title), subtitle: Text(task.status.name), onTap: () => openTask(context, repo, sync, task.id))]);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('BriksBan')),
    floatingActionButton: FloatingActionButton(onPressed: () => openTask(context, repo, sync), child: const Icon(Icons.add)),
    body: StreamBuilder<List<Task>>(stream: repo.watchTasks(), initialData: const [],
      builder: (context, snap) { final tasks = snap.data ?? const <Task>[]; return DefaultTabController(length: 3, child: Column(children: [
      const TabBar(tabs: [Tab(text: 'Plan'), Tab(text: 'In Progress'), Tab(text: 'Done')]),
      Expanded(child: TabBarView(children: [for (final status in TaskStatus.values)
        _list(context, tasks.where((t) => t.status == status).toList())])),
    ])); }));
}
