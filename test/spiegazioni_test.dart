import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/app_l.dart';
import 'package:gym_app/exercise_catalog.dart';
import 'package:gym_app/gif_exercise_catalog.dart';
import 'package:gym_app/main.dart';

// Ogni esercizio ha esecuzione e consigli in tutte le lingue, con i numeri dell'italiano.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  List<String> numeri(String t) => [for (final m in RegExp(r'\d+').allMatches(t)) m[0]!]..sort();

  for (final l in ['en', 'es', 'pt', 'fr', 'de', 'el', 'ar', 'pl', 'ro', 'hu']) {
    test('spiegazioni $l complete', () {
      final m = jsonDecode(File('assets/spiega/$l.json').readAsStringSync()) as Map;
      for (final e in kAllExercises) {
        final t = m[e.name] as List?;
        expect(t, isNotNull, reason: e.name);
        for (final (it, tr) in [(e.execution, t![0] as String), (e.tips, t[1] as String)]) {
          expect(tr.length, greaterThan(it.length * 0.4), reason: '${e.name}: $tr');
          // in più va bene: «quarantacinque gradi» può diventare «45 degrees»
          expect(numeri(tr), containsAll(numeri(it)), reason: '${e.name}: $tr');
        }
      }
      expect(m.length, {for (final e in kAllExercises) e.name}.length);
    });
  }

  test('una GIF doppione usa la voce italiana', () async {
    AppL.setLang('de');
    addTearDown(() => AppL.setLang('it'));
    for (final e in kGifCatalog) {
      expect(kAllExercises, contains(canonicalExercise(e)));
    }
    final t = await spiegazione(kGifCatalog.first);
    expect(t.$1, isNot(kGifCatalog.first.execution));
  });
}
