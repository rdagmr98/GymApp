import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gym_app/app_l.dart';
import 'package:gym_app/main.dart';

// Pagina Progressi, dettaglio e card del singolo esercizio sul Fold esterno. PNG in build/progress_previews/.

final _key = GlobalKey();

Future<void> _shot(WidgetTester t, String name) async {
  final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final png = await t.runAsync(() async =>
      (await (await b.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
  File('build/progress_previews/$name.png')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(png!);
}

Future<void> _load(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

List<dynamic> _history() => [
      for (final (n, sets) in <(String, List<(double, int)>)>[
        ('Cable Curl', [(25, 10), (35, 10), (32.5, 8), (30, 14), (35, 10), (30, 10), (30, 12)]),
        ('Double Arm Dumbbell Curl', [(10, 10), (10, 11), (12.5, 10), (10, 11), (12.5, 8), (12, 9), (10, 10)]),
        ('Cable Rope Hammer Curl', [(30, 10), (35, 6), (35, 8), (35, 7), (35, 7), (35, 8), (35, 9)]),
        ('Lat Pulldown', [(60, 10), (60, 12), (60, 14), (65, 9), (65, 11), (65, 14), (70, 8)]),
        ('Push Up', [(0, 8), (0, 10), (0, 12), (0, 15), (0, 18), (0, 21), (0, 25)]),
        ('Seated Leg Curl', [(28, 12), (35, 6), (32.5, 8), (32.5, 8), (32.5, 12), (32.5, 14), (32.5, 15)]),
      ])
        for (final (i, s) in sets.indexed)
          {
            'exercise': n,
            'dayName': 'Pull',
            'date': DateTime(2026, 10, 1 + i * 7, 18).toIso8601String(),
            'session_id': 's$i',
            'series': [
              {'s': 1, 'w': s.$1, 'r': s.$2}
            ],
          },
    ];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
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
  });

  testWidgets('Progressi: fermi in testa, chip accanto al nome, card del singolo esercizio animata', (t) async {
    SharedPreferences.setMockInitialValues({'coach_progressi': true});
    AppL.setLang('it');
    await t.binding.setSurfaceSize(const Size(344, 882));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: gymDarkTheme(const Color(0xFF00F2FF)),
        home: testProgressPage(history: _history()),
      ),
    ));
    await _load(t);
    await _shot(t, '1_andamento');

    // il dito che scorre sul grafico cambia il giorno scelto
    expect(find.textContaining('12/11/2026'), findsOneWidget);
    await t.timedDragFrom(const Offset(300, 330), const Offset(-240, 0), const Duration(milliseconds: 300));
    await t.pump();
    expect(find.textContaining('12/11/2026'), findsNothing);

    await t.tap(find.text(AppL.exercises));
    await _load(t);
    await _shot(t, '2_esercizi');
    expect(find.text('Fermo da 5 sett.'), findsOneWidget);
    expect(find.text('Fermo da 4 sett.'), findsNothing);
    // il gruppo da sbloccare viene prima di quello in crescita
    expect(t.getTopLeft(find.text(AppL.grpDown)).dy, lessThan(t.getTopLeft(find.text(AppL.grpUp)).dy));

    await t.tap(find.text(localizedExerciseName('Cable Curl')));
    await t.pumpAndSettle();
    await _shot(t, '3_dettaglio');

    await t.ensureVisible(find.text(AppL.share).last);
    await t.tap(find.text(AppL.share).last);
    await t.pumpAndSettle();
    await _load(t);
    await _shot(t, '4_card');

    // video: la GIF si muove da un tic all'altro
    await t.tap(find.byIcon(Icons.movie_outlined));
    await _load(t);
    final img = find.byWidgetPredicate((w) => w is RawImage && w.image != null && w.height == null);
    expect(img, findsWidgets);
    final seen = <ui.Image?>{};
    for (var i = 0; i < 14; i++) {
      await t.pump(const Duration(milliseconds: 100));
      seen.addAll(t.widgetList<RawImage>(img).map((r) => r.image));
    }
    expect(seen.length, greaterThan(3));
    await _shot(t, '5_card_video');
    await t.tap(find.byIcon(Icons.image_outlined));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
