import 'package:flutter/material.dart';
import 'package:timetable_ui/timetable_ui.dart' show rows;

import 'admin_design.dart';
import 'catalog_page.dart';

List<Json> planSubjects(Json catalog, Json group) {
  final plan = rows(
    catalog['templates'],
  ).where((plan) => plan['id'] == group['templateId']).firstOrNull;
  return rows(
    plan?['subjects'],
  ).where((subject) => subject['year'] == group['year']).toList();
}

int plannedSessions(Json catalog) => [
  ...rows(catalog['courses']),
  ...rows(catalog['groups']).expand((group) => planSubjects(catalog, group)),
].fold(0, (int sum, course) => sum + numberOf(course['sessions']));

class TemplatesPage extends StatefulWidget {
  const TemplatesPage({
    super.key,
    required this.catalog,
    required this.onSave,
    required this.openGroups,
  });
  final Json catalog;
  final CatalogSave onSave;
  final VoidCallback openGroups;

  @override
  State<TemplatesPage> createState() => _TemplatesPageState();
}

class _TemplatesPageState extends State<TemplatesPage> {
  String? _planId;
  String? _error;
  bool _busy = false;

  List<Json> get _plans => rows(widget.catalog['templates']);

  bool _isCurrent(Json original) {
    if (!mounted) return false;
    if (identical(original, widget.catalog)) return true;
    setState(
      () => _error =
          'Данные обновились во время редактирования. Откройте форму снова.',
    );
    return false;
  }

  String _newId() => 'p${DateTime.now().microsecondsSinceEpoch}';

  Future<void> _save(Json catalog) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(catalog);
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Json> _replace(List<Json> records, Json value) => [
    for (final record in records)
      if (record['id'] == value['id']) value else record,
    if (!records.any((row) => row['id'] == value['id'])) value,
  ];

  Future<void> _editPlan([Json? plan]) async {
    final original = widget.catalog;
    final values = await _edit(initial: plan);
    if (values == null || !_isCurrent(original)) return;
    final id = plan?['id'] as String? ?? _newId();
    setState(() => _planId = id);
    await _save({
      ...widget.catalog,
      'templates': _replace(_plans, {
        ...?plan,
        ...values,
        'id': id,
        'subjects': plan?['subjects'] ?? [],
      }),
    });
  }

  Future<Json?> _edit({Json? initial, bool subject = false, int year = 1}) =>
      showDialog<Json>(
        context: context,
        builder: (_) => _PlanForm(
          initial: initial,
          subject: subject,
          year: year,
          roomTypes: rows(widget.catalog['rooms'])
              .map((room) => room['type'] as String? ?? '')
              .where((type) => type.isNotEmpty)
              .toSet(),
        ),
      );

  Future<bool> _confirm(String title, String info, String button) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(info),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(button),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _removePlan(Json plan) async {
    final original = widget.catalog;
    if (!await _confirm('Удалить шаблон?', plan['name'] as String, 'Удалить') ||
        !_isCurrent(original))
      return;
    await _save({
      ...widget.catalog,
      'templates': _plans.where((row) => row['id'] != plan['id']).toList(),
    });
  }

  bool _keepsUsedYears(List<Json> groups, List<Json> subjects) {
    if (groups.every(
      (group) => subjects.any((row) => row['year'] == group['year']),
    ))
      return true;
    setState(
      () => _error =
          'С этим курсом связаны группы. Переназначьте их или добавьте другую дисциплину на этот курс.',
    );
    return false;
  }

