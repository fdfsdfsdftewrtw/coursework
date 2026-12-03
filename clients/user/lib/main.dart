import 'dart:async';

import 'package:flutter/material.dart';
import 'package:timetable_ui/timetable_ui.dart';

void main() => runApp(const CampusApp());

class CampusApp extends StatelessWidget {
  const CampusApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Расписание университета',
    theme: appTheme(),
    debugShowCheckedModeBanner: false,
    home: const CampusHome(),
  );
}

class CampusHome extends StatefulWidget {
  const CampusHome({super.key});

  @override
  State<CampusHome> createState() => _CampusHomeState();
}

class _CampusHomeState extends State<CampusHome> {
  final _api = ApiClient();
  Timer? _poll;
  Map<String, dynamic>? _schedule;
  Map<String, dynamic>? _teacherPage;
  String? _teacherId;
  String? _teacherName;
  String? _groupId;
  String? _scheduleError;
  String? _teacherError;
  Set<String> _available = {};
  bool _unrestricted = false;
  bool _own = true;
  bool _loading = false;
  bool _saving = false;
  bool _dirty = false;
  bool _conflict = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshSchedule());
    _poll = Timer.periodic(const Duration(seconds: 45), (_) {
      unawaited(_refreshSchedule(silent: true));
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _api.close();
    super.dispose();
  }

  Future<void> _refreshSchedule({bool silent = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final data = await _api.get('/schedule');
      if (!mounted) return;
      setState(() {
        _schedule = data;
        _scheduleError = null;
        final groups = rows(data['groups']);
        if (!groups.any((group) => group['id'] == _groupId)) {
          _groupId = groups.isEmpty ? null : groups.first['id'] as String;
        }
      });
    } on ApiException catch (error) {
      if (mounted && (!silent || _schedule == null)) {
        setState(() => _scheduleError = error.message);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _login() async {
    final session = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _LoginDialog(api: _api),
    );
    if (session == null || !mounted) return;
    _api.token = session['token'] as String;
    setState(() {
      _teacherId = session['teacherId'] as String;
      _teacherName = session['name'] as String;
      _own = true;
    });
  }

  Future<void> _logout() async {
    if (_saving) return;
    if (_dirty && !await _confirmDiscard()) return;
    if (!mounted) return;
    final previous = _api.token;
    final logout = previous == null ? null : _api.post('/logout');
    _api.token = null;
    setState(() {
      _teacherId = null;
      _teacherName = null;
      _teacherPage = null;
      _teacherError = null;
      _dirty = false;
      _conflict = false;
      _page = 0;
    });
    try {
      await logout;
    } on ApiException {
      // The local session has already ended.
    }
  }

  Future<bool> _confirmDiscard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Сбросить изменения?'),
          content: const Text(
            'Несохранённые отметки доступности будут потеряны.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Сбросить'),
            ),
          ],
        ),
      ) ??
      false;

  void _readAvailability(Map<String, dynamic> data) {
    _teacherPage = data;
    final teacher = data['teacher'] as Map<String, dynamic>;
    final selection = teacher['availableSlots'] as List<dynamic>?;
    _unrestricted = selection == null;
    _available =
        selection?.cast<String>().toSet() ??
        {for (final slot in rows(data['slots'])) slot['id'] as String};
    _dirty = false;
    _conflict = false;
  }

  Future<void> _loadAvailability({bool discard = false}) async {
    if (_saving || (discard && _dirty && !await _confirmDiscard())) return;
    if (!mounted || _teacherId == null) return;
    setState(() {
      _saving = true;
      _teacherError = null;
    });
    try {
      final data = await _api.get('/teacher/me');
      if (mounted) setState(() => _readAvailability(data));
    } on ApiException catch (error) {
      if (mounted) setState(() => _teacherError = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAvailability() async {
    final revision = _teacherPage?['revision'];
    if (_saving || revision == null) return;
    setState(() {
      _saving = true;
      _teacherError = null;
    });
    try {
      final data = await _api.put('/teacher/availability', {
        'revision': revision,
        'availableSlots': _unrestricted ? null : (_available.toList()..sort()),
      });
      if (!mounted) return;
      setState(() => _readAvailability(data));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Доступность сохранена. Она учтётся при следующем расчёте.',
          ),
        ),
      );
    } on ApiException catch (error) {
      if (mounted)
        setState(() {
          _teacherError = error.message;
          _conflict = error.status == 409;
        });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _navigate(int page) {
    setState(() => _page = page);
    if (page == 1 && _teacherPage == null) unawaited(_loadAvailability());
  }

  @override
  Widget build(BuildContext context) {
    final teacher = _teacherName;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 18,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: const Color(0xff2b4f5e),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(Icons.calendar_month_rounded, size: 20),
            ),
            const SizedBox(width: 11),
            const Flexible(
              child: Text('Расписание', overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          if (teacher == null)
            TextButton.icon(
              onPressed: _login,
              icon: const Icon(Icons.login_rounded),
              label: const Text('Войти'),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
            )
          else
            PopupMenuButton<String>(
              tooltip: 'Профиль',
              onSelected: (_) => _logout(),
              itemBuilder: (_) => [
                PopupMenuItem(enabled: false, child: Text(teacher)),
                const PopupMenuItem(value: 'logout', child: Text('Выйти')),
              ],
              icon: const Icon(Icons.account_circle_outlined),
            ),
          const SizedBox(width: 12),
        ],
      ),
      bottomNavigationBar: teacher == null
          ? null
          : NavigationBar(
              selectedIndex: _page,
              onDestinationSelected: _navigate,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.calendar_today_outlined),
                  label: 'Расписание',
                ),
                NavigationDestination(
                  icon: Icon(Icons.event_available_outlined),
                  label: 'Доступность',
                ),
              ],
            ),
      body: SafeArea(
        child: SingleChildScrollView(
          key: PageStorageKey(_page),
          padding: const EdgeInsets.fromLTRB(20, 27, 20, 36),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1300),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _page == 0
                    ? _scheduleContent(context)
                    : _availabilityContent(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _scheduleContent(BuildContext context) {
    final theme = Theme.of(context);
    final groups = rows(_schedule?['groups']);
    final published = _schedule?['published'] as Map<String, dynamic>?;
    final showOwn = _teacherId != null && _own;
    final rawPublished = published?['publishedAt']?.toString();
    final time = rawPublished == null
        ? null
        : DateTime.tryParse(rawPublished)?.toLocal();
    final date = time == null
        ? null
        : [
            time.day.toString().padLeft(2, '0'),
            time.month.toString().padLeft(2, '0'),
            time.year,
          ].join('.');
    return [
      Text(
        'Расписание занятий',
        style: theme.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        date == null
            ? 'Еженедельное расписание университета'
            : 'Опубликовано $date · еженедельное расписание',
        style: theme.textTheme.bodyMedium?.copyWith(color: muted),
      ),
      const SizedBox(height: 22),
      if (_teacherId != null) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: true,
                label: Text('Мои пары'),
                icon: Icon(Icons.person_outline),
              ),
              ButtonSegment(
                value: false,
                label: Text('По группам'),
                icon: Icon(Icons.groups_outlined),
              ),
            ],
            selected: {_own},
            onSelectionChanged: (values) =>
                setState(() => _own = values.single),
          ),
        ),
        const SizedBox(height: 16),
      ],
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          if (!showOwn && groups.isNotEmpty)
            SizedBox(
              width: 270,
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Учебная группа'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _groupId,
                    isExpanded: true,
                    isDense: true,
                    items: [
                      for (final group in groups)
                        DropdownMenuItem(
                          value: group['id'] as String,
                          child: Text(
                            group['name'] as String,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) => setState(() => _groupId = id),
                  ),
                ),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _loading ? null : _refreshSchedule,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Обновить'),
          ),
        ],
      ),
      const SizedBox(height: 18),
      if (_loading && _schedule == null) const LinearProgressIndicator(),
      if (_scheduleError != null)
        _notice(Icons.cloud_off_outlined, _scheduleError!, error: true),
      if (published == null && _schedule != null)
        _notice(Icons.event_note_outlined, 'Расписание ещё не опубликовано.'),
      if (published != null) ...[
        if (_schedule?['stale'] == true) ...[
          _notice(
            Icons.info_outline,
            'Данные для следующего расчёта обновились. Ниже действует опубликованное расписание.',
          ),
          const SizedBox(height: 14),
        ],
        ScheduleView(
          catalog: published['catalog'] as Map<String, dynamic>,
          variant: published['variant'] as Map<String, dynamic>,
          teacherId: showOwn ? _teacherId : null,
          groupId: showOwn ? null : _groupId,
        ),
      ],
    ];
  }

  List<Widget> _availabilityContent(BuildContext context) {
    final slots = rows(_teacherPage?['slots']);
    final days = slots.map((slot) => slot['day'] as int).toSet().toList()
      ..sort();
    return [
      Text(
        'Рабочее время',
        style: Theme.of(
          context,
        ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      const Text(
        'Отметьте пары, в которые можете преподавать. Доступность повторяется каждую неделю.',
      ),
      const SizedBox(height: 20),
      if (_teacherError != null) ...[
        _notice(Icons.error_outline, _teacherError!, error: true),
        const SizedBox(height: 14),
      ],
      if (_saving) const LinearProgressIndicator(),
      if (_teacherPage == null) ...[
        if (!_saving)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _loadAvailability,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Повторить'),
            ),
          ),
      ] else ...[
        Card(
          child: SwitchListTile(
            title: const Text('Доступен во все пары'),
            subtitle: const Text('Включая пары, которые добавит администратор'),
            value: _unrestricted,
            onChanged: _saving
                ? null
                : (value) => setState(() {
                    _unrestricted = value;
                    _dirty = true;
                  }),
          ),
        ),
        const SizedBox(height: 14),
        if (slots.isEmpty)
          _notice(
            Icons.event_busy_outlined,
            'Администратор ещё не добавил пары.',
          ),
        if (!_unrestricted && slots.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        _available = {
                          for (final slot in slots) slot['id'] as String,
                        };
                        _dirty = true;
                      }),
                child: const Text('Выбрать всё'),
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        _available.clear();
                        _dirty = true;
                      }),
                child: const Text('Снять все отметки'),
              ),
            ],
          ),
          for (final day in days)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dayName(day),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final slot in slots.where(
                            (slot) => slot['day'] == day,
                          ))
                            FilterChip(
                              label: Text(
                                [slot['start'], slot['end']].join(' – '),
                              ),
                              selected: _available.contains(slot['id']),
                              onSelected: _saving
                                  ? null
                                  : (selected) => setState(() {
                                      final id = slot['id'] as String;
                                      if (selected) {
                                        _available.add(id);
                                      } else {
                                        _available.remove(id);
                                      }
                                      _dirty = true;
                                    }),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _saving || !_dirty || _conflict
                  ? null
                  : _saveAvailability,
              icon: const Icon(Icons.check_rounded),
              label: const Text('Сохранить'),
            ),
            OutlinedButton.icon(
              onPressed: _saving
                  ? null
                  : () => _loadAvailability(discard: true),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Загрузить актуальные данные'),
            ),
          ],
        ),
      ],
    ];
  }

  Widget _notice(IconData icon, String text, {bool error = false}) => Card(
    color: error ? const Color(0xffffeeeb) : const Color(0xffe9f3ef),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(icon, color: error ? const Color(0xff9e3e33) : teal),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({required this.api});
  final ApiClient api;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog> {
  final _login = TextEditingController();
  final _code = TextEditingController();
  final _form = GlobalKey<FormState>();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _login.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await widget.api.post('/login', {
        'login': _login.text.trim(),
        'password': _code.text.trim(),
      });
      if (data['role'] != 'teacher') {
        final temporary = ApiClient(baseUrl: widget.api.baseUrl)
          ..token = data['token'] as String?;
        try {
          await temporary.post('/logout');
        } on ApiException {
          // The unrelated session was never used by this client.
        } finally {
          temporary.close();
        }
        throw const ApiException(
          'Здесь используется учётная запись преподавателя.',
        );
      }
      if (mounted) Navigator.pop(context, data);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Вход преподавателя'),
    content: SizedBox(
      width: 360,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Используйте логин и код доступа, выданные администратором.',
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _login,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Логин'),
              textInputAction: TextInputAction.next,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Введите логин'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _code,
              decoration: const InputDecoration(labelText: 'Код доступа'),
              obscureText: true,
              textInputAction: TextInputAction.go,
              onFieldSubmitted: (_) => _submit(),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Введите код доступа'
                  : null,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: Text(_busy ? 'Входим…' : 'Войти'),
      ),
    ],
  );
}
