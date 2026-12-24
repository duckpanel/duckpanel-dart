import 'package:duckpanel/src/errors.dart';
import 'dart:convert';
import 'dart:io';
import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel/src/storage.dart';
import 'package:test/test.dart';

void main() {
  test("1001st active key is sent and least recently seen evicted", () {
    final limiter = ErrorLimiter();
    for (var i = 0; i < 1000; i++) {
      limiter.admit("$i", 0);
    }
    limiter.admit("0", 1);
    expect(limiter.admit("new", 2), 0);
    expect(limiter.keys.length, 1000);
    expect(limiter.keys, contains("0"));
    expect(limiter.keys, isNot(contains("1")));
  });
  late Directory dir;
  late DuckpanelClient client;
  var time = 0;
  final logs = <String>[];
  List<Json> queue() => Storage(dir, 'key', logs.add).read().queue;
  void start({Json? Function(Json)? hook}) {
    dir = Directory.systemTemp.createTempSync();
    client = DuckpanelClient(
      'key',
      DuckpanelOptions(
        endpoint: 'http://127.0.0.1:0',
        storageDirectory: dir,
        logger: logs.add,
        clock: () => DateTime.fromMillisecondsSinceEpoch(time),
        beforeSend: hook,
        release: '1',
        environment: 'development',
        debugId: 'd',
        updateId: 'u',
      ),
    );
    addTearDown(() async {
      client.optOut();
      await client.close();
      dir.deleteSync(recursive: true);
    });
  }

  test('reports and beforeSend see the current screen', () {
    final seen = <Object?>[];
    start(
      hook: (report) {
        seen.add(report[r'$screen_name']);
        return report;
      },
    );
    client.captureError('first', StackTrace.empty);
    expect(queue().single['props'], isNot(contains(r'$screen_name')));
    client.track('open');
    client.screen('Order 8841');
    client.captureError('second', StackTrace.empty);
    final props = queue().last['props'];
    expect(props[r'$screen_name'], 'Order 8841');
    expect(props[r'$trail'].last, {
      't': time,
      'kind': 'screen',
      'message': 'Order 8841',
    });
    expect(props[r'$trail'][1]['kind'], 'event');
    client.screen(routeName('/orders/8841?tab=2'));
    client.captureError('third', StackTrace.empty);
    final routed = queue().last['props'];
    expect(routed[r'$screen_name'], '/orders/*');
    expect(routed[r'$trail'].last['message'], '/orders/*');
    expect(seen, [null, 'Order 8841', '/orders/*']);
  });

  test('screen names are limited to 200 code points', () {
    start();
    logs.clear();
    client.screen('x' * 300);
    expect(logs.single, startsWith('duckpanel: '));
    expect(client.trailSnapshot().single['message'], 'x' * 200);
    client.screen('🦆' * 200);
    expect(logs, hasLength(1));
    client.screen('');
    client.screen(42);
    expect(logs, hasLength(3));
    expect(logs, everyElement(startsWith('duckpanel: ')));
    expect(client.trailSnapshot(), hasLength(2));
    client.captureError('error', StackTrace.empty);
    expect(queue().single['props'][r'$screen_name'], '🦆' * 200);
  });

  test(
    'screen survives reset and consent changes without opted-out crumbs',
    () {
      start();
      client.screen('A');
      client.reset();
      client.captureError('one', StackTrace.empty);
      expect(queue().last['props'][r'$screen_name'], 'A');
      client.optOut();
      client.optIn();
      client.captureError('two', StackTrace.empty);
      expect(queue().last['props'][r'$screen_name'], 'A');
      client.optOut();
      logs.clear();
      client.screen('B');
      client.screen('');
      expect(logs.single, startsWith('duckpanel: '));
      expect(client.trailSnapshot(), isEmpty);
      client.optIn();
      client.captureError('three', StackTrace.empty);
      expect(queue().last['props'][r'$screen_name'], 'B');
    },
  );

  test(
    'handled and unhandled exceptions include the mechanism before sending',
    () {
      final seen = <Object?>[];
      start(
        hook: (report) {
          seen.add(report[r'$mechanism']);
          return report;
        },
      );
      client.captureError('one', StackTrace.empty);
      client.captureError('two', StackTrace.empty, handled: false);
      expect(seen, ['exception', 'exception']);
      expect(queue().map((e) => e['props'][r'$mechanism']), [
        'exception',
        'exception',
      ]);
    },
  );

  test('runtime frames use one-based lines and zero-based UTF-16 columns', () {
    start();
    client.captureError('🦆', StackTrace.current);
    final lines = File('test/errors_test.dart').readAsLinesSync();
    final index = lines.indexWhere(
      (line) => line.contains('StackTrace.current'),
    );
    final frame = queue().single['props'][r'$frames'].first;
    expect(frame['line'], index + 1);
    expect(frame['column'], lines[index].indexOf('current'));
  });

  for (final position in ['5', '5:0']) {
    test('omits unknown column for $position', () {
      final stack = StackTrace.fromString(
        '#0      main (file:///a.dart:$position)',
      );
      final frame = parseFrames(stack).single;
      expect(frame['line'], 5);
      expect(frame, isNot(contains('column')));
    });
  }

  test('keeps frames without source positions', () {
    final stack = StackTrace.fromString('#0      f (dart:async/zone.dart)');
    expect(parseFrames(stack).single, {
      'function': 'f',
      'file': 'dart:async/zone.dart',
      'in_app': false,
    });
  });

  test('platform capture marks the report unhandled before beforeSend', () {
    bool? handled;
    start(
      hook: (report) {
        handled = report[r'$handled'] as bool;
        return report;
      },
    );
    client.captureError('oops', StackTrace.empty, handled: false);
    expect(handled, false);
    expect(queue().single['props'][r'$handled'], false);
  });

  test('persists handled report and event trail synchronously', () {
    start();
    client.track('step', properties: {'index': 2});
    client.identify('id');
    client.captureError(
      'failure',
      StackTrace.fromString('#0   run (package:app/main.dart:7:4)'),
      context: {'code': 7},
    );
    final event = queue().last;
    expect(event['event'], r'$error');
    final p = event['props'];
    expect(p[r'$handled'], true);
    expect(p[r'$fatal'], false);
    expect(p[r'$platform'], isNotEmpty);
    expect(p[r'$environment'], 'development');
    expect(p[r'$release'], '1');
    expect(p[r'$debug_id'], 'd');
    expect(p[r'$update_id'], 'u');
    expect(p[r'$context'], {'code': 7});
    expect(p[r'$frames'].first, {
      'function': 'run',
      'file': 'package:app/main.dart',
      'line': 7,
      'column': 3,
      'in_app': true,
    });
    expect(p[r'$trail'].first['data'], {'index': 2});
    expect(p[r'$trail'].last['message'], r'$identify');
    client.optIn();
    expect(client.trailSnapshot(), isEmpty);
    client.track('new');
    client.optOut();
    expect(client.trailSnapshot(), isEmpty);
  });
  test('edited message and top app frame control sliding window', () {
    var drop = true;
    start(hook: (p) => drop ? null : (p..[r'$error_message'] = 'same'));
    void send(int line) => client.captureError(
      '$time',
      StackTrace.fromString(
        '#0 f (dart:core:$time:1)\n#1 g (app.dart:$line:1)',
      ),
    );
    send(1);
    drop = false;
    send(1);
    time = 1000;
    for (var i = 0; i < 6; i++) {
      send(1);
    }
    send(2);
    expect(queue(), hasLength(6));
    time = 60000;
    send(1);
    send(1);
    expect(queue(), hasLength(7));
    expect(queue().last['props'][r'$repeats'], 2);
  });
  test('UTF-8 cuts, large context and merged budget', () {
    start();
    client.register({for (var i = 0; i < 9; i++) 'k$i': 'x' * 8000});
    client.captureError(
      '界' * 3000,
      StackTrace.fromString('#0 ${'界' * 400} (app.dart:3:1)\n' * 110),
      context: {'large': 'x' * 40000},
    );
    final p = queue().single['props'];
    expect(utf8.encode(jsonEncode(p)).length, lessThanOrEqualTo(65536));
    expect(p.containsKey('k0'), false);
    expect(p[r'$context']['large'], hasLength(40000));
    expect(p[r'$error_message'], '界' * 2730);
    expect(p[r'$frames'].first['function'], '界' * 341);
  });
  test('throwing hook warns', () {
    logs.clear();
    start(hook: (_) => throw StateError('bad'));
    client.captureError('bad', StackTrace.empty);
    expect(logs.single, startsWith('duckpanel: '));
    expect(queue(), isEmpty);
  });
}
