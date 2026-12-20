import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/exercise_catalog.dart';
import 'package:gym_app/gif_exercise_catalog.dart';
import 'package:gym_app/main.dart' show exerciseAnimationAssetPath;

// Dopo la deduplica: ogni slug dei cataloghi e delle vecchie schede deve avere il suo file.
void main() {
  test('ogni animazione del catalogo esiste', () {
    final slugs = {
      ...[...kExerciseCatalog, ...kGifCatalog].map((e) => e.gifSlug),
      'panca_piana', 'affondi', 'step_up', 'trazioni', 'dip', 'plank_laterale',
    };
    final missing = slugs.where((s) => !File(exerciseAnimationAssetPath(s)).existsSync()).toList();
    expect(missing, isEmpty);
  });
}
