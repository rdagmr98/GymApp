import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/app_l.dart';
import 'package:gym_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _foto = GlobalKey();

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

/// Un allenamento intero nell'app vera, fino al ritorno su «La mia scheda» (28/12: lì è uscito un velo grigio,
/// cioè un widget in errore a tutto schermo). Ogni fotogramma si controlla.
void main() {
  setUpAll(_loadFonts);
  setUp(() {
    AppL.setLang('it');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) async {
      if (handler != null) return handler(message);
      if (channel.startsWith('flutter/')) return null;
      if (channel.startsWith('dev.flutter.pigeon.')) return const StandardMessageCodec().encodeMessage(<Object?>[null]);
      return const StandardMethodCodec().encodeSuccessEnvelope(null);
    };
  });

  // La causa: posa cambiata a metà salto = setState dentro la build della pagina. In release CoachSopra restava
  // «da ridisegnare» per sempre e lo strato del volo, senza più dati, diventava il riquadro grigio di Flutter.
  testWidgets('il coach cambia posa mentre salta', (tester) async {
    final clip = ValueNotifier('spiega'), basso = ValueNotifier(false);
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => CoachSopra(child: child!),
      home: ListenableBuilder(
        listenable: Listenable.merge([clip, basso]),
        builder: (_, __) => Align(
          alignment: basso.value ? Alignment.bottomRight : Alignment.topLeft,
          child: KeyedSubtree(key: ValueKey(basso.value), child: testCoach(clip.value)),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    basso.value = true; // altro posto: parte il salto
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    clip.value = 'fine';
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
    }
    expect(find.descendant(of: find.byType(CoachSopra), matching: find.byType(Image)), findsOneWidget, reason: 'atterrato');
    await tester.pumpWidget(const SizedBox());
  });

  for (final esci in [300, 4000]) {
    testWidgets('fine allenamento, esco dopo $esci ms', (tester) async {
      const size = Size(384, 984);
      await tester.binding.setSurfaceSize(size);
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      addTearDown(() {
        tester.binding.setSurfaceSize(null);
        tester.view.resetPhysicalSize();
      });
      final corsa = ExerciseConfig(name: 'Corsa', targetSets: 1, repsList: [1], recoveryTime: 60, cardioSeconds: 1);
      final petto = ExerciseConfig(name: 'Panca Piana', targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90, gifFilename: 'barbell-bench-press');
      SharedPreferences.setMockInitialValues({
        'onboarding_done': true, 'lang_chosen': true, 'coach_scelto': true, 'coach_progressi': true, 'warmup_scelto': true,
        'weight_first_seen': true, 'progression_asked': true, 'dark_mode': true,
        'client_routine': jsonEncode([
          WorkoutDay(dayName: 'Cardio', bodyParts: const [], exercises: [corsa]).toJson(),
          for (final n in ['Petto', 'Dorso', 'Gambe']) WorkoutDay(dayName: n, exercises: [petto, petto, petto]).toJson(),
        ]),
      });
      Future<void> passa(int ms) async {
        for (var t = 0; t < ms; t += 16) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.takeException(), isNull);
          expect(find.byType(ErrorWidget), findsNothing);
        }
      }

      Future<void> scatta(String nome) => tester.runAsync(() async {
            final img = await (_foto.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
            final png = await img.toByteData(format: ImageByteFormat.png);
            File('build/coach_previews/$nome.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(png!.buffer.asUint8List());
          });

      Future<void> tocca(Finder f) async {
        await tester.tap(f.first);
        await passa(1200);
      }

      await tester.pumpWidget(RepaintBoundary(key: _foto, child: ClientGymApp(key: UniqueKey())));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await passa(1500);
      await tocca(find.text(AppL.mySchedule));
      await tocca(find.byWidgetPredicate((w) => w is Icon && w.icon == Icons.play_arrow_rounded && w.size == 26));
      if (find.text('Continua').evaluate().isNotEmpty) await tocca(find.text('Continua'));
      await tocca(find.text(AppL.startFirstEx));
      await tester.tap(find.text(AppL.startCardio).first);
      await passa(400);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      await passa(1000);
      expect(find.text(AppL.workoutComplete), findsOneWidget);
      await passa(esci);
      if (esci > 2000) {
        expect(find.text(AppL.coachShareDone), findsOneWidget, reason: 'invito anche senza record');
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40))); // si carica la clip
          await passa(100);
        }
        await scatta('invito');
        await tocca(find.text(AppL.coachLinkNo));
        expect(find.byIcon(Icons.touch_app_rounded), findsOneWidget, reason: 'il dito indica Condividi');
        await scatta('dito_condividi');
      }
      Navigator.of(tester.element(find.text(AppL.workoutComplete))).pop();
      await passa(6000);
      expect(find.text(AppL.workoutComplete), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 9));
    });
  }
}
