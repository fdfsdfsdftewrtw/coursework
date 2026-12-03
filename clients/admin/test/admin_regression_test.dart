import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timetable_admin/admin_design.dart';
import 'package:timetable_admin/catalog_page.dart';
import 'package:timetable_admin/schedule_page.dart';
import 'package:timetable_admin/slots_page.dart';
import 'package:timetable_admin/templates_page.dart';
import 'package:timetable_admin/testing_page.dart';
import 'package:timetable_ui/timetable_ui.dart' show ApiClient, ScheduleView;

Json catalogFixture() => {
  'slots': [
    {'id': 'm1', 'day': 1, 'start': '09:00', 'end': '10:30'},
    {'id': 't1', 'day': 2, 'start': '09:00', 'end': '10:30'},
    {'id': 't2', 'day': 2, 'start': '10:45', 'end': '12:15'},
  ],
  'groups': [
    {'id': 'g1', 'name': 'ИТ-21', 'size': 25},
  ],
  'teachers': [
    {
      'id': 'teacher',
      'name': 'Преподаватель',
      'login': 'teacher',
      'availableSlots': ['m1', 't2'],
    },
    {
      'id': 'open',
      'name': 'Доступен всегда',
      'login': 'open',
      'availableSlots': null,
    },
  ],
  'rooms': [
    {
      'id': 'room',
      'name': '101',
      'capacity': 30,
      'type': '',
      'availableSlots': ['m1', 't1', 't2'],
    },
  ],
  'courses': [
    {
      'id': 'course',
      'name': 'Математика',
      'teacherId': 'teacher',
      'groupIds': ['g1'],
      'sessions': 1,
      'maxPerDay': 1,
      'roomType': '',
    },
  ],
  'rules': {},
};

Json variantFixture() => {
  'score': 4,
  'bound': 4,
  'optimal': true,
  'entries': [
    {'courseId': 'course', 'slotId': 'm1', 'roomId': 'room'},
  ],
};

