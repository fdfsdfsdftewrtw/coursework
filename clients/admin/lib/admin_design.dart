import 'package:flutter/material.dart';
import 'package:timetable_ui/timetable_ui.dart' show appTheme;

const ink = Color(0xff172f3f);
const muted = Color(0xff516772);
const canvas = Color(0xfff3f6f6);
const border = Color(0xffdbe5e6);
const primary = Color(0xff007d71);
const softGreen = Color(0xffe4f3ef);
const forest = Color(0xff172f3f);

ThemeData adminTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: primary,
        brightness: Brightness.light,
      ).copyWith(
        primary: primary,
        surface: Colors.white,
        onSurface: ink,
        error: const Color(0xffa12b25),
      );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: canvas,
    dividerColor: border,
    fontFamily: 'packages/timetable_ui/Inter',
    cardTheme: appTheme().cardTheme,
    fontFamilyFallback: const ['Segoe UI', 'Roboto', 'Arial'],
    textTheme: const TextTheme(
      displaySmall: TextStyle(
        fontSize: 38,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.7,
        color: ink,
      ),
      headlineMedium: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.15,
        color: ink,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -.4,
        color: ink,
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      bodyMedium: TextStyle(fontSize: 14, height: 1.35, color: ink),
      bodySmall: TextStyle(fontSize: 12, height: 1.35, color: muted),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: canvas,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: border),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        foregroundColor: ink,
        side: const BorderSide(color: border),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
  );
}

enum AdminSection {
  schedule(
    'Расписание',
    'Генерация и публикация учебного расписания',
    Icons.calendar_month_outlined,
  ),
  slots(
    'Учебное время',
    'Дни недели и время начала и окончания каждой пары',
    Icons.access_time_rounded,
  ),
  groups(
    'Группы',
    'Учебные группы и количество студентов в каждой',
    Icons.groups_outlined,
  ),
  rooms(
    'Аудитории',
    'Вместимость, оснащение и доступность аудиторий',
    Icons.meeting_room_outlined,
  ),
  teachers(
    'Преподаватели',
    'Учётные записи и доступность преподавателей',
    Icons.badge_outlined,
  ),
  courses(
    'Учебная нагрузка',
    'Дисциплины, группы и количество пар в неделю',
    Icons.menu_book_rounded,
  ),
  templates(
    'Учебные планы',
    'Шаблоны дисциплин по курсам и назначения преподавателей',
    Icons.library_books_outlined,
  ),
  rules(
    'Ограничения',
    'Обязательные правила и приоритеты оптимизации',
    Icons.tune_rounded,
  ),
  testing(
    'Тестирование',
    'Генерация наборов для проверки приложения и алгоритма',
    Icons.science_outlined,
  );

  const AdminSection(this.title, this.subtitle, this.icon);
  final String title;
  final String subtitle;
  final IconData icon;
}

class CampusMark extends StatelessWidget {
  const CampusMark({super.key, this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: light ? const Color(0xff9de4cf) : primary,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            Icons.calendar_view_week_rounded,
            size: 24,
            color: light ? forest : Colors.white,
          ),
        ),
        const SizedBox(width: 11),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Кампус',
              style: TextStyle(
                color: light ? Colors.white : ink,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -.45,
              ),
            ),
            Text(
              'Панель администратора',
              style: TextStyle(
                color: light ? const Color(0xffb5c8cd) : muted,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class AdminSidebar extends StatelessWidget {
  const AdminSidebar({
    required this.current,
    required this.onSelect,
    required this.onLogout,
    super.key,
  });

  final AdminSection current;
  final ValueChanged<AdminSection> onSelect;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    Widget item(AdminSection section) {
      final selected = current == section;
      return Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? const Color(0xff27505c) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: () => onSelect(section),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    section.icon,
                    size: 20,
                    color: selected
                        ? const Color(0xff9de4cf)
                        : const Color(0xffa9c0c6),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      section.title,
                      style: TextStyle(
                        color: selected
                            ? Colors.white
                            : const Color(0xffdeebec),
                        fontSize: 14,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (selected)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(0xff9de4cf),
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: forest,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 26, 12, 30),
              child: CampusMark(light: true),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  item(AdminSection.schedule),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 26, 12, 10),
                    child: Text(
                      'Данные университета',
                      style: TextStyle(
                        color: Color(0xffb5c8cd),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final section in AdminSection.values.skip(1))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: item(section),
                    ),
                ],
              ),
            ),
            const Divider(color: Color(0xff3a5461), height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onLogout,
                  icon: const Icon(Icons.logout, size: 18),
                  label: const Text('Выйти'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xffdeebec),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    super.key,
    this.padding = const EdgeInsets.all(20),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(
    this.label, {
    super.key,
    this.color = primary,
    this.fill = softGreen,
    this.icon,
  });
  final String label;
  final Color color;
  final Color fill;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class EmptyContent extends StatelessWidget {
  const EmptyContent({
    required this.icon,
    required this.title,
    required this.description,
    super.key,
    this.action,
  });

  final IconData icon;
  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 26),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            backgroundColor: softGreen,
            foregroundColor: primary,
            radius: 24,
            child: Icon(icon, size: 23),
          ),
          const SizedBox(height: 13),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            description,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (action != null) ...[const SizedBox(height: 15), action!],
        ],
      ),
    );
  }
}

class ActionError extends StatelessWidget {
  const ActionError(this.message, {super.key, this.onDismiss});
  final String message;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xfffff0ec),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, color: Color(0xff982e27), size: 21),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Color(0xff832821)),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              padding: EdgeInsets.zero,
              tooltip: 'Закрыть сообщение',
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 17, color: Color(0xff982e27)),
            ),
        ],
      ),
    );
  }
}
