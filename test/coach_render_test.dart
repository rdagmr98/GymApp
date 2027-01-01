import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gym_app/app_l.dart';
import 'package:gym_app/gif_exercise_catalog.dart';
import 'package:gym_app/main.dart';

// Il coach in ogni schermata in cui compare, su Fold esterno, Fold interno e 320 dp con testo 1.3: niente overflow. PNG in build/coach_previews/.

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
  File('build/coach_previews/$name.png')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes!);
}

Widget _app(Widget child, {Brightness b = Brightness.dark}) => RepaintBoundary(
      key: _shotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        // temi veri dell'app: pulsanti e intestazioni come sul telefono
        theme: b == Brightness.dark ? gymDarkTheme(const Color(0xFF00F2FF)) : gymLightTheme(const Color(0xFF00F2FF)),
        home: child,
      ),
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

  // le clip si decodificano fuori dal clock finto, un fotogramma alla volta
  Future<void> play(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpAt(WidgetTester tester, Size size, Widget w, {double scale = 1}) async {
    await tester.binding.setSurfaceSize(size);
    tester.view.physicalSize = size * tester.view.devicePixelRatio; // anche MediaQuery
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.binding.setSurfaceSize(null);
      tester.view.resetPhysicalSize();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(w);
    await play(tester);
  }

  for (final (size, scale, b, tag) in [
    (const Size(344, 882), 1.0, Brightness.dark, 'fold_esterno'),
    (const Size(690, 829), 1.0, Brightness.light, 'fold_interno'),
    (const Size(320, 640), 1.3, Brightness.light, 'p320'),
  ]) {
    Future<void> foto(WidgetTester tester, String n) async {
      expect(tester.takeException(), isNull, reason: '$n $tag');
      await _shot(tester, '${n}_$tag');
    }

    testWidgets('benvenuto $tag', (tester) async {
      await pumpAt(tester, size, _app(const OnboardingScreen(), b: b), scale: scale);
      await foto(tester, 'benvenuto1');
      // la scelta vale da subito, anche per le pagine dopo
      await tester.tap(find.text(AppL.coachWoman));
      await play(tester);
      expect((await SharedPreferences.getInstance()).getBool('coach_donna'), isTrue);
      await foto(tester, 'benvenuto1_f');
      for (final n in ['benvenuto2', 'benvenuto3']) {
        await tester.tap(find.text(AppL.nextBtn));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await play(tester);
        await foto(tester, n);
      }
    });

    testWidgets('consigli e record $tag', (tester) async {
      for (final (n, w) in [
        ('peso', testSuggestionOverlay(isWeight: true)),
        ('reps', testSuggestionOverlay(isWeight: false)),
        ('record', testRecordOverlay()),
      ]) {
        await pumpAt(tester, size, _app(Scaffold(body: Stack(children: [w])), b: b), scale: scale);
        await foto(tester, n);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('una volta sola $tag', (tester) async {
      SharedPreferences.setMockInitialValues({});
      late BuildContext ctx;
      await pumpAt(tester, size, _app(Scaffold(body: Builder(builder: (c) { ctx = c; return const SizedBox.expand(); })), b: b), scale: scale);
      coachUnaVolta(ctx, 'coach_ciao', 'condividi', AppL.coachShare);
      await play(tester);
      await foto(tester, 'dialogo');
      await tester.tap(find.text(AppL.gotIt));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await coachUnaVolta(ctx, 'coach_ciao', 'condividi', AppL.coachShare);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(AppL.coachShare), findsNothing);
    });

    final giorno = WorkoutDay(dayName: 'Petto · Tricipiti', exercises: [
      ExerciseConfig(name: 'Bench Press', targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90, gifFilename: 'bench-press'),
      ExerciseConfig(name: 'Squat', targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90),
    ]);
    // scheda vera: quattro giorni, da 3 a 11 esercizi
    final nomi = [for (final e in kGifCatalog.take(11)) e];
    final settimana = [
      for (final (n, q) in [('Petto · Tricipiti', 7), ('Dorso · Bicipiti', 6), ('Gambe', 11), ('Spalle e addome', 3)])
        WorkoutDay(dayName: n, exercises: [for (final e in nomi.take(q)) ExerciseConfig(name: e.name, targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90, gifFilename: e.gifSlug)]),
    ];

    settimana.first.exercises[0].supersetGroup = settimana.first.exercises[1].supersetGroup = 1;

    testWidgets('home e sezioni $tag', (tester) async {
      final fatto = [
        for (final (g, w) in [(1, 60.0), (8, 65.0)])
          {'exercise': 'Bench Press', 'dayName': giorno.dayName, 'date': '2026-12-0${g}T18:00:00', 'session_id': 's$g', 'series': [{'s': 1, 'w': w, 'r': 10}]},
      ];
      const visti = {'onboarding_done': true, 'lang_chosen': true, 'coach_scelto': true, 'coach_progressi': true, 'warmup_scelto': true};
      Future<void> apri(Map<String, Object> altro) async {
        SharedPreferences.setMockInitialValues({...visti, ...altro, 'dark_mode': b == Brightness.dark});
        await pumpAt(tester, size, RepaintBoundary(key: _shotKey, child: ClientGymApp(key: UniqueKey())), scale: scale);
        await play(tester);
      }

      // chi ha già l'app sceglie il coach una volta sola
      await apri({'coach_scelto': false});
      expect(find.text(AppL.coachChoose), findsOneWidget);
      await foto(tester, 'scelta');
      await apri({});
      expect(find.text(AppL.coachChoose), findsNothing);
      await foto(tester, 'home_vuota');
      await apri({'client_routine': jsonEncode([for (final d in settimana) d.toJson()]), 'client_history': jsonEncode(fatto)});
      await foto(tester, 'home4');
      await tester.tap(find.text(AppL.mySchedule).first);
      await play(tester);
      await foto(tester, 'scheda4');
      // menu del giorno: maniglia, testata e righe come nelle impostazioni
      await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
      await play(tester);
      expect(find.text(AppL.renameSession), findsOneWidget);
      await foto(tester, 'menu_giorno4');
      await tester.tapAt(const Offset(20, 20));
      await play(tester);
      await tester.tap(find.text('Petto · Tricipiti').first);
      await play(tester);
      expect(find.text('${AppL.supersetPrefix} 1'), findsNWidgets(2));
      await foto(tester, 'giorno4');
      await apri({'client_routine': jsonEncode([giorno.toJson()]), 'client_history': jsonEncode(fatto)});
      expect(find.textContaining(AppL.coachToday.split('▶').first, findRichText: true), findsWidgets);
      await foto(tester, 'home');
      for (final (n, t) in [('scheda', AppL.mySchedule), ('progressi', AppL.progress), ('esercizi', AppL.exercises)]) {
        await tester.ensureVisible(find.text(t).first);
        await tester.pump();
        await tester.tap(find.text(t).first);
        await play(tester);
        await foto(tester, n);
        // il coach resta fermo mentre il contenuto scorre
        final coach = find.byWidgetPredicate((w) => w is Image && '${w.image}'.contains('assets/coach/'));
        final prima = tester.getTopLeft(coach.first);
        await tester.dragFrom(Offset(size.width / 2, size.height * 0.8), const Offset(0, -300));
        await play(tester);
        expect(tester.getTopLeft(coach.first), prima, reason: n);
        await foto(tester, '${n}_giu');
        if (n == 'progressi') {
          for (final (i, t) in [AppL.exercises, AppL.tabCalendar, AppL.tabWeight].indexed) {
            await tester.tap(find.text(t).first);
            await play(tester);
            await foto(tester, 'progressi_tab${i + 1}');
          }
        }
        if (n == 'esercizi') {
          await tester.enterText(find.byType(TextField), 'zzzz');
          await play(tester);
          expect(find.text(AppL.coachNone), findsOneWidget);
          await foto(tester, 'esercizi_vuoto');
        }
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await play(tester);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('il coach segue la navigazione $tag', (tester) async {
      final coach = find.byWidgetPredicate((w) => w is Image && '${w.image}'.contains('assets/coach/'));
      // quanti se ne vedono davvero: i posti vuoti hanno opacità 0
      int visti() => coach.evaluate().where((e) => (e.findAncestorWidgetOfExactType<Opacity>()?.opacity ?? 1) > 0).length;
      SharedPreferences.setMockInitialValues({
        'onboarding_done': true, 'lang_chosen': true, 'coach_scelto': true, 'coach_progressi': true, 'warmup_scelto': true,
        'dark_mode': b == Brightness.dark, 'client_routine': jsonEncode([for (final d in settimana) d.toJson()]),
      });
      await pumpAt(tester, size, RepaintBoundary(key: _shotKey, child: ClientGymApp(key: UniqueKey())), scale: scale);
      await play(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(visti(), 1);
      final casa = tester.getRect(coach.first).bottomCenter;
      await tester.ensureVisible(find.text(AppL.exercises).first);
      await tester.pump();
      await tester.tap(find.text(AppL.exercises).first);
      await tester.pump(); // la sezione si apre
      await tester.pump(); // parte il salto
      for (var i = 1; i <= 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 50));
        await foto(tester, 'volo$i');
        for (final e in coach.evaluate()) {
          final box = e.renderObject! as RenderBox;
          final piedi = box.localToGlobal(box.size.bottomCenter(Offset.zero));
          expect((piedi - casa).distance, lessThan(30), reason: 'tra le sezioni non si sposta');
        }
      }
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(visti(), 1);
      expect(coach.evaluate().length, 1, reason: 'atterrato: resta solo quello della pagina');
      // popup sopra la pagina: ci salta dentro, e alla chiusura torna
      coachDialog(tester.element(find.byType(TextField)), 'record', 'Prova');
      await play(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(visti(), 1);
      await foto(tester, 'volo_popup');
      Navigator.pop(tester.element(find.text('Prova')));
      await play(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(visti(), 1);
      // sta davanti a un esercizio: toccato ripete la frase e non apre niente, ritoccato smette
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 1));
      final campo = tester.element(find.byType(TextField));
      await tester.tapAt(tester.getCenter(coach.first));
      await play(tester);
      expect(ModalRoute.of(campo)!.isCurrent, true, reason: 'sotto non si apre niente');
      double voce() => tester.widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity)).last.opacity;
      expect(voce(), 1);
      await foto(tester, 'ripete');
      await tester.tapAt(tester.getCenter(coach.first));
      await play(tester);
      expect(voce(), 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('il dito indica cosa toccare $tag', (tester) async {
      final dito = find.byIcon(Icons.touch_app_rounded);
      final oggi = DateTime.now().toIso8601String();
      // a ogni frase il suo bersaglio: il dito deve toccarlo, e il tocco deve funzionare
      Future<void> apri(String nome, Map<String, Object> altro) async {
        SharedPreferences.setMockInitialValues({
          'onboarding_done': true, 'lang_chosen': true, 'coach_scelto': true, 'coach_progressi': true, 'warmup_scelto': true,
          'dark_mode': b == Brightness.dark,
          // nomi diversi a ogni giro: il coach ripete una frase una volta sola per avvio
          'client_routine': jsonEncode([WorkoutDay(dayName: '$nome $tag', exercises: giorno.exercises).toJson()]),
          ...altro,
        });
        await pumpAt(tester, size, RepaintBoundary(key: _shotKey, child: ClientGymApp(key: UniqueKey())), scale: scale);
        await play(tester);
      }

      await apri('Gambe', {});
      expect(dito, findsOneWidget);
      expect(tester.getRect(dito).overlaps(tester.getRect(find.byIcon(Icons.play_arrow_rounded).first)), isTrue);
      await tester.pump(const Duration(seconds: 9));
      await tester.pump();
      expect(dito, findsNothing, reason: 'finita la frase il dito se ne va');
      await apri('Spalle', {'coach_dito': '{"play":2}'});
      expect(dito, findsNothing, reason: 'già indicato due volte');
      if (tag == 'fold_esterno') {
        await apri('Dorso', {
          'client_history': jsonEncode([{'exercise': 'Squat', 'dayName': 'Dorso $tag', 'date': oggi, 'session_id': 'x', 'series': [{'s': 1, 'w': 60.0, 'r': 10}]}]),
        });
        await foto(tester, 'gia_allenato');
        expect(dito, findsOneWidget);
        await tester.tapAt(tester.getCenter(dito));
        await play(tester);
        expect(find.text(AppL.tabCalendar), findsOneWidget, reason: 'dove indica il dito si apre Progressi');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('il coach dice le note $tag', (tester) async {
      const pt = 'Scapole strette e piedi ben fermi a terra. Scendi in tre secondi, senza rimbalzare sul petto.';
      const mia = 'sedile al quinto foro, presa larga';
      SharedPreferences.setMockInitialValues({'warmup_scelto': true, 'weight_first_seen': true, 'progression_asked': true, 'confirm_series_enabled': false});
      final day = WorkoutDay(dayName: 'Petto', exercises: [
        for (final (n, g, note, sua) in [('Panca Piana', 'barbell-bench-press', pt, mia), ('Squat', 'barbell-squat', '', mia)])
          ExerciseConfig(name: n, targetSets: 2, repsList: [10, 10], recoveryTime: 90, gifFilename: g, notePT: note, noteCliente: sua),
      ]);
      await pumpAt(tester, size, _app(WorkoutEngine(day: day, history: const [], onDone: (_) {}), b: b), scale: scale);
      expect(find.text(pt), findsOneWidget);
      expect(find.text('${AppL.coachYourNote}: $mia'), findsOneWidget);
      await foto(tester, 'note_pronto');
      await tester.ensureVisible(find.text(AppL.startFirstEx));
      await play(tester);
      await tester.tap(find.text(AppL.startFirstEx));
      await play(tester);
      await foto(tester, 'note_serie');
      await tester.tap(find.byIcon(Icons.edit_note_rounded).first);
      await play(tester);
      expect(find.byType(TextField), findsOneWidget);
      await foto(tester, 'note_foglio');
      Navigator.pop(tester.element(find.byType(TextField)));
      await play(tester);
      Future<void> conferma(String n) async {
        await tester.tap(find.text(AppL.confirmSeries).last);
        await play(tester);
        await foto(tester, n);
      }

      await conferma('note_ultima_serie');
      if (size.height > 800) expect(find.text(AppL.coachLastSet), findsOneWidget);
      await tester.tap(find.text(AppL.skip));
      await play(tester);
      await conferma('note_prossimo');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('mai davanti alla pubblicità $tag', (tester) async {
      await pumpAt(tester, size, _app(Scaffold(body: testCoachDavanti(const SizedBox(height: 300, key: Key('ad')))), b: b), scale: scale);
      final coach = find.byWidgetPredicate((w) => w is Image && '${w.image}'.contains('assets/coach/'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(coach).bottom, lessThan(size.height), reason: 'resta con la pubblicità già carica ma non in vista');
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -150));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(coach).top, greaterThanOrEqualTo(size.height), reason: 'si toglie');
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(coach).bottom, lessThan(size.height), reason: 'torna');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('dettaglio e costruttore $tag', (tester) async {
      late BuildContext ctx;
      await pumpAt(tester, size, _app(Scaffold(body: Builder(builder: (c) { ctx = c; return const SizedBox.expand(); })), b: b), scale: scale);
      showExerciseDetail(ctx, name: 'Bench Press', gifFilename: 'barbell-bench-press');
      await play(tester);
      await foto(tester, 'dettaglio0');
      final avanti = find.byIcon(Icons.arrow_forward_rounded);
      await tester.dragFrom(Offset(size.width / 2, size.height * 0.7), const Offset(0, -300));
      await play(tester);
      await tester.ensureVisible(avanti);
      await play(tester);
      await foto(tester, 'dettaglio1');
      while (find.textContaining(AppL.tips).evaluate().isEmpty) {
        await tester.tap(avanti);
        await tester.pump();
      }
      await play(tester);
      await foto(tester, 'dettaglio2');
      Navigator.pop(ctx);
      await play(tester);
      for (final (n, g) in [('costruttore_vuoto', <WorkoutDay>[]), ('costruttore', [giorno])]) {
        SharedPreferences.setMockInitialValues({'client_routine': jsonEncode([for (final d in g) d.toJson()])});
        await pumpAt(tester, size, _app(ScheduleBuilderScreen(key: UniqueKey()), b: b), scale: scale);
        await foto(tester, n);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('dettaglio in altre lingue $tag', (tester) async {
      addTearDown(() => AppL.setLang('it'));
      for (final l in ['de', 'ar']) {
        AppL.setLang(l);
        late BuildContext ctx;
        await pumpAt(tester, size, _app(Scaffold(key: UniqueKey(), body: Builder(builder: (c) { ctx = c; return const SizedBox.expand(); })), b: b), scale: scale);
        await tester.runAsync(() => rootBundle.loadString('assets/spiega/$l.json')); // resta in cache: niente attesa nel dettaglio
        showExerciseDetail(ctx, name: 'Bench Press', gifFilename: 'barbell-bench-press');
        await play(tester);
        await tester.dragFrom(Offset(size.width / 2, size.height * 0.7), const Offset(0, -300));
        await play(tester);
        final avanti = find.byIcon(Icons.arrow_forward_rounded);
        await tester.ensureVisible(avanti);
        await play(tester);
        await foto(tester, 'dettaglio_$l');
        while (find.textContaining(AppL.tips).evaluate().isEmpty) {
          await tester.tap(avanti);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$l $tag');
        }
        Navigator.pop(ctx);
        await play(tester);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pronto e recupero $tag', (tester) async {
      await pumpAt(tester, size, _app(WorkoutEngine(day: giorno, history: const [], onDone: (_) {}), b: b), scale: scale);
      await foto(tester, 'pronto');
      await tester.tap(find.text(AppL.startFirstEx));
      await play(tester);
      await foto(tester, 'serie');
      final dynamic st = tester.state(find.byType(WorkoutEngine));
      // ignore: avoid_dynamic_calls
      st.setState(() => st.isRestingFullScreen = true);
      await play(tester);
      await foto(tester, 'recupero');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('il coach ricorda la volta scorsa $tag', (tester) async {
      SharedPreferences.setMockInitialValues({'warmup_scelto': true, 'weight_first_seen': true, 'progression_asked': true, 'confirm_series_enabled': false});
      final day = WorkoutDay(dayName: 'Petto', exercises: [
        for (final (n, g) in [('Panca Piana', 'barbell-bench-press'), ('Squat', 'barbell-squat')])
          ExerciseConfig(name: n, targetSets: 1, repsList: [8], recoveryTime: 90, gifFilename: g),
      ]);
      final ieri = DateTime.now().subtract(const Duration(days: 3)).toIso8601String();
      final history = [
        for (final (n, w, r) in [('Panca Piana', 80.0, 10), ('Squat', 100.0, 8)])
          {'exercise': n, 'dayName': 'Petto', 'date': ieri, 'session_id': 'x', 'series': [{'s': 1, 'w': w, 'r': r}]},
      ];
      await pumpAt(tester, size, _app(WorkoutEngine(day: day, history: history, onDone: (_) {}), b: b), scale: scale);
      await foto(tester, 'ricorda_pronto');
      String dice(String u, String o) => AppL.coachLastTime.replaceAll('{u}', u).replaceAll('{o}', o).replaceAll('_', '\u00a0');
      expect(find.text(dice('80_kg_×_10', '82.5_kg_×_8')), findsOneWidget);
      await tester.ensureVisible(find.text(AppL.startFirstEx));
      await play(tester);
      await tester.tap(find.text(AppL.startFirstEx));
      await play(tester);
      expect(find.text(AppL.increaseWeight), findsNothing, reason: 'lo ha già detto il coach');
      await tester.tap(find.text(AppL.confirmSeries).last);
      await play(tester);
      await foto(tester, 'ricorda_recupero');
      if (size.height > 800) expect(find.text(dice('100_kg_×_8', '100_kg_×_9')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('prova guidata $tag', (tester) async {
      late BuildContext ctx;
      await pumpAt(tester, size, _app(Scaffold(body: Builder(builder: (c) { ctx = c; return const SizedBox.expand(); })), b: b), scale: scale);
      runWorkoutDemo(ctx);
      await play(tester);
      await foto(tester, 'prova1');
      await tester.tap(find.text(AppL.startFirstEx));
      await play(tester);
      await foto(tester, 'prova2');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
