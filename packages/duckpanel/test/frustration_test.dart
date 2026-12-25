import 'dart:async';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel/src/client.dart' show runDueForTesting;
import 'package:duckpanel/src/storage.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late DuckpanelClient client;
  final logs = <String>[];
  double now = 0;

  void start({bool enabled = true, double rate = 1}) {
    now = 0;
    logs.clear();
    dir = Directory.systemTemp.createTempSync();
    client = DuckpanelClient(
      'key',
      DuckpanelOptions(
        storageDirectory: dir,
        logger: logs.add,
        monotonicClock: () => now,
        frustration: enabled,
        performanceSampleRate: rate,
        release: '1',
      ),
    );
    addTearDown(() async {
      client.optOut();
      await client.close();
      dir.deleteSync(recursive: true);
    });
  }

  List<Json> events() => [
    for (final event in Storage(dir, 'key', logs.add).read().queue)
      if (event['event'] == r'$frustration') event['props'] as Json,
  ];

  void clicks({
    int count = 3,
    int gap = 200,
    String target = 'button-0',
    double x = 400,
    double y = 300,
  }) {
    for (var i = 0; i < count; i++) {
      if (i > 0) now += gap;
      client.recordClick(x: x, y: y, width: 2000, height: 1000, target: target);
    }
  }

  void advance([int ms = 1000]) {
    now += ms;
    runDueForTesting(client);
  }

  test(
    'five clicks emit once after a quiet second with performance properties',
    () {
      start();
      client.register({'plan': 'pro'});
      client.group('company', 'abc');
      client.screen('Pay');
      clicks(count: 5);
      advance(999);
      expect(events(), isEmpty);
      advance(1);
      advance();
      final p = events().single;
      expect(p[r'$kind'], 'rage_click');
      expect(p[r'$count'], 5);
      expect(p[r'$x'], 200);
      expect(p[r'$y'], 300);
      expect(p[r'$target'], 'button-0');
      expect(p[r'$screen_name'], 'Pay');
      expect(p[r'$session_id'], isNotEmpty);
      expect(p[r'$session_start'], true);
      expect(p[r'$release'], '1');
      expect(p, isNot(contains('plan')));
      expect(p, isNot(contains(r'$groups')));
    },
  );

  test('short and slow bursts do not qualify', () {
    start();
    clicks(count: 2);
    advance();
    clicks(gap: 1200);
    advance();
    expect(events(), isEmpty);
  });

  test('clicks exactly 30 px from the first qualify on either axis', () {
    start();
    clicks(count: 1);
    advance(200);
    clicks(count: 1, x: 430);
    advance(200);
    clicks(count: 1, y: 330);
    advance();
    final event = events().single;
    expect(event[r'$kind'], 'rage_click');
    expect(event[r'$count'], 3);
  });

  test('a third click 31 px from the first starts a new burst', () {
    start();
    clicks(count: 1);
    advance(200);
    clicks(count: 1, x: 430);
    advance(200);
    clicks(count: 1, x: 431);
    advance();
    expect(events(), isEmpty);
  });

  test('close cancels the pending burst timer without emitting', () async {
    start();
    final timers = <Timer>[];
    runZoned(
      () => clicks(),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          timers.add(timer);
          return timer;
        },
      ),
    );
    expect(timers.single.isActive, isTrue);
    await client.close();
    expect(timers.single.isActive, isFalse);
    advance();
    expect(events(), isEmpty);
  });

  test('a distant click ends the burst and starts another', () {
    start();
    clicks(x: 401);
    clicks(x: -5, y: 1100, target: 'next');
    expect(events().single[r'$x'], 201);
    advance();
    expect(events().last[r'$x'], 0);
    expect(events().last[r'$y'], 1000);
  });

  test('ten per session, renewed on reset', () {
    start();
    for (var i = 0; i < 11; i++) {
      clicks(target: 'button-$i');
      advance();
    }
    expect(events(), hasLength(10));
    client.reset();
    clicks();
    advance();
    expect(events(), hasLength(11));
  });

  test('same target allowed again exactly five seconds after emission', () {
    start();
    clicks();
    advance();
    clicks();
    advance();
    expect(events(), hasLength(1));
    advance(2200);
    clicks();
    advance();
    expect(events(), hasLength(2));
  });

  test('disabled', () {
    start(enabled: false);
    clicks();
    advance();
    expect(events(), isEmpty);
  });

  test('opt out discards pending and subsequent clicks', () {
    start();
    clicks();
    client.optOut();
    clicks();
    client.optIn();
    advance();
    expect(events(), isEmpty);
  });

  test('unsampled installs still report capped counts and Unicode targets', () {
    start(rate: 0);
    clicks(count: 51, target: '😀' * 121);
    advance();
    final p = events().single;
    expect(p[r'$count'], 50);
    expect(p[r'$target'], '😀' * 120);
    expect(p, isNot(contains(r'$screen_name')));
  });

  test('track refuses the reserved name', () {
    start();
    client.track(r'$frustration');
    expect(events(), isEmpty);
    expect(logs, isNotEmpty);
  });
}
