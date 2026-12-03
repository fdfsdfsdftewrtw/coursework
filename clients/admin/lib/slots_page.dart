import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable_ui/timetable_ui.dart' show dayName, dayShort, rows;

import 'admin_design.dart';
import 'catalog_page.dart';

/// Replace selected days while retaining unchanged slot identities and availability.
Json replaceSlotDays(
  Json catalog,
  Map<int, List<(String, String)>> days, {
  String Function()? createId,
}) {
  var serial = 0;
  final prefix = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final oldSlots = rows(catalog['slots']);
  final slots = <Json>[
    for (final slot in oldSlots)
      if (!days.containsKey(slot['day'])) slot,
  ];
  for (final entry in days.entries) {
    final existing = <String, Json>{
      for (final slot in oldSlots.where((slot) => slot['day'] == entry.key))
        '${slot['start']}-${slot['end']}': slot,
    };
    for (final (start, end) in entry.value) {
      final old = existing['$start-$end'];
      slots.add({
        'id': old?['id'] ?? createId?.call() ?? 'slot-$prefix-${serial++}',
        'day': entry.key,
        'start': start,
        'end': end,
      });
    }
  }
  slots.sort((left, right) {
    final day = numberOf(left['day']).compareTo(numberOf(right['day']));
    return day == 0
        ? labelOf(left['start']).compareTo(labelOf(right['start']))
        : day;
  });
  final validIds = slots.map((slot) => slot['id']).toSet();
  List<Json> cleanAvailability(dynamic source) => [
    for (final row in rows(source))
      {
        ...row,
        'availableSlots': row['availableSlots'] == null
            ? null
            : stringList(
                row['availableSlots'],
              ).where(validIds.contains).toList(),
      },
  ];
  return {
    ...catalog,
    'slots': slots,
    'teachers': cleanAvailability(catalog['teachers']),
    'rooms': cleanAvailability(catalog['rooms']),
  };
}

class SlotsPage extends StatefulWidget {
  const SlotsPage({required this.catalog, required this.onSave, super.key});
  final Json catalog;
  final CatalogSave onSave;

  @override
  State<SlotsPage> createState() => _SlotsPageState();
}

class _SlotsPageState extends State<SlotsPage> {
  final _form = GlobalKey<FormState>();
  final _drafts = <_SlotDraft>[];
  int _day = 1;
  String _baseline = '';
  bool _saving = false;
  String? _error;
  String? _message;

  List<Json> _slotsOf(Json catalog, int day) =>
      sortedSlots(catalog).where((slot) => slot['day'] == day).toList();

  String _signature(Iterable<(String, String)> values) =>
      values.map((slot) => '${slot.$1}-${slot.$2}').join('|');

  String _savedSignature(Json catalog) => _signature(
    _slotsOf(
      catalog,
      _day,
    ).map((slot) => (labelOf(slot['start']), labelOf(slot['end']))),
  );

  bool get _dirty =>
      _signature(_drafts.map((draft) => draft.values)) != _baseline;

  @override
  void initState() {
    super.initState();
    _loadDay(widget.catalog);
  }

