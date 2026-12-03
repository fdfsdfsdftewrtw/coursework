import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timetable_ui/timetable_ui.dart' show ScheduleView, rows;

import 'admin_design.dart';
import 'catalog_page.dart';

class SchedulePage extends StatefulWidget {
  const SchedulePage({
    required this.catalog,
    required this.published,
    required this.publishedStale,
    required this.job,
    required this.jobCatalog,
    required this.generating,
    required this.publishing,
    required this.dataBusy,
    required this.onGenerate,
    required this.onPublish,
    required this.onSetUp,
    this.totalSessions,
    super.key,
  });

  final Json catalog;
  final Json? published;
  final bool publishedStale;
  final Json? job;
  final Json? jobCatalog;
  final bool generating;
  final bool publishing;
  final bool dataBusy;
  final Future<void> Function(int alternatives, int seconds) onGenerate;
  final Future<void> Function(int variantIndex) onPublish;
  final VoidCallback onSetUp;
  final int? totalSessions;

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  final _form = GlobalKey<FormState>();
  final _seconds = TextEditingController(text: '15');
  int _alternatives = 3;
  int _variant = 0;
  bool _showPublished = false;

  int get _totalSessions =>
      widget.totalSessions ??
      rows(
        widget.catalog['courses'],
      ).fold<int>(0, (sum, course) => sum + numberOf(course['sessions']));

