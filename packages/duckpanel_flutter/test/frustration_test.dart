import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'saved_state.dart';

void main() {
  void burst(
    String name, {
    String key = 'checkout_button',
    String? target,
    bool enabled = true,
    bool marked = false,
    bool field = false,
    bool multi = false,
    bool drag = false,
    bool cancel = false,
  }) {
    testWidgets(name, (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1600, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      Widget child = field
          ? const TextField()
          : ElevatedButton(
              key: ValueKey(key),
              onPressed: () {},
              child: const Text('secret'),
            );
      if (target != null) {
        // Tap at (200, 450) in an 800 by 600 logical view.
        child = Transform.translate(
          offset: const Offset(-200, 150),
          child: child,
        );
      }
      if (marked) child = DuckpanelNoFrustration(child: child);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Center(child: child)),
        ),
      );
      final point = tester.getCenter(
        find.byType(field ? TextField : ElevatedButton),
      );
      final router = tester.binding.pointerRouter;
      final before = router.debugGlobalRouteCount;
      double now = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("dev.fluttercommunity.plus/device_info"),
        (_) async => throw MissingPluginException(),
      );
      final client = await DuckpanelFlutter.init(
        'key',
        DuckpanelOptions(
          endpoint: 'http://127.0.0.1:0',
          storageDirectory: dir,
          captureErrors: false,
          frustration: enabled,
          monotonicClock: () => now,
          appVersion: '1',
          release: '1',
        ),
      );
      expect(router.debugGlobalRouteCount, before + (enabled ? 1 : 0));
      if (target != null) client.screen('Pay');
      for (var i = 0; i < 5; i++) {
        if (i > 0) {
          now += 200;
          await tester.pump(const Duration(milliseconds: 200));
        }
        final finger = await tester.startGesture(
          point,
          pointer: cancel ? i + 100 : null,
        );
        if (multi) await tester.tapAt(point + const Offset(10, 0));
        if (drag) {
          await finger.moveBy(const Offset(30, 0));
          await finger.moveTo(point);
        }
        if (cancel) {
          await finger.cancel();
          router.route(PointerUpEvent(pointer: i + 100, position: point));
        } else {
          await finger.up();
        }
      }
      now += 1000;
      await tester.pump(const Duration(seconds: 1));
      final events = pendingEvents(stateFile(dir))
          .where((e) => e['event'] == r'$frustration');
      await client.close();
      if (target == null) {
        expect(events, isEmpty);
      } else {
        final event = events.single;
        expect(event['props'][r'$kind'], 'rage_click');
        expect(event['props'][r'$count'], 5);
        expect(event['props'][r'$target'], target);
        expect(event['props'][r'$x'], 250);
        expect(event['props'][r'$y'], 750);
        expect(event['props'][r'$screen_name'], 'Pay');
        expect(event.toString(), isNot(contains('secret')));
        if (!target.contains('#')) {
          expect(event.toString(), isNot(contains(key)));
        }
      }
      expect(router.debugGlobalRouteCount, before);
      await tester.tapAt(point);
      expect(tester.takeException(), isNull);
    });
  }

  burst('five taps and close', target: 'ElevatedButton#checkout_button');
  for (final key in ['ann@example.com', 'item-42', 'a' * 41]) {
    burst('omit $key', key: key, target: 'ElevatedButton');
  }
  burst('editable', field: true);
  burst('excluded subtree', marked: true);
  burst('two fingers', multi: true);
  burst('drag back to origin', drag: true);
  burst('cancel followed by stray up', cancel: true);
  burst('disabled', enabled: false);
}
