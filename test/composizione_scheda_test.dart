import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> ex(String n, int s) =>
    ExerciseConfig(name: n, targetSets: s, repsList: List.filled(s, 10), recoveryTime: 90).toJson();

List<String> giorni(SharedPreferences p) =>
    [for (final d in jsonDecode(p.getString('client_routine')!) as List) d['dayName'] as String];

void main() {
  testWidgets('costruttore scheda: riepilogo, rimuovi e annulla, duplica (344 dp)', (tester) async {
    SharedPreferences.setMockInitialValues({
      'client_routine': jsonEncode([
        {'dayName': 'Petto', 'exercises': [ex('Panca piana', 4), ex('Croci ai cavi', 3)]},
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(344, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const ScheduleBuilderScreen()));
    await tester.pumpAndSettle();

    // 4×(40+90)+120 + 3×(40+90)+120 = 1150 s → ~19 min
    expect(find.textContaining('· 7 '), findsOneWidget);
    expect(find.textContaining('~19 min'), findsOneWidget);

    await tester.tap(find.text('Petto'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.tap(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    expect((jsonDecode(prefs.getString('client_routine')!) as List).first['exercises'].length, 2);

    await tester.tap(find.byIcon(Icons.copy_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.copy_rounded).first);
    await tester.pumpAndSettle();
    expect(giorni(prefs), ['Petto', 'Petto (3)', 'Petto (2)']);
  });
}
