import 'package:briksban/data/database.dart';
import 'package:briksban/data/sync_service.dart';
import 'package:briksban/data/task_repository.dart';
import 'package:briksban/ui/progress_flow.dart';
import 'package:briksban/ui/theme.dart';
import 'package:briksban/ui/widgets/category_filter.dart' show noCategory;
import 'package:drift/drift.dart' show Value;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Otwiera formularz zadania: edycję [taskId] albo nowe zadanie ze statusem [initialStatus].
Future<void> openTask(
  BuildContext context,
  TaskRepository repo,
  SyncService sync, [
  String? taskId,
  TaskStatus initialStatus = TaskStatus.plan,
]) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => TaskDetailScreen(
      repo: repo,
      sync: sync,
      taskId: taskId,
      initialStatus: initialStatus,
    ),
  ),
);

/// Formularz szczegółów zadania (nowe lub edycja) z obsługą konfliktów synchronizacji.
///
/// Od 800 px dwie kolumny (treść i właściwości), poniżej jedna.
class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({
    super.key,
    required this.repo,
    required this.sync,
    this.taskId,
    this.initialStatus = TaskStatus.plan,
  });
  final TaskRepository repo;
  final SyncService sync;
  final String? taskId; // null = nowe zadanie
  final TaskStatus initialStatus; // dla nowego zadania z pustej kolumny

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

