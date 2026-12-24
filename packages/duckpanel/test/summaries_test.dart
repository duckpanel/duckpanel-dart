import 'package:duckpanel/src/summaries.dart';
import 'package:test/test.dart';

void main() {
  List<int> counts(List<int> ladder, List<int> values) {
    final result = List.filled(16, 0);
    for (final value in values) {
      result[bucket(ladder, value)]++;
    }
    return result;
  }

  test('inclusive frame and call bounds with overflow', () {
    expect(frameBounds, [
      4,
      8,
      12,
      17,
      25,
      33,
      50,
      75,
      100,
      150,
      250,
      400,
      700,
      1000,
      2000,
    ]);
    expect(callBounds, [
      10,
      25,
      50,
      100,
      150,
      250,
      400,
      600,
      1000,
      1500,
      2500,
      4000,
      6000,
      10000,
      30000,
    ]);
    expect(counts(frameBounds, [3, 4, 5, 16, 17, 18, 700, 701, 2001]), [
      2,
      1,
      0,
      2,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      1,
      1,
      0,
      1,
    ]);
    expect(counts(callBounds, [10, 11, 30001]), [
      1,
      1,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      1,
    ]);
    expect(bucket(callBounds, 5), 0);
  });
}
