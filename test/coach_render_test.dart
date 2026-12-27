import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gym_app/app_l.dart';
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
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.binding.setSurfaceSize(null);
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
