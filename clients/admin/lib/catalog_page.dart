import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable_ui/timetable_ui.dart'
    show ApiException, dayName, rows;

import 'admin_design.dart';

typedef Json = Map<String, dynamic>;
typedef CatalogSave = Future<void> Function(Json);

String labelOf(dynamic value, {String fallback = '—'}) {
  return value is String && value.isNotEmpty ? value : fallback;
}

int numberOf(dynamic value, [int fallback = 0]) =>
    value is int ? value : fallback;

String slotLabel(Json slot) {
  final day = dayName(numberOf(slot['day'], 1));
  final start = labelOf(slot['start']);
  final end = labelOf(slot['end']);
  return '$day, $start–$end';
}

List<Json> sortedSlots(Json catalog) {
  return rows(catalog['slots']).toList()..sort((a, b) {
    final comparison = numberOf(a['day']).compareTo(numberOf(b['day']));
    if (comparison != 0) return comparison;
    return labelOf(a['start']).compareTo(labelOf(b['start']));
  });
}

List<String> stringList(dynamic value) =>
    value is List ? value.whereType<String>().toList() : [];

Map<String, Json> byId(dynamic values) => {
  for (final row in rows(values)) labelOf(row['id']): row,
};

class AdminNotice implements Exception {
  const AdminNotice(this.message);
  final String message;
}

String serverMessage(Object error) {
  if (error is AdminNotice) return error.message;
  if (error is ApiException) {
    if (error.status == 401) return 'Сессия истекла. Войдите снова.';
    if (error.status == 403) return 'Это действие доступно администратору.';
    return error.message;
  }
  return 'Не удалось связаться с сервером. Проверьте подключение и повторите попытку.';
}

extension _SectionCatalog on AdminSection {
  String get key => switch (this) {
    AdminSection.groups => 'groups',
    AdminSection.rooms => 'rooms',
    AdminSection.teachers => 'teachers',
    AdminSection.courses => 'courses',
    _ => throw StateError('Section has no catalog table'),
  };

  String get addLabel => switch (this) {
    AdminSection.groups => 'Добавить группу',
    AdminSection.rooms => 'Добавить аудиторию',
    AdminSection.teachers => 'Добавить преподавателя',
    AdminSection.courses => 'Добавить дисциплину',
    _ => throw StateError('Section has no catalog form'),
  };

  String get emptyHint => switch (this) {
    AdminSection.groups => 'Добавьте группы и укажите численность студентов.',
    AdminSection.rooms => 'Добавьте аудитории и укажите их вместимость.',
    AdminSection.teachers =>
      'Создайте карточку преподавателя и выдайте код для входа.',
    AdminSection.courses =>
      'Добавьте дисциплины и распределите их между группами и преподавателями.',
    _ => throw StateError('Section has no catalog form'),
  };
}

class CatalogPage extends StatefulWidget {
  const CatalogPage({
    required this.section,
    required this.catalog,
    required this.onSave,
    required this.issueTeacherCode,
    super.key,
  });

  final AdminSection section;
  final Json catalog;
  final CatalogSave onSave;
  final Future<String> Function(String) issueTeacherCode;

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  String _query = '';
  String? _error;
  bool _busy = false;

