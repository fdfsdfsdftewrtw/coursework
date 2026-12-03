import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

const ink = Color(0xff172f3f);
const teal = Color(0xff007d71);
const canvas = Color(0xfff3f6f6);
const muted = Color(0xff506571);
const line = Color(0xffdbe5e5);

ThemeData appTheme() => ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: teal).copyWith(
    primary: teal,
    onPrimary: Colors.white,
    primaryContainer: const Color(0xffd9f0e9),
    onPrimaryContainer: const Color(0xff0b5148),
    surface: Colors.white,
    onSurface: ink,
    onSurfaceVariant: muted,
    outlineVariant: line,
  ),
  scaffoldBackgroundColor: canvas,
  fontFamily: 'packages/timetable_ui/Inter',
  appBarTheme: const AppBarTheme(
    backgroundColor: ink,
    foregroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: line),
      borderRadius: BorderRadius.circular(16),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 46),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  ),
);

class ApiException implements Exception {
  const ApiException(this.message, [this.status = 0]);

  final String message;
  final int status;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({String? baseUrl, http.Client? httpClient})
    : _client = httpClient ?? http.Client(),
      baseUrl = (baseUrl ?? _defaultBase()).replaceFirst(RegExp(r'/+$'), '');

  final http.Client _client;
  final String baseUrl;
  String? token;

  static String _defaultBase() {
    const configured = String.fromEnvironment('TIMETABLE_API');
    if (configured.isNotEmpty) return configured;
    return 'http://127.0.0.1:8080';
  }

  Future<Map<String, dynamic>> get(String path) => _request('GET', path);
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) => _request('POST', path, body);
  Future<Map<String, dynamic>> put(String path, Map<String, dynamic> body) =>
      _request('PUT', path, body);

  void close() => _client.close();

  Future<Map<String, dynamic>> _request(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final request = http.Request(method, Uri.parse('$baseUrl/api$path'));
    request.headers['Accept'] = 'application/json';
    final bearer = token;
    if (bearer != null) request.headers['Authorization'] = 'Bearer $bearer';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }

    late final http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const ApiException(
        'Сервер отвечает слишком долго. Повторите запрос.',
      );
    } on http.ClientException {
      throw const ApiException(
        'Не удалось подключиться к серверу. Проверьте подключение.',
      );
    }

    final status = response.statusCode;
    if (response.bodyBytes.isEmpty && status >= 200 && status < 300) return {};
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) data = decoded;
    } on FormatException {
      // Reverse proxies can return a text or HTML error page.
    }
    if (status < 200 || status >= 300) {
      throw ApiException(
        data?['error']?.toString() ?? 'Сервер вернул ошибку ($status).',
        status,
      );
    }
    if (data == null)
      throw ApiException('Сервер вернул неожиданный формат данных.', status);
    return data;
  }
}

List<Map<String, dynamic>> rows(dynamic value) =>
    (value as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();

const _days = <String>[
  'Понедельник',
  'Вторник',
  'Среда',
  'Четверг',
  'Пятница',
  'Суббота',
  'Воскресенье',
];
const _shortDays = <String>['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

String dayName(int day) => day >= 1 && day <= 7 ? _days[day - 1] : 'День $day';
String dayShort(int day) => day >= 1 && day <= 7 ? _shortDays[day - 1] : '$day';

class ScheduleView extends StatelessWidget {
  const ScheduleView({
    super.key,
    required this.catalog,
    required this.variant,
    this.groupId,
    this.teacherId,
  });

  final Map<String, dynamic> catalog;
  final Map<String, dynamic> variant;
  final String? groupId;
  final String? teacherId;

  @override
  Widget build(BuildContext context) {
    final courses = {
      for (final row in rows(catalog['courses'])) row['id']: row,
    };
    final rooms = {for (final row in rows(catalog['rooms'])) row['id']: row};
    final slots = {for (final row in rows(catalog['slots'])) row['id']: row};
    final teachers = {
      for (final row in rows(catalog['teachers'])) row['id']: row,
    };
    final groups = {for (final row in rows(catalog['groups'])) row['id']: row};
    final entriesByDay = <int, List<_Lesson>>{};
    for (final entry in rows(variant['entries'])) {
      final course = courses[entry['courseId']];
      final slot = slots[entry['slotId']];
      final room = rooms[entry['roomId']];
      if (course == null || slot == null) continue;
      final participants = (course['groupIds'] as List<dynamic>? ?? const []);
      if (groupId != null && !participants.contains(groupId)) continue;
      if (teacherId != null && course['teacherId'] != teacherId) continue;
      final day = slot['day'] as int;
      entriesByDay
          .putIfAbsent(day, () => [])
          .add(
            _Lesson(
              name: course['name'] as String,
              start: slot['start'] as String,
              end: slot['end'] as String,
              room: [
                room?['building'] as String? ?? '',
                room?['name'] as String? ?? '',
              ].where((value) => value.isNotEmpty).join(' · '),
              people: teacherId != null || groupId == null
                  ? participants
                        .map((id) => groups[id]?['name'] as String? ?? '')
                        .where((n) => n.isNotEmpty)
                        .join(', ')
                  : teachers[course['teacherId']]?['name'] as String? ?? '',
            ),
          );
    }
    if (entriesByDay.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Для выбранного фильтра занятий нет.'),
        ),
      );
    }
    final orderedDays = entriesByDay.keys.toList()..sort();
    for (final lessons in entriesByDay.values) {
      lessons.sort((a, b) {
        final time = a.start.compareTo(b.start);
        return time == 0 ? a.name.compareTo(b.name) : time;
      });
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = switch (constraints.maxWidth) {
          >= 1120 => 4,
          >= 840 => 3,
          >= 540 => 2,
          _ => 1,
        };
        final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final day in orderedDays)
              SizedBox(
                width: width.isFinite ? width : 320,
                child: _DayCard(day: day, lessons: entriesByDay[day]!),
              ),
          ],
        );
      },
    );
  }
}

class _Lesson {
  const _Lesson({
    required this.name,
    required this.start,
    required this.end,
    required this.room,
    required this.people,
  });

  final String name;
  final String start;
  final String end;
  final String room;
  final String people;
}

class _DayCard extends StatelessWidget {
  const _DayCard({required this.day, required this.lessons});
  final int day;
  final List<_Lesson> lessons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: const Color(0xffe6f2ee),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Text(
                dayName(day),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          for (final lesson in lessons) ...[
            const Divider(height: 1, color: line),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      Text(
                        [lesson.start, lesson.end].join(' – '),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: teal,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (lesson.room.isNotEmpty)
                        Text(
                          lesson.room,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: muted,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    lesson.name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (lesson.people.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        lesson.people,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
