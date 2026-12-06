import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/main.dart';
import 'package:gym_app/workout_templates.dart';

void main() {
  test('ogni combinazione possibile dei filtri modelli ha almeno una scheda', () {
    int days(Map<String, dynamic> t) =>
        t['days'] is List ? (t['days'] as List).length : parseSchedaCoach(t['payload'] as String).length;
    final all = kAllWorkoutTemplates;
    // full body è sempre multifrequenza; split multifrequenza in 2 giorni non esiste
    for (var lv = 0; lv < 3; lv++) {
      for (var d = 2; d <= 5; d++) {
        for (final (split, mono) in [(false, false), (true, true), if (d > 2) (true, false)]) {
          expect(
            all.any((t) => t['level'] == lv && days(t) == d && t['split'] == split && t['mono'] == mono),
            isTrue,
            reason: 'livello $lv, $d giorni, split $split, mono $mono',
          );
        }
      }
    }
    // le 7 schede di Gianmarco si aprono
    final mine = all.where((t) => t['author'] == true).toList();
    expect(mine.length, 7);
    for (final t in mine) {
      expect(days(t), greaterThan(1), reason: t['name'] as String);
    }
  });
}
