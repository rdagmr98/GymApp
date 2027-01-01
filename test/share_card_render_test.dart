import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gym_app/app_l.dart';
import 'package:gym_app/foto_filtro.dart';
import 'package:gym_app/main.dart';

Future<void> _loadTestFonts() async {
  const sdkFontDir = r'C:\tools\flutter\bin\cache\artifacts\material_fonts';
  final robotoFiles = [
    '$sdkFontDir\\roboto-regular.ttf',
    '$sdkFontDir\\roboto-medium.ttf',
    '$sdkFontDir\\roboto-bold.ttf',
    '$sdkFontDir\\roboto-black.ttf',
  ];
  final robotoLoader = FontLoader('Roboto');
  var loadedRoboto = false;
  for (final path in robotoFiles) {
    final file = File(path);
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      robotoLoader.addFont(Future.value(ByteData.sublistView(bytes)));
      loadedRoboto = true;
    }
  }
  if (loadedRoboto) {
    await robotoLoader.load();
  }

  for (final iconPath in [
    '$sdkFontDir\\materialicons-regular.otf',
    'assets/fonts/MaterialIcons-Regular.otf',
  ]) {
    final file = File(iconPath);
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      final iconLoader = FontLoader('MaterialIcons');
      iconLoader.addFont(Future.value(ByteData.sublistView(bytes)));
      await iconLoader.load();
      break;
    }
  }
}

Finder _card() => find.byWidgetPredicate((w) => w is RepaintBoundary && w.key is GlobalKey).last;

// la riga da [left] a [right] deve toccare i due margini interni (padding 12 + bordo 1)
void _expectJustified(WidgetTester tester, Finder left, Finder right) {
  expect(tester.getRect(left).left, closeTo(tester.getRect(_card()).left + 13, 1.5));
  expect(tester.getRect(right).right, closeTo(tester.getRect(_card()).right - 13, 1.5));
}

// [a] e [b] sulla stessa riga
void _expectInline(WidgetTester tester, Finder a, Finder b) {
  expect(tester.getCenter(a).dy, closeTo(tester.getCenter(b).dy, 2));
}

Future<void> _captureStoryPng(
  WidgetTester tester,
  String outPath,
) async {
  await tester.runAsync(() async {
    final ctx = tester.element(find.byType(Scaffold));
    for (final i in tester.widgetList<Image>(find.byType(Image))) {
      await precacheImage(i.image, ctx, onError: (_, __) {}).timeout(const Duration(seconds: 1), onTimeout: () {});
    }
  });
  await tester.pump();

  // la card condivisa è il RepaintBoundary con la GlobalKey (_cardKey)
  final boundaryFinder = find
      .byWidgetPredicate((w) => w is RepaintBoundary && w.key is GlobalKey)
      .last;
  final boundary =
      tester.renderObject(boundaryFinder) as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  });
  final outFile = File(outPath);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(bytes!);
}

Widget _wrapSheet(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(brightness: brightness),
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: child,
      ),
    ),
  );
}

