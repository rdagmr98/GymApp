import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gym_app/app_l.dart';
import 'package:gym_app/main.dart';

// Riepilogo di fine allenamento su Fold esterno, Fold interno e 320 dp con testo 1.3:
// niente overflow, badge di oggi che si accende. PNG in build/recap_previews/.

Future<void> _loadFonts() async {
  const dir = r'C:\tools\flutter\bin\cache\artifacts\material_fonts';
  final roboto = FontLoader('Roboto');
  for (final f in ['regular', 'medium', 'bold', 'black']) {
    final file = File('$dir\\roboto-$f.ttf');
    if (file.existsSync()) roboto.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await roboto.load();
  final icons = File('$dir\\materialicons-regular.otf');
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  }
}

final _shotKey = GlobalKey();

Future<void> _shot(WidgetTester tester, String name) async {
  final boundary = _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 2.0);
    return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  });
  File('build/recap_previews/$name.png')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes!);
}

WorkoutDay _day() => WorkoutDay(
      dayName: 'Push',
      bodyParts: const ['petto', 'spalle'],
      exercises: [
        ExerciseConfig(name: 'Panca piana bilanciere', targetSets: 3, repsList: [8, 8, 8], recoveryTime: 90),
        ExerciseConfig(name: 'Spinte manubri su panca inclinata', targetSets: 2, repsList: [10, 10], recoveryTime: 90),
        ExerciseConfig(name: 'Alzate laterali manubri', targetSets: 2, repsList: [14, 14], recoveryTime: 60),
        ExerciseConfig(name: 'Dip alle parallele', targetSets: 2, repsList: [12, 12], recoveryTime: 60),
      ],
    );

List<Map<String, dynamic>> _sets(List<List<num>> s) => [
      for (final x in s) {'w': x[0].toDouble(), 'r': x[1].toInt()}
    ];

final _history = <dynamic>[
  for (final (n, s) in [
    ('Panca piana bilanciere', [[80, 8], [80, 7], [77.5, 8]]),
    ('Spinte manubri su panca inclinata', [[30, 10], [30, 9]]),
    ('Alzate laterali manubri', [[12, 14], [12, 12]]),
    ('Dip alle parallele', [[0, 12], [0, 11]]),
  ])
    {'exercise': n, 'dayName': 'Push', 'date': '2026-12-01T18:00:00', 'session_id': 'p1', 'series': _sets(s)},
];

final _done = <Map<String, dynamic>>[
  {'exercise': 'Panca piana bilanciere', 'series': _sets([[82.5, 8], [82.5, 7], [80, 8]])},
  {'exercise': 'Spinte manubri su panca inclinata', 'series': _sets([[30, 11], [30, 10]])},
  {'exercise': 'Alzate laterali manubri', 'series': _sets([[12, 14], [12, 12]])},
  {'exercise': 'Dip alle parallele', 'series': _sets([[0, 14], [0, 12]])},
];

Widget _app(Widget child, {Brightness b = Brightness.dark}) => RepaintBoundary(
      key: _shotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        // temi veri dell'app: pulsanti e intestazioni come sul telefono
        theme: b == Brightness.dark ? gymDarkTheme(const Color(0xFF00F2FF)) : gymLightTheme(const Color(0xFF00F2FF)),
        home: child,
      ),
    );