void main() {
  test(
    'test replacement retains credentials on failure and replaces them on success',
    () async {
      final api = _TestApi();
      final run = TestRun(api);
      addTearDown(api.close);
      addTearDown(run.dispose);
      final first = <String, dynamic>{
        'credentials': [
          {'name': 'Первый', 'login': 'first', 'password': 'first-password'},
        ],
      };
      await run.load({}, (_) async => first);
      expect(run.loaded, same(first));
      await run.load(
        {},
        (_) async => throw const AdminNotice('Загрузка отклонена.'),
      );
      expect(run.loaded, same(first));
      expect(run.loadError, 'Загрузка отклонена.');
      final second = <String, dynamic>{
        'credentials': [
          {'name': 'Второй', 'login': 'second', 'password': 'second-password'},
        ],
      };
      await run.load({}, (_) async => second);
      expect(run.loaded, same(second));
      expect(run.loadError, isNull);
      expect(run.loading, isFalse);
    },
  );

  testWidgets(
    'database loading requires explicit confirmation and credentials survive reopening',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _TestApi();
      final run = TestRun(api);
      addTearDown(api.close);
      addTearDown(run.dispose);
      var loads = 0;
      Json? options;
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            clipboard = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      Future<Json> load(Json value) async {
        loads++;
        options = value;
        return {
          'credentials': [
            {
              'id': 'teacher-1',
              'name': 'Тестовый преподаватель',
              'login': 'test-teacher',
              'password': 'generated-secret',
            },
          ],
          'summary': {'groups': 4, 'rooms': 6, 'teachers': 1},
        };
      }

      Widget page() => MaterialApp(
        theme: adminTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TestingPage(
              run: run,
              workingJobRunning: false,
              onLoad: load,
            ),
          ),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Смешанное'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Техническое').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('random-test-seed')));
      await tester.pump();
      final seed = int.parse(
        tester
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
      );
      expect(seed, isNot(42));
      expect(seed, inInclusiveRange(0, 2147483647));

      final loadButton = find.text('Загрузить набор в базу');
      await tester.ensureVisible(loadButton);
      await tester.tap(loadButton);
      await tester.pumpAndSettle();
      expect(loads, 0);
      expect(
        find.textContaining('все группы, преподаватели, аудитории'),
        findsOneWidget,
      );
      expect(find.textContaining('Все прежние коды и пароли'), findsOneWidget);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(loads, 0);
      expect(run.loaded, isNull);
      await tester.tap(loadButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Заменить данные базы'));
      await tester.pumpAndSettle();
      expect(loads, 1);
      expect(options, {
        'profile': 'small',
        'scenario': 'technical',
        'seed': seed,
        'impossible': false,
      });
      expect(run.loaded?['credentials'].first['password'], 'generated-secret');
      final copy = find.text('Скопировать все');
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(clipboard, contains('test-teacher'));
      expect(clipboard, contains('generated-secret'));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text('Набор загружен в базу'), findsOneWidget);
      expect(find.textContaining('generated-secret'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'database confirmation uses the callback captured when the dialog opened',
    (tester) async {
      final api = _TestApi();
      final run = TestRun(api);
      addTearDown(api.close);
      addTearDown(run.dispose);
      var original = 0;
      var updated = 0;
      var replaceCallback = false;
      late StateSetter refresh;
      await tester.pumpWidget(
        MaterialApp(
          theme: adminTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) {
                refresh = update;
                return SingleChildScrollView(
                  child: TestingPage(
                    run: run,
                    workingJobRunning: false,
                    onLoad: replaceCallback
                        ? (_) async {
                            updated++;
                            return {'credentials': <Json>[]};
                          }
                        : (_) async {
                            original++;
                            return {'credentials': <Json>[]};
                          },
                  ),
                );
              },
            ),
          ),
        ),
      );
      final loadButton = find.text('Загрузить набор в базу');
      await tester.ensureVisible(loadButton);
      await tester.tap(loadButton);
      await tester.pumpAndSettle();
      refresh(() => replaceCallback = true);
      await tester.pump();
      await tester.tap(find.text('Заменить данные базы'));
      await tester.pumpAndSettle();
      expect(original, 1);
      expect(updated, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('template assignments update only the linked group', (
    tester,
  ) async {
    final catalog = catalogFixture();
    catalog['templates'] = [
      {
        'id': 'it',
        'name': 'Информатика',
        'subjects': [
          {
            'id': 'first',
            'name': 'Математика',
            'year': 1,
            'sessions': 2,
            'maxPerDay': 1,
            'roomType': '',
          },
          {
            'id': 'second',
            'name': 'Базы данных',
            'year': 2,
            'sessions': 3,
            'maxPerDay': 1,
            'roomType': '',
          },
        ],
      },
    ];
    (catalog['groups'] as List).first.addAll({
      'year': 2,
      'templateId': 'it',
      'teacherAssignments': <String, dynamic>{},
    });
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: adminTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TemplatesPage(
              catalog: catalog,
              onSave: (value) async {
                saved = value;
              },
              openGroups: () {},
            ),
          ),
        ),
      ),
    );
    expect(plannedSessions(catalog), 4);
    final assign = find.text('Назначить');
    await tester.ensureVisible(assign);
    await tester.tap(assign);
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Математика')),
      findsNothing,
    );
    await tester.tap(find.text('Без назначения'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Преподаватель').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(saved?['groups'].first['teacherAssignments'], {'second': 'teacher'});
    expect(saved?['courses'], catalog['courses']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('testing generates an isolated request and previews results', (
    tester,
  ) async {
    final api = _TestApi();
    final run = TestRun(api);
    addTearDown(api.close);
    addTearDown(run.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: adminTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TestingPage(run: run, workingJobRunning: false),
          ),
        ),
      ),
    );
    final generate = find.text('Создать набор и рассчитать');
    await tester.ensureVisible(generate);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    expect(api.options, {
      'profile': 'small',
      'scenario': 'balanced',
      'seed': 42,
      'alternatives': 3,
      'seconds': 20,
      'impossible': false,
    });
    expect(find.byType(ScheduleView), findsOneWidget);
    expect(find.textContaining('Опубликовать'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  test(
    'day copies preserve matching IDs and remove only obsolete availability',
    () {
      var serial = 0;
      final source = catalogFixture();
      final updated = replaceSlotDays(source, {
        1: [('09:00', '10:30'), ('12:40', '14:10')],
        2: [('09:00', '10:30'), ('12:40', '14:10')],
      }, createId: () => 'new-${serial++}');
      final slots = (updated['slots'] as List).cast<Json>();
      expect(slots.map((slot) => slot['id']), ['m1', 'new-0', 't1', 'new-1']);
      expect((updated['teachers'] as List).first['availableSlots'], ['m1']);
      expect((updated['teachers'] as List).last['availableSlots'], isNull);
      expect((updated['rooms'] as List).first['availableSlots'], ['m1', 't1']);
      expect((source['rooms'] as List).first['availableSlots'], [
        'm1',
        't1',
        't2',
      ]);
    },
  );

  testWidgets('recalculated results stay directly below compact settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = catalogFixture();
    final variant = variantFixture();
    var running = false;
    var result = <String, dynamic>{
      'status': 'optimal',
      'variants': [variant],
      'diagnostics': <String>[],
      'elapsedSeconds': 0.2,
    };
    late StateSetter refresh;
    await tester.pumpWidget(
      MaterialApp(
        theme: adminTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) {
              refresh = update;
              return SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: SchedulePage(
                  catalog: catalog,
                  published: {'catalog': catalog, 'variant': variant},
                  publishedStale: false,
                  job: {
                    'state': running ? 'running' : 'done',
                    if (!running) 'result': result,
                  },
                  jobCatalog: catalog,
                  generating: running,
                  publishing: false,
                  dataBusy: false,
                  onGenerate: (_, _) async {},
                  onPublish: (_) async {},
                  onSetUp: () {},
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final resultRect = tester.getRect(
      find.byKey(const ValueKey('schedule-result')),
    );
    final settingsRect = tester.getRect(find.byType(Form).first);
    expect(resultRect.top - settingsRect.bottom, lessThan(40));
    expect(resultRect.top, lessThan(300));
    expect(find.byType(ScheduleView), findsOneWidget);

    await tester.ensureVisible(find.text('Опубликованное расписание'));
    await tester.tap(find.text('Опубликованное расписание'));
    await tester.pumpAndSettle();
    expect(find.byType(ScheduleView), findsNWidgets(2));

    refresh(() => running = true);
    await tester.pump();
    expect(tester.takeException(), isNull);
    refresh(() {
      running = false;
      result = {...result, 'elapsedSeconds': 0.4};
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ScheduleView), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('schedule-result'))).height,
      lessThan(650),
    );
  });

  testWidgets(
    'day editor saves several intervals and retains existing identity',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var catalog = catalogFixture();
      var saves = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: adminTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: SlotsPage(
                  catalog: catalog,
                  onSave: (value) async {
                    saves++;
                    update(() => catalog = value);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Добавить пару'));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('start-1')), '10:00');
      await tester.tap(find.text('Сохранить день'));
      await tester.pumpAndSettle();
      expect(saves, 0);
      expect(
        find.text('Пары пересекаются. Проверьте время начала и окончания.'),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const ValueKey('start-1')), '10:45');
      await tester.tap(find.text('Сохранить день'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(saves, 1);
      final monday = (catalog['slots'] as List)
          .cast<Json>()
          .where((slot) => slot['day'] == 1)
          .toList();
      expect(monday.length, 2);
      expect(monday.first['id'], 'm1');
      expect(monday.last['start'], '10:45');
      expect(monday.last['end'], '12:15');
    },
  );
}

class _TestApi extends ApiClient {
  Json? options;

  @override
  Future<Json> post(String path, [Json? body]) async {
    expect(path, '/admin/test/generate');
    options = body;
    return {
      'jobId': 'fixture',
      'catalog': catalogFixture(),
      'summary': {
        'groups': 1,
        'teachers': 2,
        'rooms': 1,
        'buildings': 1,
        'sessions': 1,
      },
    };
  }

  @override
  Future<Json> get(String path) async {
    expect(path, '/admin/jobs/fixture');
    return {
      'state': 'done',
      'result': {
        'status': 'optimal',
        'message': 'Оптимальность доказана.',
        'variants': [variantFixture()],
        'diagnostics': [],
        'elapsedSeconds': 0.1,
      },
    };
  }
}
