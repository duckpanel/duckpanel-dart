import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';

import 'package:duckpanel/src/endpoint.dart';
import 'package:duckpanel/src/ttl.dart';

Future<void> main() async {
  stdout.writeln(
    jsonEncode({
      'hello': {
        'sdk': sdkName,
        'version': sdkVersion,
        'contract': '1.2',
        'capabilities': [
          'gzip',
          'storage',
          'sync_storage',
          'exceptions',
          'instances',
          'await_flush',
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

DuckpanelOptions options(Map<String, dynamic> args) {
  final env = Platform.environment;
  const defaults = DuckpanelOptions();
  return DuckpanelOptions(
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
  final client = Duckpanel.current(logger: warn);
  switch (cmd) {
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
        context: command['context'],
      );
    case 'background':
    case 'flush':
      await client?.flush();
    case 'close':
      await client?.close();
    default:
      throw UnsupportedError('Unknown command: $cmd');
  }
  return null;
}
