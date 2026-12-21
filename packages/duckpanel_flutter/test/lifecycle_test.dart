import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'saved_state.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;

  int removed = 0;
  @override
  bool removeObserver(WidgetsBindingObserver observer) {
    final result = super.removeObserver(observer);
    if (result && observer is AppLifecycleListener) removed++;
    return result;
  }
}

void main() {
  final binding = _Binding();
  final change = binding.handleAppLifecycleStateChanged;
  late DuckpanelClient client;
  late File state;
  late DateTime now;
  late Completer<void> sent;
  Map saved() => jsonDecode(state.readAsStringSync()) as Map;
  String session() =>
      pendingEvents(state).last['props'][r'$session_id'] as String;

  setUp(() async {
    change(AppLifecycleState.resumed);
    final dir = Directory.current.createTempSync('.lifecycle-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    sent = Completer();
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = 204;
      await request.response.close();
      sent.complete();
    });
    now = DateTime.utc(2026);
    client = await DuckpanelFlutter.init(
      'key',
      DuckpanelOptions(
        endpoint: 'http://127.0.0.1:${server.port}',
        storageDirectory: dir,
        clock: () => now,
        flushInterval: const Duration(minutes: 10),
      ),
    );
    addTearDown(client.close);
    state = stateFile(dir);
  });

  test(
    'background snapshots pending events and clears the journal immediately',
    () async {
      change(AppLifecycleState.inactive);
      client.track('pending');
      final journal = journalFile(state);
      expect(journal.lengthSync(), greaterThan(0));
      final before = saved()['journal_seq'] as int;
      change(AppLifecycleState.hidden);
      expect(saved()['journal_seq'], greaterThan(before));
      expect(saved()['outbox'], hasLength(1));
      expect(journal.lengthSync(), 0);
      await sent.future.timeout(const Duration(seconds: 3));
    },
  );

  for (final target in [
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  ]) {
    test('$target saves the batch synchronously and sends it', () async {
      change(AppLifecycleState.inactive);
      if (target != AppLifecycleState.hidden) change(AppLifecycleState.hidden);
      if (target == AppLifecycleState.detached) {
        change(AppLifecycleState.paused);
      }
      client.track('pending');
      change(target);
      expect(saved()['outbox'], hasLength(1));
      expect(saved()['queue'], isEmpty);
      await sent.future.timeout(const Duration(seconds: 3));
    });
  }

  test('resume keeps the session at 30 minutes and renews it after 30', () {
    client.track('first');
    final first = session();
    change(AppLifecycleState.inactive);
    now = now.add(const Duration(minutes: 30));
    change(AppLifecycleState.resumed);
    now = now.add(const Duration(minutes: 1));
    client.track('second');
    expect(session(), first);
    change(AppLifecycleState.inactive);
    now = now.add(const Duration(minutes: 31));
    change(AppLifecycleState.resumed);
    client.track('third');
    expect(session(), isNot(first));
  });

  test('close removes the listener and stops lifecycle work', () async {
    final before = binding.removed;
    await client.close();
    state.deleteSync();
    change(AppLifecycleState.inactive);
    change(AppLifecycleState.hidden);
    expect(state.existsSync(), isFalse);
    expect(sent.isCompleted, isFalse);
    expect(binding.removed, before + 1);
  });
}
