import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:duckpanel/duckpanel.dart';
import 'package:test/test.dart';

final class _Files extends IOOverrides {}

class _Journal implements File {
  _Journal(this.file, this.onAppend);
  final File file;
  final void Function() onAppend;

  @override
  Uint8List readAsBytesSync() => file.readAsBytesSync();

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) =>
      throw const FileSystemException('cut failed');

  @override
  bool existsSync() => file.existsSync();

  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => file.writeAsBytesSync(bytes, mode: mode, flush: flush);

  @override
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) {
    file.writeAsStringSync(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
    if (mode == FileMode.append) onAppend();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late HttpServer server;
  final raw = <List<int>>[];
  final bodies = <Map>[];
  final warnings = <String>[];
  int active = 0, peak = 0;
  late Future<int> Function(int) respond;
  setUp(() async {
    dir = Directory.current.createTempSync('.delivery-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    raw.clear();
    bodies.clear();
    warnings.clear();
    active = peak = 0;
    respond = (_) async => 204;
    server.listen((req) async {
      active++;
      if (active > peak) peak = active;
      expect(req.method, 'POST');
      expect(req.uri.path, '/v1/batch');
      expect(req.uri.queryParameters, {'key': 'secret&?'});
      final bytes = await req.fold(<int>[], (a, b) => a..addAll(b));
      raw.add(bytes);
      final json = utf8.decode(gzip.decode(bytes));
      expect(json, isNot(contains('secret&?')));
      bodies.add(jsonDecode(json) as Map);
      req.response.statusCode = await respond(raw.length);
      active--;
      await req.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });
  DuckpanelClient start({
    Map<String, dynamic>? Function(Map<String, dynamic>)? beforeSend,
    String? environment,
    String? release,
    String? updateId,
    int at = 50,
    bool out = false,
    Object? ttl,
    DateTime Function()? clock,
    int cap = 10000,
    int interval = 10000,
    int timeout = 30000,
  }) {
    final c = DuckpanelClient(
      'secret&?',
      DuckpanelOptions(
        endpoint: 'http://${server.address.address}:${server.port}///',
        storageDirectory: dir,
        logger: warnings.add,
        beforeSend: beforeSend,
        environment: environment,
        release: release,
        updateId: updateId,
        flushAt: at,
        optOutByDefault: out,
        ttl: ttl,
        clock: clock,
        maxQueuedEvents: cap,
        flushInterval: Duration(milliseconds: interval),
        requestTimeout: Duration(milliseconds: timeout),
      ),
    );
    addTearDown(c.close);
    return c;
  }

  Future<void> received(int n) async {
    for (int i = 0; i < 250 && raw.length < n; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(raw.length, n);
  }

  test('platform defaults merge before caller properties', () async {
    final c = DuckpanelClient(
      'secret&?',
      DuckpanelOptions(
        endpoint: 'http://127.0.0.1:${server.port}',
        storageDirectory: dir,
        platformProperties: const {r'$platform': 'ios'},
        appVersion: '2',
      ),
    );
    addTearDown(c.close);
    c.track('one');
    c.track('two', properties: {r'$platform': 'custom'});
    await c.flush();
    final events = bodies.single['events'];
    expect(events[0]['props'][r'$platform'], 'ios');
    expect(events[0]['props'][r'$app_version'], '2');
    expect(events[1]['props'][r'$platform'], 'custom');
    expect(const DuckpanelOptions(endpoint: '').environment, 'production');
  });

  File manifest() => dir
      .listSync(recursive: true)
      .whereType<File>()
      .singleWhere((f) => f.path.endsWith('/state.json'));
  File journal() => File('${manifest().parent.path}/state.journal');
  Map snapshot() => jsonDecode(manifest().readAsStringSync()) as Map;
  Map event(int n) => {
    'event': 'e$n',
    'time': 1,
    'distinct_id': 'id',
    'props': {},
    'ttl_days': 7,
  };
  String line(int n) => '${jsonEncode({'seq': n, 'event': event(n)})}\n';

  test('snapshot burst only saves at batch boundaries', () async {
    final c = start(at: 500);
    final open = (IOOverrides.current ?? _Files()).createFile;
    var appends = 0;
    final saves = <int>[];
    await IOOverrides.runZoned(
      () async {
        for (var i = 0; i < 2000; i++) {
          c.track('burst');
        }
        expect(appends, 2000);
        expect(saves, [500, 1000, 1500, 2000]);
        await received(4);
        for (var i = 0; i < 100 && snapshot()['outbox'].isNotEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(snapshot()['outbox'], isEmpty);
        expect(saves.length, lessThanOrEqualTo(8));
      },
      createFile: (path) {
        final file = open(path);
        if (path.endsWith('/state.json.tmp')) saves.add(appends);
        return path.endsWith('/state.journal')
            ? _Journal(file, () => appends++)
            : file;
      },
    );
    expect(warnings, isEmpty);
  });

  test('snapshot deadline saves pending events without sending', () async {
    final c = start();
    c.track('one');
    c.track('two');
    expect(snapshot()['queue'], isEmpty);
    expect(journal().readAsLinesSync(), hasLength(2));
    final elapsed = Stopwatch()..start();
    while (journal().lengthSync() > 0 && elapsed.elapsedMilliseconds < 1000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(snapshot()['queue'], hasLength(2));
    expect(journal().lengthSync(), 0);
    expect(raw, isEmpty);
  });

  test('snapshot is immediate for state changes, flush and close', () async {
    final c = start();
    void check(void Function() action) {
      manifest().deleteSync();
      action();
      expect(manifest().existsSync(), isTrue);
    }

    c.track('pending');
    check(() => c.identify('id'));
    check(() => c.register({'a': 1}));
    check(c.reset);
    check(c.optOut);
    check(c.optIn);
    c.track('send');
    check(c.flush);
    expect(snapshot()['outbox'], hasLength(1));
    c.track('last');
    check(c.close);
    expect(snapshot()['outbox'], hasLength(2));
    await c.close();
  });

  test('snapshot excludes delivered batch before next attempt', () async {
    respond = (n) async {
      if (n == 2) {
        expect(snapshot()['outbox'], [
          {'id': bodies.last['batch_id'], 'attempts': 0},
        ]);
      }
      return 204;
    };
    final c = start(at: 1);
    c.track('first');
    c.track('second');
    await c.close();
    expect(raw, hasLength(2));
  });

  test('journal survives SIGKILL before snapshot exactly once', () async {
    final child = await Process.start(Platform.resolvedExecutable, [
      'run',
      'test/fixtures/kill.dart',
      dir.path,
      'http://${server.address.address}:${server.port}',
    ]);
    child.stderr.listen(stderr.add);
    try {
      expect(
        await child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 15)),
        'ready',
      );
    } finally {
      Process.killPid(child.pid, ProcessSignal.sigkill);
    }
    expect(await child.exitCode, -ProcessSignal.sigkill.signalNumber);
    expect(snapshot()['queue'], isEmpty);
    expect(journal().readAsLinesSync(), hasLength(1));
    await start().close();
    await start().close();
    expect(bodies.single['events'].single['event'], 'pending');
  });

  test(
    'torn tail survives failed snapshot without losing next event',
    () async {
      await start().close();
      journal().writeAsStringSync('${line(1)}${line(2)}{"seq":');
      final blocked = Directory('${manifest().path}.tmp')..createSync();
      start().track('next');
      blocked.deleteSync();
      final restarted = start();
      expect((snapshot()['queue'] as List).map((e) => e['event']), [
        'e1',
        'e2',
        'next',
      ]);
      await restarted.close();
    },
  );

  test('torn tail is gone before a working snapshot', () async {
    await start().close();
    final file = journal()..writeAsStringSync('${line(1)}{"seq":');
    final open = (IOOverrides.current ?? _Files()).createFile;
    String? before;
    final client = IOOverrides.runZoned(
      () => start(),
      createFile: (path) {
        if (path.endsWith('/state.json.tmp')) {
          before ??= file.readAsStringSync();
        }
        return open(path);
      },
    );
    expect(before, line(1));
    expect(file.lengthSync(), 0);
    await client.close();
  });

  test('torn tail cut failure warns once and stops appends', () async {
    await start().close();
    final file = journal()..writeAsStringSync('${line(1)}{"seq":');
    final open = (IOOverrides.current ?? _Files()).createFile;
    var appends = 0;
    final client = IOOverrides.runZoned(
      () => start()
        ..track('a')
        ..track('b'),
      createFile: (path) =>
          path == file.path ? _Journal(file, () => appends++) : open(path),
    );
    expect(warnings, ['duckpanel: cannot save state']);
    expect(appends, 0);
    await client.close();
    expect((bodies.single['events'] as List).map((e) => e['event']), [
      'e1',
      'a',
      'b',
    ]);
  });

  test('journal ignores torn UTF-8 tail', () async {
    await start().close();
    journal().writeAsBytesSync([
      ...utf8.encode('${line(1)}{"seq":2,"event":"'),
      0xc3,
    ]);
    await start().close();
    expect(warnings, isEmpty);
    expect(bodies.single['events'], [event(1)]);
  });

  test(
    'journal skips committed sequences after interrupted truncation',
    () async {
      await start().close();
      manifest().writeAsStringSync(
        jsonEncode(
          snapshot()
            ..['journal_seq'] = 2
            ..['queue'] = [event(2)],
        ),
      );
      journal().writeAsStringSync(line(1) + line(2) + line(3));
      final c = start();
      expect(snapshot()['journal_seq'], 3);
      expect(journal().lengthSync(), 0);
      await c.close();
      expect(bodies.single['events'], [event(2), event(3)]);
    },
  );

  test('journal warns once for malformed entries and continues', () async {
    await start().close();
    journal().writeAsStringSync(
      '${line(1)}{"seq":9,"event":{}}\ninvalid\n${line(2)}',
    );
    await start().close();
    expect(warnings, ['duckpanel: unreadable journal entry']);
    expect(bodies.single['events'], [event(1), event(2)]);
  });

  test('journal replay applies queue cap', () async {
    await start().close();
    journal().writeAsStringSync(List.generate(102, (i) => line(i + 1)).join());
    await start(at: 500, cap: 100).close();
    expect(bodies.single['sdk']['dropped'], 2);
    expect(bodies.single['events'], List.generate(100, (i) => event(i + 3)));
  });

  test('plan 1 manifest loads without journal metadata', () async {
    await start().close();
    manifest().writeAsStringSync(
      jsonEncode(
        snapshot()
          ..remove('journal_seq')
          ..['queue'] = [event(1)],
      ),
    );
    if (journal().existsSync()) journal().deleteSync();
    await start().close();
    expect(warnings, isEmpty);
    expect(bodies.single['events'], [event(1)]);
  });

  Future<void> restartWithSavedFiles(DuckpanelClient c) async {
    final files = {
      for (final f in dir.listSync(recursive: true).whereType<File>())
        f: f.readAsBytesSync(),
    };
    await c.close();
    files.forEach((file, bytes) => file.writeAsBytesSync(bytes));
  }

  test('queue is recoverable as soon as track returns', () async {
    final c = start()..track('pending');
    await restartWithSavedFiles(c);
    await start().close();
    expect(bodies, hasLength(2));
    expect(bodies.last['events'], bodies.first['events']);
  });

  test(
    'track returns during a stall and close waits for both attempts',
    () async {
      final gate = Completer<int>();
      respond = (_) => gate.future;
      final c = start(at: 1);
      c.track('first');
      await received(1);
      c.track('second');
      var done = false;
      final pending = c.close().then((_) {
        done = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      gate.complete(204);
      expect(done, isFalse);
      expect(raw, hasLength(1));
      await pending;
      expect(raw, hasLength(2));
      expect(peak, 1);
    },
  );

  test('racing flushes deliver every event exactly once', () async {
    final c = start();
    await Future.wait(
      List.generate(8, (i) async {
        for (int j = 0; j < 500; j++) {
          c.track('$i-$j');
          if (j % 51 == 0) await c.flush();
          await Future<void>.value();
        }
      }),
    );
    await c.close();
    final events = bodies
        .expand((b) => b['events'] as List)
        .map((e) => e['event']);
    expect(events.length, 4000);
    expect(events.toSet().length, 4000);
    expect(peak, 1);
  });
  test('clamps, interval and immutable queued properties', () async {
    final c = start(at: 501, interval: 0, cap: 99);
    expect(warnings, hasLength(3));
    final list = [1];
    final clock = Stopwatch()..start();
    c.track('timer', properties: {'v': list});
    list.clear();
    await received(1);
    expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(900));
    expect(bodies.single['events'][0]['props']['v'], [1]);
  });
  test('evict queued events and reset drops', () async {
    final c = start(at: 200, cap: 100);
    for (int i = 0; i < 102; i++) {
      c.track('$i');
    }
    await c.flush();
    c.track('next');
    await c.close();
    expect(bodies.first['events'][0]['event'], '2');
    expect(bodies.first['sdk']['dropped'], 2);
    expect(bodies.last['sdk']['dropped'], isNull);
  });
  test(
    'offline batches evicted whole and immediately replayed on restart',
    () async {
      respond = (_) async => 503;
      final c = start(cap: 100);
      for (int i = 0; i < 200; i++) {
        c.track('$i');
      }
      await c.close();
      final saved = raw.sublist(raw.length - 2);
      respond = (_) async => 200;
      start();
      await received(saved.length + raw.length);
      expect(raw.sublist(raw.length - 2), saved);
      expect(bodies.last['sdk']['dropped'], 50);
      expect(bodies.last['events'][0]['event'], '150');
    },
  );
  for (final status in [429, 503, 0]) {
    test('frozen retry after $status (zero stalls)', () async {
      respond = (n) async {
        if (n > 1) return 204;
        if (status == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          return 204;
        }
        return status;
      };
      final c = start(at: 1, timeout: 150);
      final clock = Stopwatch()..start();
      c.track('retry');
      await received(2);
      expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(790));
      expect(raw.last, raw.first);
      await c.close();
    });
  }
  test('terminal status and success removed before restart', () async {
    respond = (n) async => n == 1 ? 400 : 201;
    final c = start(at: 1)
      ..track('bad')
      ..track('good');
    await c.close();
    await start().close();
    expect(raw, hasLength(2));
  });
  test('corrupt state starts empty with one warning', () async {
    final c = start()..track('old');
    await c.close();
    manifest().writeAsStringSync('{"queue":');
    final next = start()..track('new');
    await next.close();
    expect(warnings, [startsWith('duckpanel: ')]);
    expect(bodies.last['events'].single['event'], 'new');
  });

  test('groups follow ordinary events across restarts until reset', () async {
    const company = {'company': 'acme'};
    final c = start()
      ..track('before')
      ..screen('Shop')
      ..group('company', 'acme', properties: {'plan': 'pro'})
      ..group('team', 't1')
      ..track('both')
      ..time('load')
      ..timeEnd('load')
      ..group('team', null, properties: {'ignored': true});
    await c.close();
    final next = start()
      ..track('after')
      ..captureError('failure', StackTrace.current)
      ..reset()
      ..track('reset');
    await next.flush();
    final events = bodies.expand((b) => b['events'] as List).toList();
    expect(events.map((e) => e['event']), [
      'before',
      r'$group_set',
      'both',
      r'$timing',
      'after',
      r'$error',
      'reset',
    ]);
    final props = events.map((e) => e['props'] as Map).toList();
    for (final i in [0, 3, 6]) {
      expect(props[i], isNot(contains(r'$groups')));
    }
    expect(props[1][r'$group_type'], 'company');
    expect(props[1][r'$group_id'], 'acme');
    expect(props[1][r'$set'], {'plan': 'pro'});
    expect(props[1][r'$screen_name'], 'Shop');
    expect(props[2][r'$groups'], {...company, 'team': 't1'});
    for (final i in [1, 4, 5]) {
      expect(props[i][r'$groups'], company);
    }
  });

  test(
    'group limits and reserved event warn without changing accounts',
    () async {
      final c = start();
      void reject(String type, String id, [Object props = const {}]) {
        final before = warnings.length;
        c.group(type, id, properties: props);
        expect(warnings.length, greaterThan(before));
      }

      reject('Company', 'acme');
      final groups = {'a': '😀' * 255, 'b': '2', 'c': '3', 'd': '4', 'e': '5'};
      groups.forEach(c.group);
      reject('a', '');
      reject('a', '😀' * 256);
      reject('sixth', '6');
      reject('a', 'new', []);
      reject('a', 'new', {'large': 'x' * 8192});
      warnings.clear();
      c.track(r'$group_set');
      expect(warnings, isNotEmpty);
      c.track('unchanged');
      await c.flush();
      final event = bodies.single['events'].single;
      expect(event['event'], 'unchanged');
      expect(event['props'][r'$groups'], groups);
    },
  );

  test('opt-out keeps groups and ignores changes', () async {
    final c = start()
      ..group('team', 't1')
      ..optOut()
      ..group('team', 't2', properties: {})
      ..optIn()
      ..track('back');
    await c.flush();
    expect(bodies.single['events'].single['props'][r'$groups'], {'team': 't1'});
  });

  test('missing or malformed groups preserve saved identity', () async {
    final c = start();
    final id = c.distinctId;
    await c.close();
    for (final value in [
      null,
      [],
      {'team': 't1', 'company': 42},
    ]) {
      final state = snapshot()..remove('groups');
      if (value != null) state['groups'] = value;
      manifest().writeAsStringSync(jsonEncode(state));
      final next = start()..track('after');
      expect(next.distinctId, id);
      await next.close();
      expect(
        bodies.last['events'].single['props'],
        isNot(contains(r'$groups')),
      );
    }
  });

  test('ordinary events capture the current screen when queued', () async {
    const key = r'$screen_name';
    final c = start()
      ..track('open')
      ..screen('Shop')
      ..track('browse')
      ..screen('Cart')
      ..identify('user')
      ..setUserProperties({'plan': 'basic'})
      ..setOnce({'source': 'shop'})
      ..increment('visits')
      ..time('load')
      ..timeEnd('load')
      ..track('override', properties: {key: 'Custom'})
      ..reset()
      ..track('guest');
    await c.flush();
    final events = bodies.single['events'] as List;
    final props = {for (final e in events) e['event']: e['props'] as Map};
    expect(props['open']!, isNot(contains(key)));
    expect(props[r'$timing']!, isNot(contains(key)));
    expect(props['browse']![key], 'Shop');
    expect(props['override']![key], 'Custom');
    for (final name in [
      r'$identify',
      r'$set',
      r'$set_once',
      r'$add',
      'guest',
    ]) {
      expect(props[name]![key], 'Cart', reason: name);
    }
  });

  for (final environment in ['staging', 'production']) {
    test(
      'release fields on ordinary and performance events in $environment',
      () async {
        final c = start(environment: environment, release: 'r', updateId: 'u')
          ..track('open')
          ..identify('user')
          ..time('load')
          ..timeEnd('load')
          ..recordFrame(16);
        await c.background();
        final events = bodies.single['events'] as List;
        expect(events.map((e) => e['event']), [
          'open',
          r'$identify',
          r'$timing',
          r'$frame_stats',
        ]);
        for (final event in events) {
          final props = event['props'] as Map;
          expect(props[r'$release'], 'r');
          expect(props[r'$update_id'], 'u');
          if (environment == 'production') {
            expect(props, isNot(contains(r'$environment')));
          } else {
            expect(props[r'$environment'], environment);
          }
        }
      },
    );
  }

  test(
    'beforeSend can scrub release but cannot change the session mark',
    () async {
      final c =
          start(
              release: 'r',
              beforeSend: (report) => report
                ..remove(r'$release')
                ..[r'$session_start'] = false,
            )
            ..captureError('first', StackTrace.current)
            ..track('next', properties: {r'$release': 'caller'});
      await c.flush();
      final events = bodies.single['events'] as List;
      expect(events.first['event'], r'$error');
      expect(events.first['props'][r'$session_start'], true);
      expect(events.first['props'][r'$environment'], 'production');
      expect(events.first['props'], isNot(contains(r'$release')));
      expect(events.last['props'], isNot(contains(r'$session_start')));
      expect(events.last['props'][r'$release'], 'caller');
      expect(warnings, contains('duckpanel: reserved properties ignored'));
    },
  );

  test('refused events leave the session mark for the next event', () async {
    final c = start(beforeSend: (_) => null)
      ..track('')
      ..captureError('ignored', StackTrace.current)
      ..track('first')
      ..track('second');
    await c.flush();
    final events = bodies.single['events'] as List;
    expect(events.map((e) => e['event']), ['first', 'second']);
    expect(events.first['props'][r'$session_start'], true);
    expect(events.last['props'], isNot(contains(r'$session_start')));
  });

  test('the session mark counts towards the property limit', () async {
    final props = {for (var i = 0; i < 250; i++) '$i': i};
    final c = start()
      ..track('too many', properties: props)
      ..track('first')
      ..track('fits', properties: props);
    await c.flush();
    final events = bodies.single['events'] as List;
    expect(events.map((e) => e['event']), ['first', 'fits']);
    expect(events.first['props'][r'$session_start'], true);
  });

  test('reserved properties warn once per call and keep other keys', () async {
    const reserved = {
      r'$session_start': false,
      r'$groups': 'x',
      r'$referrer_host': 'x',
      r'$utm_source': 'x',
      r'$utm_medium': 'x',
      r'$utm_campaign': 'x',
      r'$utm_term': 'x',
      r'$utm_content': 'x',
    };
    final c = start()
      ..register({...reserved, 'saved': 1})
      ..track('first')
      ..track('second', properties: {...reserved, 'local': 2});
    await c.flush();
    expect(warnings, hasLength(2));
    final events = bodies.single['events'];
    expect(events.first['props'][r'$session_start'], true);
    final props = events.last['props'] as Map;
    expect(props.keys, isNot(anyElement(isIn(reserved.keys))));
    expect(props['saved'], 1);
    expect(props['local'], 2);
  });

  test('merged limit includes automatic and session fields', () async {
    final c = start();
    c.track('large', properties: {for (var i = 0; i < 255; i++) '$i': i});
    await c.flush();
    expect(warnings, hasLength(1));
    expect(raw, isEmpty);
  });
  test('launch keeps anonymous id but rotates session', () async {
    await (start()..track('a')).close();
    await (start()..track('b')).close();
    final a = bodies.first['events'][0], b = bodies.last['events'][0];
    expect(b['distinct_id'], a['distinct_id']);
    expect(b['props'][r'$session_start'], true);
    expect(b['props'][r'$session_id'], isNot(a['props'][r'$session_id']));
  });
  test('track refuses SDK reports and performance events', () async {
    final c = start(clock: () => DateTime.utc(2026));
    const performance = [
      r'$timing',
      r'$app_start',
      r'$screen_load',
      r'$web_vitals',
      r'$hang',
      r'$frame_stats',
      r'$network_stats',
    ];
    c.track(r'$error');
    for (final name in performance) {
      c.track(name);
    }
    c
      ..track('valid')
      ..identify('abc')
      ..setUserProperties({'a': 1})
      ..setOnce({'b': 2})
      ..increment('x')
      ..captureError(Exception('failure'), StackTrace.current);
    expect(warnings, [
      "duckpanel: \$error is the SDK's own report name, ignored",
      for (final name in performance)
        "duckpanel: $name is the SDK's own event name, ignored",
    ]);
    await c.close();
    expect(bodies.single['events'].map((e) => e['event']), [
      'valid',
      r'$identify',
      r'$set',
      r'$set_once',
      r'$add',
      r'$error',
    ]);
  });

  test('identity, updates, reset and trail', () async {
    final c = start();
    final id = c.distinctId;
    c
      ..register({'p': 1, r'$platform': 'fake'})
      ..identify('')
      ..identify('abc')
      ..identify('abc')
      ..setUserProperties({'a': 1})
      ..setOnce({'b': 2})
      ..increment('x');
    expect(c.trailSnapshot().map((e) => e['message']), [
      r'$identify',
      r'$set',
      r'$set_once',
      r'$add',
    ]);
    expect(warnings, hasLength(1));
    c.reset();
    expect(c.trailSnapshot(), isEmpty);
    expect(c.distinctId, isNot(id));
    c.track('new');
    await c.flush();
    final e = bodies.single['events'];
    expect(e[0]['distinct_id'], 'abc');
    final p = e[0]['props'];
    expect(p[r'$anon_distinct_id'], id);
    expect(p[r'$platform'], Platform.operatingSystem);
    expect(p['p'], 1);
    expect(e[3]['props'][r'$add'], {'x': 1});
    expect(e[4]['props'], isNot(contains('p')));
    expect(e[4]['props'][r'$session_start'], true);
    expect(e[4]['props'][r'$session_id'], isNot(p[r'$session_id']));
  });
  test('consent persists and clears work and trails', () async {
    final c = start()
      ..track('a')
      ..optIn();
    expect(c.trailSnapshot(), isEmpty);
    c
      ..track('b')
      ..optOut()
      ..identify('ignored')
      ..track('')
      ..register({'bad': 1});
    expect(c.trailSnapshot(), isEmpty);
    await c.close();
    expect(raw, isEmpty);
    expect(warnings, isEmpty);
    final b = start();
    expect(b.hasOptedOut(), isTrue);
    expect(b.distinctId, c.distinctId);
    b.reset();
    expect(b.distinctId, isNot(c.distinctId));
    b.optIn();
    await b.close();
    expect(start(out: true).hasOptedOut(), isFalse);
  });
  test('opted out launch erases retry before startup', () async {
    respond = (_) async => 500;
    await (start()..track('a')).close();
    await start(out: true).close();
    await start().close();
    expect(raw, hasLength(1));
  });
  test('rapid out and in invalidates scheduled sends', () async {
    final c = start(at: 1)
      ..track('old')
      ..optOut()
      ..optIn()
      ..track('new');
    await c.flush();
    expect(bodies.single['events'][0]['event'], 'new');
  });
  test('session boundary and event date ttl', () async {
    var now = DateTime.utc(2026, 1, 31, 23, 30);
    final c = start(clock: () => now, ttl: {'months': 1});
    c.track('a', ttl: {'days': 2});
    now = now.add(Duration(minutes: 30));
    c.track(r'$internal', ttl: {'days': 1});
    now = now.add(Duration(minutes: 30, milliseconds: 1));
    c.track('b', ttl: {'days': 50});
    await c.flush();
    final e = bodies.single['events'] as List;
    expect(e.map((v) => v['ttl_days']), [2, 28, 28]);
    final s = e.map((v) => v['props'][r'$session_id']).toList();
    expect(s[0], s[1]);
    expect(s[2], isNot(s[1]));
    expect(e[2]['props'][r'$session_start'], true);
  });
  test('in-flight failure cannot retry across consent change', () async {
    final release = Completer<int>();
    respond = (n) async => n == 1 ? release.future : 204;
    final c = start(at: 1)
      ..track('old')
      ..track('pending');
    await received(1);
    c
      ..optOut()
      ..optIn()
      ..track('allowed');
    release.complete(503);
    await c.close();
    await start().close();
    expect(bodies.map((b) => b['events'][0]['event']), ['old', 'allowed']);
  });
  test('restart keeps user, original link and registered properties', () async {
    final c = start();
    final original = c.distinctId;
    c
      ..register({'plan': 'a'})
      ..identify('one');
    await c.close();
    final next = start();
    expect(next.distinctId, 'one');
    next
      ..identify('two')
      ..track('override', properties: {'plan': 'b', r'$session_id': 'custom'});
    await next.close();
    final e = bodies.last['events'];
    expect(e[0]['props'][r'$anon_distinct_id'], original);
    expect(e[0]['props']['plan'], 'a');
    expect(e[1]['props']['plan'], 'b');
    expect(e[1]['props'][r'$session_id'], 'custom');
  });
  test(
    'default months recompute and queued lifetime survives reload',
    () async {
      var time = DateTime.utc(2026, 2, 1);
      final c = start(clock: () => time, ttl: {'months': 1})..track('first');
      time = DateTime.utc(2026, 3, 1);
      c.identify('id');
      await restartWithSavedFiles(c);
      await start(ttl: {'days': 1}).close();
      expect((bodies.last['events'] as List).map((e) => e['ttl_days']), [
        28,
        31,
      ]);
    },
  );
  test('invalid input warns and does not poison future events', () async {
    final c = start()
      ..register(42)
      ..increment('', double.nan)
      ..setOnce(null)
      ..track('bad', properties: false)
      ..track('good');
    await c.close();
    expect(warnings, hasLength(4));
    expect(warnings, everyElement(startsWith('duckpanel: ')));
    expect(bodies.single['events'], hasLength(1));
  });
}
