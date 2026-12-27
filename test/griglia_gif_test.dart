import 'package:flutter_test/flutter_test.dart';
import 'package:gym_app/main.dart';

void main() {
  test('le GIF del giorno riempiono la card', () {
    expect(grigliaGif(7, 286, 50, 6), (1, 7)); // telefono: una fila sola
    expect(grigliaGif(7, 316, 162, 6), (2, 7)); // Fold aperto: due file
    final (righe, vis) = grigliaGif(11, 286, 50, 6); // non ci stanno: «+N»
    expect(righe, 1);
    expect(vis, lessThan(11));
    expect(grigliaGif(1, 10, 10, 6), (1, 1));
    expect(grigliaGif(0, 286, 50, 6).$1, 1);
  });
}
