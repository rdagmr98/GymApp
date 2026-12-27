import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/foto_filtro.dart';

/// Righe di luce morbide (come i muscoli) accanto a un bordo netto.
Future<Uint8List> _righe() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  for (var x = 0; x < 360; x++) {
    final v = x > 300 ? 250 : 130 + (18 * (x ~/ 12 % 2 == 0 ? 1 : -1));
    c.drawRect(Rect.fromLTWH(x.toDouble(), 0, 1, 640), Paint()..color = Color.fromARGB(255, v, v, v));
  }
  final img = await rec.endRecording().toImage(360, 640);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<ByteData> _scatta(WidgetTester tester, Uint8List foto, FiltroFoto f, [String? file]) async {
  final k = GlobalKey();
  await tester.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: RepaintBoundary(key: k, child: SizedBox(width: 360, height: 640, child: FotoFiltrata(foto, f)))),
  ));
  // la decodifica finisce fuori dal tempo finto dei test: qualche giro fra tempo vero e pump
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump();
  }
  return (await tester.runAsync(() async {
    final img = await (k.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    if (file != null) File(file).writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    return img.toByteData();
  }))!;
}

void main() {
  // caricato qui: dentro un testWidgets partirebbe nel tempo finto e non finirebbe mai
  setUpAll(caricaFiltro);

  testWidgets('il filtro stacca le ombre fra i muscoli', (tester) async {
    final foto = (await tester.runAsync(_righe))!;
    int a(ByteData d, int x) => d.getUint8((320 * 360 + x) * 4);
    final base = await _scatta(tester, foto, FiltroFoto.originale);
    final prima = a(base, 150) - a(base, 162);
    for (final f in [FiltroFoto.definito, FiltroFoto.palestra, FiltroFoto.biancoNero]) {
      final d = await _scatta(tester, foto, f);
      expect(a(d, 150) - a(d, 162), greaterThan(prima * 1.3), reason: '$f');
      expect(a(d, 162), lessThan(a(base, 162)), reason: '$f: ombra più scura');
      expect((a(d, 303) - a(d, 330)).abs(), lessThan(14), reason: '$f: niente alone sul bordo netto');
    }
  });

  // foto vere a mano: FOTO=<cartella> flutter test test/foto_filtro_test.dart
  final dir = Platform.environment['FOTO'];
  testWidgets('foto vere', skip: dir == null, (tester) async {
    for (final n in ['3', '6', '8', '10']) {
      final foto = File('$dir/$n.jpg').readAsBytesSync();
      for (final f in FiltroFoto.values) {
        await _scatta(tester, foto, f, '$dir/out_${n}_${f.index}.png');
      }
    }
  });
}
