import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:test/test.dart';

void main() {
  test('SDK identity', () {
    expect(sdkName, 'dart');
    expect(sdkVersion, '0.1.0');
  });

  for (final package in ['duckpanel', 'duckpanel_flutter']) {
    test('$package manifest matches the runtime version', () {
      final lines = File('../$package/pubspec.yaml').readAsLinesSync();
      expect(lines.where((line) => line.startsWith('version:')), [
        'version: $sdkVersion',
      ]);
    });
  }

  test('adapter hello reports the runtime version', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'conformance/adapter.dart',
    ]);
    expect(result.exitCode, 0, reason: result.stderr as String);
    expect(jsonDecode(result.stdout as String)['hello']['version'], sdkVersion);
  });
}