  Future<void> _edit([Json? row]) async {
    final snapshot = widget.catalog;
    final section = widget.section;
    final onSave = widget.onSave;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _EntityEditor(
        section: section,
        catalog: snapshot,
        existing: row,
        onSave: (value) async {
          final list = rows(snapshot[section.key]);
          await onSave({
            ...snapshot,
            section.key: [
              for (final record in list)
                if (record['id'] == value['id']) value else record,
              if (row == null) value,
            ],
          });
        },
      ),
    );
  }

  Future<void> _delete(Json row, String name) async {
    final snapshot = widget.catalog;
    final section = widget.section;
    final onSave = widget.onSave;
    final id = row['id'];
    final isReference = switch (section) {
      AdminSection.groups => (Json course) => stringList(
        course['groupIds'],
      ).contains(id),
      AdminSection.teachers => (Json course) => course['teacherId'] == id,
      _ => null,
    };
    final references = isReference == null
        ? <String>[]
        : rows(snapshot['courses'])
              .where(isReference)
              .map((course) => labelOf(course['name']))
              .toList();
    if (section == AdminSection.teachers) {
      for (final group in rows(snapshot['groups'])) {
        final assignments = group['teacherAssignments'];
        if (assignments is Map && assignments.values.contains(id)) {
          references.add(
            'учебный план группы «' + labelOf(group['name']) + '»',
          );
        }
      }
    }
    if (references.isNotEmpty) {
      final names = references.join(', ');
      setState(
        () => _error = 'Сначала обновите связанные дисциплины ($names).',
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить запись?'),
        content: Text('Запись «$name» будет удалена.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await onSave({
        ...snapshot,
        section.key: rows(
          snapshot[section.key],
        ).where((entry) => entry['id'] != id).toList(),
      });
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _teacherCode(Json teacher) async {
    final name = labelOf(teacher['name']);
    final login = labelOf(teacher['login']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выдать код доступа?'),
        content: Text(
          'Передайте новый код преподавателю «$name» вместе с логином $login. Предыдущий код станет недействительным.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Создать код'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final code = await widget.issueTeacherCode(labelOf(teacher['id']));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Доступ преподавателя'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Логин · $login'),
              const SizedBox(height: 14),
              SelectableText(
                code,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: 'Логин: $login\nКод: $code'),
                );
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Логин и код скопированы')),
                );
                Navigator.pop(context);
              },
              child: const Text('Скопировать'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Готово'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _teacherAvailability(Json teacher) {
    final availability = teacher['availableSlots'];
    final selected = stringList(availability).toSet();
    final slots = sortedSlots(
      widget.catalog,
    ).where((slot) => selected.contains(slot['id']));
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labelOf(teacher['name'])),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: availability == null
                ? const Text(
                    'Отметки пока отсутствуют. В расчёте преподаватель доступен во все учебные слоты.',
                  )
                : selected.isEmpty
                ? const Text(
                    'Преподаватель указал, что ни один учебный слот ему не подходит.',
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final slot in slots)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(slotLabel(slot)),
                        ),
                    ],
                  ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final catalog = widget.catalog;
    final teachers = byId(catalog['teachers']);
    final groups = byId(catalog['groups']);
    final templates = byId(catalog['templates']);
    final source = rows(catalog[section.key]).toList()
      ..sort((a, b) => labelOf(a['name']).compareTo(labelOf(b['name'])));
    final query = _query.trim().toLowerCase();
    final filtered = <(Json, String, String)>[];
    for (final row in source) {
      final String title;
      final String detail;
      switch (section) {
        case AdminSection.groups:
          title = labelOf(row['name']);
          final size = numberOf(row['size']);
          final year = numberOf(row['year']);
          final template = labelOf(
            templates[row['templateId']]?['name'],
            fallback: 'Без шаблона',
          );
          detail =
              'Студентов · $size · ' +
              (year == 0 ? 'Курс не указан' : '$year курс') +
              ' · $template';
        case AdminSection.rooms:
          title = labelOf(row['name']);
          final capacity = numberOf(row['capacity']);
          final type = labelOf(row['type'], fallback: 'Тип не указан');
          final building = labelOf(
            row['building'],
            fallback: 'Корпус не указан',
          );
          final available = row['availableSlots'] == null
              ? 'все слоты'
              : 'доступно слотов · ' +
                    stringList(row['availableSlots']).length.toString();
          detail = '$building · $type · до $capacity мест · $available';
        case AdminSection.teachers:
          title = labelOf(row['name']);
          final login = labelOf(row['login']);
          final available = row['availableSlots'] == null
              ? 'нет отметок доступности'
              : 'свободных слотов · ' +
                    stringList(row['availableSlots']).length.toString();
          detail = '$login · $available';
        case AdminSection.courses:
          title = labelOf(row['name']);
          final teacher = labelOf(teachers[row['teacherId']]?['name']);
          final groupNames = stringList(
            row['groupIds'],
          ).map((id) => labelOf(groups[id]?['name'])).join(', ');
          final sessions = numberOf(row['sessions']);
          detail = '$teacher · $groupNames · пар в неделю · $sessions';
        default:
          throw StateError('Section has no catalog table');
      }
      if (query.isEmpty || '$title $detail'.toLowerCase().contains(query)) {
        filtered.add((row, title, detail));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_error != null) ...[
          ActionError(_error!, onDismiss: () => setState(() => _error = null)),
          const SizedBox(height: 14),
        ],
        Panel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 286,
                      child: TextField(
                        onChanged: (value) => setState(() => _query = value),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: 'Поиск по списку',
                          isDense: true,
                        ),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _edit(),
                      icon: const Icon(Icons.add, size: 19),
                      label: Text(section.addLabel),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (filtered.isEmpty)
                EmptyContent(
                  icon: section.icon,
                  title: query.isEmpty
                      ? 'Записей пока нет'
                      : 'Ничего не найдено',
                  description: query.isEmpty
                      ? section.emptyHint
                      : 'Попробуйте изменить поисковый запрос.',
                )
              else
                for (final (row, title, detail) in filtered) ...[
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 5,
                    ),
                    onTap: _busy ? null : () => _edit(row),
                    leading: CircleAvatar(
                      backgroundColor: softGreen,
                      foregroundColor: primary,
                      child: Icon(section.icon, size: 20),
                    ),
                    title: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        detail,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    trailing: PopupMenuButton<String>(
                      enabled: !_busy,
                      tooltip: 'Действия',
                      onSelected: (value) {
                        switch (value) {
                          case 'edit':
                            _edit(row);
                          case 'delete':
                            _delete(row, title);
                          case 'availability':
                            _teacherAvailability(row);
                          case 'code':
                            _teacherCode(row);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'edit',
                          child: Text('Редактировать'),
                        ),
                        if (section == AdminSection.teachers) ...[
                          const PopupMenuItem(
                            value: 'availability',
                            child: Text('Доступность'),
                          ),
                          const PopupMenuItem(
                            value: 'code',
                            child: Text('Выдать код доступа'),
                          ),
                        ],
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Удалить'),
                        ),
                      ],
                    ),
                  ),
                  if (row != filtered.last.$1)
                    const Divider(height: 1, indent: 18, endIndent: 18),
                ],
              if (_busy) const LinearProgressIndicator(minHeight: 2),
            ],
          ),
        ),
      ],
    );
  }
}

