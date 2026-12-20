import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/main.dart';

void main() {
  test('collegamento coach dalla scheda', () {
    final env = {
      'clientName': 'A',
      'routine': [],
      'sync': {'repo': 'u/r', 'token': 't', 'id': '123'},
    };
    const link = {'repo': 'u/r', 'token': 't', 'id': '123'};
    expect(coachLinkDaScheda('TIPO:SCHEDA_GYM\n${jsonEncode(env)}'), link);
    expect(coachLinkDaScheda('Scheda dal coach\n${codiceScheda(jsonEncode(env))}'), link);
    expect(coachLinkDaScheda('TIPO:SCHEDA_GYM\n${jsonEncode({'routine': []})}'), isNull);
    expect(coachLinkDaScheda(jsonEncode({...env, 'sync': {'repo': 'x/..', 'token': 't', 'id': '1'}})), isNull);
    expect(coachLinkDaScheda(jsonEncode({...env, 'sync': {'repo': '../x', 'token': 't', 'id': '1'}})), isNull);
    expect(coachLinkDaScheda('non una scheda'), isNull);
  });
}
