// Giro reale sul repo del coach: GYM_SYNC_TOKEN=<token> flutter test test/coach_sync_e2e_test.dart
// Scrive clienti/e2etest.gz (poi lo legge il test e2e di GymCoach, che lo cancella).
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/coach_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final token = Platform.environment['GYM_SYNC_TOKEN'];
  test('push su clienti/e2etest.gz', () async {
    SharedPreferences.setMockInitialValues({
      'athlete_name': 'Prova E2E',
      'client_history': '[{"exercise":"Panca","series":[{"w":80,"r":8}],"date":"2026-12-20T10:00:00.000","dayName":"A"}]',
      kCoachSyncKey: jsonEncode({'repo': 'rdagmr98/gymcoach-sync', 'token': token, 'id': 'e2etest'}),
    });
    await coachSyncPush();
    await coachSyncPush(); // secondo invio: aggiorna con lo sha salvato
    final p = await SharedPreferences.getInstance();
    expect(p.getBool('coach_sync_dirty'), false);
    expect(p.getString('coach_sync_sha'), isNotNull);
  }, skip: token == null ? 'serve GYM_SYNC_TOKEN' : null);
}