/// Stan formularza; [_task] jest też snapshotem do wykrywania zmian w tle.
class _TaskDetailScreenState extends State<TaskDetailScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _desc = TextEditingController();
  Task? _task;
  late var _status = widget.initialStatus;
  var _priority = TaskPriority.p1;
  DateTime? _due;
  String? _categoryId;
  int? _progress;
  var _committed =
      0; // ostatnia zatwierdzona wartość (cel powrotu po Anuluj w R1)
  var _cats = <Category>[];
  var _loading = true;
  var _saving = false;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Wczytuje zadanie (jeśli edycja) i kategorie; błąd pokazuje ekran z ponowieniem.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final id = widget.taskId;
      final t = id == null ? null : await widget.repo.getTask(id);
      if (id != null && t == null) throw 'Nie znaleziono zadania';
      final cats = await widget.repo.watchCategories().first;
      if (!mounted) return;
      setState(() {
        _cats = cats;
        if (t != null) _fill(t);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e;
          _loading = false;
        });
      }
    }
  }

  /// Wypełnia formularz; [t] staje się też snapshotem `base` do wykrycia konfliktu.
  void _fill(Task t) {
    _task = t;
    _title.text = t.title;
    _desc.text = t.description;
    _status = t.status;
    _priority = t.priority;
    _due = t.dueDate;
    _categoryId = _cats.any((c) => c.id == t.categoryId) ? t.categoryId : null;
    _progress = t.progress;
    _committed = t.progress ?? 0;
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  /// Pokazuje komunikat błędu zapisu.
  void _snack(Object e) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        e is ValidationException ? e.message : 'Nie udało się zapisać: $e',
      ),
    ),
  );

  /// Tworzy lub aktualizuje zadanie; [base] to wersja wyjściowa do wykrycia konfliktu (`null` = nadpisz).
  Future<void> _write(Task? base) async {
    final title = _title.text.trim();
    final t = _task;
    if (t == null) {
      await widget.repo.createTask(
        title: title,
        description: _desc.text,
        status: _status,
        priority: _priority,
        dueDate: _due,
        categoryId: _categoryId,
        progress: _progress,
      );
    } else {
      await widget.repo.updateTask(
        t.copyWith(
          title: title,
          description: _desc.text,
          status: _status,
          priority: _priority,
          dueDate: Value(_due),
          categoryId: Value(_categoryId),
          progress: Value(_progress),
        ),
        base: base,
      );
    }
  }

  /// Zapisuje formularz.
  ///
  /// Przy [TaskConflict] pyta, czy nadpisać, czy wczytać aktualną wersję (lub wyjść, gdy zadanie usunięto).
  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(
      () => _saving = true,
    ); // synchronicznie, przed pierwszym await (podwójne tapnięcie)
    try {
      try {
        await _write(_task);
      } on TaskConflict catch (e) {
        final cur = e.current, deleted = cur == null || cur.isDeleted;
        if (!mounted) return;
        final overwrite = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text(
              deleted
                  ? 'Zadanie zostało usunięte na innym urządzeniu'
                  : 'Zadanie zmieniło się w tle',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Odrzuć i wczytaj aktualną'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Nadpisz moją wersją'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (overwrite == true) {
          await _write(null);
        } else if (deleted) {
          Navigator.pop(context);
          return;
        } else {
          setState(() => _fill(cur));
          return;
        }
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _snack(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Usuwa zadanie po potwierdzeniu.
  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Usunąć zadanie?'),
        content: Text('„${_task!.title}” zostanie usunięte.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Anuluj'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: danger),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (ok != true || _saving || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.repo.deleteTask(_task!.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) _snack(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Zmiana statusu z regułami R2/R3 przez wspólną [decideTransition].
  Future<void> _setStatus(TaskStatus s) async {
    final d = await decideTransition(
      context,
      from: _status,
      to: s,
      progress: _progress,
    );
    if (d == null || !mounted) return;
    setState(() {
      _status = d.status;
      _progress = d.progress;
      _committed = d.progress ?? 0;
    });
  }

  /// R1 na stanie formularza: przy dojściu do 100% pyta o przeniesienie do Done.
  ///
  /// Anuluj cofa suwak do ostatniej zatwierdzonej wartości.
  Future<void> _commit(int v) async {
    if (v == 100 && _status != TaskStatus.done && _committed != 100) {
      final yes = await confirmDone100(context);
      if (!mounted) return;
      setState(() {
        if (yes) {
          _progress = _committed = 100;
          _status = TaskStatus.done;
        } else {
          _progress = _committed;
        }
      });
      return;
    }
    setState(() => _progress = _committed = v);
  }

  /// Wybór terminu z kalendarza.
  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _due ?? today(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null) setState(() => _due = DateTime(d.year, d.month, d.day));
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(s, style: th.textTheme.labelLarge),
    );
    Widget tile(List<Widget> children) => Container(
      decoration: bento(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
    List<Widget> left(bool wide) => [
      TextFormField(
        controller: _title,
        autofocus: widget.taskId == null,
        maxLength: 200,
        decoration: const InputDecoration(labelText: 'Tytuł'),
        validator: (v) =>
            (v ?? '').trim().isEmpty ? 'Podaj tytuł zadania' : null,
      ),
      const SizedBox(height: 8),
      TextFormField(
        controller: _desc,
        minLines: wide ? 10 : 3,
        maxLines: wide ? 24 : 8,
        decoration: const InputDecoration(
          labelText: 'Opis',
          alignLabelWithHint: true,
        ),
      ),
    ];
    final right = <Widget>[
      Text('Status', style: th.textTheme.labelLarge),
      const SizedBox(height: 8),
      SegmentedButton<TaskStatus>(
        expandedInsets:
            EdgeInsets.zero, // pełna szerokość jak pole Kategoria
        segments: [
          for (final s in TaskStatus.values)
            ButtonSegment(value: s, label: Text(statusLabel(s))),
        ],
        selected: {_status},
        onSelectionChanged: (s) => _setStatus(s.first),
      ),
      label('Priorytet'),
      SegmentedButton<TaskPriority>(
        expandedInsets: EdgeInsets.zero,
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
        ),
        segments: [
          for (final p in TaskPriority.values)
            ButtonSegment(
              value: p,
              label: Text(priorityLabel(p)),
              tooltip: priorityName(p),
            ),
        ],
        selected: {_priority},
        onSelectionChanged: (s) => setState(() => _priority = s.first),
      ),
      label('Kategoria'),
      DropdownMenu<String>(
        initialSelection: _categoryId ?? noCategory,
        expandedInsets: EdgeInsets.zero,
        requestFocusOnTap: false,
        onSelected: (v) =>
            _categoryId = v == null || v == noCategory ? null : v,
        dropdownMenuEntries: [
          const DropdownMenuEntry(value: noCategory, label: 'Bez kategorii'),
          for (final c in _cats)
            DropdownMenuEntry(
              value: c.id,
              label: c.name,
              leadingIcon: Icon(categoryIconData(c.icon)),
            ),
        ],
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          Flexible(
            child: OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event),
              label: Text(
                _due == null ? 'Ustaw termin' : 'Termin: ${formatDate(_due!)}',
              ),
            ),
          ),
          if (_due != null)
            TextButton(
              onPressed: () => setState(() => _due = null),
              child: const Text('Usuń termin'),
            ),
        ],
      ),
      const SizedBox(height: 8),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Pasek postępu'),
        value: _progress != null,
        onChanged: (on) => setState(() {
          _progress = on ? (_status == TaskStatus.done ? 100 : 0) : null;
          _committed = _progress ?? 0;
        }),
      ),
      if (_progress != null)
        ProgressControls(
          value: _progress!,
          enabled: _status != TaskStatus.done,
          onChanged: (v) => setState(() => _progress = v),
          onCommit: _commit,
        ),
    ];
    final actions = Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Zapisz zadanie'),
        ),
        if (_task != null)
          OutlinedButton(
            onPressed: _saving ? null : _delete,
            style: OutlinedButton.styleFrom(
              foregroundColor: danger,
              side: const BorderSide(color: danger),
            ),
            child: const Text('Usuń zadanie'),
          ),
      ],
    );
    Widget syncState(TextAlign a) => StreamBuilder<Task?>(
      stream: widget.repo.watchTask(_task!.id),
      initialData: _task,
      builder: (context, snap) {
        final t = snap.data;
        if (t == null) return const SizedBox.shrink();
        final state = t.isDirty
            ? 'Oczekuje na synchronizację'
            : 'Zsynchronizowane, wersja ${t.version}';
        final at = DateFormat('d.MM.yyyy HH:mm').format(t.updatedAt.toLocal());
        return Text(
          '$state\nOstatnia zmiana: $at',
          textAlign: a,
          style: mono.copyWith(color: muted),
        );
      },
    );
    // Nieprzezroczyste tło, żeby przy przejściu poprzedni ekran nie prześwitywał.
    return GridBackground(
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.taskId == null ? 'Nowe zadanie' : 'Szczegóły zadania',
          ),
        ),
        bottomNavigationBar: _loading || _loadError != null
            ? null
            : ColoredBox(
                color: capsule,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Align(
                      heightFactor: 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: actions,
                      ),
                    ),
                  ),
                ),
              ),
        body: _loadError != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Nie udało się wczytać zadania: $_loadError'),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Spróbuj ponownie'),
                    ),
                  ],
                ),
              )
            : _loading
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 800;
                  return Align(
                    alignment: wide ? Alignment.topCenter : Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 960 : 640),
                      child: Form(
                        key: _form,
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: wide
                              ? [
                                  IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(child: tile(left(true))),
                                        const SizedBox(width: 12),
                                        Expanded(child: tile(right)),
                                      ],
                                    ),
                                  ),
                                  if (_task != null) ...[
                                    const SizedBox(height: 16),
                                    Center(child: syncState(TextAlign.center)),
                                  ],
                                ]
                              : [
                                  ...left(false),
                                  const SizedBox(height: 16),
                                  ...right,
                                  if (_task != null) ...[
                                    const SizedBox(height: 24),
                                    syncState(TextAlign.start),
                                  ],
                                ],
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
