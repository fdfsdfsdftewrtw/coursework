import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_design.dart';
import 'catalog_page.dart';

class RulesPage extends StatefulWidget {
  const RulesPage({required this.catalog, required this.onSave, super.key});
  final Json catalog;
  final CatalogSave onSave;

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  final _form = GlobalKey<FormState>();
  final _limits = const [
    _Rule(
      'groupMaxPerDay',
      'Пар в день для группы',
      'Учитываются все дисциплины группы.',
      24,
    ),
    _Rule(
      'teacherMaxPerDay',
      'Пар в день для преподавателя',
      'Учитываются все его занятия, включая общие пары.',
      24,
    ),
  ];
  final _weights = const [
    _Rule(
      'groupGapWeight',
      'Окна у групп',
      'Сокращает свободные пары между занятиями группы.',
      100,
    ),
    _Rule(
      'teacherGapWeight',
      'Окна у преподавателей',
      'Сокращает свободные пары между занятиями преподавателя.',
      100,
    ),
    _Rule(
      'balanceWeight',
      'Распределение нагрузки',
      'Снижает перегрузку в отдельные дни.',
      100,
    ),
    _Rule(
      'lateWeight',
      'Поздние пары',
      'Отдаёт предпочтение более ранним учебным слотам.',
      100,
    ),
    _Rule(
      'buildingChangeWeight',
      'Переходы между корпусами',
      'Сокращает смену корпуса между последовательными занятиями групп и преподавателей.',
      100,
    ),
  ];
  final _fields = <String, TextEditingController>{};
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final rules = widget.catalog['rules'] as Map? ?? const {};
    for (final rule in [..._limits, ..._weights]) {
      _fields[rule.id] = TextEditingController(
        text: numberOf(rules[rule.id]).toString(),
      );
    }
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave({
        ...widget.catalog,
        'rules': {
          ...?(widget.catalog['rules'] as Map<String, dynamic>?),
          for (final entry in _fields.entries)
            entry.key: int.parse(entry.value.text),
        },
      });
    } catch (error) {
      if (mounted) setState(() => _error = serverMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _panel({
    required IconData icon,
    required String title,
    required String description,
    required List<_Rule> rules,
    bool sliders = false,
  }) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: softGreen,
                foregroundColor: primary,
                child: Icon(icon, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(description, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          for (final rule in rules) ...[
            const Divider(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 5, right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rule.title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          rule.description,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: 95,
                  child: TextFormField(
                    controller: _fields[rule.id],
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ],
                    decoration: InputDecoration(
                      labelText: '0–' + rule.max.toString(),
                      isDense: true,
                    ),
                    validator: (value) {
                      final number = int.tryParse(value ?? '');
                      return number == null || number > rule.max
                          ? 'Проверьте'
                          : null;
                    },
                    onChanged: sliders ? (_) => setState(() {}) : null,
                  ),
                ),
              ],
            ),
            if (sliders)
              Slider(
                key: ValueKey('weight-' + rule.id),
                min: 0,
                max: 100,
                divisions: 100,
                label: _fields[rule.id]!.text,
                value: (int.tryParse(_fields[rule.id]!.text) ?? 0)
                    .clamp(0, 100)
                    .toDouble(),
                onChanged: _saving
                    ? null
                    : (value) => setState(
                        () => _fields[rule.id]!.text = value.round().toString(),
                      ),
                semanticFormatterCallback: (value) =>
                    value == 0 ? 'Отключено' : value.round().toString(),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _panel(
            icon: Icons.lock_outline,
            title: 'Обязательные правила',
            description:
                'Эти лимиты действуют для каждой группы и преподавателя. Введите 0, чтобы снять соответствующий лимит.',
            rules: _limits,
          ),
          const SizedBox(height: 16),
          _panel(
            icon: Icons.tune_outlined,
            title: 'Приоритеты оптимизации',
            description:
                'Чем больше вес, тем сильнее правило влияет на выбор расписания. При весе 0 правило не учитывается.',
            rules: _weights,
            sliders: true,
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            ActionError(_error!),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _saving ? null : _submit,
            icon: const Icon(Icons.check, size: 19),
            label: Text(_saving ? 'Сохранение…' : 'Сохранить ограничения'),
          ),
        ],
      ),
    );
  }
}

class _Rule {
  const _Rule(this.id, this.title, this.description, this.max);
  final String id;
  final String title;
  final String description;
  final int max;
}
