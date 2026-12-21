import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gym_app/main.dart';

void main() {
  test('parseProgressiGym accetta Map con logs e List', () {
    const mapText = '\uFEFF  TIPO:PROGRESSI_GYM\n'
        '{"clientName":"Mario","logs":['
        '{"exercise":"Panca Piana","series":[{"s":1,"w":60.0,"r":10}],"date":"2026-09-05T20:00:00","dayName":"Push","session_id":"1"},'
        '{"exercise":"","series":[]}'
        ']}';
    final fromMap = parseProgressiGym(mapText);
    expect(fromMap.length, 1);
    expect(fromMap.first['session_id'], '1');

    const listText = 'TIPO:PROGRESSI_GYM\n'
        '[{"exercise":"Cable Curl","series":[{"s":1,"w":20.0,"r":15}],"date":"2026-09-06T19:00:00","dayName":"Pull","session_id":"2"}]';
    final fromList = parseProgressiGym(listText);
    expect(fromList.length, 1);
    expect(fromList.first['exercise'], 'Cable Curl');
  });

  test('parseProgressiGym scarta le voci senza una data valida', () {
    const voce = '"exercise":"Panca","series":[{"w":60,"r":10}]';
    final h = parseProgressiGym('TIPO:PROGRESSI_GYM\n[{$voce},{$voce,"date":"ieri"},{$voce,"date":"2026-09-05T20:00:00"}]');
    expect(h.map((e) => e['date']), ['2026-09-05T20:00:00']);
  });

  test('esercizio ripetuto nel giorno: la correzione tocca solo la sua voce', () {
    final h = <dynamic>[
      {'session_id': 's', 'exercise': 'Panca', 'series': [{'w': 1}]},
      {'session_id': 's', 'exercise': 'Panca', 'slot': 'Panca#2', 'series': [{'w': 2}]},
    ];
    updateHistoryEntrySeries(h, 's', 'Panca', [{'w': 9}]);
    expect([for (final e in h) (e['series'] as List).first['w']], [9, 2]);
    updateHistoryEntrySeries(h, 's', 'Panca#2', [{'w': 8}]);
    expect([for (final e in h) (e['series'] as List).first['w']], [9, 8]);
  });

  test('parseProgressiGym lancia FormatException su scheda o JSON rotto', () {
    expect(
      () => parseProgressiGym('TIPO:SCHEDA_GYM\n[{"dayName":"Push","exercises":[]}]'),
      throwsFormatException,
    );
    expect(
      () => parseProgressiGym('TIPO:PROGRESSI_GYM\n{rotto'),
      throwsFormatException,
    );
    expect(
      () => parseProgressiGym('TIPO:PROGRESSI_GYM\n{"logs":[]}'),
      throwsFormatException,
    );
  });

  test('mergeProgressi non duplica, aggiunge nuove e ordina per date stabile', () {
    final history = <dynamic>[
      {
        'exercise': 'Cable Curl',
        'series': [{'s': 1, 'w': 20.0, 'r': 12}],
        'date': '2026-09-10T10:00:00',
        'dayName': 'Pull',
        'session_id': 's2',
        'tag': 'orig_first',
      },
      {
        'exercise': 'Lat Pulldown',
        'series': [{'s': 1, 'w': 50.0, 'r': 10}],
        'date': '2026-09-10T10:00:00',
        'dayName': 'Pull',
        'session_id': 's2',
        'tag': 'orig_second',
      },
    ];
    final incoming = <Map<String, dynamic>>[
      // duplicato già presente in history
      {
        'exercise': 'Cable Curl',
        'series': [{'s': 1, 'w': 99.0, 'r': 99}],
        'date': '2026-09-10T10:00:00',
        'dayName': 'Pull',
        'session_id': 's2',
      },
      // voce con data antecedente
      {
        'exercise': 'Pec Deck Fly',
        'series': [{'s': 1, 'w': 20.0, 'r': 10}],
        'date': '2026-09-05T20:00:00',
        'dayName': 'Push',
        'session_id': 's1',
      },
      // duplicato dentro incoming stesso
      {
        'exercise': 'Pec Deck Fly',
        'series': [{'s': 1, 'w': 20.0, 'r': 10}],
        'date': '2026-09-05T20:00:00',
        'dayName': 'Push',
        'session_id': 's1',
      },
    ];

    final added = mergeProgressi(history, incoming);
    expect(added, 1);
    expect(history.length, 3);
    expect(history[0]['session_id'], 's1');
    expect(history[1]['tag'], 'orig_first');
    expect(history[2]['tag'], 'orig_second');
    expect(mergeProgressi(history, incoming), 0);
  });

  test('parse file reale miei_progressi.gymlog', () {
    final f = File(r'C:\Users\Gianmarco\Downloads\miei_progressi.gymlog');
    if (!f.existsSync()) {
      markTestSkipped('File reale miei_progressi.gymlog non presente');
      return;
    }
    final logs = parseProgressiGym(f.readAsStringSync());
    expect(logs.length, greaterThan(100));
  });

  test('updateHistoryEntrySeries aggiorna la voce con stesso session_id ed exercise', () {
    final history = <dynamic>[
      {
        'exercise': 'Panca Piana',
        'series': [
          {'s': 1, 'w': 60.0, 'r': 10},
          {'s': 2, 'w': 60.0, 'r': 8},
        ],
        'date': '2026-11-10T18:00:00',
        'dayName': 'Push',
        'session_id': 'sid_1',
      },
      {
        'exercise': 'Panca Piana',
        'series': [
          {'s': 1, 'w': 62.5, 'r': 10},
          {'s': 2, 'w': 62.5, 'r': 9},
        ],
        'date': '2026-11-20T18:00:00',
        'dayName': 'Push',
        'session_id': 'sid_2',
      },
      {
        'exercise': 'Croci Cavi',
        'series': [
          {'s': 1, 'w': 15.0, 'r': 12},
        ],
        'date': '2026-11-20T18:15:00',
        'dayName': 'Push',
        'session_id': 'sid_2',
      },
    ];

    final updated = [
      {'s': 1, 'w': 65.0, 'r': 10},
      {'s': 2, 'w': 65.0, 'r': 8},
    ];
    final ok = updateHistoryEntrySeries(history, 'sid_2', 'Panca Piana', updated);
    expect(ok, isTrue);
    expect((history[1]['series'] as List)[0]['w'], 65.0);
    expect((history[1]['series'] as List)[1]['r'], 8);
    // Non tocca la sessione precedente né gli altri esercizi della stessa sessione
    expect((history[0]['series'] as List)[0]['w'], 60.0);
    expect((history[2]['series'] as List)[0]['w'], 15.0);

    // Non trova una voce inesistente
    expect(updateHistoryEntrySeries(history, 'sid_999', 'Panca Piana', updated), isFalse);
  });
  test('importaStreakDaGymlog: badge e numero dal file più avanti, date per giorno le più recenti', () async {
    SharedPreferences.setMockInitialValues({
      'streak_count': 0,
      'microcycle_done': '[]',
      'last_session_date_Push': '2026-10-01T10:00:00.000',
      'last_session_date_Legs': '2026-12-05T10:00:00.000',
    });
    const text = 'TIPO:PROGRESSI_GYM\n'
        '{"streak":4,"streakDone":["Push"],"streakCompletedAt":null,"streakLastCycle":["Push","Pull","Legs"],'
        '"lastSessionDates":{"Push":"2026-12-04T10:00:00.000","Legs":"2026-11-30T10:00:00.000"},"logs":[]}';
    await importaStreakDaGymlog(text);
    final p = await SharedPreferences.getInstance();
    expect(p.getInt('streak_count'), 4);
    expect(p.getString('microcycle_done'), '["Push"]');
    expect(p.getString('last_session_date_Push'), '2026-12-04T10:00:00.000');
    expect(p.getString('last_session_date_Legs'), '2026-12-05T10:00:00.000');
    // file più indietro: lo streak attuale resta
    await importaStreakDaGymlog(text.replaceFirst('"streak":4', '"streak":1'));
    expect(p.getInt('streak_count'), 4);
    // file vecchio senza streak: nessun effetto
    await importaStreakDaGymlog('TIPO:PROGRESSI_GYM\n[]');
    expect(p.getInt('streak_count'), 4);
  });
}
