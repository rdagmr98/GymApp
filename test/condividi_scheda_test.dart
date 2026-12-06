import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/main.dart';

void main() {
  test('scheda condivisa: il messaggio intero incollato torna la stessa scheda', () {
    final json = jsonEncode([
      {
        'dayName': 'Push',
        'exercises': [
          {'name': 'Bench Press', 'targetSets': 3, 'repsList': [10, 8, 6], 'results': [], 'noteCliente': ''},
        ],
      },
    ]);
    final msg = "Prova la mia scheda su GymApp! Scarica l'app: $kInviteUrl\nPoi incolla tutto.\n\n${codiceScheda(json)}";
    final days = parseSchedaCoach(msg);
    expect(days.length, 1);
    expect((days.first as Map)['dayName'], 'Push');
    expect(((days.first as Map)['exercises'] as List).first['repsList'], [10, 8, 6]);
    // il solo codice e il file .workout restano validi
    expect(parseSchedaCoach(codiceScheda(json)).length, 1);
    expect(parseSchedaCoach('TIPO:SCHEDA_GYM\n$json').length, 1);
  });
}