  Future<void> _changeSubject(
    Json plan,
    List<Json> groups, {
    Json? subject,
    bool remove = false,
    int year = 1,
  }) async {
    final original = widget.catalog;
    final id = subject?['id'] as String? ?? _newId();
    final existing = rows(plan['subjects']);
    List<Json> subjects;
    var clear = remove;
    if (remove) {
      subjects = existing.where((row) => row['id'] != id).toList();
    } else {
      final values = await _edit(initial: subject, subject: true, year: year);
      if (values == null || !_isCurrent(original)) return;
      subjects = _replace(existing, {...values, 'id': id});
      clear = subject != null && subject['year'] != values['year'];
    }
    if (!_keepsUsedYears(groups, subjects)) return;
    if (clear &&
        (remove ||
            groups.any(
              (group) =>
                  (group['teacherAssignments'] as Map?)?.containsKey(id) ==
                  true,
            ))) {
      final verb = remove ? 'Удалить' : 'Перенести';
      if (!await _confirm(
            '$verb дисциплину?',
            'Прежние назначения преподавателей для этой дисциплины будут сброшены.',
            verb,
          ) ||
          !_isCurrent(original))
        return;
    }
    subjects.sort((a, b) {
      final year = numberOf(a['year']).compareTo(numberOf(b['year']));
      return year != 0
          ? year
          : (a['name'] as String).compareTo(b['name'] as String);
    });
    await _save({
      ...widget.catalog,
      'templates': _replace(_plans, {...plan, 'subjects': subjects}),
      'groups': [
        for (final group in rows(widget.catalog['groups']))
          if (clear && group['templateId'] == plan['id'])
            {
              ...group,
              'teacherAssignments': <String, dynamic>{
                ...?group['teacherAssignments'] as Json?,
              }..remove(id),
            }
          else
            group,
      ],
    });
  }

