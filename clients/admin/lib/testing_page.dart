import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable_ui/timetable_ui.dart'
    show ApiClient, ApiException, ScheduleView, rows;

import 'admin_design.dart';
import 'catalog_page.dart';

class TestRun extends ChangeNotifier {
  TestRun(this.api);
  final ApiClient api;
  Json? catalog;
  Json? summary;
  Json? result;
  Json? loaded;
  String? error;
  String? loadError;
  bool running = false;
  bool loading = false;
  bool _disposed = false;

  Future<void> start(Json options) async {
    if (_disposed || running || loading) return;
    running = true;
    error = null;
    catalog = null;
    summary = null;
    result = null;
    notifyListeners();
    try {
      final created = await api.post('/admin/test/generate', options);
      if (_disposed) return;
      final id = created['jobId'] as String;
      catalog = created['catalog'] as Json;
      summary = created['summary'] as Json;
      notifyListeners();
      while (!_disposed) {
        try {
          final job = await api.get('/admin/jobs/$id');
          if (_disposed) return;
          error = null;
          if (job['state'] == 'done') {
            result = job['result'] as Json;
            return;
          }
          if (job['state'] == 'error') {
            error = job['message'] as String? ?? 'Расчёт завершился ошибкой.';
            return;
          }
        } on ApiException catch (problem) {
          if (_disposed) return;
          if (problem.status == 401 || problem.status == 404) rethrow;
          error =
              'Связь с сервером прервалась. Статус расчёта будет проверен повторно.';
        }
        notifyListeners();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    } catch (problem) {
      error = serverMessage(problem);
    } finally {
      running = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> load(Json options, Future<Json> Function(Json) onLoad) async {
    if (_disposed || running || loading) return;
    loading = true;
    loadError = null;
    notifyListeners();
    try {
      final response = await onLoad(options);
      if (_disposed) return;
      loaded = response;
    } catch (problem) {
      if (!_disposed) loadError = serverMessage(problem);
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    loaded = null;
    super.dispose();
  }
}

class TestingPage extends StatefulWidget {
  const TestingPage({
    super.key,
    required this.run,
    required this.workingJobRunning,
    this.onLoad,
  });
  final TestRun run;
  final bool workingJobRunning;
  final Future<Json> Function(Json options)? onLoad;

  @override
  State<TestingPage> createState() => _TestingPageState();
}

class _TestingPageState extends State<TestingPage> {
  static const _defaultSeconds = {'small': '20', 'medium': '45', 'large': '90'};
  final _form = GlobalKey<FormState>();
  final _seedField = GlobalKey<FormFieldState<String>>();
  final _seed = TextEditingController(text: '42');
  final _seconds = TextEditingController(text: '20');
  String _profile = 'small';
  String _scenario = 'balanced';
  int _alternatives = 3;
  int _selected = 0;
  String? _group;
  bool _impossible = false;

  Json _datasetOptions() => {
    'profile': _profile,
    'scenario': _scenario,
    'seed': int.parse(_seed.text.trim()),
    'impossible': _impossible,
  };

  void _randomSeed() {
    final current = int.tryParse(_seed.text.trim());
    var next = Random.secure().nextInt(2147483647);
    if (next == current) next = (next + 1) % 2147483647;
    setState(() => _seed.text = next.toString());
  }

  Future<void> _load() async {
    final onLoad = widget.onLoad;
    if (onLoad == null || _seedField.currentState?.validate() != true) return;
    final options = _datasetOptions();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Заменить данные текущей базы?'),
        content: const SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Text(
              'В текущей базе будут заменены все группы, преподаватели, аудитории, '
              'учебное время, учебные планы, учебная нагрузка и ограничения. '
              'Опубликованное расписание будет удалено.\n\n'
              'Все прежние коды и пароли преподавателей станут недействительными. '
              'Новые логины и пароли появятся после загрузки.\n\n'
              'Данные заменятся выбранным тестовым набором.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Заменить данные базы'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await widget.run.load(options, onLoad);
  }

  void _selectProfile(String profile) {
    setState(() {
      if (_seconds.text.trim() == _defaultSeconds[_profile]) {
        _seconds.text = _defaultSeconds[profile]!;
      }
      _profile = profile;
    });
  }

  @override
  void dispose() {
    _seed.dispose();
    _seconds.dispose();
    super.dispose();
  }

  void _start() {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _selected = 0;
      _group = null;
    });
    widget.run.start({
      ..._datasetOptions(),
      'alternatives': _alternatives,
      'seconds': int.parse(_seconds.text.trim()),
    });
  }

  Widget _integer(
    TextEditingController controller,
    String label,
    int min,
    int max,
    bool enabled, {
    Key? fieldKey,
  }) => SizedBox(
    width: 210,
    child: TextFormField(
      key: fieldKey,
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label),
      validator: (value) {
        final n = int.tryParse(value?.trim() ?? '');
        return n == null || n < min || n > max
            ? 'Введите число от $min до $max'
            : null;
      },
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.run,
    builder: (context, _) {
      final run = widget.run;
      final enabled = !run.running && !run.loading;
      final summary = run.summary;
      final variants = rows(run.result?['variants']);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Panel(
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Параметры тестового набора',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 250,
                        child: DropdownButtonFormField<String>(
                          initialValue: _profile,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Размер набора',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'small',
                              child: Text('Малый · 4 группы'),
                            ),
                            DropdownMenuItem(
                              value: 'medium',
                              child: Text('Средний · 12 групп'),
                            ),
                            DropdownMenuItem(
                              value: 'large',
                              child: Text('Большой · 30 групп'),
                            ),
                          ],
                          onChanged: enabled
                              ? (value) => _selectProfile(value!)
                              : null,
                        ),
                      ),
                      SizedBox(
                        width: 245,
                        child: DropdownButtonFormField<String>(
                          initialValue: _scenario,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Направление',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'balanced',
                              child: Text('Смешанное'),
                            ),
                            DropdownMenuItem(
                              value: 'technical',
                              child: Text('Техническое'),
                            ),
                            DropdownMenuItem(
                              value: 'humanities',
                              child: Text('Гуманитарное'),
                            ),
                          ],
                          onChanged: enabled
                              ? (value) => setState(() => _scenario = value!)
                              : null,
                        ),
                      ),
                      SizedBox(
                        width: 270,
                        child: Row(
                          children: [
                            Expanded(
                              child: _integer(
                                _seed,
                                'Номер набора',
                                0,
                                2147483647,
                                enabled,
                                fieldKey: _seedField,
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              key: const ValueKey('random-test-seed'),
                              tooltip: 'Новый случайный набор',
                              onPressed: enabled ? _randomSeed : null,
                              icon: const Icon(Icons.shuffle_rounded),
                            ),
                          ],
                        ),
                      ),
                      _integer(_seconds, 'Время поиска, сек.', 1, 300, enabled),
                      SizedBox(
                        width: 165,
                        child: DropdownButtonFormField<int>(
                          initialValue: _alternatives,
                          decoration: const InputDecoration(
                            labelText: 'Вариантов',
                          ),
                          items: [
                            for (var n = 1; n <= 5; ++n)
                              DropdownMenuItem(value: n, child: Text('$n')),
                          ],
                          onChanged: enabled
                              ? (value) =>
                                    setState(() => _alternatives = value!)
                              : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _impossible,
                    title: const Text('Проверить заведомо несовместимый набор'),
                    subtitle: const Text(
                      'Обязательная дисциплина останется без доступного преподавателя.',
                    ),
                    onChanged: enabled
                        ? (value) => setState(() => _impossible = value!)
                        : null,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Panel(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Проверка алгоритма',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 7),
                const Text(
                  'Создаёт отдельный набор и рассчитывает варианты расписания. Результат доступен для просмотра на этой странице.',
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: enabled && !widget.workingJobRunning
                        ? _start
                        : null,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Создать набор и рассчитать'),
                  ),
                ),
                if (widget.workingJobRunning)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Дождитесь окончания рабочего расчёта.'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Panel(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Загрузка в текущую базу',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 7),
                const Text(
                  'Заменяет данные текущей базы выбранным тестовым набором. Новым преподавателям будут выданы логины и пароли для входа.',
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed:
                        enabled &&
                            !widget.workingJobRunning &&
                            widget.onLoad != null
                        ? _load
                        : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    icon: run.loading
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.storage_rounded, size: 19),
                    label: Text(
                      run.loading ? 'Загрузка…' : 'Загрузить набор в базу',
                    ),
                  ),
                ),
                if (run.loadError != null) ...[
                  const SizedBox(height: 12),
                  ActionError(run.loadError!),
                ],
              ],
            ),
          ),
          if (run.loaded != null) ...[
            const SizedBox(height: 14),
            _CredentialsPanel(data: run.loaded!),
          ],
          if (summary != null) ...[
            const SizedBox(height: 14),
            Panel(
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  Text('Групп · ${summary['groups']}'),
                  Text('Аудиторий · ${summary['rooms']}'),
                  Text('Корпусов · ${summary['buildings']}'),
                  Text('Преподавателей · ${summary['teachers']}'),
                  Text('Пар · ${summary['sessions']}'),
                ],
              ),
            ),
          ],
          if (run.running) ...[
            const SizedBox(height: 14),
            const LinearProgressIndicator(),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Идёт тестовый расчёт'),
            ),
          ],
          if (run.error != null) ...[
            const SizedBox(height: 14),
            Panel(
              child: Text(
                run.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
          if (run.result case final result?) ...[
            const SizedBox(height: 14),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Результат теста',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(result['message'] as String),
                  Text(
                    'Время решения · ${(result['elapsedSeconds'] as num).toStringAsFixed(2)} сек.',
                  ),
                  for (final diagnostic in result['diagnostics'] as List)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text('• $diagnostic'),
                    ),
                  if (variants.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final index = _selected < variants.length
                            ? _selected
                            : 0;
                        final variant = variants[index];
                        final catalog = run.catalog!;
                        final groups = rows(catalog['groups']);
                        final group = groups.any((row) => row['id'] == _group)
                            ? _group
                            : groups.firstOrNull?['id'] as String?;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (var i = 0; i < variants.length; ++i)
                                  ChoiceChip(
                                    label: Text(
                                      'Вариант ${i + 1} · ${variants[i]['score']}',
                                    ),
                                    selected: i == index,
                                    onSelected: (_) =>
                                        setState(() => _selected = i),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              variant['optimal'] == true
                                  ? 'Оптимум доказан'
                                  : 'Нижняя граница оценки · ${variant['bound']}',
                            ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: SizedBox(
                                width: 260,
                                child: DropdownButtonFormField<String>(
                                  key: ObjectKey(catalog),
                                  initialValue: group,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Группа для просмотра',
                                  ),
                                  items: [
                                    for (final row in groups)
                                      DropdownMenuItem(
                                        value: row['id'] as String,
                                        child: Text(
                                          row['name'] as String,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (value) =>
                                      setState(() => _group = value),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            ScheduleView(
                              catalog: catalog,
                              variant: variant,
                              groupId: group,
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _CredentialsPanel extends StatelessWidget {
  const _CredentialsPanel({required this.data});
  final Json data;

  String _credentialText(Json credential) =>
      '${labelOf(credential['name'])}\n'
      'Логин · ${labelOf(credential['login'])}\n'
      'Пароль · ${labelOf(credential['password'])}';

  Future<void> _copy(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Данные для входа скопированы'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final credentials = rows(data['credentials']);
    final summary = data['summary'] as Json?;
    return Panel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Набор загружен в базу',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (credentials.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _copy(
                    context,
                    credentials.map(_credentialText).join('\n\n'),
                  ),
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Скопировать все'),
                ),
            ],
          ),
          if (summary != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 5,
              children: [
                Text('Групп · ${summary['groups']}'),
                Text('Аудиторий · ${summary['rooms']}'),
                Text('Преподавателей · ${summary['teachers']}'),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'Доступ преподавателей · ${credentials.length}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          const Text(
            'Скопируйте логины и пароли для передачи преподавателям. Они доступны здесь до выхода из учётной записи или следующей успешной загрузки набора.',
          ),
          const SizedBox(height: 12),
          if (credentials.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 390),
              child: ListView.separated(
                key: const ValueKey('loaded-teacher-credentials'),
                shrinkWrap: true,
                itemCount: credentials.length,
                separatorBuilder: (_, _) => const Divider(height: 20),
                itemBuilder: (context, index) {
                  final credential = credentials[index];
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SelectableText(
                          _credentialText(credential),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      IconButton(
                        tooltip:
                            'Скопировать доступ · ' +
                            labelOf(credential['name']),
                        onPressed: () =>
                            _copy(context, _credentialText(credential)),
                        icon: const Icon(Icons.copy_outlined, size: 19),
                      ),
                    ],
                  );
                },
              ),
            )
          else
            const Text('Сервер не вернул логины и пароли преподавателей.'),
        ],
      ),
    );
  }
}
