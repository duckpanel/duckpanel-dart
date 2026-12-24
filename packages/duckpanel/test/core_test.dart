import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/src/sdk.dart';
import 'package:duckpanel/src/ttl.dart';
import 'package:duckpanel/src/validation.dart';
import 'package:duckpanel/src/wire.dart';
import 'package:test/test.dart';

void main() {
  final tag = File('../../CONTRACT_VERSION').readAsStringSync().trim();
  final contract =
      Platform.environment['DUCKPANEL_CONTRACT'] ??
      '../../.cache/sdk-contract-$tag';
  final fixtures = '$contract/fixtures';
  final requests = Directory(
    '$fixtures/requests',
  ).listSync().whereType<File>().where((f) => f.path.endsWith('.json'));
  test('request fixtures present', () => expect(requests, isNotEmpty));
  for (final file in requests) {
    test(file.uri.pathSegments.last, () {
      final body = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(batchPath('test'), body['_url']);
      body.removeWhere((key, _) => key.startsWith('_'));
      final events = [
        for (final e in body['events'])
          wireEvent(
            event: e['event'],
            time: e['time'],
            distinctId: e['distinct_id'],
            props: e['props'],
            ttlDays: e['ttl_days'],
          ),
      ];
      body['sdk']['name'] = 'dart';
      body['sdk']['version'] = sdkVersion;
      final actual = jsonDecode(
        batchBody(
          batchId: body['batch_id'],
          events: events,
          dropped: body['sdk']['dropped'] ?? 0,
        ),
      );
      expect(actual, body);
      for (final e in actual['events']) {
        expect(e['time'], isA<int>());
        if (e.containsKey('ttl_days')) expect(e['ttl_days'], isA<int>());
      }
    });
  }
  test(
    'key encoded only in query',
    () =>
        expect(Uri.parse(batchPath('a&b+#')).queryParameters, {'key': 'a&b+#'}),
  );
  test('track validates merged JSON and warns once per rejection', () {
    void check(
      bool accepted, {
      Object? name = 'open',
      Map<String, Object?>? props,
      Object? value,
    }) {
      final warnings = <String>[];
      expect(
        validateEvent(name, props ?? {'v': value}, warnings.add),
        accepted,
      );
      expect(warnings, accepted ? isEmpty : [startsWith('duckpanel: ')]);
    }

    check(true, name: '😀' * 255);
    check(true, name: r'$timing');
    check(true, name: r'$error');
    for (final name in ['', 42, '😀' * 256]) {
      check(false, name: name);
    }
    final merged = {for (var i = 0; i < 255; i++) '$i': i};
    check(true, props: merged);
    check(false, props: {...merged, r'$session_id': 's'});
    check(true, value: 'é' * 4095);
    check(false, value: "${'é' * 4095}x");
    check(
      true,
      value: [
        {
          'a': [0],
        },
      ],
    );
    check(
      false,
      value: [
        {
          'a': [
            [0],
          ],
        },
      ],
    );
    for (final v in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
      Object(),
    ]) {
      check(false, value: v);
    }
  });
  final cases =
      jsonDecode(File('$fixtures/ttl-cases.json').readAsStringSync()) as List;
  test('eight fixed conversions', () => expect(cases, hasLength(8)));
  for (final c in cases) {
    test('UTC months at ${c['time_ms']} for ${c['ttl']}', () {
      final time = c['time_ms'] as int;
      final parts = Map<String, int>.from(c['ttl']);
      final warnings = <String>[];
      expect(ttlDays(parts, time), c['days']);
      expect(eventTtlDays(parts, time), c['event_days'] ?? c['days']);
      final valid = c['init_valid'] ?? true;
      expect(validTtl(parts, time, warnings.add), valid ? parts : null);
      expect(warnings, hasLength(valid ? 0 : 1));
    });
  }
  test('TTL conversions agree in UTC and Pacific/Auckland', () async {
    final expected = [for (final c in cases) c['days'], 28];
    for (final zone in ['UTC', 'Pacific/Auckland']) {
      final result = await Process.run(
        'dart',
        ['test/ttl_probe.dart', '$fixtures/ttl-cases.json'],
        environment: {'TZ': zone},
      );
      expect(result.exitCode, 0, reason: '$zone: ${result.stderr}');
      expect(jsonDecode(result.stdout), expected, reason: zone);
    }
  });
  test('local March already started while UTC is still February', () {
    final time = DateTime.parse(
      '2026-03-01T01:00:00+13:00',
    ).millisecondsSinceEpoch;
    expect(ttlDays({'months': 1}, time), 28);
  });
  test('invalid lifetime warns once, absence is silent', () {
    final warnings = <String>[];
    expect(validTtl(null, 0, warnings.add), isNull);
    for (final n in [1.0, 3650]) {
      expect(validTtl({'days': n}, 0, warnings.add), {'days': n.toInt()});
    }
    expect(warnings, isEmpty);
    for (final v in [
      1,
      '1d',
      [],
      {},
      {'days': 1, 'extra': 0},
      {'months': 1e30},
      for (final n in [
        null,
        true,
        '1',
        0,
        -1,
        0.5,
        double.nan,
        double.infinity,
        3651,
      ])
        {'days': n},
    ]) {
      expect(validTtl(v, 0, warnings.add), isNull);
      expect(warnings, [
        'duckpanel: ttl must be { months, weeks, days } in whole numbers, adding up to 1 to 3650 days; ignored',
      ]);
      warnings.clear();
    }
  });
}