void _pluginFinti() {
  // plugin (AdMob, notifiche, wakelock) senza piattaforma: rispondono "ok, null"
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.allMessagesHandler = (channel, handler, message) async {
    if (handler != null) return handler(message);
    if (channel.startsWith('flutter/')) return null;
    if (channel.startsWith('dev.flutter.pigeon.')) return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    return const StandardMethodCodec().encodeSuccessEnvelope(null);
  };
  addTearDown(() => messenger.allMessagesHandler = null);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadTestFonts();
    await caricaFiltro();
    // misure della card da sola; col coach c'è il test in fondo
    SharedPreferences.setMockInitialValues({'share_coach': false});
    AppL.setLang('it');
  });

  testWidgets('Workout share card renders PNG with improvements & PRs under light theme',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _wrapSheet(
        brightness: Brightness.light,
        testWorkoutShareSheet(
          durationMinutes: 58,
          progressPercent: 4.8,
          streak: 6,
          accent: const Color(0xFF00F2FF),
          allSessionNames: const ['Push', 'Pull', 'Legs', 'Upper'],
          streakDoneNames: const {'Push', 'Pull', 'Legs'},
          records: const [
            (exercise: 'bench-press', w: 85.0, r: 7),
          ],
          exercises: const [
            {
              'exercise': 'bench-press',
              'series': [
                {'w': 80.0, 'r': 8},
                {'w': 85.0, 'r': 7},
                {'w': 80.0, 'r': 8},
              ],
            },
            {
              'exercise': 'incline-dumbbell-press',
              'series': [
                {'w': 32.0, 'r': 10},
                {'w': 32.0, 'r': 9},
              ],
            },
            {
              'exercise': 'dumbbell-lateral-raise',
              'series': [
                {'w': 14.0, 'r': 14},
                {'w': 14.0, 'r': 13},
              ],
            },
            {
              'exercise': 'chest-dips',
              'series': [
                {'w': 0.0, 'r': 16},
                {'w': 0.0, 'r': 14},
              ],
            },
            {
              'exercise': 'French press bilanciere EZ',
              'series': [
                {'w': 35.0, 'r': 10},
              ],
            },
          ],
          previousResults: const {
            'bench-press': [
              {'w': 80.0, 'r': 8},
              {'w': 82.5, 'r': 6},
              {'w': 77.5, 'r': 8},
            ],
            'incline-dumbbell-press': [
              {'w': 32.0, 'r': 8},
              {'w': 32.0, 'r': 8},
            ],
            'dumbbell-lateral-raise': [
              {'w': 12.0, 'r': 14},
              {'w': 12.0, 'r': 12},
            ],
            'chest-dips': [
              {'w': 0.0, 'r': 14},
              {'w': 0.0, 'r': 13},
            ],
            'French press bilanciere EZ': [
              {'w': 35.0, 'r': 10},
            ],
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('58 min'), findsOneWidget);
    expect(find.textContaining('0 kg'), findsNothing);
    expect(find.textContaining('16 reps'), findsOneWidget);

    await _captureStoryPng(tester, 'build/share_previews/workout_share_card.png');

    // niente testo di contorno: marchio, tre anelli e le GIF con la serie sotto
    expect(find.text(localizedExerciseName('bench-press')), findsNothing);
    expect(find.text('French press bilanciere EZ'), findsOneWidget, reason: 'senza GIF resta il nome');
    expect(find.text('Upper'), findsNothing);
    expect(find.textContaining(AppL.microAbbr), findsNothing);
    for (final v in ['58 min', '6', '+4.8%']) {
      _expectInline(tester, find.text(v), find.text('58 min'));
    }
    expect(find.text('35 kg × 10'), findsOneWidget);
    expect(tester.getSize(_card()).height, lessThanOrEqualTo(275));

    // le tre composizioni, da sole e sulle storie
    final grid = tester.getSize(_card());
    await tester.tap(find.byIcon(Icons.view_agenda_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_card()).width, lessThan(grid.width * 0.6));
    expect(tester.getSize(_card()).height, lessThanOrEqualTo(520));
    await _captureStoryPng(tester, 'build/share_previews/workout_column.png');
    await tester.tap(find.byIcon(Icons.view_column_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_card()).height, lessThanOrEqualTo(180));
    await _captureStoryPng(tester, 'build/share_previews/workout_strip.png');
    expect((await SharedPreferences.getInstance()).getInt('share_layout'), 2);
    await tester.tap(find.byIcon(Icons.grid_view_rounded));
    await tester.pumpAndSettle();
    expect(tester.getSize(_card()), grid);

    // Verify toggling chips cleanly updates the card without layout errors
    await tester.tap(find.text(AppL.vsPrevious).last);
    await tester.pumpAndSettle();
    expect(find.text('+4.8%'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(AppL.vsPrevious).last);
    await tester.pumpAndSettle();
    expect(find.text('+4.8%'), findsOneWidget);
    await _captureStoryPng(tester, 'build/share_previews/workout_share_card_all.png');
  });

  testWidgets('Workout share card handles extreme lengths, lb units, and first session without overflow',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _wrapSheet(
        brightness: Brightness.dark,
        testWorkoutShareSheet(
          durationMinutes: 125,
          progressPercent: null,
          usePounds: true,
          streak: 0,
          accent: const Color(0xFFFFD740),
          allSessionNames: const [
            'Giorno A Petto Pesante',
            'Giorno B Dorso Spessore',
            'Giorno C Gambe Quadricipiti',
            'Giorno D Spalle Braccia',
            'Giorno E Richiamo Femorali',
            'Giorno F Conditioning Extra',
          ],
          streakDoneNames: const {'Giorno A Petto Pesante'},
          records: const [
            (
              exercise: 'Distensioni manubri su panca inclinata 30 gradi presa neutra',
              w: 40.0,
              r: 10,
            ),
            (exercise: 'Squat bilanciere profondo', w: 120.0, r: 6),
            (exercise: 'pull-up', w: 0.0, r: 15),
          ],
          exercises: const [
            {
              'exercise': 'Distensioni manubri su panca inclinata 30 gradi presa neutra',
              'series': [{'w': 40.0, 'r': 10}],
            },
            {
              'exercise': 'Squat bilanciere profondo',
              'series': [{'w': 120.0, 'r': 6}],
            },
            {
              'exercise': 'pull-up',
              'series': [{'w': 0.0, 'r': 15}],
            },
            {
              'exercise': 'Alzate laterali ai cavi bassi singolo braccio',
              'series': [{'w': 10.0, 'r': 15}],
            },
            {
              'exercise': 'Curl manubri su panca inclinata 45 gradi',
              'series': [{'w': 16.0, 'r': 12}],
            },
            {
              'exercise': 'calf-raise',
              'series': [{'w': 100.0, 'r': 20}],
            },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureStoryPng(tester, 'build/share_previews/workout_share_card_extreme.png');
  });

  testWidgets('Streak share card renders PNG cleanly',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _wrapSheet(
        brightness: Brightness.light,
        testStreakShareSheet(
          streak: 12,
          allSessionNames: const ['Push', 'Pull', 'Legs', 'Upper'],
          streakDoneNames: const {'Push', 'Pull', 'Legs', 'Upper'},
          accent: const Color(0xFF00F2FF),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    _expectInline(tester, find.text('GymApp'), find.text(AppL.getItOnPlay));
    _expectJustified(tester, find.text('GymApp'), find.text(AppL.getItOnPlay));
    expect(find.byType(GestureDetector).evaluate().where((e) => (e.widget as GestureDetector).child is AnimatedContainer),
        isEmpty, reason: 'badge fissi, nessun comando');
    expect(tester.getSize(_card()).height, lessThanOrEqualTo(140));
    await _captureStoryPng(tester, 'build/share_previews/streak_share_card.png');
  });

  testWidgets('10 giorni e streak a 3 cifre a 320 dp, in tutte le lingue', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => AppL.setLang('it'));
    final days = [for (int i = 1; i <= 10; i++) 'Giorno $i Petto Pesante'];
    final done = days.take(4).toSet();
    for (final lang in ['en', 'es', 'pt', 'fr', 'de', 'el', 'ar', 'pl', 'ro', 'hu', 'it']) {
      AppL.setLang(lang);
      await tester.pumpWidget(_wrapSheet(
        brightness: Brightness.dark,
        testStreakShareSheet(
          streak: 128,
          allSessionNames: days,
          streakDoneNames: done,
          accent: const Color(0xFFFFD740),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: lang);
    }
    await _captureStoryPng(tester, 'build/share_previews/streak_share_card_extreme.png');

    for (final lang in ['en', 'es', 'pt', 'fr', 'de', 'el', 'ar', 'pl', 'ro', 'hu', 'it']) {
      AppL.setLang(lang);
      await tester.pumpWidget(_wrapSheet(
        testWorkoutShareSheet(
          exercises: const [],
          durationMinutes: 125,
          progressPercent: -112.5,
          streak: 128,
          allSessionNames: days,
          streakDoneNames: done,
          accent: const Color(0xFF00F2FF),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: lang);
    }
    await _captureStoryPng(tester, 'build/share_previews/workout_share_card_320.png');
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'testo di sistema 1.3');
    await _captureStoryPng(tester, 'build/share_previews/workout_share_card_320_big.png');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();

    await tester.pumpWidget(_wrapSheet(
      testWorkoutShareSheet(
        exercises: const [],
        streak: 128,
        allSessionNames: days,
        streakDoneNames: done,
        accent: const Color(0xFF00F2FF),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureStoryPng(tester, 'build/share_previews/workout_share_card_10days.png');
  });

  testWidgets('Progress share card renders PNG cleanly',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final points = [
      for (int i = 0; i < 8; i++)
        (
          id: 'c_$i',
          date: DateTime(2026, 9, 20).add(Duration(days: i * 7)),
          score: 100.0 + i * 2.6 + (i.isEven ? 0.8 : -0.4),
          dayName: 'Microciclo ${i + 1}',
        ),
    ];
    await tester.pumpWidget(
      _wrapSheet(
        brightness: Brightness.light,
        testProgressShareSheet(
          streak: 8,
          points: points,
          accent: const Color(0xFF00F2FF),
          top: const [
            (
              name: 'bench-press',
              values: [80, 82.5, 85, 87.5],
              delta: 14.2,
              bodyweight: false,
              lastW: 85.0,
              lastR: 7,
            ),
            (
              name: 'deadlift',
              values: [100, 105, 110, 115],
              delta: 11.8,
              bodyweight: false,
              lastW: 115.0,
              lastR: 6,
            ),
            (
              name: 'chest-dips',
              values: [10, 12, 14, 16],
              delta: 60.0,
              bodyweight: true,
              lastW: 0.0,
              lastR: 16,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_card()).height, lessThanOrEqualTo(260));
    expect(find.text(localizedExerciseName('deadlift')), findsNothing);
    expect(find.text(AppL.progress), findsNothing);
    _expectInline(tester, find.text('8').first, find.text('+17%'));
    expect(find.text('+12%'), findsOneWidget);
    for (final (icon, name) in [(Icons.view_agenda_outlined, 'column'), (Icons.view_column_outlined, 'strip'), (Icons.grid_view_rounded, 'grid')]) {
      await tester.tap(find.byIcon(icon));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
      await _captureStoryPng(tester, 'build/share_previews/progress_$name.png');
    }
    await _captureStoryPng(tester, 'build/share_previews/progress_share_card.png');

    await tester.binding.setSurfaceSize(const Size(320, 915));
    addTearDown(() => AppL.setLang('it'));
    for (final lang in ['en', 'es', 'pt', 'fr', 'el', 'ar', 'pl', 'ro', 'hu', 'de']) {
      AppL.setLang(lang);
      await tester.pumpWidget(_wrapSheet(
        testProgressShareSheet(streak: 128, points: points, top: const [], accent: const Color(0xFF00F2FF)),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: lang);
    }
    await _captureStoryPng(tester, 'build/share_previews/progress_share_card_320.png');
  });

  testWidgets('CancellazioneScreen (Gestione Dati) renders PNG cleanly in dark theme',
      (WidgetTester tester) async {
    _pluginFinti();
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final cardKey = GlobalKey();
    final fakeRoutine = [
      WorkoutDay(
        dayName: 'Push · Petto & Spalle',
        bodyParts: const ['petto', 'spalle'],
        exercises: [
          ExerciseConfig(name: 'bench-press', targetSets: 3, repsList: [8, 8, 8], recoveryTime: 90),
          ExerciseConfig(name: 'incline-dumbbell-press', targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90),
          ExerciseConfig(name: 'dumbbell-lateral-raise', targetSets: 3, repsList: [14, 14, 14], recoveryTime: 60),
        ],
      ),
      WorkoutDay(
        dayName: 'Pull · Dorso & Bicipiti',
        bodyParts: const ['dorso', 'braccia'],
        exercises: [
          ExerciseConfig(name: 'Lat machine avanti', targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90),
          ExerciseConfig(name: 'Rematore bilanciere', targetSets: 3, repsList: [8, 8, 8], recoveryTime: 90),
        ],
      ),
      WorkoutDay(
        dayName: 'Legs · Gambe',
        bodyParts: const ['gambe'],
        exercises: [
          ExerciseConfig(name: 'deadlift', targetSets: 4, repsList: [6, 6, 8, 8], recoveryTime: 120),
        ],
      ),
    ];
    final fakeHistory = <dynamic>[
      {
        'exercise': 'bench-press',
        'dayName': 'Push · Petto & Spalle',
        'date': '2026-11-10T18:10:00',
        'session_id': 's1',
        'series': [
          {'s': 1, 'w': 80.0, 'r': 8},
          {'s': 2, 'w': 82.5, 'r': 7},
          {'s': 3, 'w': 80.0, 'r': 7},
        ],
      },
      {
        'exercise': 'bench-press',
        'dayName': 'Push · Petto & Spalle',
        'date': '2026-11-17T18:25:00',
        'session_id': 's4',
        'series': [
          {'s': 1, 'w': 82.5, 'r': 8},
          {'s': 2, 'w': 85.0, 'r': 7},
          {'s': 3, 'w': 80.0, 'r': 8},
        ],
      },
      {
        'exercise': 'incline-dumbbell-press',
        'dayName': 'Push · Petto & Spalle',
        'date': '2026-11-17T18:40:00',
        'session_id': 's4',
        'series': [
          {'s': 1, 'w': 32.0, 'r': 10},
          {'s': 2, 'w': 32.0, 'r': 9},
        ],
      },
      {
        'exercise': 'dumbbell-lateral-raise',
        'dayName': 'Push · Petto & Spalle',
        'date': '2026-11-17T18:55:00',
        'session_id': 's4',
        'series': [
          {'s': 1, 'w': 14.0, 'r': 14},
          {'s': 2, 'w': 14.0, 'r': 13},
        ],
      },
      {
        'exercise': 'Lat machine avanti',
        'dayName': 'Pull · Dorso & Bicipiti',
        'date': '2026-11-14T19:00:00',
        'session_id': 's2',
        'series': [
          {'s': 1, 'w': 65.0, 'r': 10},
          {'s': 2, 'w': 65.0, 'r': 9},
          {'s': 3, 'w': 60.0, 'r': 10},
        ],
      },
      {
        'exercise': 'Rematore bilanciere',
        'dayName': 'Pull · Dorso & Bicipiti',
        'date': '2026-11-14T19:15:00',
        'session_id': 's2',
        'series': [
          {'s': 1, 'w': 70.0, 'r': 8},
          {'s': 2, 'w': 70.0, 'r': 8},
        ],
      },
      {
        'exercise': 'deadlift',
        'dayName': 'Legs · Gambe',
        'date': '2026-11-15T17:30:00',
        'session_id': 's3',
        'series': [
          {'s': 1, 'w': 110.0, 'r': 6},
          {'s': 2, 'w': 115.0, 'r': 6},
          {'s': 3, 'w': 105.0, 'r': 8},
        ],
      },
    ];

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: RepaintBoundary(
          key: cardKey,
          child: CancellazioneScreen(
            history: fakeHistory,
            routine: fakeRoutine,
            onSave: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _captureStoryPng(tester, 'build/share_previews/gestione_dati.png');
  });

  testWidgets('Menu laterale a 360 dp: righe leggibili, PNG', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'onboarding_done': true, 'lang_chosen': true, 'coach_scelto': true});
    _pluginFinti();
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ClientGymApp());
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    tester.state<ScaffoldState>(find.byWidgetPredicate((w) => w is Scaffold && w.endDrawer != null).first).openEndDrawer();
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(AppL.progressionMode), findsOneWidget);
    expect(find.text(AppL.dataManagement), findsNothing); // sta nel menu di sinistra
    expect(tester.takeException(), isNull);
    RenderObject? ro = tester.renderObject(find.byType(Drawer));
    while (ro != null && ro is! RenderRepaintBoundary) {
      ro = ro.parent;
    }
    final boundary = ro! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2.0);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    final outFile = File('build/share_previews/menu_laterale.png');
    outFile.parent.createSync(recursive: true);
    outFile.writeAsBytesSync(bytes!);

    // swipe in Home: verso destra il menu di sinistra, verso sinistra le impostazioni
    final sc = tester.state<ScaffoldState>(find.byWidgetPredicate((w) => w is Scaffold && w.endDrawer != null).first);
    sc.closeEndDrawer();
    Future<void> attendi() async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await attendi();
    await tester.dragFrom(const Offset(120, 400), const Offset(120, 0));
    await attendi();
    expect(sc.isDrawerOpen, isTrue);
    expect(find.text(AppL.trainWithFriend), findsOneWidget);
    sc.closeDrawer();
    await attendi();
    await tester.dragFrom(const Offset(240, 400), const Offset(-120, 0));
    await attendi();
    expect(sc.isEndDrawerOpen, isTrue);
    expect(sc.isDrawerOpen, isFalse);
  });

  testWidgets('senza sfondo: PNG trasparente ed elementi sulla foto', (tester) async {
    SharedPreferences.setMockInitialValues({'share_coach': true, 'share_nuda': true, 'share_video': true});
    await tester.binding.setSurfaceSize(const Size(390, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final points = [
      for (int i = 0; i < 8; i++)
        (id: 'c_$i', date: DateTime(2026, 9, 20).add(Duration(days: i * 7)), score: 100.0 + i * 2.6, dayName: 'M$i'),
    ];
    Future<void> decodifica() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    for (final (nome, tipo, foglio) in [
      (
        'allenamento',
        '_WorkoutShareSheet',
        testWorkoutShareSheet(
          exercises: const [
            {'exercise': 'bench-press', 'series': [{'w': 42.5, 'r': 10}]},
            {'exercise': 'deadlift', 'series': [{'w': 115.0, 'r': 6}]},
            {'exercise': 'pull-up', 'series': [{'w': 0.0, 'r': 12}]},
            {'exercise': 'dumbbell-lateral-raise', 'series': [{'w': 14.0, 'r': 14}]},
            {'exercise': 'French press bilanciere EZ', 'series': [{'w': 35.0, 'r': 10}]},
          ],
          previousResults: const {'bench-press': [{'w': 40.0, 'r': 10}]},
          records: const [(exercise: 'deadlift', w: 115.0, r: 6)],
          durationMinutes: 58,
          streak: 6,
          accent: const Color(0xFF00F2FF),
          streakDoneNames: const {'A'},
          progressPercent: 2,
          allSessionNames: const ['A', 'B'],
        )
      ),
      (
        'streak',
        '_StreakShareSheet',
        testStreakShareSheet(streak: 12, allSessionNames: const ['A', 'B', 'C'], streakDoneNames: const {'A', 'B'}, accent: const Color(0xFF00F2FF))
      ),
      (
        'progressi',
        '_ProgressShareSheet',
        testProgressShareSheet(streak: 8, points: points, accent: const Color(0xFF00F2FF), top: const [
          (name: 'bench-press', values: [80, 85], delta: 14.2, bodyweight: false, lastW: 85.0, lastR: 7),
        ])
      ),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_wrapSheet(foglio));
      await decodifica();
      expect(find.text(AppL.shareStickerHint), findsOneWidget);
      // l'adesivo è un'immagine anche se l'ultima scelta era il video: figure ferme
      final mosse = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_MovingGif');
      expect(mosse, findsNothing);
      expect(find.byIcon(Icons.movie_outlined), findsNothing);
      await _captureStoryPng(tester, 'build/share_previews/nuda_$nome.png');
      // gli angoli e più di metà dell'immagine devono essere trasparenti
      final vuoti = await tester.runAsync(() async {
        final img = await (tester.renderObject(_card()) as RenderRepaintBoundary).toImage();
        final d = (await img.toByteData())!.buffer.asUint8List();
        expect(d[3], 0);
        expect(d[d.length - 1], 0);
        return [for (var i = 3; i < d.length; i += 4) if (d[i] == 0) 1].length / (d.length / 4);
      });
      expect(vuoti, greaterThan(0.4), reason: nome);
      final dir = Platform.environment['FOTO'];
      final bytes = File(dir == null ? 'assets/coach_f/ciao.webp' : '$dir/3.jpg').readAsBytesSync();
      final st = tester.state(find.byWidgetPredicate((w) => '${w.runtimeType}' == tipo)) as dynamic;
      st.setState(() => st.photo = bytes);
      await decodifica();
      await _captureStoryPng(tester, 'build/share_previews/nuda_${nome}_foto.png');
      expect(mosse, findsWidgets); // con la foto il video torna
    }
    await tester.tap(find.byIcon(Icons.rectangle_rounded));
    await tester.pumpAndSettle();
    expect((await SharedPreferences.getInstance()).getBool('share_nuda'), isFalse);
  });

  testWidgets('coach sulla card, foto col filtro, serie migliorata', (tester) async {
    for (final (nome, donna, record) in [('uomo', false, false), ('donna', true, true)]) {
      SharedPreferences.setMockInitialValues({'share_coach': true, 'share_filtro': 1});
      coachDonna.value = donna;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_wrapSheet(testWorkoutShareSheet(
        exercises: const [
          {'exercise': 'bench-press', 'series': [{'w': 42.5, 'r': 10}, {'w': 42.5, 'r': 8}]},
        ],
        previousResults: const {
          'bench-press': [{'w': 40.0, 'r': 10}, {'w': 42.5, 'r': 8}],
        },
        records: [if (record) (exercise: 'bench-press', w: 42.5, r: 10)],
        durationMinutes: 58,
        streak: 6,
        accent: const Color(0xFF00F2FF),
        streakDoneNames: const {'A'},
        progressPercent: 2,
        allSessionNames: const ['A', 'B'],
      )));
      await tester.pumpAndSettle();
      expect(find.text('+2.5 kg'), findsOneWidget, reason: 'prima serie contro prima serie');
      await _captureStoryPng(tester, 'build/share_previews/coach_$nome.png');
      final st = tester.state(find.byWidgetPredicate((w) => '${w.runtimeType}' == '_WorkoutShareSheet')) as dynamic;
      final dir = Platform.environment['FOTO'];
      final bytes = (dir == null ? File('assets/coach_f/ciao.webp') : File('$dir/3.jpg')).readAsBytesSync();
      st.setState(() => st.photo = bytes);
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      await _captureStoryPng(tester, 'build/share_previews/coach_${nome}_foto.png');
    }
    coachDonna.value = false;
  });
}
