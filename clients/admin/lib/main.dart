import 'dart:async';

import 'package:flutter/material.dart';
import 'package:timetable_ui/timetable_ui.dart' show ApiClient, ApiException;

import 'admin_design.dart';
import 'catalog_page.dart';
import 'rules_page.dart';
import 'schedule_page.dart';
import 'slots_page.dart';
import 'templates_page.dart';
import 'testing_page.dart';

void main() => runApp(const CampusAdmin());

class CampusAdmin extends StatefulWidget {
  const CampusAdmin({super.key});

  @override
  State<CampusAdmin> createState() => _CampusAdminState();
}

class _CampusAdminState extends State<CampusAdmin> {
  final _api = ApiClient();
  String? _administrator;

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _signIn(String login, String password) async {
    final account = await _api.post('/login', {
      'login': login,
      'password': password,
    });
    final token = account['token'];
    if (token is! String || token.isEmpty) {
      throw const AdminNotice('Сервер не вернул данные для входа.');
    }

    _api.token = token;
    if (account['role'] != 'admin') {
      await _signOut();
      throw const AdminNotice(
        'В эту панель можно войти с учётной записью администратора.',
      );
    }

    if (mounted)
      setState(
        () => _administrator = labelOf(
          account['name'],
          fallback: 'Администратор',
        ),
      );
  }

  Future<void> _signOut() async {
    if (_api.token == null) return;
    final request = _api.post('/logout');
    _api.token = null;
    if (mounted) setState(() => _administrator = null);
    try {
      await request;
    } catch (_) {
      // The local session is already closed.
    }
  }

  @override
  Widget build(BuildContext context) {
    final administrator = _administrator;
    return MaterialApp(
      title: 'Кампус · Панель администратора',
      debugShowCheckedModeBanner: false,
      theme: adminTheme(),
      home: administrator == null
          ? _AdminLogin(onSubmit: _signIn)
          : _AdminHome(
              api: _api,
              administrator: administrator,
              onLogout: _signOut,
            ),
    );
  }
}

class _AdminLogin extends StatefulWidget {
  const _AdminLogin({required this.onSubmit});
  final Future<void> Function(String login, String password) onSubmit;

  @override
  State<_AdminLogin> createState() => _AdminLoginState();
}

