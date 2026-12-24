import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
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
    double rate = 1,
    PerformanceOptions performance = const PerformanceOptions(),
  }) {
    client = DuckpanelClient(
      'key',
      DuckpanelOptions(
        endpoint: 'http://127.0.0.1:0',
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
}