  Future<void> _assign(Json group) async {
    final original = widget.catalog;
    final subjects = planSubjects(widget.catalog, group);
    final teachers = rows(widget.catalog['teachers']);
    final draft = <String, dynamic>{...?group['teacherAssignments'] as Json?};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Преподаватели группы ${group['name']}'),
        content: SizedBox(
          width: 510,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (teachers.isEmpty)
                  const Text('Сначала добавьте преподавателей.'),
                for (final subject in subjects)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: draft[subject['id']] as String? ?? '',
                      decoration: InputDecoration(
                        labelText: subject['name'] as String,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Без назначения'),
                        ),
                        for (final teacher in teachers)
                          DropdownMenuItem(
                            value: teacher['id'] as String,
                            child: Text(
                              teacher['name'] as String,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        final id = subject['id'] as String;
                        if (value == null || value.isEmpty) {
                          draft.remove(id);
                        } else {
                          draft[id] = value;
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_isCurrent(original)) return;
    await _save({
      ...widget.catalog,
      'groups': _replace(rows(widget.catalog['groups']), {
        ...group,
        'teacherAssignments': draft,
      }),
    });
  }

  @override
  Widget build(BuildContext context) {
    final plans = _plans;
    final plan =
        plans.where((row) => row['id'] == _planId).firstOrNull ??
        plans.firstOrNull;
    final subjects = rows(plan?['subjects']);
    final groups = rows(widget.catalog['groups'])
        .where((group) => plan != null && group['templateId'] == plan['id'])
        .toList();
    final years = subjects.map((row) => row['year'] as int).toSet().toList()
      ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => _editPlan(),
              icon: const Icon(Icons.add),
              label: const Text('Новый шаблон'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : widget.openGroups,
              icon: const Icon(Icons.groups_outlined),
              label: const Text('Привязать группу'),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ActionError(
              _error!,
              onDismiss: () => setState(() => _error = null),
            ),
          ),
        const SizedBox(height: 14),
        if (plan == null)
          const Panel(
            child: Text(
              'Создайте шаблон направления, добавьте дисциплины по курсам и выберите шаблон в карточке группы.',
            ),
          )
        else ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  key: ValueKey(plan['id']),
                  initialValue: plan['id'] as String,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Шаблон'),
                  items: [
                    for (final row in plans)
                      DropdownMenuItem(
                        value: row['id'] as String,
                        child: Text(
                          row['name'] as String,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (id) => setState(() => _planId = id),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _busy
                          ? null
                          : () => _changeSubject(
                              plan,
                              groups,
                              year: years.lastOrNull ?? 1,
                            ),
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить дисциплину'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _editPlan(plan),
                      child: const Text('Переименовать'),
                    ),
                    if (groups.isEmpty)
                      TextButton(
                        onPressed: _busy ? null : () => _removePlan(plan),
                        child: const Text('Удалить шаблон'),
                      ),
                  ],
                ),
                for (final year in years) ...[
                  const Divider(height: 24),
                  Text(
                    '$year курс',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final subject in subjects.where(
                    (row) => row['year'] == year,
                  ))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(subject['name'] as String),
                      subtitle: Text(
                        [
                          '${subject['sessions']} пар в неделю',
                          if ((subject['roomType'] as String).isNotEmpty)
                            subject['roomType'],
                          if (subject['maxPerDay'] != 0)
                            'до ${subject['maxPerDay']} в день',
                        ].join(' · '),
                      ),
                      onTap: _busy
                          ? null
                          : () =>
                                _changeSubject(plan, groups, subject: subject),
                      trailing: IconButton(
                        tooltip: 'Удалить дисциплину',
                        onPressed: _busy
                            ? null
                            : () => _changeSubject(
                                plan,
                                groups,
                                subject: subject,
                                remove: true,
                              ),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Назначения преподавателей',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (groups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Привяжите этот шаблон в карточке группы.'),
                  ),
                for (final group in groups)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${group['name']} · ${group['year']} курс'),
                    subtitle: Text(
                      'Назначено ${(group['teacherAssignments'] as Map?)?.length ?? 0} из ${planSubjects(widget.catalog, group).length}',
                    ),
                    trailing: OutlinedButton(
                      onPressed: _busy ? null : () => _assign(group),
                      child: const Text('Назначить'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _PlanForm extends StatefulWidget {
  const _PlanForm({
    this.initial,
    required this.subject,
    required this.year,
    required this.roomTypes,
  });
  final Json? initial;
  final bool subject;
  final int year;
  final Set<String> roomTypes;

  @override
  State<_PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends State<_PlanForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.initial?['name'] as String?,
  );
  late final _sessions = TextEditingController(
    text: '${widget.initial?['sessions'] ?? 2}',
  );
  late final _limit = TextEditingController(
    text: '${widget.initial?['maxPerDay'] ?? 1}',
  );
  late int _year = numberOf(widget.initial?['year'], widget.year);
  late String _type = widget.initial?['roomType'] as String? ?? '';

  @override
  void dispose() {
    _name.dispose();
    _sessions.dispose();
    _limit.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, {
      'name': _name.text.trim(),
      if (widget.subject) ...{
        'year': _year,
        'sessions': int.parse(_sessions.text.trim()),
        'maxPerDay': int.parse(_limit.text.trim()),
        'roomType': _type,
      },
    });
  }

  Widget _numberField(
    TextEditingController controller,
    String label,
    int min,
    int max,
  ) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      final count = int.tryParse(value?.trim() ?? '');
      return count == null || count < min || count > max
          ? 'Введите число от $min до $max'
          : null;
    },
  );

  @override
  Widget build(BuildContext context) {
    final types = {...widget.roomTypes, if (_type.isNotEmpty) _type}.toList()
      ..sort();
    return AlertDialog(
      title: Text(widget.subject ? 'Дисциплина шаблона' : 'Учебный шаблон'),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Название'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Введите название'
                      : null,
                ),
                if (widget.subject) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: _year,
                    decoration: const InputDecoration(labelText: 'Курс'),
                    items: [
                      for (var year = 1; year <= 8; ++year)
                        DropdownMenuItem(value: year, child: Text('$year')),
                    ],
                    onChanged: (year) => setState(() => _year = year!),
                  ),
                  const SizedBox(height: 12),
                  _numberField(_sessions, 'Пар в неделю', 1, 84),
                  const SizedBox(height: 12),
                  _numberField(_limit, 'Пар в день (0 — без лимита)', 0, 24),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _type,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Тип аудитории',
                    ),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Любой')),
                      for (final type in types)
                        DropdownMenuItem(
                          value: type,
                          child: Text(type, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (type) => setState(() => _type = type!),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Сохранить')),
      ],
    );
  }
}
