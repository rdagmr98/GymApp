import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/exercise_catalog.dart';
import 'package:gym_app/gif_exercise_catalog.dart';
import 'package:gym_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('backup: andata e ritorno, chiavi private fuori, allenamento in corso tolto', () async {
    SharedPreferences.setMockInitialValues({
      'client_routine': '[]',
      'client_history': jsonEncode([
        {'exercise': 'Panca', 'series': []},
      ]),
      'dark_mode': false,
      'accent_color': 5,
      'last_session_date_Petto': '2026-12-01',
      'coach_link': 'segreto',
    });
    final p = await SharedPreferences.getInstance();
    final testo = creaBackup(p);
    expect(testo.contains('segreto'), isFalse);
    await p.setString('client_history', '[]');
    await p.setBool('dark_mode', true);
    await p.setBool('use_pounds', true);
    await p.setString('workout_in_progress_x', '{}');
    await applicaBackup(p, leggiBackup(testo));
    expect(p.getString('client_history'), contains('Panca'));
    expect(p.getBool('dark_mode'), isFalse);
    expect(p.getInt('accent_color'), 5);
    expect(p.getString('last_session_date_Petto'), '2026-12-01');
    expect(p.containsKey('use_pounds'), isFalse);
    expect(p.containsKey('workout_in_progress_x'), isFalse);
    expect(p.getString('coach_link'), 'segreto');
  });

  test('backup: file estranei o rovinati rifiutati', () {
    String b(Map dati) => jsonEncode({'tipo': 'BACKUP_GYMAPP', 'dati': dati});
    for (final t in [
      'ciao',
      '[]',
      jsonEncode({'tipo': 'BACKUP_GYMCOACH', 'dati': {}}),
      b({}),
      b({'client_routine': '{}'}),
      b({'client_routine': '[]', 'dark_mode': 'si'}),
      b({'client_history': '[3]'}),
    ]) {
      expect(() => leggiBackup(t), throwsA(anything), reason: t);
    }
    expect(leggiBackup(b({'client_routine': '[]', 'chiave_futura': 1})).keys, ['client_routine']);
  });

  test('peso corporeo: ordine per data e voci rovinate saltate', () {
    final l = leggiPesi('[{"d":"2026-12-02","kg":80},{"d":"x","kg":1},{"d":"2026-11-01","kg":81.5}]');
    expect([for (final p in l) p.kg], [81.5, 80]);
    expect(leggiPesi(scriviPesi(l)), l);
    expect(leggiPesi('rotto'), isEmpty);
  });

  test('alternative: stesso muscolo, mai sé stesso, niente per mobilità', () {
    expect(muscleKey('Bicipite femorale'), 'femorali');
    expect(muscleKey('Deltoide (fascio anteriore e laterale)'), 'spalla');
    expect(muscleKey('Deltoide laterale'), 'spalla laterale');
    expect(muscleKey('Mobilità articolare generale'), isNull);
    for (final n in ['Panca Piana', 'Squat', 'Lat Machine', 'Curl Bilanciere', 'Alzate Laterali', 'Leg Curl']) {
      final x = findAnyExercise(n) ?? searchExercises(n, limit: 1).first;
      final s = similarExercises(x);
      // ignore: avoid_print
      print('${x.name} [${x.primaryMuscle}] -> ${s.map((e) => e.name).join(' | ')}');
      expect(s, hasLength(8), reason: n);
      expect(s.map((e) => e.name), isNot(contains(x.name)));
      expect(s.map((e) => muscleKey(e.primaryMuscle)).toSet(), {muscleKey(x.primaryMuscle)});
    }
    final senza = {for (final e in kAllExercises) if (muscleKey(e.primaryMuscle) == null) e.primaryMuscle};
    // ignore: avoid_print
    print('senza chiave: $senza');
  });
}