  @override
  void didUpdateWidget(covariant SchedulePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.job?['result'] != oldWidget.job?['result']) {
      _variant = 0;
      _showPublished = false;
    }
  }

  @override
  void dispose() {
    _seconds.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    if (_form.currentState?.validate() != true) return;
    await widget.onGenerate(_alternatives, int.parse(_seconds.text));
  }

  Future<void> _publish() async {
    final index = _variant;
    final display = index + 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Опубликовать вариант $display?'),
        content: const Text(
          'Этот вариант увидят студенты и преподаватели. Он заменит текущее опубликованное расписание.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Опубликовать'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await widget.onPublish(index);
  }

  Widget _settings(BuildContext context, bool hasCourses) {
    return Panel(
      child: Form(
        key: _form,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final fieldWidth = constraints.maxWidth >= 560
                ? 180.0
                : constraints.maxWidth;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Параметры расчёта',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.start,
                  children: [
                    SizedBox(
                      width: fieldWidth,
                      child: DropdownButtonFormField<int>(
                        initialValue: _alternatives,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Количество вариантов',
                        ),
                        items: [
                          for (var count = 1; count <= 5; count++)
                            DropdownMenuItem(
                              value: count,
                              child: Text('$count'),
                            ),
                        ],
                        onChanged: widget.generating
                            ? null
                            : (value) =>
                                  setState(() => _alternatives = value ?? 3),
                      ),
                    ),
                    SizedBox(
                      width: fieldWidth,
                      child: TextFormField(
                        controller: _seconds,
                        enabled: !widget.generating,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Время поиска',
                          suffixText: 'сек.',
                          helperText: '1–300 секунд',
                        ),
                        validator: (value) {
                          final number = int.tryParse(value ?? '');
                          return number == null || number < 1 || number > 300
                              ? 'Введите число от 1 до 300'
                              : null;
                        },
                      ),
                    ),
                    FilledButton.icon(
                      onPressed:
                          widget.generating ||
                              widget.publishing ||
                              widget.dataBusy ||
                              !hasCourses
                          ? null
                          : _generate,
                      icon: widget.generating
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 22),
                      label: Text(
                        widget.generating
                            ? 'Идёт расчёт…'
                            : 'Рассчитать расписание',
                      ),
                    ),
                  ],
                ),
                if (!hasCourses) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Добавьте учебную нагрузку, чтобы начать расчёт.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _published(BuildContext context) {
    final published = widget.published;
    final variant = published?['variant'];
    final catalog = published?['catalog'];
    if (published == null || variant is! Json || catalog is! Json) {
      return Panel(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CircleAvatar(
              backgroundColor: softGreen,
              foregroundColor: primary,
              child: Icon(Icons.public, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Публикация',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Студенты и преподаватели увидят расписание после публикации.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 8,
            ),
            leading: const CircleAvatar(
              backgroundColor: softGreen,
              foregroundColor: primary,
              child: Icon(Icons.public, size: 21),
            ),
            title: Text(
              'Опубликованное расписание',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            subtitle: Text(
              widget.publishedStale
                  ? 'Опубликована предыдущая версия'
                  : _publishedLabel(published['publishedAt']),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            trailing: Icon(
              _showPublished ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () => setState(() => _showPublished = !_showPublished),
          ),
          if (_showPublished)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _TimetablePreview(catalog: catalog, variant: variant),
            ),
        ],
      ),
    );
  }

  String _publishedLabel(dynamic timestamp) {
    final date = timestamp is String
        ? DateTime.tryParse(timestamp)?.toLocal()
        : null;
    if (date == null) return 'Доступно студентам и преподавателям';
    String two(int value) => value.toString().padLeft(2, '0');
    final day = two(date.day);
    final month = two(date.month);
    final year = date.year;
    final hour = two(date.hour);
    final minute = two(date.minute);
    return 'Опубликовано $day.$month.$year, $hour:$minute';
  }

  Widget _result(BuildContext context) {
    final job = widget.job;
    final result = job?['result'];
    final status = result is Json ? result['status'] : null;
    final variants = result is Json ? rows(result['variants']) : <Json>[];
    final diagnostics = result is Json
        ? stringList(result['diagnostics'])
        : <String>[];
    final stale = job?['stale'] == true;
    final jobCatalog = widget.jobCatalog;

    if (widget.generating) {
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Поиск расписания',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 9),
            const Text(
              'Сервер проверяет ограничения и сравнивает допустимые варианты.',
            ),
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ),
      );
    }
    if (job?['state'] == 'error') {
      return Panel(
        child: ActionError(
          labelOf(
            job?['message'],
            fallback: 'Сервер завершил расчёт с ошибкой. Повторите попытку.',
          ),
        ),
      );
    }
    if (result is! Json) {
      return Panel(
        child: EmptyContent(
          icon: Icons.view_week_outlined,
          title: 'Варианты ещё не рассчитаны',
          description:
              'После расчёта здесь можно сравнить расписания и опубликовать выбранный вариант.',
          action: _totalSessions == 0
              ? OutlinedButton(
                  onPressed: widget.onSetUp,
                  child: const Text('Открыть учебную нагрузку'),
                )
              : null,
        ),
      );
    }

    final String statusLabel;
    final Color tone;
    final Color background;
    final IconData icon;
    switch (status) {
      case 'optimal':
        statusLabel = 'Оптимум доказан';
        tone = primary;
        background = softGreen;
        icon = Icons.task_alt;
      case 'feasible':
        statusLabel = 'Есть допустимое решение';
        tone = primary;
        background = softGreen;
        icon = Icons.check_circle_outline;
      case 'infeasible':
        statusLabel = 'Расписание невозможно';
        tone = const Color(0xff962f25);
        background = const Color(0xffffefeb);
        icon = Icons.error_outline;
      case 'timeout':
        statusLabel = 'Время поиска истекло';
        tone = const Color(0xff815712);
        background = const Color(0xfffff2d8);
        icon = Icons.schedule;
      default:
        statusLabel = 'Расчёт завершён';
        tone = muted;
        background = canvas;
        icon = Icons.info_outline;
    }
    final time = result['elapsedSeconds'];
    final formattedTime = time is num
        ? time.toStringAsFixed(1).replaceAll('.', ',')
        : null;
    final selected = _variant < variants.length ? variants[_variant] : null;
    final previewIndex = _variant + 1;
    final lowerBound = selected?['bound'];
    final boundText = lowerBound is num
        ? lowerBound.toStringAsFixed(lowerBound % 1 == 0 ? 0 : 2)
        : '—';

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Результат расчёта',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              StatusPill(
                statusLabel,
                color: tone,
                fill: background,
                icon: icon,
              ),
            ],
          ),
          if (formattedTime != null) ...[
            const SizedBox(height: 9),
            Text(
              'Время расчёта · $formattedTime сек.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (labelOf(result['message'], fallback: '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(labelOf(result['message'])),
          ],
          if (stale) ...[
            const SizedBox(height: 12),
            const ActionError(
              'Исходные данные изменились после запуска. Обновите данные и рассчитайте расписание заново, чтобы опубликовать вариант.',
            ),
          ],
          if (diagnostics.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final diagnostic in diagnostics)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 3, right: 8),
                      child: Icon(
                        Icons.arrow_right_rounded,
                        size: 17,
                        color: muted,
                      ),
                    ),
                    Expanded(child: Text(diagnostic)),
                  ],
                ),
              ),
          ],
          if (variants.isNotEmpty) ...[
            const Divider(height: 27),
            Text(
              'Меньше штрафных баллов — лучше соответствие заданным приоритетам.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, variant) in variants.indexed)
                  ChoiceChip(
                    label: Text(
                      'Вариант ' +
                          (index + 1).toString() +
                          ' · ' +
                          numberOf(variant['score']).toString(),
                    ),
                    selected: _variant == index,
                    onSelected: widget.publishing
                        ? null
                        : (selected) {
                            if (selected) setState(() => _variant = index);
                          },
                  ),
              ],
            ),
          ],
          if (selected != null) ...[
            const SizedBox(height: 13),
            Text(
              selected['optimal'] == true
                  ? 'Для варианта $previewIndex оптимум доказан.'
                  : 'Штраф варианта $previewIndex не может быть меньше $boundText.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (jobCatalog != null) ...[
              const SizedBox(height: 15),
              _TimetablePreview(catalog: jobCatalog, variant: selected),
            ],
            const SizedBox(height: 15),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: stale || widget.publishing || widget.dataBusy
                    ? null
                    : _publish,
                icon: const Icon(Icons.publish_rounded, size: 19),
                label: Text(
                  widget.publishing ? 'Публикация…' : 'Опубликовать вариант',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = rows(widget.catalog['groups']).length;
    final rooms = rows(widget.catalog['rooms']).length;
    final teachers = rows(widget.catalog['teachers']).length;
    final courseCount = _totalSessions;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Wrap(
            spacing: 18,
            runSpacing: 7,
            children: [
              Text(
                'Групп · $groups',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                'Аудиторий · $rooms',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                'Преподавателей · $teachers',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                'Пар в неделю · $courseCount',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        _settings(context, courseCount > 0),
        const SizedBox(height: 16),
        KeyedSubtree(
          key: const ValueKey('schedule-result'),
          child: _result(context),
        ),
        const SizedBox(height: 16),
        _published(context),
      ],
    );
  }
}

class _TimetablePreview extends StatefulWidget {
  const _TimetablePreview({required this.catalog, required this.variant});
  final Json catalog;
  final Json variant;

  @override
  State<_TimetablePreview> createState() => _TimetablePreviewState();
}

class _TimetablePreviewState extends State<_TimetablePreview> {
  String _group = '';
  String _teacher = '';

  @override
  void didUpdateWidget(covariant _TimetablePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!byId(widget.catalog['groups']).containsKey(_group)) _group = '';
    if (!byId(widget.catalog['teachers']).containsKey(_teacher)) _teacher = '';
  }

  Widget _filter(
    String hint,
    String selected,
    dynamic records,
    ValueChanged<String> onChange,
  ) {
    return SizedBox(
      width: 245,
      child: DropdownButtonFormField<String>(
        key: ValueKey('$hint-$selected'),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: hint, isDense: true),
        items: [
          const DropdownMenuItem(value: '', child: Text('Все')),
          for (final record in rows(records))
            DropdownMenuItem(
              value: labelOf(record['id']),
              child: Text(
                labelOf(record['name']),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) => onChange(value ?? ''),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _filter(
              'Группа',
              _group,
              widget.catalog['groups'],
              (value) => setState(() => _group = value),
            ),
            _filter(
              'Преподаватель',
              _teacher,
              widget.catalog['teachers'],
              (value) => setState(() => _teacher = value),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ScheduleView(
          catalog: widget.catalog,
          variant: widget.variant,
          groupId: _group.isEmpty ? null : _group,
          teacherId: _teacher.isEmpty ? null : _teacher,
        ),
      ],
    );
  }
}