class _EntityEditor extends StatefulWidget {
  const _EntityEditor({
    required this.section,
    required this.catalog,
    required this.existing,
    required this.onSave,
  });

  final AdminSection section;
  final Json catalog;
  final Json? existing;
  final CatalogSave onSave;

  @override
  State<_EntityEditor> createState() => _EntityEditorState();
}

class _EntityEditorState extends State<_EntityEditor> {
  final _form = GlobalKey<FormState>();
  final _fields = <String, TextEditingController>{};
  late bool _unrestricted;
  late Set<String> _available;
  late Set<String> _groups;
  late String? _teacher;
  late String _roomType;
  late int _year;
  late String _template;
  String? _error;
  bool _saving = false;

  TextEditingController _field(String key, [String initial = '']) {
    return _fields.putIfAbsent(
      key,
      () => TextEditingController(
        text: widget.existing?[key]?.toString() ?? initial,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _unrestricted = existing?['availableSlots'] == null;
    _available =
        (_unrestricted
                ? rows(
                    widget.catalog['slots'],
                  ).map((slot) => labelOf(slot['id']))
                : stringList(existing?['availableSlots']))
            .toSet();
    _groups = stringList(existing?['groupIds']).toSet();
    _teacher = existing?['teacherId'] as String?;
    _roomType = labelOf(existing?['roomType'], fallback: '');
    _year = numberOf(existing?['year'], existing == null ? 1 : 0);
    _template = labelOf(existing?['templateId'], fallback: '');
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _text(
    String key,
    String title, {
    String initial = '',
    String? hint,
    String? helper,
    bool required = true,
    int? minimum,
    int? maximum,
    String? Function(String)? validate,
  }) {
    return TextFormField(
      controller: _field(key, initial),
      enabled: !_saving,
      decoration: InputDecoration(
        labelText: title,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 3,
      ),
      keyboardType: minimum == null ? TextInputType.text : TextInputType.number,
      inputFormatters: minimum == null
          ? null
          : [FilteringTextInputFormatter.digitsOnly],
      validator: (input) {
        final value = input?.trim() ?? '';
        if (minimum != null) {
          final number = int.tryParse(value);
          if (number == null ||
              number < minimum ||
              (maximum != null && number > maximum)) {
            if (maximum == null) return 'Минимум $minimum';
            return 'Введите число от $minimum до $maximum';
          }
        } else if (required && value.isEmpty) {
          return 'Заполните поле';
        }
        return validate?.call(value);
      },
    );
  }

  List<Widget> _availabilityFields(
    BuildContext context,
    String unrestrictedLabel,
  ) {
    final slots = sortedSlots(widget.catalog);
    return [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(unrestrictedLabel),
        value: _unrestricted,
        onChanged: _saving
            ? null
            : (value) => setState(() => _unrestricted = value),
      ),
      if (!_unrestricted)
        if (slots.isEmpty)
          const Text(
            'Сначала добавьте учебное время. Пока доступных слотов нет.',
          )
        else
          for (final day in slots.map((slot) => numberOf(slot['day'])).toSet())
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dayName(day),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: [
                    for (final slot in slots.where(
                      (slot) => slot['day'] == day,
                    ))
                      FilterChip(
                        label: Text(
                          labelOf(slot['start']) + '–' + labelOf(slot['end']),
                        ),
                        selected: _available.contains(slot['id']),
                        onSelected: _saving
                            ? null
                            : (value) {
                                final id = labelOf(slot['id']);
                                setState(
                                  () => value
                                      ? _available.add(id)
                                      : _available.remove(id),
                                );
                              },
                      ),
                  ],
                ),
              ],
            ),
    ];
  }

  List<Widget> _inputs(BuildContext context) {
    switch (widget.section) {
      case AdminSection.groups:
        return [
          _text('name', 'Название группы', hint: 'Например, ИТ-21'),
          _text('size', 'Количество студентов', minimum: 1, maximum: 5000),
          DropdownButtonFormField<int>(
            initialValue: _year,
            decoration: const InputDecoration(labelText: 'Курс'),
            items: [
              const DropdownMenuItem(value: 0, child: Text('Не указан')),
              for (var year = 1; year <= 8; year++)
                DropdownMenuItem(value: year, child: Text('$year курс')),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _year = value ?? _year),
          ),
          DropdownButtonFormField<String>(
            initialValue: _template,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Учебный план'),
            items: [
              const DropdownMenuItem(value: '', child: Text('Без шаблона')),
              for (final template in rows(widget.catalog['templates']))
                DropdownMenuItem(
                  value: labelOf(template['id']),
                  child: Text(
                    labelOf(template['name']),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _template = value ?? ''),
            validator: (value) {
              if (value == null || value.isEmpty) return null;
              final template = byId(widget.catalog['templates'])[value];
              return rows(
                    template?['subjects'],
                  ).any((subject) => subject['year'] == _year)
                  ? null
                  : 'В этом плане нет дисциплин для выбранного курса';
            },
          ),
          if (_template.isNotEmpty)
            const Text(
              'Назначьте преподавателей для дисциплин в разделе «Учебные планы». При смене курса или плана назначения очищаются.',
            ),
        ];
      case AdminSection.rooms:
        final types = rows(widget.catalog['rooms'])
            .map((room) => labelOf(room['type'], fallback: ''))
            .where((type) => type.isNotEmpty)
            .toSet();
        return [
          _text('name', 'Номер или название', hint: 'Например, Б-204'),
          _text(
            'building',
            'Корпус',
            required: false,
            hint: 'Например, Главный корпус',
            helper: 'Одинаковые названия обозначают один корпус.',
          ),
          _text('capacity', 'Количество мест', minimum: 1, maximum: 10000),
          _text(
            'type',
            'Тип аудитории',
            required: false,
            helper: 'Например, лекционная или компьютерная лаборатория',
          ),
          if (types.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final type in types)
                  ActionChip(
                    label: Text(type),
                    onPressed: _saving
                        ? null
                        : () => _field('type').text = type,
                  ),
              ],
            ),
          ..._availabilityFields(context, 'Доступна во все учебные слоты'),
        ];
      case AdminSection.teachers:
        return [
          _text('name', 'Имя преподавателя', hint: 'Фамилия Имя Отчество'),
          _text(
            'login',
            'Логин преподавателя',
            hint: 'Например, a.ivanov',
            helper: 'Латинские буквы, цифры и символы . @ _ -',
            validate: (login) {
              if (!RegExp(r'^[A-Za-z0-9.@_-]{1,64}$').hasMatch(login))
                return 'Введите от 1 до 64 допустимых символов';
              if (login == 'admin' ||
                  rows(widget.catalog['teachers']).any(
                    (teacher) =>
                        teacher['id'] != widget.existing?['id'] &&
                        teacher['login'] == login,
                  )) {
                return 'Этот логин уже используется';
              }
              return null;
            },
          ),
          ..._availabilityFields(context, 'Доступен во все учебные слоты'),
        ];
      case AdminSection.courses:
        final teachers = rows(widget.catalog['teachers']);
        final groups = rows(widget.catalog['groups']);
        final types = <String>{
          '',
          for (final room in rows(widget.catalog['rooms']))
            labelOf(room['type'], fallback: ''),
          _roomType,
        }.toList()..sort();
        return [
          _text(
            'name',
            'Название дисциплины',
            hint: 'Например, Линейная алгебра',
          ),
          if (teachers.isEmpty || groups.isEmpty)
            const ActionError(
              'Перед добавлением дисциплины создайте хотя бы одну группу и одного преподавателя.',
            ),
          DropdownButtonFormField<String>(
            initialValue: _teacher,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Преподаватель'),
            items: [
              for (final teacher in teachers)
                DropdownMenuItem(
                  value: labelOf(teacher['id']),
                  child: Text(
                    labelOf(teacher['name']),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _teacher = value),
            validator: (value) =>
                value == null ? 'Выберите преподавателя' : null,
          ),
          FormField<Set<String>>(
            initialValue: _groups,
            validator: (_) =>
                _groups.isEmpty ? 'Выберите хотя бы одну группу' : null,
            builder: (state) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Группы', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 5),
                const Text('Можно выбрать несколько групп для общей пары.'),
                if (groups.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      for (final group in groups)
                        FilterChip(
                          label: Text(labelOf(group['name'])),
                          selected: _groups.contains(group['id']),
                          onSelected: _saving
                              ? null
                              : (value) {
                                  final id = labelOf(group['id']);
                                  setState(
                                    () => value
                                        ? _groups.add(id)
                                        : _groups.remove(id),
                                  );
                                  state.didChange(_groups);
                                },
                        ),
                    ],
                  ),
                ],
                if (state.hasError) ...[
                  const SizedBox(height: 5),
                  Text(
                    state.errorText!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: _roomType,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Нужный тип аудитории',
            ),
            items: [
              for (final type in types)
                DropdownMenuItem(
                  value: type,
                  child: Text(
                    type.isEmpty ? 'Любой тип' : type,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _roomType = value ?? ''),
          ),
          _text(
            'sessions',
            'Пар в неделю',
            initial: '1',
            minimum: 1,
            maximum: 84,
          ),
          _text(
            'maxPerDay',
            'Максимум пар по дисциплине в день',
            initial: '1',
            minimum: 0,
            maximum: 24,
            helper: '0 — дневной лимит дисциплины отключён.',
          ),
        ];
      default:
        throw StateError('Section has no editor');
    }
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    String text(String key) => _field(key).text.trim();
    int integer(String key) => int.parse(text(key));

    final kind = widget.section.key;
    final serial = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final id = widget.existing?['id'] ?? '$kind-$serial';
    final data = switch (widget.section) {
      AdminSection.groups => {
        'name': text('name'),
        'size': integer('size'),
        'year': _year,
        'templateId': _template.isEmpty ? null : _template,
        'teacherAssignments':
            _year == numberOf(widget.existing?['year']) &&
                _template ==
                    labelOf(widget.existing?['templateId'], fallback: '')
            ? (widget.existing?['teacherAssignments'] ?? <String, dynamic>{})
            : <String, dynamic>{},
      },
      AdminSection.rooms => {
        'name': text('name'),
        'capacity': integer('capacity'),
        'building': text('building'),
        'type': text('type'),
        'availableSlots': _unrestricted ? null : _available.toList(),
      },
      AdminSection.teachers => {
        'name': text('name'),
        'login': text('login'),
        'availableSlots': _unrestricted ? null : _available.toList(),
      },
      AdminSection.courses => {
        'name': text('name'),
        'teacherId': _teacher,
        'groupIds': _groups.toList(),
        'roomType': _roomType,
        'sessions': integer('sessions'),
        'maxPerDay': integer('maxPerDay'),
      },
      _ => throw StateError('Section has no editor'),
    };

    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await widget.onSave({'id': id, ...data});
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = serverMessage(error);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.existing == null
        ? widget.section.addLabel
        : 'Редактировать запись';
    return PopScope(
      canPop: !_saving,
      child: Dialog(
        insetPadding: const EdgeInsets.all(15),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 610),
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 19, 14, 15),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context),
                        tooltip: 'Закрыть',
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final field in _inputs(context))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: field,
                          ),
                      ],
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: ActionError(_error!),
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    runSpacing: 8,
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context),
                        child: const Text('Отмена'),
                      ),
                      FilledButton.icon(
                        onPressed: _saving ? null : _submit,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check, size: 18),
                        label: Text(_saving ? 'Сохранение…' : 'Сохранить'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
