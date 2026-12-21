import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'saved_state.dart';

StackTrace firstSite() => StackTrace.current;
StackTrace secondSite() => StackTrace.current;

void reportWithoutStack() {
  FlutterError.reportError(FlutterErrorDetails(exception: 'oops'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dispatcher = PlatformDispatcher.instance;
  late Directory dir;
  setUp(() {
    dir = Directory.current.createTempSync('.errors-');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  Future<DuckpanelClient> init({bool capture = true}) => DuckpanelFlutter.init(
    'key',
    DuckpanelOptions(
      endpoint: 'http://127.0.0.1:0',
      storageDirectory: dir,
      captureErrors: capture,
      appVersion: '1',
    ),
  );

  void checkReport(String site) {
    final file = stateFile(dir);
    final event = pendingEvents(file).single;
    expect(event['event'], r'$error');
    final props = event['props'];
    expect(props[r'$handled'], false);
    expect(props[r'$fatal'], false);
    expect(props[r'$frames'][0]['function'], site);
  }

  testWidgets('Flutter reports once after two inits and chains', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final original = FlutterError.onError;
      final platform = dispatcher.onError;
      final seen = <FlutterErrorDetails>[];
      FlutterError.onError = seen.add;
      final previous = FlutterError.onError;
      DuckpanelClient? client;
      try {
        client = await init();
        await init();
        final details = FlutterErrorDetails(
          exception: 'oops',
          stack: firstSite(),
        );
        FlutterError.reportError(details);
        expect(seen, [details]);
        checkReport('firstSite');
        client.optOut();
        await client.close();
        expect(FlutterError.onError, same(previous));
        expect(dispatcher.onError, same(platform));
      } finally {
        client?.optOut();
        await client?.close();
        FlutterError.onError = original;
        dispatcher.onError = platform;
      }
    });
  });

  test('without a stack Flutter reports the calling site', () async {
    final original = FlutterError.onError;
    addTearDown(() => FlutterError.onError = original);
    FlutterError.onError = (_) {};
    final client = await init();
    addTearDown(client.close);
    addTearDown(client.optOut);
    reportWithoutStack();
    checkReport('reportWithoutStack');
  });

  for (final result in [true, false, null]) {
    test('platform chains and preserves result $result', () async {
      final original = dispatcher.onError;
      final framework = FlutterError.onError;
      addTearDown(() {
        dispatcher.onError = original;
        FlutterError.onError = framework;
      });
      final seen = <Object>[];
      dispatcher.onError = result == null
          ? null
          : (error, stack) {
              seen.add(error);
              return result;
            };
      final client = await init();
      addTearDown(client.close);
      addTearDown(client.optOut);
      await init();
      expect(dispatcher.onError?.call('oops', secondSite()), result ?? false);
      expect(seen, result == null ? [] : ['oops']);
      checkReport('secondSite');
    });
  }

  test('captureErrors false leaves handlers untouched', () async {
    final framework = FlutterError.onError;
    final platform = dispatcher.onError;
    final client = await init(capture: false);
    addTearDown(client.close);
    expect(FlutterError.onError, same(framework));
    expect(dispatcher.onError, same(platform));
  });
}