class _AdminLoginState extends State<_AdminLogin> {
  final _form = GlobalKey<FormState>();
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _hidden = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || _form.currentState?.validate() != true) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_login.text.trim(), _password.text);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ApiException && error.status == 401
            ? 'Проверьте логин и пароль.'
            : serverMessage(error);
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 475),
              child: Panel(
                padding: const EdgeInsets.fromLTRB(26, 27, 26, 27),
                child: Form(
                  key: _form,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: CampusMark(),
                        ),
                        const SizedBox(height: 27),
                        Text(
                          'Вход администратора',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Войдите, чтобы настроить и опубликовать расписание.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 22),
                        TextFormField(
                          controller: _login,
                          enabled: !_submitting,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(
                            labelText: 'Логин',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? 'Введите логин'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _password,
                          enabled: !_submitting,
                          obscureText: _hidden,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'Пароль',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              tooltip: _hidden
                                  ? 'Показать пароль'
                                  : 'Скрыть пароль',
                              onPressed: () =>
                                  setState(() => _hidden = !_hidden),
                              icon: Icon(
                                _hidden
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                          validator: (value) => value == null || value.isEmpty
                              ? 'Введите пароль'
                              : null,
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          ActionError(_error!),
                        ],
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: _submitting ? null : _submit,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 17,
                                  height: 17,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.login, size: 19),
                          label: Text(_submitting ? 'Вход…' : 'Войти'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdminHome extends StatefulWidget {
  const _AdminHome({
    required this.api,
    required this.administrator,
    required this.onLogout,
  });
  final ApiClient api;
  final String administrator;
  final Future<void> Function() onLogout;

  @override
  State<_AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<_AdminHome> {
  final _scaffold = GlobalKey<ScaffoldState>();
  late final _test = TestRun(widget.api);
  AdminSection _section = AdminSection.schedule;
  Json? _catalog;
  int _revision = 0;
  Json? _published;
  Json? _job;
  Json? _jobCatalog;
  String? _jobId;
  String? _error;
  bool _loading = false;
  bool _saving = false;
  bool _starting = false;
  bool _publishing = false;
  bool _polling = false;
  Timer? _pollTimer;

  bool get _generating => _starting || _job?['state'] == 'running';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _test.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading || _saving) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await Future.wait<Json>([
        widget.api.get('/admin/catalog'),
        widget.api.get('/schedule'),
      ]);
      if (!mounted) return;
      setState(() {
        _catalog = data[0]['catalog'] as Json;
        _revision = numberOf(data[0]['revision']);
        _published = data[1]['published'] as Json?;
        _markStale();
      });
      await _pollJob();
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveCatalog(Json catalog, int revision) async {
    if (_saving || _loading || revision != _revision) {
      throw const AdminNotice(
        'Данные изменились. Обновите страницу в панели и повторите сохранение.',
      );
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.api.put('/admin/catalog', {
        'catalog': catalog,
        'revision': revision,
      });
      if (!mounted) return;
      setState(() {
        _catalog = updated['catalog'] as Json;
        _revision = numberOf(updated['revision']);
        _markStale();
      });
      _notify('Изменения сохранены');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String> _issueTeacherCode(String id) async {
    final response = await widget.api.post(
      '/admin/teachers/' + Uri.encodeComponent(id) + '/code',
    );
    final code = response['code'];
    if (code is! String || code.isEmpty)
      throw const AdminNotice('Сервер не вернул код доступа.');
    return code;
  }

  Future<Json> _loadTestCatalog(Json options, int revision) async {
    if (_loading ||
        _saving ||
        _generating ||
        _publishing ||
        revision != _revision) {
      throw const AdminNotice(
        'Данные обновились или идёт расчёт. Проверьте текущее состояние и подтвердите замену заново.',
      );
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.post('/admin/test/load', {
        ...options,
        'revision': revision,
        'confirm': true,
      });
      if (!mounted) return response;
      _pollTimer?.cancel();
      _pollTimer = null;
      setState(() {
        _catalog = response['catalog'] as Json;
        _revision = numberOf(response['revision']);
        _published = null;
        _job = null;
        _jobCatalog = null;
        _jobId = null;
      });
      _notify('Тестовые данные загружены в текущую базу');
      return response;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _markStale() {
    final job = _job;
    if (job != null &&
        (job['stale'] == true ||
            numberOf(job['revision'], _revision) != _revision)) {
      _job = {...job, 'stale': true};
    }
  }

  Future<void> _generate(int alternatives, int seconds) async {
    if (_generating ||
        _test.running ||
        _publishing ||
        _catalog == null ||
        _loading ||
        _saving)
      return;
    final snapshot = _catalog;
    final revision = _revision;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final response = await widget.api.post('/admin/generate', {
        'alternatives': alternatives,
        'seconds': seconds,
        'revision': revision,
      });
      if (!mounted) return;
      final id = response['jobId'];
      if (id is! String || id.isEmpty)
        throw const AdminNotice('Сервер не вернул номер расчёта.');
      setState(() {
        _jobId = id;
        _jobCatalog = response['catalog'] as Json? ?? snapshot;
        _job = {'state': 'running', 'revision': revision, 'stale': false};
        _markStale();
      });
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_pollJob()),
      );
      await _pollJob();
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _pollJob() async {
    final id = _jobId;
    if (id == null || _polling) return;
    _polling = true;
    try {
      final status = await widget.api.get(
        '/admin/jobs/' + Uri.encodeComponent(id),
      );
      if (!mounted || id != _jobId) return;
      setState(() {
        _job = status;
        _markStale();
        if (_error == _pollError) _error = null;
      });
      if (status['state'] != 'running') {
        _pollTimer?.cancel();
        _pollTimer = null;
      }
    } catch (error) {
      if (!mounted || id != _jobId) return;
      if (error is ApiException &&
          (error.status == 404 || error.status == 401)) {
        _pollTimer?.cancel();
        _pollTimer = null;
        setState(() {
          _jobId = null;
          _job = {
            'state': 'error',
            'message': error.status == 404
                ? 'Сервер больше не хранит этот расчёт. Запустите расчёт заново.'
                : serverMessage(error),
          };
        });
      } else {
        setState(() => _error = _pollError);
      }
    } finally {
      _polling = false;
    }
  }

  static const _pollError =
      'Связь с сервером прервалась. Статус расчёта будет проверен повторно.';

  Future<void> _publish(int index) async {
    final id = _jobId;
    if (id == null || _publishing || _job?['stale'] == true) return;
    setState(() {
      _publishing = true;
      _error = null;
    });
    try {
      final response = await widget.api.post(
        '/admin/jobs/' + Uri.encodeComponent(id) + '/publish',
        {'variantIndex': index},
      );
      if (!mounted) return;
      setState(() => _published = response['published'] as Json?);
      _notify('Расписание опубликовано');
    } catch (error) {
      if (mounted) {
        setState(() => _error = serverMessage(error));
        await _pollJob();
      }
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  void _notify(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  void _select(AdminSection section) {
    if (_scaffold.currentState?.isDrawerOpen == true) {
      _scaffold.currentState?.closeDrawer();
    }
    setState(() => _section = section);
  }

  Widget _page(Json catalog) {
    final revision = _revision;
    Future<void> save(Json catalog) => _saveCatalog(catalog, revision);
    switch (_section) {
      case AdminSection.schedule:
        return AnimatedBuilder(
          animation: _test,
          builder: (context, _) => SchedulePage(
            catalog: catalog,
            totalSessions: plannedSessions(catalog),
            published: _published,
            publishedStale:
                numberOf(_published?['revision'], _revision) != _revision,
            job: _job,
            jobCatalog: _jobCatalog,
            generating: _generating,
            publishing: _publishing,
            dataBusy: _loading || _saving || _test.running,
            onGenerate: _generate,
            onPublish: _publish,
            onSetUp: () => _select(AdminSection.templates),
          ),
        );
      case AdminSection.slots:
        return SlotsPage(catalog: catalog, onSave: save);
      case AdminSection.templates:
        return TemplatesPage(
          catalog: catalog,
          onSave: save,
          openGroups: () => _select(AdminSection.groups),
        );
      case AdminSection.testing:
        return TestingPage(
          run: _test,
          workingJobRunning: _generating,
          onLoad: _loading || _saving || _publishing
              ? null
              : (options) => _loadTestCatalog(options, revision),
        );
      case AdminSection.rules:
        return RulesPage(
          key: ValueKey(revision),
          catalog: catalog,
          onSave: save,
        );
      default:
        final editor = CatalogPage(
          key: ValueKey(_section),
          section: _section,
          catalog: catalog,
          onSave: save,
          issueTeacherCode: _issueTeacherCode,
        );
        if (_section != AdminSection.courses) return editor;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Panel(
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Нагрузка из шаблонов добавляется при расчёте. Здесь можно внести дополнительные и совместные занятия.',
                  ),
                  TextButton(
                    onPressed: () => _select(AdminSection.templates),
                    child: const Text('Открыть учебные шаблоны'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            editor,
          ],
        );
    }
  }

  Widget _content(bool desktop) {
    final catalog = _catalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: Colors.white,
          padding: EdgeInsets.symmetric(
            horizontal: desktop ? 26 : 12,
            vertical: 8,
          ),
          child: Row(
            children: [
              if (!desktop) ...[
                IconButton(
                  tooltip: 'Меню',
                  onPressed: () => _scaffold.currentState?.openDrawer(),
                  icon: const Icon(Icons.menu_rounded),
                ),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(
                  desktop ? 'Управление расписанием' : 'Кампус',
                  style: const TextStyle(
                    color: muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (desktop) ...[
                const Icon(
                  Icons.account_circle_outlined,
                  size: 19,
                  color: muted,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    widget.administrator,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              IconButton(
                tooltip: 'Обновить данные',
                onPressed: _loading || _saving ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        if (_loading || _saving)
          const LinearProgressIndicator(minHeight: 2)
        else
          const Divider(height: 2),
        Expanded(
          child: SingleChildScrollView(
            key: PageStorageKey(_section),
            padding: EdgeInsets.fromLTRB(
              desktop ? 26 : 14,
              23,
              desktop ? 26 : 14,
              27,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1310),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _section.title,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _section.subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 19),
                    if (_error != null) ...[
                      ActionError(
                        _error!,
                        onDismiss: () => setState(() => _error = null),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (catalog != null)
                      _page(catalog)
                    else if (_loading)
                      const Panel(
                        child: Center(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: CircularProgressIndicator(),
                          ),
                        ),
                      )
                    else
                      Panel(
                        child: EmptyContent(
                          icon: Icons.cloud_off_outlined,
                          title: 'Данные недоступны',
                          description: 'Проверьте подключение к серверу.',
                          action: OutlinedButton.icon(
                            onPressed: _refresh,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Повторить'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 890;
        final sidebar = AdminSidebar(
          current: _section,
          onSelect: _select,
          onLogout: widget.onLogout,
        );
        return Scaffold(
          key: _scaffold,
          drawer: desktop
              ? null
              : Drawer(width: 245, backgroundColor: forest, child: sidebar),
          body: SafeArea(
            child: Row(
              children: [
                if (desktop) SizedBox(width: 228, child: sidebar),
                Expanded(child: _content(desktop)),
              ],
            ),
          ),
        );
      },
    );
  }
}
