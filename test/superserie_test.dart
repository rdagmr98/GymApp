import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/main.dart';

void main() {
  test('superserie: niente gruppi orfani o spezzati dopo elimina/riordina', () {
    final ex = [
      for (final g in [3, 0, 3, 5, 5, 1, 2, 2, 2])
        ExerciseConfig(name: 'E', targetSets: 3, repsList: [10, 10, 10], recoveryTime: 90, supersetGroup: g),
    ];
    sistemaSuperserie(ex);
    expect([for (final e in ex) e.supersetGroup], [0, 0, 0, 1, 1, 0, 2, 2, 2]);
  });
}
