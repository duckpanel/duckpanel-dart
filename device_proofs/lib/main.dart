import 'dart:async';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const endpoint = String.fromEnvironment('ENDPOINT');
const company = String.fromEnvironment('COMPANY', defaultValue: 'acme');
const firstRun = bool.fromEnvironment('FIRST_RUN', defaultValue: true);

late final DuckpanelClient client;
final clock = Stopwatch()..start();
final rects = <String, Rect>{};

/// This app only ever sends to a collector on the machine it is tested from.
bool isLoopback(String endpoint) => const {
  '127.0.0.1',
  'localhost',
  '::1',
}.contains(Uri.tryParse(endpoint)?.host);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!isLoopback(endpoint)) {
    // ignore: avoid_print
    print('DPREFUSED endpoint "$endpoint" is not loopback');
    return;
  }
  client = await DuckpanelFlutter.init(
    'device-proofs',
    const DuckpanelOptions(
      endpoint: endpoint,
      flushAt: 1,
      flushInterval: Duration(seconds: 1),
    ),
  );
  client.screen('checkout');
  // A later run sets neither, so they can only come from the saved state.
  if (firstRun) {
    client.register({'plan': 'pro'});
    client.group('team', 'blue');
  }
  client.group('company', company);
  client.track('app_open', properties: {'company': company});
  runApp(const ProofApp());
}

class ProofApp extends StatelessWidget {
  const ProofApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      child: MaterialApp(
        home: Scaffold(
          // Keep controls in place when the keyboard opens.
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Probe(
                  'pay',
                  ElevatedButton(
                    key: const ValueKey('pay'),
                    onPressed: () {},
                    child: const Text('secret'),
                  ),
                ),
                Probe(
                  'plain',
                  OutlinedButton(onPressed: () {}, child: const Text('secret')),
                ),
                const Probe('field', SizedBox(width: 240, child: TextField())),
                Probe(
                  'hidden',
                  DuckpanelNoFrustration(
                    child: ElevatedButton(
                      key: const ValueKey('hidden'),
                      onPressed: () {},
                      child: const Text('secret'),
                    ),
                  ),
                ),
                Probe(
                  'crash_sync',
                  TextButton(
                    onPressed: () => throw StateError('sync crash'),
                    child: const Text('Crash in handler'),
                  ),
                ),
                Probe(
                  'crash_async',
                  TextButton(
                    onPressed: () => unawaited(
                      Future(() => throw StateError('async crash')),
                    ),
                    child: const Text('Crash in future'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final _downs = <int, Offset>{};

void _down(PointerDownEvent event) => _downs[event.pointer] = event.position;

/// Logs each tap so the checker can apply the rage click rule to real timing.
void _up(PointerUpEvent event) {
  final at = _downs.remove(event.pointer) ?? event.position;
  final size = WidgetsBinding.instance.platformDispatcher.views.first;
  final logical = size.physicalSize / size.devicePixelRatio;
  client.track(
    'dp_tap',
    properties: {
      'control': rects.entries
          .where((e) => e.value.contains(at))
          .map((e) => e.key)
          .firstOrNull,
      't': clock.elapsedMicroseconds / 1000,
      'x': at.dx,
      'y': at.dy,
      'w': logical.width,
      'h': logical.height,
    },
  );
}

/// Names a control for the drivers: its rect in the log, an accessibility id.
class Probe extends StatefulWidget {
  const Probe(this.name, this.child, {super.key});

  final String name;
  final Widget child;

  @override
  State<Probe> createState() => _ProbeState();
}

class _ProbeState extends State<Probe> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = context.findRenderObject()! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      rects[widget.name] = rect;
      final ratio = View.of(context).devicePixelRatio;
      final c = rect.center * ratio;
      // ignore: avoid_print
      print('DPRECT ${widget.name} ${c.dx.round()} ${c.dy.round()}');
    });
  }

  @override
  Widget build(BuildContext context) =>
      Semantics(identifier: widget.name, child: widget.child);
}
