import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel/src/client.dart'
    show runDueForTesting, sessionForTesting, summaryTimerActiveForTesting;
import 'package:duckpanel/src/storage.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late DuckpanelClient client;
  late double mono;
  late DateTime wall;
  final logs = <String>[];
  List<Json> queue() => Storage(dir, 'key', logs.add).read().queue;

  void start({
    String endpoint = 'http://127.0.0.1:0',
    double rate = 1,
    PerformanceOptions performance = const PerformanceOptions(),
  }) {
    client = DuckpanelClient(
      'key',
      DuckpanelOptions(
        endpoint: endpoint,
        flushAt: 100,
        storageDirectory: dir,
        performance: performance,
        performanceSampleRate: rate,
        logger: logs.add,
        clock: () => wall,
        monotonicClock: () => mono,
        ttl: const {'days': 7},
        platformProperties: const {
          r'$device_model': 'M',
          r'$screen': '1x1',
          r'$locale': 'xx',
        },
        appVersion: '1',
      ),
    );
  }

  setUp(() {
    mono = 0;
    wall = DateTime.utc(2026);
    logs.clear();
    dir = Directory.systemTemp.createTempSync();
    start();
  });

  tearDown(() async {
    client.optOut();
    await client.close();
    dir.deleteSync(recursive: true);
  });

  File stateFile() => File('${dir.listSync().single.path}/state.json');
  Json state() => jsonDecode(stateFile().readAsStringSync()) as Json;
  Iterable<PerformanceKind> enabled() =>
      PerformanceKind.values.where(client.measures);
  const unsampled = [PerformanceKind.appStart, PerformanceKind.hangs];

  test('switches and sampling apply independently', () async {
    expect(enabled(), PerformanceKind.values);
    await client.close();
    start(performance: const PerformanceOptions(frames: false));
    expect(
      enabled(),
      PerformanceKind.values.where((k) => k != PerformanceKind.frames),
    );
    await client.close();
    start(rate: 0);
    expect(enabled(), unsampled);
    await client.close();
    start(
      rate: 0,
      performance: const PerformanceOptions(appStart: false, hangs: false),
    );
    expect(enabled(), isEmpty);
    expect(logs, isEmpty);
  });

  test('invalid rates warn and use the corrected rate', () async {
    for (final rate in [1.5, -1.0, double.nan, double.infinity]) {
      await client.close();
      logs.clear();
      start(rate: rate);
      expect(logs.single, contains('performanceSampleRate'));
      expect(enabled(), rate == -1 ? unsampled : PerformanceKind.values);
    }
  });

  test('sample survives restart, reset and opt out', () async {
    final sample = state()['sample'];
    expect(sample, inClosedOpenRange(0, 1));
    await client.close();
    expect(enabled(), isEmpty);
    start();
    expect(state()['sample'], sample);
    client.reset();
    expect(state()['sample'], sample);
    client.optOut();
    expect(enabled(), isEmpty);
    expect(state()['sample'], sample);
    await client.close();
    start();
    expect(enabled(), isEmpty);
    expect(state()['sample'], sample);
    client.optIn();
    expect(enabled(), PerformanceKind.values);
  });

  test('stored draw must be strictly below the rate', () async {
    await client.close();
    stateFile().writeAsStringSync(jsonEncode(state()..['sample'] = 0.5));
    start(rate: 0.5);
    expect(enabled(), unsampled);
    await client.close();
    start(rate: 0.51);
    expect(enabled(), PerformanceKind.values);
  });

  test('missing or invalid sample is replaced without losing state', () async {
    final id = client.distinctId;
    for (final bad in [null, '0.4', -0.1, 1, 2]) {
      await client.close();
      final data = state()..remove('sample');
      if (bad != null) data['sample'] = bad;
      stateFile().writeAsStringSync(jsonEncode(data));
      start();
      expect(client.distinctId, id);
      expect(state()['sample'], inClosedOpenRange(0, 1));
      expect(logs, isEmpty);
    }
  });

  test(
    'timing uses monotonic duration, filtered properties and init lifetime',
    () {
      client.register({'plan': 'pro', r'$platform': 'super'});
      client.time('checkout');
      wall = wall.add(const Duration(days: 10));
      mono += 1234;
      client.timeEnd('checkout', properties: {'cart': 3});
      final event = queue().single;
      expect(event['event'], r'$timing');
      expect(event['time'], wall.millisecondsSinceEpoch);
      expect(event['ttl_days'], 7);
      expect(event['props'], {
        r'$name': 'checkout',
        r'$duration_ms': 1234,
        'cart': 3,
        r'$platform': Platform.operatingSystem,
        r'$os': Platform.operatingSystem,
        r'$os_version': Platform.operatingSystemVersion,
        r'$app_version': '1',
        r'$device_model': 'M',
        r'$session_id': isNotEmpty,
        r'$session_start': true,
      });
      expect(client.trailSnapshot(), isEmpty);
      expect(logs, isEmpty);
    },
  );

  test('missing timers warn and duplicate starts restart', () {
    client.timeEnd('missing');
    expect(logs.single, contains('not running'));
    client.time('a');
    mono += 100;
    client.time('a');
    expect(logs, hasLength(2));
    mono += 50;
    client.timeEnd('a');
    expect(queue().single['props'][r'$duration_ms'], 50);
  });

  test('only 100 timers can run and ending one frees a slot', () {
    for (var i = 0; i < 100; i++) {
      client.time('t$i');
    }
    expect(logs, isEmpty);
    client.time('t100');
    expect(logs, hasLength(1));
    client.timeEnd('t100');
    expect(logs, hasLength(2));
    client.timeEnd('t0');
    client.time('new');
    client.timeEnd('new');
    expect(queue().map((e) => e['props'][r'$name']), ['t0', 'new']);
    expect(logs, hasLength(2));
  });

  test('rounds half up and drops durations over one day', () {
    for (final delta in [86400001.0, 86400000.0, 0.5, 2.5, 1.4]) {
      client.time('a');
      mono += delta;
      client.timeEnd('a');
    }
    expect(logs, hasLength(1));
    expect(queue().map((e) => e['props'][r'$duration_ms']), [
      86400000,
      1,
      3,
      1,
    ]);
  });

  test('invalid names and reserved or oversized properties warn and drop', () {
    for (final name in ['', 42, '🦆' * 256]) {
      client.time(name);
      client.timeEnd(name);
    }
    expect(logs, hasLength(6));
    for (final props in [
      {r'$x': 1},
      {'x': 'x' * 8192},
      42,
    ]) {
      client.time('a');
      client.timeEnd('a', properties: props);
    }
    expect(logs, hasLength(9));
    expect(queue(), isEmpty);
  });

  test('opt out clears timers and silences calls while reset keeps timers', () {
    client.time('a');
    client.optOut();
    client.time('b');
    client.timeEnd('missing');
    client.optIn();
    expect(logs, isEmpty);
    client.timeEnd('a');
    client.timeEnd('b');
    expect(logs, [contains('not running'), contains('not running')]);
    client.time('kept');
    client.reset();
    client.timeEnd('kept');
    expect(queue().single['props'][r'$name'], 'kept');
  });

  test('refused endpoint leaves timing calls harmless', () {
    final closed = DuckpanelClient(
      'key',
      DuckpanelOptions(endpoint: '!', logger: logs.add),
    );
    closed.time('a');
    closed.timeEnd('a');
    expect(logs.single, contains('invalid endpoint'));
  });
  void finish() {
    mono += 60000;
    runDueForTesting(client);
  }

  test('one shared minute from first value, filtered summary properties', () {
    client.register({'plan': 'pro'});
    mono = 123;
    client.recordFrame(16.5);
    client.screen('cart');
    client.recordFrame(4.5);
    client.recordCall('/a', 'get', 5);
    client.recordCall('/a', 'GET', 11, status: 404);
    client.recordCall('/a', 'get', 11, status: 503);
    mono += 59999;
    runDueForTesting(client);
    expect(queue(), isEmpty);
    expect(summaryTimerActiveForTesting(client), isTrue);
    mono++;
    runDueForTesting(client);
    expect(summaryTimerActiveForTesting(client), isFalse);
    final events = queue();
    expect(events.map((e) => e['event']), [
      r'$frame_stats',
      r'$frame_stats',
      r'$network_stats',
    ]);
    final common = {
      r'$platform': Platform.operatingSystem,
      r'$os': Platform.operatingSystem,
      r'$os_version': Platform.operatingSystemVersion,
      r'$app_version': '1',
      r'$device_model': 'M',
    };
    expect(events.first['props'], {
      ...common,
      r'$scene': 'unknown',
      r'$buckets': List.filled(16, 0)..[3] = 1,
    });
    expect(events[1]['props'], {
      ...common,
      r'$scene': 'cart',
      r'$buckets': List.filled(16, 0)..[1] = 1,
    });
    expect(events.last['props'], {
      ...common,
      r'$endpoint': '/a',
      r'$method': 'GET',
      r'$failed': 2,
      r'$buckets': List.filled(16, 0)
        ..[0] = 1
        ..[1] = 2,
    });
  });

  test('first scenes and pairs keep their names after overflow', () {
    for (var i = 0; i < 51; i++) {
      if (i < 11) {
        client.screen('s$i');
        client.recordFrame(1);
      }
      client.recordCall('/$i', 'post', 1);
    }
    client.screen('s0');
    client.recordFrame(1);
    client.recordCall('/0', 'POST', 1);
    finish();
    final props = queue().map((e) => e['props']).toList();
    expect(props.take(11).map((p) => p[r'$scene']), [
      for (var i = 0; i < 10; i++) 's$i',
      'other',
    ]);
    expect(props.skip(11).map((p) => p[r'$endpoint']), [
      for (var i = 0; i < 50; i++) '/$i',
      'other',
    ]);
    expect(props.last[r'$method'], 'OTHER');
    expect(props.first[r'$buckets'][0], 2);
    expect(props[11][r'$buckets'][0], 2);
  });

  test(
    'invalid values warn without opening a window, reset keeps valid values',
    () {
      for (final ms in [-1.0, double.nan, double.infinity]) {
        client.recordFrame(ms);
        client.recordCall('/', 'get', ms);
      }
      expect(logs, hasLength(6));
      expect(summaryTimerActiveForTesting(client), isFalse);
      client.recordFrame(1);
      client.reset();
      finish();
      expect(queue().single['props'][r'$buckets'][0], 1);
    },
  );

  test(
    'opt out discards the window and disabled kinds never open one',
    () async {
      void record() {
        client.recordFrame(1);
        client.recordCall('/', 'get', 1);
      }

      record();
      client.optOut();
      record();
      expect(summaryTimerActiveForTesting(client), isFalse);
      client.optIn();
      finish();
      expect(queue(), isEmpty);
      await client.close();
      start(
        performance: const PerformanceOptions(frames: false, network: false),
      );
      record();
      expect(summaryTimerActiveForTesting(client), isFalse);
      await client.close();
      start(rate: 0);
      record();
      finish();
      expect(queue(), isEmpty);
    },
  );

  test('summary leaves session activity untouched', () {
    final initial = sessionForTesting(client);
    expect(initial.$2, isNull);
    client.recordFrame(1);
    finish();
    expect(sessionForTesting(client), initial);
    client.track('first');
    final active = sessionForTesting(client);
    expect(active.$2, wall.millisecondsSinceEpoch);
    for (final minutes in [29, 2]) {
      wall = wall.add(Duration(minutes: minutes));
      client.recordFrame(1);
      finish();
      expect(sessionForTesting(client), active);
    }
    client.track('next');
    expect(queue().last['props'][r'$session_id'], isNot(active.$1));
  });

  test('background and close send early summaries and cancel timers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final batches = <dynamic>[];
    server.listen((request) async {
      batches.add(
        jsonDecode(
          await utf8.decoder.bind(gzip.decoder.bind(request)).join(),
        )['events'],
      );
      request.response.statusCode = 204;
      await request.response.close();
    });
    await client.close();
    start(endpoint: 'http://127.0.0.1:${server.port}');
    client.recordFrame(1);
    await client.background();
    expect(summaryTimerActiveForTesting(client), isFalse);
    expect(batches.single.single['event'], r'$frame_stats');
    expect(batches.single.single['props'], isNot(contains(r'$session_start')));
    client.recordCall('/', 'get', 5);
    await client.close();
    expect(summaryTimerActiveForTesting(client), isFalse);
    expect(batches, hasLength(2));
    expect(batches.last.single['event'], r'$network_stats');
  });
}