  @override
  void didUpdateWidget(covariant SlotsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dirty && !_saving && oldWidget.catalog != widget.catalog)
      _loadDay(widget.catalog);
  }

  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void _loadDay(Json catalog) {
    for (final draft in _drafts) {
      draft.dispose();
    }
    _drafts
      ..clear()
      ..addAll(
        _slotsOf(catalog, _day).map(
          (slot) => _SlotDraft(labelOf(slot['start']), labelOf(slot['end'])),
        ),
      );
    _baseline = _savedSignature(catalog);
  }

  Future<void> _selectDay(int day) async {
    if (_saving || day == _day) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Перейти к другому дню?'),
          content: const Text('Изменения учебного времени ещё не сохранены.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Продолжить редактирование'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Перейти без сохранения'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    setState(() {
      _day = day;
      _loadDay(widget.catalog);
      _error = null;
      _message = null;
    });
  }

  String? _timeError(String? value) {
    return RegExp(
          r'^([01][0-9]|2[0-3]):[0-5][0-9]$',
        ).hasMatch(value?.trim() ?? '')
        ? null
        : 'ЧЧ:ММ';
  }

  void _addSlot() {
    String start = '09:00';
    String end = '10:30';
    if (_drafts.isNotEmpty && _timeError(_drafts.last.end.text) == null) {
      final previous = _drafts.last.end.text.split(':').map(int.parse).toList();
      final minute = previous[0] * 60 + previous[1] + 15;
      String time(int total) =>
          '${(total ~/ 60).toString().padLeft(2, '0')}:${(total % 60).toString().padLeft(2, '0')}';
      start = minute < 24 * 60 ? time(minute) : '';
      end = minute + 90 < 24 * 60 ? time(minute + 90) : '';
    }
    setState(() {
      _drafts.add(_SlotDraft(start, end));
      _message = null;
    });
  }

  Future<void> _preset() async {
    if (_drafts.isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Заполнить типовой день?'),
          content: const Text(
            'В редактор будут добавлены пять пар от 09:00 до 17:40. Текущие интервалы дня заменятся после сохранения.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Заполнить'),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    for (final draft in _drafts) {
      draft.dispose();
    }
    setState(() {
      _drafts
        ..clear()
        ..addAll([
          _SlotDraft('09:00', '10:30'),
          _SlotDraft('10:45', '12:15'),
          _SlotDraft('12:40', '14:10'),
          _SlotDraft('14:25', '15:55'),
          _SlotDraft('16:10', '17:40'),
        ]);
      _error = null;
      _message = null;
    });
  }

  List<(String, String)>? _validatedTimes() {
    if (_form.currentState?.validate() != true) return null;
    final values = _drafts.map((draft) => draft.values).toList()
      ..sort((left, right) => left.$1.compareTo(right.$1));
    for (var index = 0; index < values.length; index++) {
      final (start, end) = values[index];
      if (start.compareTo(end) >= 0) {
        setState(
          () => _error = 'Окончание каждой пары должно быть позже начала.',
        );
        return null;
      }
      if (index > 0 && start.compareTo(values[index - 1].$2) < 0) {
        setState(
          () =>
              _error = 'Пары пересекаются. Проверьте время начала и окончания.',
        );
        return null;
      }
    }
    return values;
  }

  Future<void> _copyToDays() async {
    final values = _validatedTimes();
    if (values == null) return;
    final selected = <int>{};
    final targets = await showDialog<Set<int>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text('Копировать · ' + dayName(_day)),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Выберите дни, для которых нужно установить такие же интервалы. Изменения текущего дня тоже сохранятся.',
                  ),
                  const SizedBox(height: 12),
                  for (var day = 1; day <= 7; day++)
                    if (day != _day)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(dayName(day)),
                        value: selected.contains(day),
                        onChanged: (value) => update(
                          () => value == true
                              ? selected.add(day)
                              : selected.remove(day),
                        ),
                      ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, selected),
              child: const Text('Продолжить'),
            ),
          ],
        ),
      ),
    );
    if (targets == null || targets.isEmpty || !mounted) return;
    await _save(values, {_day, ...targets});
  }

  Future<void> _saveCurrentDay() async {
    final values = _validatedTimes();
    if (values != null) await _save(values, {_day});
  }

  Future<void> _save(List<(String, String)> values, Set<int> days) async {
    if (_saving) return;
    if (_savedSignature(widget.catalog) != _baseline) {
      setState(
        () => _error =
            'Учебное время изменилось на сервере. Обновите редактор дня и внесите изменения повторно.',
      );
      return;
    }
    final snapshot = widget.catalog;
    final onSave = widget.onSave;
    final updated = replaceSlotDays(snapshot, {
      for (final day in days) day: values,
    });
    if (rows(updated['slots']).length > 84) {
      setState(
        () => _error = 'На неделю можно задать до 84 учебных интервалов.',
      );
      return;
    }
    final newIds = rows(updated['slots']).map((slot) => slot['id']).toSet();
    final removed = rows(
      snapshot['slots'],
    ).map((slot) => slot['id']).where((id) => !newIds.contains(id)).toSet();
    int affected(dynamic records) => rows(records)
        .where(
          (record) =>
              stringList(record['availableSlots']).any(removed.contains),
        )
        .length;
    final affectedTeachers = affected(snapshot['teachers']);
    final affectedRooms = affected(snapshot['rooms']);
    if (removed.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Сохранить новые интервалы?'),
          content: Text(
            'Удаляемых интервалов · ${removed.length}\n'
            'Затронуто преподавателей · $affectedTeachers\n'
            'Затронуто аудиторий · $affectedRooms\n\n'
            'Отметки доступности для удалённых интервалов будут очищены. Для новых интервалов преподаватели смогут заново указать доступность.',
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
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _message = null;
    });
    try {
      await onSave(updated);
      if (!mounted) return;
      setState(() {
        _loadDay(updated);
        _message = days.length == 1
            ? 'Учебное время сохранено.'
            : 'Учебное время сохранено для дней · ${days.map(dayShort).join(', ')}.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Учебная неделя',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (var day = 1; day <= 7; day++)
                    ChoiceChip(
                      key: ValueKey('day-$day'),
                      label: Text(
                        '${dayShort(day)} · ${_slotsOf(widget.catalog, day).length}',
                      ),
                      selected: _day == day,
                      onSelected: _saving
                          ? null
                          : (selected) {
                              if (selected) _selectDay(day);
                            },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Panel(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Text(
                      dayName(_day),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _preset,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Text('Типовой день'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_drafts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 15),
                    child: Text(
                      'В этот день занятий пока нет. Добавьте пары или заполните типовой день.',
                    ),
                  ),
                for (final (index, draft) in _drafts.indexed)
                  Padding(
                    key: ObjectKey(draft),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 14, right: 10),
                          child: Text(
                            '${index + 1}',
                            style: const TextStyle(
                              color: muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('start-$index'),
                            controller: draft.start,
                            enabled: !_saving,
                            keyboardType: TextInputType.datetime,
                            inputFormatters: [
                              LengthLimitingTextInputFormatter(5),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Начало',
                              hintText: '09:00',
                            ),
                            validator: _timeError,
                            onChanged: (_) => setState(() => _message = null),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('end-$index'),
                            controller: draft.end,
                            enabled: !_saving,
                            keyboardType: TextInputType.datetime,
                            inputFormatters: [
                              LengthLimitingTextInputFormatter(5),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Окончание',
                              hintText: '10:30',
                            ),
                            validator: _timeError,
                            onChanged: (_) => setState(() => _message = null),
                          ),
                        ),
                        IconButton(
                          onPressed: _saving
                              ? null
                              : () => setState(() {
                                  _drafts.remove(draft);
                                  draft.dispose();
                                }),
                          tooltip: 'Удалить пару',
                          icon: const Icon(Icons.close_rounded, size: 21),
                        ),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _saving ? null : _addSlot,
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить пару'),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  ActionError(_error!),
                  if (_savedSignature(widget.catalog) != _baseline)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _loadDay(widget.catalog);
                                _error = null;
                              }),
                        child: const Text('Обновить редактор дня'),
                      ),
                    ),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 8),
                  Text(_message!, style: const TextStyle(color: primary)),
                ],
                const Divider(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _copyToDays,
                      icon: const Icon(Icons.copy_outlined, size: 18),
                      label: const Text('Копировать в другие дни'),
                    ),
                    FilledButton.icon(
                      onPressed: _saving ? null : _saveCurrentDay,
                      icon: const Icon(Icons.check, size: 19),
                      label: Text(_saving ? 'Сохранение…' : 'Сохранить день'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SlotDraft {
  _SlotDraft(String start, String end)
    : start = TextEditingController(text: start),
      end = TextEditingController(text: end);
  final TextEditingController start;
  final TextEditingController end;
  (String, String) get values => (start.text.trim(), end.text.trim());

  void dispose() {
    start.dispose();
    end.dispose();
  }
}
