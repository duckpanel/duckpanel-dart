import 'package:duckpanel/duckpanel.dart';
import 'package:test/test.dart';

void main() {
  test('looking up the client before init warns and ignores the call', () {
    final warnings = <String>[];
    Duckpanel.current(logger: warnings.add)?.track('early');
    expect(warnings.single, startsWith('duckpanel: '));
  });
}
