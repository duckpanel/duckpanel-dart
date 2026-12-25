import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';

import 'package:duckpanel/src/client.dart' show runDueForTesting;
import 'package:duckpanel/src/endpoint.dart';
import 'package:duckpanel/src/ttl.dart';

Future<void> main() async {
  stdout.writeln(
    jsonEncode({
      'hello': {
        'sdk': sdkName,
        'version': sdkVersion,
        'contract': '1.3',
        'capabilities': [
          'gzip',
          'storage',
          'sync_storage',
          'exceptions',
          'instances',
          'await_flush',
          'session_start',
          'release_on_events',
          'screen_on_events',
          'groups',
        ],
        'skips': {
          'C-PLAT-1': 'Device metadata requires the platform shell.',
          'C-PLAT-5': 'The core has no application package metadata.',
          'C-PLAT-8': 'The headless core has no lifecycle notifications.',
          'C-PLAT-9': 'Native Dart has no browser page lifecycle.',
          'C-PLAT-11': 'The core supports manual capture only.',
          'C-PLAT-12': 'The core has no console hook.',
          'C-PLAT-13': 'No browser or engine editor signals are available.',
        },
      },
    }),
  );

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final command = jsonDecode(line) as Map<String, dynamic>;
    try {
      final value = await execute(command);
      send({'id': command['id'], 'ok': true, 'value': value});
    } catch (error) {
      send({'id': command['id'], 'ok': false, 'error': error.toString()});
    }
    if (command['cmd'] == 'close') return;
  }
}

void send(Map<String, Object?> message) => stdout.writeln(jsonEncode(message));
void warn(String message) => send({'warning': message});

var now = 0.0;

DuckpanelOptions options(Map<String, dynamic> args) {
  final env = Platform.environment;
  const defaults = DuckpanelOptions();
  final performance = args['performance'] as Map<String, dynamic>? ?? {};
  final rate = args['performance_sample_rate'];
  return DuckpanelOptions(
    monotonicClock: () => now,
    performance: PerformanceOptions(
      appStart: performance['app_start'] ?? true,
      screenLoad: performance['screen_load'] ?? true,
      hangs: performance['hangs'] ?? true,
      frames: performance['frames'] ?? true,
      network: performance['network'] ?? true,
    ),
    performanceSampleRate: !args.containsKey('performance_sample_rate')
        ? defaults.performanceSampleRate
        : rate is num
        ? rate.toDouble()
        : double.nan,
    endpoint: args['endpoint'],
    storageDirectory: Directory(env['DUCKPANEL_CONFORMANCE_STATE_DIR']!),
    logger: warn,
    captureErrors: args['capture_errors'] ?? defaults.captureErrors,
    environment: args['environment'] ?? defaults.environment,
    release: args['release'],
    debugId: args['debug_id'],
    updateId: args['update_id'],
    ttl: args['ttl'],
    optOutByDefault:
        args['opt_out_by_default'] ??
        args['opt_out'] ??
        defaults.optOutByDefault,
    flushAt: args['flush_at'] ?? defaults.flushAt,
    maxQueuedEvents: args['max_queued_events'] ?? defaults.maxQueuedEvents,
    flushInterval: Duration(
      milliseconds:
          args['flush_interval_ms'] ?? defaults.flushInterval.inMilliseconds,
    ),
    requestTimeout: Duration(
      milliseconds:
          args['request_timeout_ms'] ?? defaults.requestTimeout.inMilliseconds,
    ),
  );
}

Future<Object?> execute(Map<String, dynamic> command) async {
  final cmd = command['cmd'];
  final args = command['options'] as Map<String, dynamic>? ?? {};
  final props = command['props'];
  if (cmd == 'endpoint') return resolveEndpoint(command['endpoint'], warn);
  if (cmd == 'init') {
    Duckpanel.init(command['key'], options(args));
    return null;
  }
  if (cmd == 'ttl_days') {
    return ttlDays(Map<String, int>.from(command['ttl']), command['time_ms']);
  }
  if (cmd == 'route_name') return routeName(command['route']);
  final client = Duckpanel.current(logger: warn);
  switch (cmd) {
    case 'clock':
      now += command['advance_ms'] as num;
      if (client != null) runDueForTesting(client);
    case 'group':
      client?.group(
        command['type'],
        command['group_id'],
        properties: command.containsKey('props') ? command['props'] : null,
      );
    case 'screen':
      client?.screen(command['name']);
    case 'route':
      client?.screen(routeName(command['path']));
    case 'time':
      client?.time(command['name']);
    case 'time_end':
      client?.timeEnd(
        command['name'],
        properties: command.containsKey('props') ? props : const {},
      );
    case 'track':
      client?.track(
        command['event'],
        properties: command.containsKey('props') ? props : const {},
        ttl: args['ttl'],
      );
    case 'identify':
      client?.identify(command['user_id']);
    case 'set':
      client?.setUserProperties(props);
    case 'set_once':
      client?.setOnce(props);
    case 'add':
      for (final entry in (props as Map).entries) {
        client?.increment(entry.key, entry.value);
      }
    case 'register':
      client?.register(props);
    case 'reset':
      client?.reset();
    case 'opt_out':
      client?.optOut();
    case 'opt_in':
      client?.optIn();
    case 'has_opted_out':
      return client?.hasOptedOut();
    case 'capture_error':
      client?.captureError(
        command['message'],
        StackTrace.current,
        handled: command['unhandled'] != true,
        context: command['context'],
      );
    case 'background':
      await client?.background();
    case 'flush':
      await client?.flush();
    case 'close':
      await client?.close();
    default:
      throw UnsupportedError('Unknown command: $cmd');
  }
  return null;
}