Widget _recap({
  List<String> days = const ['Push', 'Pull', 'Legs', 'Upper'],
  Set<String>? doneNames,
  int streak = 6,
  List<Map<String, dynamic>>? done,
}) =>
    testWorkoutRecap(
      day: _day(),
      history: _history,
      done: done ?? _done,
      allSessionNames: days,
      streakDoneNames: doneNames ?? {'Pull', 'Push'},
      streak: streak,
      minutes: 58,
    );

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFonts();
    AppL.setLang('it');
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.allMessagesHandler = (channel, handler, message) async {
      if (handler != null) return handler(message);
      if (channel.startsWith('flutter/')) return null;
      if (channel.startsWith('dev.flutter.pigeon.')) return const StandardMessageCodec().encodeMessage(<Object?>[null]);
      return const StandardMethodCodec().encodeSuccessEnvelope(null);
    };
  });

  Future<void> pumpAt(WidgetTester tester, Size size, Widget w, {double scale = 1}) async {
    await tester.binding.setSurfaceSize(size);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.binding.setSurfaceSize(null);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(w);
    // le GIF si decodificano fuori dal clock finto
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
  }

  testWidgets('Fold esterno: badge di oggi si sblocca, niente overflow', (tester) async {
    await pumpAt(tester, const Size(344, 882), _app(_recap()));
    expect(tester.takeException(), isNull);
    await _shot(tester, 'fold_esterno_0ms');
    await tester.pump(const Duration(milliseconds: 650));
    await _shot(tester, 'fold_esterno_650ms');
    await tester.pump(const Duration(milliseconds: 250));
    await _shot(tester, 'fold_esterno_900ms');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'fold_esterno_fine');
  });

  // stallo, niente «Migliorati»: contenuto corto, la foto deve riempire fino ai pulsanti (screenshot utente 2026-12-12)
  testWidgets('Fold esterno in stallo: riempie lo schermo', (tester) async {
    final same = [
      for (final h in _history) {'exercise': h['exercise'], 'series': h['series']}
    ];
    await pumpAt(tester, const Size(344, 882), _app(_recap(done: same)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'fold_esterno_stallo');
    final gap = tester.getTopLeft(find.text(AppL.greatWork)).dy - tester.getBottomLeft(find.text(AppL.workoutSummary)).dy;
    expect(gap, lessThan(80), reason: 'vuoto fra Riepilogo e pulsanti: $gap dp');
  });

  testWidgets('Dettagli: pagina con card e chip', (tester) async {
    await pumpAt(tester, const Size(344, 882), _app(_recap()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(AppL.workoutSummary));
    await tester.tap(find.text(AppL.workoutSummary));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'dettagli_fold_esterno');
  });

  for (final (size, name, b) in [
    (const Size(344, 882), 'pronto_fold_esterno', Brightness.dark),
    (const Size(690, 829), 'pronto_fold_interno_chiaro', Brightness.light),
  ]) {
    testWidgets('Pronto? primo esercizio: $name', (tester) async {
      await pumpAt(
        tester,
        size,
        _app(
          WorkoutEngine(day: _day(), history: _history, onDone: (_) {}, allSessionNames: const ['Push', 'Pull']),
          b: b,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      await _shot(tester, name);
    });
  }

  // Due bug del 21/12: un cardio interrotto cambiando esercizio bloccava il pulsante, e lo stesso
  // esercizio messo due volte nel giorno risultava già fatto (l'allenamento non finiva mai).
  testWidgets('stesso cardio due volte, il primo interrotto: si arriva in fondo', (tester) async {
    ExerciseConfig cardio() => ExerciseConfig(name: 'Corsa', targetSets: 1, repsList: [1], recoveryTime: 60, cardioSeconds: 1);
    final day = WorkoutDay(dayName: 'Cardio', bodyParts: const [], exercises: [cardio(), cardio()]);
    final done = <Map<String, dynamic>>[];
    await pumpAt(tester, const Size(400, 900),
        _app(WorkoutEngine(day: day, history: const [], onDone: done.add, allSessionNames: const ['Cardio'])));
    Future<void> tap(Finder f) async {
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> run() async {
      await tap(find.text(AppL.startCardio));
      expect(find.text(AppL.startCardio), findsNothing);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
    }

    await tap(find.text(AppL.startFirstEx));
    await tap(find.text(AppL.startCardio));
    await tap(find.byIcon(Icons.chevron_right_rounded)); // via a metà
    expect(done, isEmpty);
    await run();
    expect(done.length, 1);
    await tap(find.text(AppL.skip.toUpperCase()));
    await run();
    expect(done.map((d) => d['slot'] ?? d['exercise']).toSet(), {'Corsa', 'Corsa#2'});
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(AppL.workoutNotDone), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('streak_count'), 1, reason: 'allenamento chiuso');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Fold interno e chiaro', (tester) async {
    await pumpAt(tester, const Size(690, 829), _app(_recap(), b: Brightness.light));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'fold_interno_chiaro');
  });

  testWidgets('320 dp, testo 1.3, 7 giorni, microciclo completo', (tester) async {
    final days = ['Push', 'Pull', 'Legs', 'Upper', 'Lower', 'Braccia', 'Cardio'];
    await pumpAt(tester, const Size(320, 700), _app(_recap(days: days, doneNames: days.toSet(), streak: 128)), scale: 1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'p320_testo13_7giorni');
  });
}
