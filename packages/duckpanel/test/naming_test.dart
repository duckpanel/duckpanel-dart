import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel/src/naming.dart' show idLike;
import 'package:test/test.dart';

void main() {
  const uuid = '3f2a9c1e-8b7d-4c6a-9e5f-1a2b3c4d5e6f';
  test('route names strip queries, fragments and ids', () {
    const cases = {
      '/orders/8841': '/orders/*',
      '/orders/8841?tab=items': '/orders/*',
      '/docs/v1/intro#top': '/docs/v1/intro',
      '/settings/profile': '/settings/profile',
      '/u/$uuid/edit': '/u/*/edit',
      '/blog/2024/12/my-post': '/blog/*/*/my-post',
      '/level_1': '/level_1',
      '/': '/',
      '?tab=2': '/',
    };
    cases.forEach((path, name) => expect(routeName(path), name, reason: path));
  });
  test('id segments use ASCII digits', () {
    for (final value in [
      '8841',
      uuid,
      '9fceb02d0ae598e95dc970b74767f19372d61af8',
      'abcDEF123456ghiJKL',
      'abcdef123456',
    ]) {
      expect(idLike(value), isTrue, reason: value);
    }
    for (final value in [
      'deadbeefcafe',
      'report-2024',
      'level_1',
      'v1',
      '٣٣',
      '１２',
    ]) {
      expect(idLike(value), isFalse, reason: value);
    }
  });
}
