import 'package:deviceproofs/main.dart' show isLoopback;
import 'package:flutter_test/flutter_test.dart';

import '../tool/proofs.dart';

Map<String, dynamic> tap(
  String control,
  double t,
  int time, {
  double x = 100,
}) => {
  'event': 'dp_tap',
  'time': time,
  'props': {
    'control': control,
    't': t,
    'x': x,
    'y': 200.0,
    'w': 400.0,
    'h': 800.0,
  },
};

Map<String, dynamic> rage(int time, String target, int count) => {
  'event': r'$frustration',
  'time': time,
  'props': {
    r'$kind': 'rage_click',
    r'$target': target,
    r'$count': count,
    r'$x': 250,
    r'$y': 250,
  },
};

List<Map<String, dynamic>> fast(String control, int n, {int start = 0}) => [
  for (var i = 0; i < n; i++)
    tap(control, start + i * 200.0, 1000000 + start + i * 200),
];

bool failed(List<String> lines) => lines.any((l) => l.startsWith('FAIL'));

void main() {
  group('rage', () {
    test('one rage click for a fast burst passes', () {
      final events = [
        ...fast('pay', 5),
        rage(1002000, 'ElevatedButton#pay', 5),
      ];
      final out = checkRage(events, 'pay', (t) => t == 'ElevatedButton#pay');
      expect(failed(out), isFalse, reason: out.join('\n'));
    });

    test('the count follows the gaps the device measured', () {
      // The fourth tap came 1,100 ms late, so the burst is three taps.
      final taps = [
        tap('pay', 0, 1000000),
        tap('pay', 200, 1000200),
        tap('pay', 400, 1000400),
        tap('pay', 1500, 1001500),
      ];
      expect(burstSizes(taps), [3, 1]);
      final ok = checkRage(
        [...taps, rage(1001500, 'ElevatedButton#pay', 3)],
        'pay',
        (t) => true,
      );
      expect(failed(ok), isFalse, reason: ok.join('\n'));
      final bad = checkRage(
        [...taps, rage(1001500, 'ElevatedButton#pay', 4)],
        'pay',
        (t) => true,
      );
      expect(failed(bad), isTrue);
    });

    test('a gap at the 1,000 ms limit accepts either count', () {
      // The app's clock saw 999.97 ms; the SDK's clock may see just over.
      final taps = [
        tap('pay', 0, 1000000),
        tap('pay', 600, 1000600),
        tap('pay', 1200, 1001200),
        tap('pay', 2199.97, 1002200),
      ];
      for (final count in [3, 4]) {
        final out = checkRage(
          [...taps, rage(1002204, 'ElevatedButton#pay', count)],
          'pay',
          (t) => true,
        );
        expect(failed(out), isFalse, reason: out.join('\n'));
      }
      final five = checkRage(
        [...taps, rage(1002204, 'ElevatedButton#pay', 5)],
        'pay',
        (t) => true,
      );
      expect(failed(five), isTrue);
    });

    test('a tap beyond 30 px starts a new burst', () {
      final taps = [
        tap('pay', 0, 1, x: 100),
        tap('pay', 200, 2, x: 120),
        tap('pay', 400, 3, x: 131),
      ];
      expect(burstSizes(taps), [2, 1]);
    });

    test('a missing, doubled or wrong rage click fails', () {
      final taps = fast('pay', 5);
      expect(failed(checkRage(taps, 'pay', (t) => true)), isTrue);
      final two = rage(1002000, 'ElevatedButton#pay', 5);
      expect(
        failed(checkRage([...taps, two, two], 'pay', (t) => true)),
        isTrue,
      );
      expect(
        failed(
          checkRage(
            [...taps, rage(1002000, 'OutlinedButton', 5)],
            'pay',
            (t) => t == 'ElevatedButton#pay',
          ),
        ),
        isTrue,
      );
    });

    test('a rage click after slow single taps fails', () {
      final slow = [
        for (var i = 0; i < 3; i++)
          tap('pay', 5000 + i * 1200.0, 1005000 + i * 1200),
      ];
      final events = [
        ...fast('pay', 5),
        rage(1002000, 'ElevatedButton#pay', 5),
        ...slow,
        rage(1008000, 'ElevatedButton#pay', 3),
      ];
      expect(failed(checkRage(events, 'pay', (t) => true)), isTrue);
    });

    test('the position must match the first tap in thousandths', () {
      final event = rage(1002000, 'ElevatedButton#pay', 5);
      (event['props'] as Map)[r'$x'] = 300;
      expect(
        failed(checkRage([...fast('pay', 5), event], 'pay', (t) => true)),
        isTrue,
      );
    });

    test('slow taps and skipped controls must send nothing', () {
      final slow = [
        for (var i = 0; i < 3; i++) tap('pay', i * 1200.0, 1000000 + i * 1200),
      ];
      expect(failed(checkNone(slow, 'pay')), isFalse);
      final field = fast('field', 5);
      expect(failed(checkNone(field, 'field')), isFalse);
      expect(
        failed(checkNone([...field, rage(1002000, 'TextField', 5)], 'field')),
        isTrue,
      );
    });

    test('too few taps reaching the app fails instead of passing', () {
      expect(failed(checkNone(fast('field', 2), 'field', taps: 5)), isTrue);
    });
  });

  test('text from a label anywhere in the events fails', () {
    expect(
      failed(
        checkNoText([
          {'a': 'ok'},
        ], 'secret'),
      ),
      isFalse,
    );
    expect(
      failed(
        checkNoText([
          {
            'props': {r'$target': 'Text secret'},
          },
        ], 'secret'),
      ),
      isTrue,
    );
  });

  group('crash', () {
    Map<String, dynamic> open(
      String company,
      String release,
      String session,
      int time,
      Map<String, String> groups,
    ) => {
      'event': 'app_open',
      'time': time,
      'props': {
        'company': company,
        'plan': 'pro',
        r'$release': release,
        r'$session_id': session,
        r'$groups': groups,
        r'$app_version': '1.0.0',
      },
    };

    Map<String, dynamic> error(
      String message, {
      String release = '1.0.0 (1)',
    }) => {
      'event': r'$error',
      'time': 1500,
      'props': {
        r'$error_message': 'Bad state: $message',
        r'$groups': {'team': 'blue', 'company': 'acme'},
        r'$release': release,
        r'$app_version': '1.0.0',
        r'$environment': 'production',
        r'$session_id': 's1',
        r'$screen_name': 'checkout',
        r'$handled': false,
        r'$mechanism': 'exception',
        r'$trail': [
          {'kind': 'event', 'message': 'app_open'},
        ],
        r'$frames': [
          {
            'function': 'f',
            'file': 'package:deviceproofs/main.dart',
            'line': 70,
          },
        ],
        'plan': 'pro',
      },
    };

    List<Map<String, dynamic>> run({String release = '1.0.0 (1)'}) => [
      open('acme', '1.0.0 (1)', 's1', 1000, {
        'team': 'blue',
        'company': 'acme',
      }),
      error('sync crash', release: release),
      error('async crash', release: release),
      open('globex', '1.0.0 (2)', 's2', 9000, {
        'team': 'blue',
        'company': 'globex',
      }),
    ];

    test('reports from the killed run carry that run', () {
      final out = checkCrash(
        run(),
        release1: '1.0.0 (1)',
        release2: '1.0.0 (2)',
      );
      expect(failed(out), isFalse, reason: out.join('\n'));
    });

    test('a report with the new run release fails', () {
      final out = checkCrash(
        run(release: '1.0.0 (2)'),
        release1: '1.0.0 (1)',
        release2: '1.0.0 (2)',
      );
      expect(failed(out), isTrue);
    });

    test('a missing hook report fails', () {
      final events = run()..removeAt(2);
      expect(
        failed(
          checkCrash(events, release1: '1.0.0 (1)', release2: '1.0.0 (2)'),
        ),
        isTrue,
      );
    });

    test('release frames have a line and no column', () {
      expect(failed(checkAotFrames(run())), isFalse);
      final withColumn = run();
      ((withColumn[1]['props'] as Map)[r'$frames'] as List).add({
        'function': 'g',
        'file': 'x.dart',
        'line': 1,
        'column': 4,
      });
      expect(failed(checkAotFrames(withColumn)), isTrue);
    });
  });

  group('registered', () {
    Map<String, dynamic> sent(String? release) => {
      'event': 'app_open',
      'time': 1,
      'props': {r'$release': ?release},
    };

    test('the registered name on every event passes', () {
      final out = checkRegistered(
        [sent('1.4.0 (212)'), sent('1.4.0 (212)')],
        ['1.4.0 (212)'],
      );
      expect(out, [
        r'PASS registered "1.4.0 (212)" is the $release of all 2 events',
      ]);
    });

    test('another name, or an event without one, fails', () {
      expect(
        failed(checkRegistered([sent('1.4.0 (1)')], ['1.4.0 (212)'])),
        isTrue,
      );
      expect(
        failed(
          checkRegistered([sent('1.4.0 (212)'), sent(null)], ['1.4.0 (212)']),
        ),
        isTrue,
      );
    });

    test('no events, no registration or two names fail', () {
      expect(failed(checkRegistered([], ['1.4.0 (212)'])), isTrue);
      expect(failed(checkRegistered([sent('1.4.0 (212)')], [])), isTrue);
      expect(failed(checkRegistered([sent('a')], ['a', 'b'])), isTrue);
    });
  });

  test('only a loopback endpoint is accepted', () {
    for (final ok in [
      'http://127.0.0.1:8792',
      'http://localhost:8792/base',
      'http://[::1]:8792',
    ]) {
      expect(isLoopback(ok), isTrue, reason: ok);
    }
    for (final bad in [
      '',
      'https://ingest.duckpanel.io',
      'http://10.0.2.2:8792',
      'http://127.0.0.1.example.com',
      'not a url',
    ]) {
      expect(isLoopback(bad), isFalse, reason: bad);
    }
  });
}
